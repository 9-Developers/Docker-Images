FROM docker.io/library/node:26-trixie AS sdk
COPY linux/install-ci.sh /tmp/install-ci.sh
RUN mkdir -p /opt/node26/bin && ln -s /usr/local/bin/node /opt/node26/bin/node \
    && sh /tmp/install-ci.sh clang-19 lld-19 && rm /tmp/install-ci.sh
ENV PATH=/usr/lib/llvm-19/bin:$PATH

FROM sdk AS build
ARG ODIN_VERSION
ARG ODIN_SHA256
RUN apt-get -o APT::Cache-Start=134217728 update \
    && apt-get -o APT::Cache-Start=134217728 install -y --no-install-recommends llvm-19-dev
COPY freebsd/odin/build-toolchain.sh /tmp/build-toolchain.sh
RUN LLVM_CONFIG=llvm-config-19 sh /tmp/build-toolchain.sh

FROM sdk
COPY --from=build /opt/odin /opt/odin
COPY --from=build /usr/local/bin/odinfmt /usr/local/bin/odinfmt
COPY --from=build /usr/local/share/ci-odin-toolchain.txt /usr/local/share/ci-odin-toolchain.txt
COPY freebsd/odin/smoke /tmp/smoke
RUN ln -s /opt/odin/odin /usr/local/bin/odin \
    && cd /tmp/smoke \
    && printf 'package main\n\nanswer :: 42\n' >expected \
    && printf 'package main\n\nanswer::42\n' | odinfmt -stdin >actual \
    && cmp expected actual \
    && odin build hello.odin -file -out:native && ./native \
    && rm -rf /tmp/smoke
WORKDIR /workspace
CMD ["bash"]
