# Build and test environment for rv6.
#
# rv6's user programs and mkfs need glibc headers and a riscv64-linux-gnu
# cross compiler, so they do not build natively on macOS. This image matches
# the CI environment (see .github/workflows and ci/test.sh).
#
#   docker build -t rv6-dev .
#   docker run --rm -it -v "$PWD":/rv6 -w /rv6 rv6-dev make qemu
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates curl git \
        gcc-riscv64-linux-gnu binutils-riscv64-linux-gnu libc6-dev-riscv64-cross \
        qemu-system-misc \
    && rm -rf /var/lib/apt/lists/*

# The toolchain is pinned by rust-toolchain at the repository root.
ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo PATH=/usr/local/cargo/bin:$PATH
RUN curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain nightly-2022-04-22 \
    && rustup component add rust-src rustfmt clippy --toolchain nightly-2022-04-22 \
    && chmod -R a+w $RUSTUP_HOME $CARGO_HOME
