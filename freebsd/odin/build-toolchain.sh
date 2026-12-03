#!/bin/sh
set -eu

: "${ODIN_VERSION:?}" "${ODIN_SHA256:?}"
odinfmt_commit=8185e12e791ab082ad05998fa795ee992c2f6541
odinfmt_sha256=dc936aaa9584adce756b3fcc7af0521d43e1fe78ac95605f0a7aa1310fbe8275

verify_archive() {
	if command -v sha256 >/dev/null; then
		sha256 -c "$1" "$2"
	else
		printf '%s  %s\n' "$1" "$2" | sha256sum -c -
	fi
}

cd /tmp
curl -fsSL -o odin.tar.gz "https://codeload.github.com/odin-lang/Odin/tar.gz/$ODIN_VERSION"
verify_archive "$ODIN_SHA256" odin.tar.gz
mkdir odin-src
tar -xf odin.tar.gz -C odin-src --strip-components 1
cd odin-src
# Without a .git directory, upstream embeds the current month in the compiler.
sed 's/GIT_DATE=$(date +"%Y-%m")/GIT_DATE=${ODIN_VERSION#dev-}/' build_odin.sh >build-release.sh
LLVM_CONFIG=${LLVM_CONFIG:-/usr/local/llvm21/bin/llvm-config} sh build-release.sh release
version=$(./odin version)
test "${version##* }" = "$ODIN_VERSION"
mkdir -p /opt/odin
cp -R odin base core vendor /opt/odin/

cd /tmp
curl -fsSL -o ols.tar.gz "https://codeload.github.com/DanielGavin/ols/tar.gz/$odinfmt_commit"
verify_archive "$odinfmt_sha256" ols.tar.gz
mkdir ols-src
tar -xf ols.tar.gz -C ols-src --strip-components 1
cd ols-src
/opt/odin/odin build tools/odinfmt/main.odin -file -collection:src=src -o:speed -out:/usr/local/bin/odinfmt
printf 'odin %s\nodinfmt %s\n' "$ODIN_VERSION" "$odinfmt_commit" >/usr/local/share/ci-odin-toolchain.txt
