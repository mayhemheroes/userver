// mayhem/harness/kat_http_request_parser.cpp
//
// Standalone behavioral known-answer-test (KAT) oracle for mayhem/test.sh (SPEC.md sec 6.3).
// Feeds FIXED HTTP request byte strings through userver's own server::http::HttpRequestParser +
// HttpRequestConstructor (the exact code fuzz_http_request_parser.cpp fuzzes) and asserts
// COMPUTED values -- parsed method / path / query args / headers / body -- against known-good
// answers mirrored from userver's own unit test, core/src/server/http/http_request_parser_test.cpp.
// It is NOT a "did it crash" check: every assertion below inspects parsed output, so a program
// that is neutered to a no-op (or that silently drops the parse callback) fails immediately.
//
// Prints one line per case ("KAT <name>: PASS|FAIL ...") and a final
//   KAT_SUMMARY total=<n> passed=<n> failed=<n>
// line that mayhem/test.sh parses into the CTRF report. Exits non-zero iff any case failed.
#include <cstdio>
#include <string>
#include <string_view>

#include <server/http/http_request_parser.hpp>
#include <server/net/stats.hpp>
#include <userver/server/request/response_base.hpp>
#include <userver/engine/run_standalone.hpp>
#include <userver/engine/io/sockaddr.hpp>
#include <userver/server/http/http_request.hpp>
#include <userver/server/http/http_status.hpp>
#include <userver/server/request/request_config.hpp>

USERVER_NAMESPACE_BEGIN

namespace {

int g_total = 0;
int g_failed = 0;

void Check(bool cond, std::string_view case_name, std::string_view what) {
    ++g_total;
    if (cond) {
        std::printf("KAT %.*s: PASS (%.*s)\n", (int)case_name.size(), case_name.data(), (int)what.size(), what.data());
    } else {
        ++g_failed;
        std::printf("KAT %.*s: FAIL (%.*s)\n", (int)case_name.size(), case_name.data(), (int)what.size(), what.data());
    }
}

server::http::HttpRequestParser MakeKatParser(server::http::HttpRequestParser::OnNewRequestCb&& cb) {
    static const server::http::HandlerInfoIndex kHandlerInfoIndex;
    static const server::request::HttpRequestConfig kRequestConfig{
        /*.max_url_size = */ 8192,
        /*.max_request_size = */ 1024 * 1024,
        /*.max_headers_size = */ 65536,
        /*.request_body_size_log_limit = */ 512,
        /*.request_headers_size_log_limit = */ 512,
        /*.response_data_size_log_limit = */ 512,
        /*.parse_args_from_body = */ false,
        /*.testing_mode = */ true,
        /*.decompress_request = */ false,
        /* set_tracing_headers = */ true,
        /* deadline_propagation_enabled = */ true,
        /* deadline_propagation_prefer_timestamp = */ false,
        /* deadline_expired_status_code = */ server::http::HttpStatus{498}
    };
    static server::net::ParserStats stats;
    static server::request::ResponseDataAccounter accounter;
    return server::http::HttpRequestParser(
        kHandlerInfoIndex, kRequestConfig, std::move(cb), stats, accounter, engine::io::Sockaddr{}
    );
}

void RunCases() {
    // Case 1: minimal GET, no headers/body -- known method + url + HTTP version.
    {
        constexpr std::string_view kReq = "GET / HTTP/1.1\r\n\r\n";
        bool called = false;
        auto parser = MakeKatParser([&](std::shared_ptr<server::http::HttpRequest>&& req) {
            called = true;
            Check(req->GetMethod() == server::http::HttpMethod::kGet, "small.method", "method==GET");
            Check(req->GetUrl() == "/", "small.url", "url==/");
            Check(req->GetHttpMajor() == 1 && req->GetHttpMinor() == 1, "small.version", "HTTP/1.1");
        });
        parser.Parse(kReq);
        Check(called, "small.called", "callback invoked");
    }

    // Case 2: origin-form URL with a query string -- known parsed args.
    {
        constexpr std::string_view kReq = "GET /foo/bar?query1=value1&query2=value2 HTTP/1.1\r\n\r\n";
        bool called = false;
        auto parser = MakeKatParser([&](std::shared_ptr<server::http::HttpRequest>&& req) {
            called = true;
            Check(req->GetRequestPath() == "/foo/bar", "query.path", "path==/foo/bar");
            Check(req->ArgCount() == 2, "query.argcount", "2 args parsed");
            Check(req->GetArg("query1") == "value1", "query.arg1", "query1==value1");
            Check(req->GetArg("query2") == "value2", "query.arg2", "query2==value2");
        });
        parser.Parse(kReq);
        Check(called, "query.called", "callback invoked");
    }

    // Case 3: headers, case-insensitive lookup -- known header values.
    {
        constexpr std::string_view kReq =
            "GET / HTTP/1.1\r\n"
            "hOst: localhost:11235\r\nuser-AGENT: curl/7.58.0\r\n\r\n";
        bool called = false;
        auto parser = MakeKatParser([&](std::shared_ptr<server::http::HttpRequest>&& req) {
            called = true;
            Check(req->GetHeader("Host") == "localhost:11235", "headers.host", "Host header (case-insensitive)");
            Check(req->GetHeader("User-Agent") == "curl/7.58.0", "headers.ua", "User-Agent header (case-insensitive)");
        });
        parser.Parse(kReq);
        Check(called, "headers.called", "callback invoked");
    }

    // Case 4: POST with a known Content-Length body -- exact body bytes.
    {
        constexpr std::string_view kReq =
            "POST / HTTP/1.1\r\n"
            "Host: localhost:11235\r\nContent-Length: 4\r\n\r\n"
            "body";
        bool called = false;
        auto parser = MakeKatParser([&](std::shared_ptr<server::http::HttpRequest>&& req) {
            called = true;
            Check(req->GetMethod() == server::http::HttpMethod::kPost, "body.method", "method==POST");
            Check(req->RequestBody() == "body", "body.exact", "body==\"body\"");
        });
        parser.Parse(kReq);
        Check(called, "body.called", "callback invoked");
    }

    // Case 5: an INCOMPLETE request (no terminating blank line) must NOT be dispatched --
    // the parser has to keep waiting for more bytes rather than firing early.
    {
        constexpr std::string_view kReq = "GET /still-waiting HTTP/1.1\r\nHost: localhost\r\n";
        bool called = false;
        auto parser = MakeKatParser([&](std::shared_ptr<server::http::HttpRequest>&&) { called = true; });
        parser.Parse(kReq);
        Check(!called, "incomplete.not-dispatched", "request missing the blank-line terminator stays pending");
    }
}

}  // namespace

USERVER_NAMESPACE_END

int main() {
    USERVER_NAMESPACE::engine::RunStandalone([&] { USERVER_NAMESPACE::RunCases(); });
    std::printf(
        "KAT_SUMMARY total=%d passed=%d failed=%d\n",
        USERVER_NAMESPACE::g_total,
        USERVER_NAMESPACE::g_total - USERVER_NAMESPACE::g_failed,
        USERVER_NAMESPACE::g_failed
    );
    return USERVER_NAMESPACE::g_failed == 0 ? 0 : 1;
}
