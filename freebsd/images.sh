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
	case "$os" in
	freebsd)
		freebsd=$(printf '%s\n' "$tag" | sed -nE 's/^(.*-)?freebsd([0-9]+\.[0-9]+)-.*$/\2/p')
		if [ -z "$freebsd" ]; then
			echo "Invalid FreeBSD release tag: $tag (expected a freebsd<major>.<minor> component)" >&2
			exit 1
		fi
		;;
	linux)
		if [ "$tag" != "bookworm-r$revision" ]; then
			echo "Invalid Bookworm release tag: $tag" >&2
			exit 1
		fi
		node_major=
		for arg in $build_args; do
			case "$arg" in NODE_MAJOR=*) node_major=${arg#NODE_MAJOR=} ;; esac
		done
		case "$node_major" in
		'' | 0* | *[!0-9]*)
			echo "Invalid Bookworm NODE_MAJOR setting: $node_major" >&2
			exit 1
			;;
		esac
		;;
	*)
		echo "Unsupported image OS: $os" >&2
		exit 1
		;;
	esac
}

# Only a missing manifest or repository is safe to treat as unpublished.
published() (
	error=$(mktemp) || exit 2
	trap 'rm -f "$error"' EXIT
	trap 'exit 2' HUP INT TERM
	if "$registry_tool" inspect --raw "docker://$ref" >/dev/null 2>"$error"; then
		return 0
	fi
	if grep -Eiq '(^|: )[[:space:]]*(manifest unknown|name unknown)(:|[[:space:]]*$)' "$error"; then
		return 1
	fi
	echo "Could not check published release: $ref" >&2
	cat "$error" >&2
	return 2
)

require_unpublished() {
	if published; then
		if [ "$1" = skip ]; then
			echo "Release already exists: $ref"
			exit 0
		fi
		echo "Release already exists: $ref (increment the $name revision)" >&2
		exit 1
	else
		status=$?
		[ "$status" -eq 1 ] || exit "$status"
	fi
}

check_local_platform() {
	actual=$("$tool" image inspect --format "$platform_format" "$1") || return 1
	if [ "$actual" != "freebsd/$2" ]; then
		echo "Expected $1 to be freebsd/$2, found $actual" >&2
		return 1
	fi
}

# Copy just the requested member into its own local tag. Return a FROM reference
# pinned to the member digest, not the registry's top-level index digest.
copy_variant() (
	remote=$1 destination=$2 arch=$3
	digest_file=$output/$arch.digest
	"$registry_tool" --override-os freebsd --override-arch "$arch" copy --preserve-digests \
		--digestfile "$digest_file" "docker://$remote" "containers-storage:$destination" >&2 || exit 1
	digest=$(cat "$digest_file") || exit 1
	pinned=${destination%:*}@$digest
	check_local_platform "$pinned" "$arch" || exit 1
	printf '%s\n' "$pinned"
)

# Replace the local release tag only when the entire new index is ready.
index_variants() (
	index_ref=$1
	amd64_id=$(cat "$2")
	arm64_id=$(cat "$3")
	staging=$index_ref-index-$$
	trap '"$tool" manifest rm --ignore "$staging" >/dev/null' EXIT
	"$tool" manifest create "$staging" \
		"containers-storage:${amd64_id#sha256:}" "containers-storage:${arm64_id#sha256:}"
	"$tool" tag "$staging" "$index_ref"
)

build_image() (
	build_ref=$1
	shift
	dockerfile=$(pwd)/$context/Dockerfile
	for arg in $build_args; do
		set -- "$@" --build-arg "$arg"
	done
	"$tool" build --no-cache "$@" \
		--file "$dockerfile" \
		--label "org.opencontainers.image.source=$source_url" \
		--label "org.opencontainers.image.revision=$(git rev-parse HEAD)" \
		--label "org.opencontainers.image.version=$tag" \
		--label "org.opencontainers.image.created=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
		--tag "$build_ref" "$context"
)

build_variant() (
	arch=$1 variant_ref=$2 iid_file=$3
	set -- --platform "freebsd/$arch" --pull=never
	if [ "$arch" = arm64 ] && [ "$(uname -m)" = amd64 ]; then
		# QEMU re-execs itself by path when an emulated program launches a child.
		qemu=${QEMU_AARCH64_STATIC:-/usr/local/bin/qemu-aarch64-static}
		set -- "$@" --volume "$qemu:$qemu:ro"
	fi
	if [ "$name" = base ]; then
		base=$(copy_variant "$upstream" "localhost/freebsd-toolchain:$freebsd-$arch" "$arch")
		digest=${base##*@}
		base_arg=FREEBSD_BASE
		"$tool" run --rm "$@" "$base" /bin/sh -c '/bin/ls -d /' >/dev/null || {
			echo "Cannot run /bin/ls from the freebsd/$arch shell. For emulation, check the registered QEMU interpreter and its mount." >&2
			exit 1
		}
	else
		if [ "$base_source" = registry ]; then
			base=$(copy_variant "$BASE_REF" "localhost/base-for-$name:$arch" "$arch")
		else
			base=$BASE_REF-$arch
			check_local_platform "$base" "$arch"
		fi
		digest=$("$tool" image inspect --format '{{index .Labels "tech.9dev.freebsd.upstream-digest"}}' "$base")
		base_arg=FREEBSD_CI_BASE
	fi
	build_image "$variant_ref" "$@" --iidfile "$iid_file" --build-arg "$base_arg=$base" \
		--label "tech.9dev.freebsd.upstream-digest=$digest"

	id=$(cat "$iid_file")
	: "${id:?Build did not write an image ID for $variant_ref}"
	check_local_platform "$id" "$arch"
	case "$arch" in amd64) pkg_arch=amd64 ;; arm64) pkg_arch=aarch64 ;; esac
	expected_abi=FreeBSD:${freebsd%%.*}:$pkg_arch
	# Override service entrypoints (notably PostgreSQL) for this check.
	abi=$("$tool" run --rm "$@" --entrypoint /bin/sh "$id" -c 'pkg config ABI')
	if [ "$abi" != "$expected_abi" ]; then
		echo "Expected $variant_ref pkg ABI $expected_abi, found $abi" >&2
		exit 1
	fi
	printf 'Verified %s: platform=freebsd/%s, pkg ABI=%s\n' "$variant_ref" "$arch" "$abi"
)

