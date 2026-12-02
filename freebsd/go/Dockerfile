ARG FREEBSD_CI_BASE=git.9dev.tech/9-developers/base:freebsd15.1
FROM ${FREEBSD_CI_BASE}

RUN pkg update \
    && pkg install -y go \
    && pkg clean -ay \
    && GOTOOLCHAIN=local go version | grep '^go version go1\.'

COPY smoke /tmp/smoke
RUN cd /tmp/smoke \
    && go run ./pure \
    && CGO_ENABLED=1 go run ./cgo \
    && go clean -cache \
    && rm -rf /tmp/smoke

RUN pkg query '%n-%v' | sort > /usr/local/share/ci-packages.txt

WORKDIR /workspace
CMD ["bash"]
