ARG FREEBSD_CI_BASE=git.9dev.tech/9-developers/base:freebsd15.1

FROM ${FREEBSD_CI_BASE} AS odin-toolchain

RUN pkg update && pkg install -y llvm21 && pkg clean -ay
ARG ODIN_VERSION
ARG ODIN_SHA256
COPY build-toolchain.sh /tmp/build-toolchain.sh
RUN sh /tmp/build-toolchain.sh

FROM ${FREEBSD_CI_BASE}

ENV HOME=/root

# Install FreeBSD packages
RUN pkg update \
    && pkg install -y llvm21 \
    && pkg clean -ay

COPY --from=odin-toolchain /opt/odin /opt/odin
COPY --from=odin-toolchain /usr/local/bin/odinfmt /usr/local/bin/odinfmt
COPY --from=odin-toolchain /usr/local/share/ci-odin-toolchain.txt /usr/local/share/ci-odin-toolchain.txt
RUN ln -s /opt/odin/odin /usr/local/bin/odin

COPY smoke /tmp/smoke
RUN cd /tmp/smoke \
    && printf 'package main\n\nanswer :: 42\n' >expected.odin \
    && printf 'package main\n\nanswer::42\n' | odinfmt -stdin >formatted.odin \
    && cmp expected.odin formatted.odin \
    && odin build hello.odin -file -out:native \
    && ./native \
    && rm -rf /tmp/smoke

# Verify package installation
RUN bash --version \
    && git --version \
    && odin version

RUN pkg query '%n-%v' | sort > /usr/local/share/ci-packages.txt

WORKDIR /workspace

CMD ["bash"]