prefix_output() {
	while IFS= read -r line || [ -n "$line" ]; do
		printf '[%s] %s\n' "$1" "$line"
	done
}

stop_builds() {
	trap '' HUP INT TERM
	# Rootful children started through doas may not be signalable.
	descendants=$(ps -ax -o pid= -o ppid= | awk -v root="$$" '
		{ parent[$1] = $2 }
		END {
			for (pid in parent)
				for (ancestor = parent[pid]; ancestor in parent && ancestor > 0; ancestor = parent[ancestor])
					if (ancestor == root) { print pid; break }
		}
	') || descendants=
	for pid in ${descendants:-$pids}; do
		kill -TERM "$pid" 2>/dev/null || :
	done
	wait || :
	exit 1
}

build_release() {
	if [ "$os" = linux ]; then
		emul_path=$(sysctl -n compat.linux.emul_path)
		build_image "$ref" --os linux --pull=always --volume "$emul_path/proc:/proc:ro"
		return
	fi
	if [ "$name" = base ]; then
		# Resolve the rolling upstream tag once, even if the two builds take hours.
		repo=ghcr.io/freebsd/freebsd-toolchain
		index_digest=$("$registry_tool" inspect --no-tags --format '{{.Digest}}' "docker://$repo:$freebsd")
		upstream=$repo@$index_digest
	elif [ "$base_source" = registry ] || [ "$base_source" = local ]; then
		: "${BASE_REF:?BASE_REF is required for dependent FreeBSD images}"
	else
		echo "Invalid BASE_SOURCE: $base_source (expected registry or local)" >&2
		exit 1
	fi
	output=
	pids=
	interrupted=0
	trap 'if [ -n "$output" ]; then rm -rf "$output"; fi' EXIT
	# Defer interruption until mktemp has returned the directory to clean up.
	trap 'interrupted=1' HUP INT TERM
	output=$(
		trap '' HUP INT TERM
		mktemp -d
	)
	trap stop_builds HUP INT TERM
	[ "$interrupted" -eq 0 ] || stop_builds
	if [ "${1-}" = arm64 ]; then
		iid_file=$(mktemp "$output/arm64.iid.XXXXXX")
		: >"$output/arm64.digest"
		build_variant arm64 "localhost/base:freebsd${freebsd}-arm64-test" "$iid_file" &
		pids=$!
		wait "$pids"
		return
	fi

	for arch in $architectures; do
		mkfifo "$output/$arch"
		: >"$output/$arch.digest"
	done
	amd64_iid=$(mktemp "$output/amd64.iid.XXXXXX")
	arm64_iid=$(mktemp "$output/arm64.iid.XXXXXX")

	# Keep build exit statuses independent of the live output readers.
	set -- "$amd64_iid" "$arm64_iid"
	for arch in $architectures; do
		prefix_output "$arch" <"$output/$arch" &
		pids="$pids $!"
		build_variant "$arch" "$ref-$arch" "$1" >"$output/$arch" 2>&1 &
		pids="$pids $!"
		shift
	done
	failed=0
	for pid in $pids; do
		wait "$pid" || failed=1
	done
	[ "$failed" -eq 0 ] || exit 1
	index_variants "$ref" "$amd64_iid" "$arm64_iid"
}

push_release() {
	if [ "$os" = linux ]; then
		"$tool" image inspect "$ref" >/dev/null
		"$tool" push "$ref"
	else
		"$tool" manifest exists "$ref" || {
			echo "Missing local release index: $ref" >&2
			exit 1
		}
		for arch in $architectures; do
			# Resolve the index entry to a local image ID without contacting the registry.
			id=$("$tool" pull --policy=never --platform "freebsd/$arch" "$ref")
			check_local_platform "$id" "$arch"
		done
		"$tool" manifest push --all --format oci "$ref" "docker://$ref"
		for arch in $architectures; do
			actual=$("$registry_tool" --override-os freebsd --override-arch "$arch" inspect \
				--no-tags --format "$platform_format" "docker://$ref")
			if [ "$actual" != "freebsd/$arch" ]; then
				echo "Expected remote $ref to provide freebsd/$arch, found $actual" >&2
				exit 1
			fi
		done
	fi
	for alias in "${tag%-r*}" $aliases; do
		"$registry_tool" copy --all --preserve-digests "docker://$ref" "docker://${ref%:*}:$alias"
	done
}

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
build)
	build_release
	;;
build-base-arm64)
	build_release arm64
	;;
published)
	published
	;;
publish)
	require_unpublished refuse
	push_release
	;;
push | publish-if-missing)
	if [ "$command" = push ]; then
		require_unpublished refuse
	else
		require_unpublished skip
	fi
	build_release
	require_unpublished refuse
	push_release
	;;
publish-existing)
	require_unpublished skip
	push_release
	;;
*)
	echo "Unknown command: $command" >&2
	exit 1
	;;
esac
