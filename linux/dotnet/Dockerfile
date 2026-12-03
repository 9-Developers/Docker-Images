ARG NODE_DISTRO=bookworm
ARG SDK_DISTRO=noble
FROM docker.io/library/node:26-${NODE_DISTRO} AS actions
FROM mcr.microsoft.com/dotnet/sdk:10.0-${SDK_DISTRO}
COPY --from=actions /usr/local/bin/node /opt/node26/bin/node
COPY linux/install-ci.sh /tmp/install-ci.sh
COPY freebsd/dotnet/10/smoke /tmp/smoke
ENV DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=false
RUN if [ -f /etc/alpine-release ]; then set -- icu-libs icu-data-full; fi \
    && sh /tmp/install-ci.sh "$@" \
    && dotnet run --project /tmp/smoke \
    && rm -rf /tmp/install-ci.sh /tmp/smoke
WORKDIR /workspace
CMD ["bash"]
