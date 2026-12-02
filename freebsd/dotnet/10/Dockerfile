ARG FREEBSD_CI_BASE=git.9dev.tech/9-developers/base:freebsd15.1
FROM ${FREEBSD_CI_BASE}

ENV DOTNET_ROOT=/opt/dotnet \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_NOLOGO=1 \
    DOTNET_OPENSSL_VERSION_OVERRIDE=17

# The community SDK uses the ports OpenSSL ABI, rather than base libssl.
RUN pkg update \
    && pkg install -y icu libinotify libunwind krb5 terminfo-db brotli openssl \
    && pkg clean -ay \
    && test -f /usr/local/lib/libssl.so.17
COPY install-sdk.sh /tmp/install-sdk.sh
RUN sh /tmp/install-sdk.sh && rm /tmp/install-sdk.sh

COPY smoke /tmp/smoke
RUN cd /tmp/smoke \
    && dotnet build -c Release -p:UseAppHost=false \
    && dotnet bin/Release/net10.0/Smoke.dll \
    && dotnet nuget locals all --clear \
    && rm -rf /tmp/smoke

RUN pkg query '%n-%v' | sort > /usr/local/share/ci-packages.txt

WORKDIR /workspace
CMD ["bash"]
