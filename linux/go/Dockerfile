FROM docker.io/library/node:26-trixie AS actions
FROM docker.io/library/golang:1-trixie AS sdk
COPY --from=actions /usr/local/bin/node /opt/node26/bin/node
COPY linux/install-ci.sh /tmp/install-ci.sh
RUN sh /tmp/install-ci.sh musl-tools && rm /tmp/install-ci.sh
WORKDIR /workspace
CMD ["bash"]

FROM sdk AS smoke
COPY freebsd/go/smoke /tmp/smoke
WORKDIR /tmp/smoke
RUN go run ./pure && go run ./cgo \
    && CGO_ENABLED=1 CC=musl-gcc go build -ldflags='-linkmode external -extldflags -static' -o /musl-smoke ./cgo

FROM docker.io/library/alpine:3.24 AS alpine-test
COPY --from=smoke /musl-smoke /musl-smoke
RUN /musl-smoke >/smoke-result

FROM sdk
COPY --from=alpine-test /smoke-result /usr/local/share/ci-go-musl.txt
