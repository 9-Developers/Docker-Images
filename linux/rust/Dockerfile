FROM docker.io/library/node:26-trixie AS actions
FROM docker.io/library/rust:1-trixie AS sdk
COPY --from=actions /usr/local/bin/node /opt/node26/bin/node
COPY linux/install-ci.sh /tmp/install-ci.sh
ENV CC_x86_64_unknown_linux_musl=musl-gcc \
    CC_aarch64_unknown_linux_musl=musl-gcc \
    CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=musl-gcc \
    CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER=musl-gcc
RUN sh /tmp/install-ci.sh musl-tools && rm /tmp/install-ci.sh \
    && rustup target add "$(uname -m)-unknown-linux-musl"
WORKDIR /workspace
CMD ["bash"]

FROM sdk AS smoke
COPY freebsd/rust/smoke /tmp/smoke
WORKDIR /tmp/smoke
RUN target="$(uname -m)-unknown-linux-musl" \
    && cargo run --release \
    && cargo build --release --target "$target" \
    && cp "target/$target/release/ci-smoke" /musl-smoke

FROM docker.io/library/alpine:3.24 AS alpine-test
COPY --from=smoke /musl-smoke /musl-smoke
RUN /musl-smoke >/smoke-result

FROM sdk
COPY --from=alpine-test /smoke-result /usr/local/share/ci-rust-musl.txt
