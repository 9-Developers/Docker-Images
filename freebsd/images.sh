#!/bin/sh
set -efu

tool=${CONTAINER_TOOL:-podman}
registry_tool=${REGISTRY_TOOL:-skopeo}
registry=${REGISTRY:-git.9dev.tech}
owner=${OWNER:-9-developers}
source_url=https://git.9dev.tech/9-Developers/Docker-Images
upstream_repo=ghcr.io/freebsd/freebsd-toolchain
upstream_label=tech.9dev.freebsd.upstream-index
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
	case "$os" in
	freebsd)
		freebsd=$(printf '%s\n' "$tag" | sed -nE 's/^(.*-)?freebsd([0-9]+\.[0-9]+)-.*$/\2/p')
		if [ -z "$freebsd" ]; then
			echo "Invalid FreeBSD release tag: $tag (expected a freebsd<major>.<minor> component)" >&2
			exit 1
		fi
		;;
	*)
		echo "Unsupported image OS for freebsd/images.sh: $os" >&2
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

# Builds run natively: there is no emulation for a foreign architecture.
host_arch() {
	host=$("$tool" info --format '{{.Host.Arch}}')
	arch=${FREEBSD_ARCH:-$host}
	case "$arch" in
	amd64 | arm64) ;;
	*)
		echo "Unsupported FreeBSD architecture: $arch (expected amd64 or arm64)" >&2
		exit 1
		;;
	esac
	if [ "$arch" != "$host" ]; then
		echo "Cannot build freebsd/$arch on a freebsd/$host host (use a native freebsd/$arch runner)" >&2
		exit 1
	fi
	arch_ref=$ref-$arch
}

upstream_digest() {
	"$registry_tool" inspect --no-tags --format '{{.Digest}}' "docker://$upstream_repo:$freebsd"
}

check_local_platform() {
	actual=$("$tool" image inspect --format "$platform_format" "$1") || return 1
	if [ "$actual" != "freebsd/$2" ]; then
		echo "Expected $1 to be freebsd/$2, found $actual" >&2
		return 1
	fi
}

check_remote_platform() {
	actual=$("$registry_tool" --override-os freebsd --override-arch "$2" inspect \
		--no-tags --format "$platform_format" "docker://$1")
	if [ "$actual" != "freebsd/$2" ]; then
		echo "Expected remote $1 to provide freebsd/$2, found $actual" >&2
		exit 1
	fi
}

remote_upstream() {
	"$registry_tool" --override-os freebsd --override-arch "$2" inspect \
		--no-tags --format "{{index .Labels \"$upstream_label\"}}" "docker://$1"
}

# Copy just the requested member into its own local tag. Return a FROM reference
# pinned to the member digest, not the registry's top-level index digest.
copy_variant() (
	remote=$1 destination=$2
	digest_file=$output/$arch.digest
	"$registry_tool" --override-os freebsd --override-arch "$arch" copy --preserve-digests \
		--digestfile "$digest_file" "docker://$remote" "containers-storage:$destination" >&2 || exit 1
	digest=$(cat "$digest_file") || exit 1
	pinned=${destination%:*}@$digest
	check_local_platform "$pinned" "$arch" || exit 1
	printf '%s\n' "$pinned"
)

build_image() (
	dockerfile=$(pwd)/${IMAGE_DOCKERFILE:-$context/Dockerfile}
	for arg in $build_args; do
		set -- "$@" --build-arg "$arg"
	done
	"$tool" build --no-cache "$@" \
		--file "$dockerfile" \
		--label "org.opencontainers.image.source=$source_url" \
		--label "org.opencontainers.image.revision=$(git rev-parse HEAD)" \
		--label "org.opencontainers.image.version=$tag" \
		--label "org.opencontainers.image.created=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
		"$context"
)

