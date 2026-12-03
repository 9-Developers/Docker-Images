#!/bin/sh
set -eu

# Extra arguments are build dependencies for this language and distro.
if [ -f /etc/alpine-release ]; then
	apk add --no-cache bash ca-certificates curl git libstdc++ libatomic "$@"
else
	apt-get -o APT::Cache-Start=134217728 update
	apt-get -o APT::Cache-Start=134217728 install -y --no-install-recommends \
		bash ca-certificates curl git libstdc++6 libatomic1 "$@"
	rm -rf /var/lib/apt/lists/*
fi

if ! command -v node >/dev/null; then
	ln -s /opt/node26/bin/node /usr/local/bin/node
fi
/opt/node26/bin/node -e 'if (process.versions.node.split(".")[0] !== "26") process.exit(1)'
