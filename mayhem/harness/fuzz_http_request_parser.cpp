// mayhem/harness/fuzz_http_request_parser.cpp
//
// Fuzzes userver's OWN HTTP request parser (server::http::HttpRequestParser), the class that
// turns raw bytes received on the server's listening socket into a server::http::HttpRequest.
// This is the real attacker-controlled surface the upstream OSS-Fuzz recipe intends to exercise
// (it stands up a full userver microservice and throws a honggfuzz net-driver at its HTTP
// listener; the libFuzzer entry point in that recipe is literally an unimplemented stub --
// `return 0;` -- so there is nothing to port there). Rather than reproduce a full running
// network service (sockets, task processors, component list) inside a single-shot libFuzzer
// harness, we drive the identical parser class the same way userver's own benchmark does
// (core/src/server/http/http_request_parser_benchmark.cpp): construct it exactly like
// core/src/server/http/create_parser_test.hpp does, run it inside engine::RunStandalone (the
// public helper userver ships for exercising coroutine-based APIs outside of a full service),
// and feed it the fuzzer bytes via Parse(). Any crash/UB found here is a real defect in
// userver's own HTTP wire-format handling.
#include <cstdint>
#include <cstddef>
#include <string_view>

#include <server/http/http_request_parser.hpp>
#include <server/net/stats.hpp>
#include <userver/server/request/response_base.hpp>
#include <userver/engine/run_standalone.hpp>
#include <userver/engine/io/sockaddr.hpp>
#include <userver/server/http/http_status.hpp>
#include <userver/server/request/request_config.hpp>

USERVER_NAMESPACE_BEGIN

namespace {

server::http::HttpRequestParser MakeFuzzParser(server::http::HttpRequestParser::OnNewRequestCb&& cb) {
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

}  // namespace

USERVER_NAMESPACE_END

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    USERVER_NAMESPACE::engine::RunStandalone([&] {
        auto parser = USERVER_NAMESPACE::MakeFuzzParser([](std::shared_ptr<USERVER_NAMESPACE::server::http::HttpRequest>&&) {});
        parser.Parse(std::string_view(reinterpret_cast<const char*>(data), size));
    });
    return 0;
}
