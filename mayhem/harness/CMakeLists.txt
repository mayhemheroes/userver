cmake_minimum_required(VERSION 3.21)
project(mayhem_userver_fuzz CXX C)

# Build ONLY userver's "core" library (+ its required deps: universal, chaotic) -- NOT the
# whole framework. All optional DB/RPC drivers are switched off so we never need
# mongo/postgres/redis/grpc/kafka/rabbitmq/mysql/rocks/ydb/otlp/sqlite/odbc dev packages.
set(USERVER_FEATURE_MONGODB OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_POSTGRESQL OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_REDIS OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_GRPC OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_CLICKHOUSE OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_KAFKA OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_RABBITMQ OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_MYSQL OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_ROCKS OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_YDB OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_OTLP OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_SQLITE OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_ODBC OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_SCYLLADB OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_UTEST OFF CACHE BOOL "" FORCE)
set(USERVER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_STACKTRACE OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_STACK_USAGE_MONITOR OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_JEMALLOC OFF CACHE BOOL "" FORCE)
set(USERVER_FEATURE_CHAOTIC_EXPERIMENTAL OFF CACHE BOOL "" FORCE)
set(USERVER_DOWNLOAD_PACKAGES OFF CACHE BOOL "" FORCE)

# The userver monorepo root is two directories up from here (mayhem/harness/../../).
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../.." userver_root)

# apt's static libre2.a pulls in a long chain of abseil static libs that userver's own re2
# discovery does not propagate transitively to consumers -- resolve the full static link line
# via re2's own pkg-config file (Requires:) and add it explicitly to our own executables' link.
find_package(PkgConfig REQUIRED)
pkg_check_modules(RE2_STATIC REQUIRED re2)
set(USERVER_HARNESS_EXTRA_LIBS ${RE2_STATIC_STATIC_LDFLAGS})

set(USERVER_CORE_SRC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../core/src")
# http_request_parser.hpp reaches into third_party/llhttp's public header, which isn't
# propagated as a PUBLIC/INTERFACE include dir by the userver-core target.
set(USERVER_HARNESS_EXTRA_INCLUDES "${CMAKE_CURRENT_SOURCE_DIR}/../../third_party/llhttp/include")

# Binary is named "fuzzservice" -- the SAME name as the upstream OSS-Fuzz harness
# (projects/userver/build.sh copies build-debug/fuzzservice to $OUT/). Upstream's own
# fuzzservice never implements real fuzzing logic (its LLVMFuzzerTestOneInput is a literal
# `return 0;` stub -- see mayhem/build.sh for the full explanation); this target keeps the
# canonical name while actually fuzzing userver's HTTP request parser underneath.
if(DEFINED ENV{LIB_FUZZING_ENGINE})
  add_executable(fuzzservice fuzz_http_request_parser.cpp)
  target_include_directories(fuzzservice PRIVATE "${USERVER_CORE_SRC_DIR}" "${USERVER_HARNESS_EXTRA_INCLUDES}")
  target_link_libraries(fuzzservice PRIVATE userver-core ${USERVER_HARNESS_EXTRA_LIBS} $ENV{LIB_FUZZING_ENGINE})
endif()

if(DEFINED ENV{STANDALONE_FUZZ_MAIN})
  add_executable(fuzzservice-standalone fuzz_http_request_parser.cpp "$ENV{STANDALONE_FUZZ_MAIN}")
  target_include_directories(fuzzservice-standalone PRIVATE "${USERVER_CORE_SRC_DIR}" "${USERVER_HARNESS_EXTRA_INCLUDES}")
  target_link_libraries(fuzzservice-standalone PRIVATE userver-core ${USERVER_HARNESS_EXTRA_LIBS})
endif()

# Standalone behavioral KAT oracle for mayhem/test.sh -- built with the project's NORMAL
# (non-fuzz) flags in a separate cmake invocation; see mayhem/build.sh.
add_executable(userver_http_parser_kat kat_http_request_parser.cpp)
target_include_directories(userver_http_parser_kat PRIVATE "${USERVER_CORE_SRC_DIR}" "${USERVER_HARNESS_EXTRA_INCLUDES}")
target_link_libraries(userver_http_parser_kat PRIVATE userver-core ${USERVER_HARNESS_EXTRA_LIBS})
