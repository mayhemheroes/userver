# syntax=docker/dockerfile:1.7
#
# Commit-image Dockerfile (SMALL form) — builds ON TOP of the org C/C++ base image
# (ghcr.io/mayhemheroes/base). The base provides debian + clang/llvm + libFuzzer/afl++ + the
# identities + the build-contract ENV; this only adds the per-commit userver "core" build.
#
# We build ONLY userver's "core" library (+ its hard deps "universal"/"chaotic") — NOT the whole
# framework — so the dependency list below is what core alone needs (no
# mongo/postgres/redis/grpc/kafka/rabbitmq/mysql/rocks/ydb/otlp/sqlite/odbc packages). See
# mayhem/build.sh and mayhem/harness/CMakeLists.txt for the full rationale.
#
# Build (from the repo root):
#   DOCKER_BUILDKIT=1 docker build -f mayhem/Dockerfile \
#       --build-arg COMMIT=$(git rev-parse HEAD) \
#       [--build-arg SOURCE_DATE_EPOCH=$(date +%s)] \
#       -t userver-commit:test .

FROM ghcr.io/mayhemheroes/base:20260621

ARG COMMIT
ARG REPO_URL
# SOURCE_DATE_EPOCH stays an ARG (available to build.sh); never bake it as ENV — an empty value
# breaks clang. build.sh unsets it when empty.
ARG SOURCE_DATE_EPOCH

# Sanitizer override: the base exports SANITIZER_FLAGS (ASan+UBSan, halting) as the default.
# Declare it WITHOUT a default so an unset arg lets the base ENV flow through; --build-arg overrides.
ARG SANITIZER_FLAGS
ARG MAYHEM_JOBS=

# Pinned apt deps for userver's "core" component only (find_package() targets — see
# core/CMakeLists.txt + universal/CMakeLists.txt): Boost (CMake-CONFIG mode, Debian trixie ships
# BoostConfig.cmake so no CPM/source build needed), libev, libnghttp2, c-ares, curl, crypto++,
# fmt, cctz, yaml-cpp, zstd, re2 (+ its abseil closure), gtest/gmock/benchmark (userver's root
# CMakeLists.txt unconditionally include()s SetupGTest/SetupGBench regardless of
# USERVER_FEATURE_UTEST), python3-dev/venv + jinja2/yaml/jsonschema (userver's testsuite +
# chaotic-codegen bootstrap their own pip venvs at CMake-configure time — see
# cmake/UserverVenv.cmake; those venvs settle into $SRC/mayhem-build{,-normal} and are reused
# read-only on every re-run, see mayhem/build.sh), and clang-format (chaotic-gen's FORMAT step).
USER root
RUN [ -n "$SOURCE_DATE_EPOCH" ] && repro-sources-list.sh || true; \
    apt-get update && apt-get install -yq --no-install-recommends \
      zlib1g-dev libicu-dev \
      libev-dev libnghttp2-dev libc-ares-dev \
      libcurl4-openssl-dev libssl-dev \
      libcrypto++-dev \
      libfmt-dev libcctz-dev \
      libboost-atomic-dev libboost-program-options-dev libboost-filesystem-dev \
      libboost-regex-dev libboost-locale-dev libboost-iostreams-dev \
      libboost-context-dev libboost-coroutine-dev libboost-stacktrace-dev libboost-dev \
      libyaml-cpp-dev libzstd-dev libre2-dev libbz2-dev liblzma-dev \
      libgtest-dev libgmock-dev libbenchmark-dev \
      python3-dev python3-venv python3-jinja2 python3-yaml python3-jsonschema \
      clang-format-19 \
    && ln -sf /usr/bin/clang-format-19 /usr/bin/clang-format \
    && rm -rf /var/lib/apt/lists/*
USER mayhem

# Source enters from the build CONTEXT (the CI checkout): the FULL repo (incl. .git history)
# is copied to /mayhem as `mayhem`; build.sh builds in place.
WORKDIR /mayhem
COPY --chown=2000:2000 . /mayhem

RUN bash mayhem/build.sh

# Run userver's KAT oracle at build time (a failing suite fails the image build).
RUN if [ -f mayhem/test.sh ]; then bash mayhem/test.sh; else echo "no mayhem/test.sh"; fi

LABEL org.opencontainers.image.source="${REPO_URL}" \
      org.opencontainers.image.revision="${COMMIT}" \
      rlenv.tier="commit" \
      rlenv.source_date_epoch="${SOURCE_DATE_EPOCH}" \
      rlenv.user="mayhem"

USER mayhem
WORKDIR /mayhem
