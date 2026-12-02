ARG FREEBSD_CI_BASE=git.9dev.tech/9-developers/base:freebsd15.1
FROM ${FREEBSD_CI_BASE}

ENV HOME=/root
ENV PATH=/root/.cargo/bin:${PATH}

RUN pkg update \
    && pkg install -y rustup-init \
    && pkg clean -ay

# Select the image architecture even when the build runs under QEMU.
RUN triple=$(cc -dumpmachine) \
    && rustup-init -y --default-host "${triple%%-*}-unknown-freebsd" \
    && rustc --version | grep '^rustc 1\.'

COPY smoke /tmp/smoke
RUN cargo run --manifest-path /tmp/smoke/Cargo.toml \
    && rm -rf /tmp/smoke

RUN pkg query '%n-%v' | sort > /usr/local/share/ci-packages.txt

WORKDIR /workspace
CMD ["bash"]
