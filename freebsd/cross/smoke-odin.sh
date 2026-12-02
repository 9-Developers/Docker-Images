#!/bin/sh
set -eu
cd /tmp/cross-smoke
printf 'package main\n\nanswer :: 42\n' >expected.odin
printf 'package main\n\nanswer::42\n' | odinfmt -stdin >formatted.odin
cmp expected.odin formatted.odin
odin build hello.odin -file -out:native
./native
for target in linux-amd64 linux-arm64 windows-amd64; do
	odin_target=$(echo "$target" | tr - _)
	set --
	if [ "$target" = windows-amd64 ]; then
		set -- -windows-sdk-root:/opt/llvm-mingw
	fi
	odin build hello.odin -file "-target:$odin_target" \
		-build-mode:obj -use-single-module "-out:$target.o" "$@"
	odin-cross-link "$target" "$target.o" "$target.bin"
	/usr/local/llvm21/bin/llvm-readobj --file-headers "$target.bin"
done
