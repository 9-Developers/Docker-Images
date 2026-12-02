ARG FREEBSD_CI_BASE=git.9dev.tech/9-developers/base:freebsd15.1

FROM ${FREEBSD_CI_BASE} AS windows-toolchain

ARG CROSS_BUILD_JOBS=6
RUN pkg update \
    && pkg install -y llvm21 cmake-core ninja gmake autoconf automake libtool pkgconf \
    && pkg clean -ay
COPY freebsd/cross/build-windows.sh /tmp/build-windows.sh
RUN sh /tmp/build-windows.sh

FROM ${FREEBSD_CI_BASE} AS odin-toolchain

RUN pkg update && pkg install -y llvm21 && pkg clean -ay
ARG ODIN_VERSION
ARG ODIN_SHA256
COPY freebsd/odin/build-toolchain.sh /tmp/build-toolchain.sh
RUN sh /tmp/build-toolchain.sh

FROM ${FREEBSD_CI_BASE}

ENV HOME=/root

# Install FreeBSD packages
RUN pkg update \
    && pkg install -y zig llvm21 \
    && pkg clean -ay

COPY --from=odin-toolchain /opt/odin /opt/odin
COPY --from=odin-toolchain /usr/local/bin/odinfmt /usr/local/bin/odinfmt
COPY --from=odin-toolchain /usr/local/share/ci-odin-toolchain.txt /usr/local/share/ci-odin-toolchain.txt
RUN ln -s /opt/odin/odin /usr/local/bin/odin

COPY --from=windows-toolchain /opt/llvm-mingw /opt/llvm-mingw
COPY freebsd/cross/odin-msvc-compat.c /usr/local/share/ci-cross/odin-msvc-compat.c
COPY freebsd/cross/odin-cross-link /usr/local/bin/odin-cross-link
RUN chmod 755 /usr/local/bin/odin-cross-link

COPY freebsd/cross/smoke/hello.odin /tmp/cross-smoke/hello.odin
COPY freebsd/cross/smoke-odin.sh /tmp/cross-smoke/run.sh
RUN sh /tmp/cross-smoke/run.sh \
    && rm -rf /tmp/cross-smoke /root/.cache/zig

# Verify package installation
RUN bash --version \
    && git --version \
    && odin version

RUN pkg query '%n-%v' | sort > /usr/local/share/ci-packages.txt
RUN { odin version; zig version; cat /opt/llvm-mingw/share/ci-toolchain.txt; } \
    > /usr/local/share/ci-cross-toolchains.txt

WORKDIR /workspace

CMD ["bash"]