# Build this host's architecture as RELEASE-ARCH.
build_arch() (
	output=
	trap 'if [ -n "$output" ]; then rm -rf "$output"; fi' EXIT
	trap 'exit 1' HUP INT TERM
	output=$(mktemp -d)
	# Create files written by rootful tools as this user, so they stay readable.
	iid_file=$output/iid
	: >"$output/$arch.digest"
	: >"$iid_file"
	"$tool" image rm "$arch_ref" >/dev/null 2>&1 || :
	set -- --platform "freebsd/$arch" --pull=never
	if [ "$name" = base ]; then
		# Both architecture jobs must build from the same upstream index; CI resolves it once.
		upstream=${FREEBSD_UPSTREAM_DIGEST:-$(upstream_digest)}
		case "$upstream" in
		sha256:*) ;;
		*)
			echo "Invalid upstream FreeBSD toolchain digest: $upstream" >&2
			exit 1
			;;
		esac
		base=$(copy_variant "$upstream_repo@$upstream" "localhost/freebsd-toolchain:$freebsd-$arch")
		digest=${base##*@}
		base_arg=FREEBSD_BASE
	else
		case "$base_source" in
		registry)
			: "${BASE_REF:?BASE_REF is required for dependent FreeBSD images}"
			if ! exists "$BASE_REF"; then
				echo "Missing base release: $BASE_REF (publish both architectures, then run index-base)" >&2
				exit 1
			fi
			base=$(copy_variant "$BASE_REF" "localhost/base-for-$name:$arch")
			;;
		local)
			: "${BASE_REF:?BASE_REF is required for dependent FreeBSD images}"
			base=$BASE_REF-$arch
			check_local_platform "$base" "$arch"
			;;
		*)
			echo "Invalid BASE_SOURCE: $base_source (expected registry or local)" >&2
			exit 1
			;;
		esac
		digest=$("$tool" image inspect --format '{{index .Labels "tech.9dev.freebsd.upstream-digest"}}' "$base")
		upstream=$("$tool" image inspect --format "{{index .Labels \"$upstream_label\"}}" "$base")
		: "${upstream:?Base $base has no $upstream_label label}"
		base_arg=FREEBSD_CI_BASE
	fi
	build_image "$@" --iidfile "$iid_file" --build-arg "$base_arg=$base" \
		--label "tech.9dev.freebsd.upstream-digest=$digest" \
		--label "$upstream_label=$upstream"

	id=$(cat "$iid_file")
	: "${id:?Build did not write an image ID for $arch_ref}"
	check_local_platform "$id" "$arch"
	case "$arch" in amd64) pkg_arch=amd64 ;; arm64) pkg_arch=aarch64 ;; esac
	expected_abi=FreeBSD:${freebsd%%.*}:$pkg_arch
	# Override service entrypoints (notably PostgreSQL) for this check.
	abi=$("$tool" run --rm "$@" --entrypoint /bin/sh "$id" -c 'pkg config ABI')
	if [ "$abi" != "$expected_abi" ]; then
		echo "Expected $arch_ref pkg ABI $expected_abi, found $abi" >&2
		exit 1
	fi
	# Tag only a verified image, so publish-existing never pushes a rejected build.
	"$tool" tag "$id" "$arch_ref"
	printf 'Verified %s: platform=freebsd/%s, pkg ABI=%s\n' "$arch_ref" "$arch" "$abi"
)

push_local() {
	check_local_platform "$arch_ref" "$arch"
	"$tool" push --format oci "$arch_ref" "docker://$arch_ref"
	check_remote_platform "$arch_ref" "$arch"
	"$tool" image rm "$arch_ref" >/dev/null || :
}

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
	push_local
}

# Publish a locally built RELEASE-ARCH, for example from gmake build.
push_existing() {
	require_unpublished skip
	if exists "$arch_ref"; then
		check_remote_platform "$arch_ref" "$arch"
		echo "Architecture image already published: $arch_ref"
		return
	fi
	if ! "$tool" image exists "$arch_ref"; then
		echo "Missing local image: $arch_ref (build it first)" >&2
		exit 1
	fi
	push_local
}

# An existing release is verified and its aliases copied again, so a failed alias update can be retried.
index_release() (
	if exists "$ref"; then
		echo "Release already exists: $ref (verifying it and updating aliases)"
	else
		expected=
		for arch in $architectures; do
			if ! exists "$ref-$arch"; then
				echo "Missing architecture image: $ref-$arch (publish it from a freebsd/$arch host first)" >&2
				exit 1
			fi
			check_remote_platform "$ref-$arch" "$arch"
			upstream=$(remote_upstream "$ref-$arch" "$arch")
			if [ -z "$upstream" ] || [ "$upstream" = '<no value>' ]; then
				echo "Architecture image $ref-$arch has no $upstream_label label" >&2
				exit 1
			fi
			if [ -n "$expected" ] && [ "$upstream" != "$expected" ]; then
				echo "Architecture images of $ref use different upstream FreeBSD toolchains ($expected, $upstream); increment the $name revision" >&2
				exit 1
			fi
			expected=$upstream
		done
		staging=localhost/freebsd-index-$name-$$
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
case "$command" in
check-tools)
	"$tool" info
	"$registry_tool" --version
	exit
	;;
login)
	: "${REGISTRY_USER:?REGISTRY_USER is required}"
	: "${REGISTRY_TOKEN:?REGISTRY_TOKEN is required}"
	printf '%s' "$REGISTRY_TOKEN" | "$tool" login "$registry" --username "$REGISTRY_USER" --password-stdin
	exit
	;;
esac

name=${IMAGE_NAME:?IMAGE_NAME is required; use the Makefile}
tag=${IMAGE_TAG:?}
context=${IMAGE_CONTEXT:?}
os=${IMAGE_OS:?}
build_args=${IMAGE_BUILD_ARGS-}
aliases=${IMAGE_ALIASES-}
base_source=${BASE_SOURCE:-registry}
ref=$registry/$owner/${IMAGE_REPO:?}:$tag
validate

case "$command" in
tag)
	printf '%s\n' "$tag"
	;;
upstream-digest)
	upstream_digest
	;;
build)
	host_arch
	build_arch
	;;
published)
	published "$ref"
	;;
push)
	host_arch
	push_arch refuse
	;;
publish-if-missing)
	host_arch
	push_arch skip
	;;
publish-existing)
	host_arch
	push_existing
	;;
index)
	index_release
	;;
*)
	echo "Unknown command: $command" >&2
	exit 1
	;;
esac
