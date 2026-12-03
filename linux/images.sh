#!/bin/sh
set -efu

tool=${CONTAINER_TOOL:-podman}
registry_tool=${REGISTRY_TOOL:-skopeo}
registry=${REGISTRY:-git.9dev.tech}
owner=${OWNER:-9-developers}
source_url=https://git.9dev.tech/9-Developers/Docker-Images
architectures='amd64 arm64'
platform_format='{{.Os}}/{{.Architecture}}'

validate() {
	case "$tag" in
	*-r*) revision=${tag##*-r} ;;
	*) revision= ;;
	esac
	case "$revision" in
	'' | 0* | *[!0-9]*)
		echo "Invalid release tag: $tag (expected a trailing -r followed by a positive integer)" >&2
		exit 1
		;;
	esac
	release=${tag%-r*}
	case "${release##*-}" in
	trixie | alpine | noble) ;;
	*)
		echo "Invalid Linux release tag: $tag (expected a trixie, alpine, or noble component)" >&2
		exit 1
		;;
	esac
}

# Only a missing manifest or repository is safe to treat as unpublished.
published() (
	error=$(mktemp) || exit 2
	trap 'rm -f "$error"' EXIT
	trap 'exit 2' HUP INT TERM
	if "$registry_tool" inspect --raw "docker://$1" >/dev/null 2>"$error"; then
		return 0
	fi
	if grep -Eiq '(^|: )[[:space:]]*(manifest unknown|name unknown)(:|"|[[:space:]]*$)' "$error"; then
		return 1
	fi
	echo "Could not check published release: $1" >&2
	cat "$error" >&2
	return 2
)

# Succeed if the reference exists, fail if it is missing, and exit on registry errors.
exists() {
	if published "$1"; then
		return 0
	else
		status=$?
		[ "$status" -eq 1 ] || exit "$status"
		return 1
	fi
}

require_unpublished() {
	if exists "$ref"; then
		if [ "$1" = skip ]; then
			echo "Release already exists: $ref"
			exit 0
		fi
		echo "Release already exists: $ref (increment the $name revision)" >&2
		exit 1
	fi
}

host_arch() {
	if [ -n "${LINUX_ARCH-}" ]; then
		arch=$LINUX_ARCH
	else
		arch=$("$tool" info --format '{{.Host.Arch}}')
	fi
	case "$arch" in
	amd64 | arm64) ;;
	*)
		echo "Unsupported Linux architecture: $arch (expected amd64 or arm64)" >&2
		exit 1
		;;
	esac
	arch_ref=$ref-$arch
}

check_remote_platform() {
	actual=$("$registry_tool" --override-os linux --override-arch "$2" inspect \
		--no-tags --format "$platform_format" "docker://$1")
	if [ "$actual" != "linux/$2" ]; then
		echo "Expected remote $1 to provide linux/$2, found $actual" >&2
		exit 1
	fi
}

build_arch() (
	dockerfile=$(pwd)/${IMAGE_DOCKERFILE:-$context/Dockerfile}
	set --
	for arg in $build_args; do
		set -- "$@" --build-arg "$arg"
	done
	"$tool" build --no-cache --pull=always --platform "linux/$arch" "$@" \
		--file "$dockerfile" \
		--label "org.opencontainers.image.source=$source_url" \
		--label "org.opencontainers.image.revision=$(git rev-parse HEAD)" \
		--label "org.opencontainers.image.version=$tag" \
		--label "org.opencontainers.image.created=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
		--tag "$arch_ref" "$context"
	actual=$("$tool" image inspect --format "$platform_format" "$arch_ref")
	if [ "$actual" != "linux/$arch" ]; then
		echo "Expected $arch_ref to be linux/$arch, found $actual" >&2
		exit 1
	fi
	printf 'Verified %s: platform=linux/%s\n' "$arch_ref" "$arch"
)

# Publish this host's architecture under RELEASE-ARCH for index-NAME to combine.
push_arch() {
	require_unpublished "$1"
	if exists "$arch_ref"; then
		check_remote_platform "$arch_ref" "$arch"
		echo "Architecture image already published: $arch_ref (reusing it)"
		return
	fi
	build_arch
	require_unpublished refuse
	"$tool" push --format oci "$arch_ref" "docker://$arch_ref"
	check_remote_platform "$arch_ref" "$arch"
	"$tool" image rm "$arch_ref" >/dev/null || :
}

# An existing release is verified and its aliases copied again, so a failed alias update can be retried.
index_release() (
	if exists "$ref"; then
		echo "Release already exists: $ref (verifying it and updating aliases)"
	else
		for arch in $architectures; do
			if ! exists "$ref-$arch"; then
				echo "Missing architecture image: $ref-$arch (publish it from a linux/$arch host first)" >&2
				exit 1
			fi
			check_remote_platform "$ref-$arch" "$arch"
		done
		staging=localhost/linux-index-$name-$$
		trap '"$tool" manifest rm "$staging" >/dev/null 2>&1 || :' EXIT
		"$tool" manifest create "$staging" >/dev/null
		for arch in $architectures; do
			"$tool" manifest add "$staging" "docker://$ref-$arch" >/dev/null
		done
		"$tool" manifest push --all --format oci "$staging" "docker://$ref"
	fi
	for arch in $architectures; do
		check_remote_platform "$ref" "$arch"
	done
	for alias in "${tag%-r*}" $aliases; do
		"$registry_tool" copy --all --preserve-digests "docker://$ref" "docker://${ref%:*}:$alias"
	done
)

command=${1:?An images.sh command is required}
name=${IMAGE_NAME:?IMAGE_NAME is required; use the Makefile}
tag=${IMAGE_TAG:?}
context=${IMAGE_CONTEXT:?}
os=${IMAGE_OS:?}
build_args=${IMAGE_BUILD_ARGS-}
aliases=${IMAGE_ALIASES-}
ref=$registry/$owner/${IMAGE_REPO:?}:$tag
if [ "$os" != linux ]; then
	echo "Unsupported image OS for linux/images.sh: $os" >&2
	exit 1
fi
validate

case "$command" in
tag)
	printf '%s\n' "$tag"
	;;
build)
	host_arch
	build_arch
	;;
push)
	host_arch
	push_arch refuse
	;;
publish-if-missing)
	host_arch
	push_arch skip
	;;
index)
	index_release
	;;
*)
	echo "Unknown command: $command" >&2
	exit 1
	;;
esac
