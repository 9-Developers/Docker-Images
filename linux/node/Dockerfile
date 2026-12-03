ARG NODE_MAJOR=24
ARG NODE_DISTRO=trixie
FROM docker.io/library/node:26-${NODE_DISTRO} AS actions
FROM docker.io/library/node:24-${NODE_DISTRO} AS node24
COPY --from=actions /usr/local/bin/node /opt/node26/bin/node

FROM actions AS node26
RUN mkdir -p /opt/node26/bin && ln -s /usr/local/bin/node /opt/node26/bin/node

FROM node${NODE_MAJOR}
ARG NODE_MAJOR
COPY linux/install-ci.sh /tmp/install-ci.sh
RUN if [ -f /etc/alpine-release ]; then set -- python3 build-base; else set -- python3 build-essential; fi \
    && sh /tmp/install-ci.sh "$@" && rm /tmp/install-ci.sh \
    && node -e 'if (process.versions.node.split(".")[0] !== process.argv[1]) process.exit(1)' "$NODE_MAJOR" \
    && npm --version
WORKDIR /workspace
CMD ["bash"]
