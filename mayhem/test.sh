#!/usr/bin/env bash
#
# userver/mayhem/test.sh -- RUN the KAT oracle binary built by mayhem/build.sh
# ($SRC/mayhem-build-normal/userver_http_parser_kat) and emit a CTRF summary. exit 0 iff no case
# failed.
#
# PATCH-grade oracle: userver_http_parser_kat feeds FIXED HTTP requests through userver's own
# server::http::HttpRequestParser + HttpRequestConstructor (the same classes
# mayhem/harness/fuzz_http_request_parser.cpp fuzzes) and asserts COMPUTED values -- parsed
# method / path / query args / headers / exact body bytes -- against known-good answers mirrored
# from userver's own unit test (core/src/server/http/http_request_parser_test.cpp). It is not an
# "exit 0 / didn't crash" check: every one of its assertions inspects actual parsed output, so a
# neutered ("exit(0)") or no-op program produces NO "KAT_SUMMARY ..." line at all, which this
# script treats as an unconditional failure -- there is no fallback path that trusts a bare
# process exit code.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "${SRC:-/mayhem}"

KAT_BIN="$SRC/mayhem-build-normal/userver_http_parser_kat"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

if [ ! -x "$KAT_BIN" ]; then
  echo "missing $KAT_BIN -- run mayhem/build.sh first" >&2
  emit_ctrf "userver-http-parser-kat" 0 1 0
  exit 2
fi

echo "=== running $KAT_BIN ==="
out="$("$KAT_BIN" 2>&1)"; rc=$?
echo "$out"

# userver_http_parser_kat prints one "KAT <name>: PASS|FAIL (...)" line per assertion and a final
#   KAT_SUMMARY total=<n> passed=<n> failed=<n>
# line. If that summary line is missing -- e.g. the binary was neutered to exit(0) before it ever
# ran a single assertion -- this is an unconditional FAIL, regardless of $rc.
summary="$(printf '%s\n' "$out" | grep -m1 '^KAT_SUMMARY ' || true)"
if [ -z "$summary" ]; then
  echo "no KAT_SUMMARY line found in output (rc=$rc) -- treating as failure" >&2
  emit_ctrf "userver-http-parser-kat" 0 1 0
  exit 1
fi

total=$(printf '%s\n' "$summary" | sed -n 's/.*total=\([0-9][0-9]*\).*/\1/p')
passed=$(printf '%s\n' "$summary" | sed -n 's/.*passed=\([0-9][0-9]*\).*/\1/p')
failed=$(printf '%s\n' "$summary" | sed -n 's/.*failed=\([0-9][0-9]*\).*/\1/p')
: "${total:=0}" "${passed:=0}" "${failed:=0}"

if [ "$rc" -ne 0 ] && [ "$failed" -eq 0 ]; then
  # the binary itself exited non-zero (e.g. a crash after printing the summary) -- count it.
  failed=1
fi

emit_ctrf "userver-http-parser-kat" "$passed" "$failed" 0
