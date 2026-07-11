#!/usr/bin/env bash
#
# userver/mayhem/build.sh
#
# userver is a large async C++ framework (core + optional mongo/postgres/redis/grpc/kafka/...
# drivers, each with its own heavy dependency closure). We build ONLY userver's "core" library
# (+ its hard dependencies "universal" and "chaotic") -- the piece the fuzzed code lives in --
# via mayhem/harness/CMakeLists.txt, which add_subdirectory()s this checkout with every optional
# DB/RPC feature switched OFF. That keeps the dependency list to what "core" alone needs (no
# mongo/postgres/redis/grpc/kafka/rabbitmq/mysql/rocks/ydb/otlp/sqlite/odbc packages), matching
# the OSS-Fuzz recipe's own `find_package(userver COMPONENTS core)` approach.
#
# THE HARNESS: upstream's OSS-Fuzz recipe (projects/userver/{build.sh,main.cpp}) scaffolds a
# whole userver microservice ("fuzzservice", via scripts/userver-create-service.py) and throws
# a honggfuzz net-driver at its HTTP listener -- an entire running network service, not a
# single-shot in-process target. Worse, upstream's own libFuzzer entry point for that binary is
# an unimplemented stub:
#
#     extern "C" int LLVMFuzzerTestOneInput(const uint8_t* Data, size_t Size) {
#       // TODO: Implement fuzzing logic later for libfuzzer now working on honggfuzz.
#       return 0;
#     }
#
# so there is nothing real to port for libFuzzer/Mayhem-style engines. Rather than reproduce a
# full running network service inside a single-shot harness, mayhem/harness/fuzz_http_request_parser.cpp
# drives the SAME class the real network listener would hand raw socket bytes to --
# server::http::HttpRequestParser -- the same way userver's own benchmark does it
# (core/src/server/http/http_request_parser_benchmark.cpp): construct it exactly like
# core/src/server/http/create_parser_test.hpp, run it inside engine::RunStandalone (userver's
# own public helper for exercising coroutine-based APIs outside of a full service), and feed it
# the fuzzer bytes via Parse(). This is real userver code, not a vendored third-party lib. The
# built binary is named "fuzzservice" -- same name as upstream's OSS-Fuzz harness -- since it is,
# in effect, a working implementation of that harness's stubbed-out intent.
#
# ORACLE: mayhem/harness/kat_http_request_parser.cpp is a standalone known-answer-test (KAT):
# fixed HTTP requests through the same parser class, asserting parsed method/path/args/headers/
# body against known-good values mirrored from userver's own unit test
# (core/src/server/http/http_request_parser_test.cpp). See mayhem/test.sh.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' -- must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

# `=` (not `:=`) so an explicit empty --build-arg SANITIZER_FLAGS= builds with NO sanitizers.
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -g}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}"
: "${CXX:=clang++}"
: "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
: "${MAYHEM_JOBS:=$(nproc)}"
export CC CXX LIB_FUZZING_ENGINE STANDALONE_FUZZ_MAIN

# SanitizerCoverage instrumentation for the PROJECT code (not just the harness) -- without this,
# only the ~40-line harness file gets edge coverage and userver's own parser stays a black box to
# libFuzzer. This is the documented pattern other repos in this fleet use (e.g. libvnc/mayhem/build.sh).
COVERAGE_FLAGS="-fsanitize=fuzzer-no-link"

cd "$SRC"
HARNESS_DIR="$SRC/mayhem/harness"
CMAKE_COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_CXX_SCAN_FOR_MODULES=OFF)

# ── 1) Sanitized fuzz build: userver-core (+universal+chaotic) instrumented with
#       $SANITIZER_FLAGS + $COVERAGE_FLAGS, then fuzzservice / fuzzservice-standalone linked
#       against it. Reuses "$SRC/mayhem-build" across re-runs (idempotent + air-gapped: cmake's
#       own venv-params cache -- see cmake/UserverVenv.cmake -- skips the pip/network step once
#       settled, and CMake/ninja only recompile objects whose sources actually changed). ────────
SAN_BUILD="$SRC/mayhem-build"
SAN_C_CXX_FLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS $COVERAGE_FLAGS"

if [ ! -f "$SAN_BUILD/CMakeCache.txt" ]; then
  cmake -S "$HARNESS_DIR" -B "$SAN_BUILD" "${CMAKE_COMMON[@]}" \
    -DCMAKE_C_FLAGS="$SAN_C_CXX_FLAGS" \
    -DCMAKE_CXX_FLAGS="$SAN_C_CXX_FLAGS" \
    -DCMAKE_EXE_LINKER_FLAGS="$SANITIZER_FLAGS"
else
  echo "reusing existing configured build tree: $SAN_BUILD"
fi
cmake --build "$SAN_BUILD" --target fuzzservice fuzzservice-standalone -j"$MAYHEM_JOBS"

install -m 0755 "$SAN_BUILD/fuzzservice" /mayhem/fuzzservice
install -m 0755 "$SAN_BUILD/fuzzservice-standalone" /mayhem/fuzzservice-standalone

# ── 2) Normal (NON-sanitized) build of the KAT oracle binary for mayhem/test.sh -- a separate,
#       clean build tree with the project's normal flags, so test.sh stays an honest PATCH
#       oracle (not measuring behavior under the fuzz sanitizer build). LIB_FUZZING_ENGINE /
#       STANDALONE_FUZZ_MAIN are unset for this tree's configure so the fuzz targets are never
#       even defined here (see mayhem/harness/CMakeLists.txt's `if(DEFINED ENV{...})` guards). ──
NORMAL_BUILD="$SRC/mayhem-build-normal"
if [ ! -f "$NORMAL_BUILD/CMakeCache.txt" ]; then
  env -u LIB_FUZZING_ENGINE -u STANDALONE_FUZZ_MAIN \
    cmake -S "$HARNESS_DIR" -B "$NORMAL_BUILD" "${CMAKE_COMMON[@]}"
else
  echo "reusing existing configured build tree: $NORMAL_BUILD"
fi
env -u LIB_FUZZING_ENGINE -u STANDALONE_FUZZ_MAIN \
  cmake --build "$NORMAL_BUILD" --target userver_http_parser_kat -j"$MAYHEM_JOBS"

echo "build.sh complete:"
ls -la /mayhem/fuzzservice /mayhem/fuzzservice-standalone "$NORMAL_BUILD/userver_http_parser_kat"

# mayhem-dict-fix: place the dictionaries the Mayhemfiles reference (build.sh never did -> libFuzzer exited 1 on missing -dict -> 0 edges)
find "$SRC/mayhem" -name "*.dict" -exec cp {} /mayhem/ \; 2>/dev/null || true
