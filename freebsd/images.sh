#!/bin/sh
set -eu

tool=${CONTAINER_TOOL:-podman}
registry_tool=${REGISTRY_TOOL:-skopeo}
registry=${REGISTRY:-git.9dev.tech}
owner=${OWNER:-9-developers}
freebsd=${FREEBSD_VERSION:-15.1}
source_url=https://git.9dev.tech/9-Developers/Docker-Images
architectures='amd64 arm64'
platform_format='{{.Os}}/{{.Architecture}}'

image() {
    case "$1" in
    railway) repository=debian-railway ;;
    *) repository=freebsd-$1 ;;
    esac
    printf '%s/%s/%s' "$registry" "$owner" "$repository"
}
revision() {
    case "$1" in
    base) echo "${BASE_REVISION:?}" ;;
    dotnet) echo "${DOTNET_REVISION:?}" ;;
    go) echo "${GO_REVISION:?}" ;;
    node) echo "${NODE_REVISION:?}" ;;
    odin) echo "${ODIN_REVISION:?}" ;;
    openjdk) echo "${OPENJDK_REVISION:?}" ;;
    postgres) echo "${POSTGRES_REVISION:?}" ;;
    rust) echo "${RUST_REVISION:?}" ;;
    security) echo "${SECURITY_REVISION:?}" ;;
    *)
        echo "Unknown FreeBSD image: $1" >&2
        return 1
        ;;
    esac
}
version() {
    if [ "$1" = railway ]; then
        printf 'bookworm-r%s' "$BOOKWORM_REVISION"
        return
    fi
    number=$(revision "$1") || return 1
    release=freebsd${freebsd}-r${number}
    case "$1" in
    node) printf '24-%s' "$release" ;;
    openjdk) printf '25-%s' "$release" ;;
    postgres) printf '18-%s' "$release" ;;
    dotnet) printf '10-%s' "$release" ;;
    *) printf '%s' "$release" ;;
    esac
}
release_ref() {
    printf '%s:%s\n' "$(image "$1")" "$(version "$1")"
}
aliases() {
    case "$1" in
    railway) echo bookworm ;;
    node) echo "24 24-freebsd${freebsd}" ;;
    openjdk) echo "25 25-freebsd${freebsd}" ;;
    postgres) echo "18 18-freebsd${freebsd}" ;;
    dotnet) echo "10 10-freebsd${freebsd}" ;;
    *) echo "freebsd${freebsd}" ;;
    esac
}
validate() {
    if [ "$1" = railway ]; then
        for n in "$BOOKWORM_NODE_MAJOR" "$BOOKWORM_REVISION"; do
            case "$n" in '' | 0* | *[!0-9]*)
                echo "Invalid Bookworm release setting: $n" >&2
                exit 1
                ;;
            esac
        done
        return
    fi
    revision "$1" | grep -Eq '^[1-9][0-9]*$'
    printf '%s\n' "$freebsd" | grep -Eq '^[0-9]+\.[0-9]+$'
}

# Only a missing manifest or repository is safe to treat as unpublished.
published() {
    if "$registry_tool" inspect --raw "docker://$1" >/dev/null 2>"$error"; then
        return 0
    fi
    if grep -Eiq 'manifest unknown|name unknown' "$error"; then return 1; fi
    cat "$error" >&2
    exit 1
}

check_local_platform() {
    actual=$("$tool" image inspect --format "$platform_format" "$1")
    if [ "$actual" != "freebsd/$2" ]; then
        echo "Expected $1 to be freebsd/$2, found $actual" >&2
        return 1
    fi
}

# Copy just the requested member into its own local tag. Return a FROM reference
# pinned to the member digest, not the registry's top-level index digest.
copy_variant() (
    remote=$1 destination=$2 arch=$3
    digest_file=$(mktemp)
    trap 'rm -f "$digest_file"' EXIT
    "$registry_tool" --override-os freebsd --override-arch "$arch" copy --preserve-digests \
        --digestfile "$digest_file" "docker://$remote" "containers-storage:$destination" >&2
    pinned=${destination%:*}@$(cat "$digest_file")
    check_local_platform "$pinned" "$arch"
    printf '%s\n' "$pinned"
)

# Replace the local release tag only when the entire new index is ready.
index_variants() (
    ref=$1
    set --
    for arch in $architectures; do
        id=$("$tool" image inspect --format '{{.ID}}' "$ref-$arch")
        set -- "$@" "containers-storage:${id#sha256:}"
    done
    staging=$ref-index-$$
    trap '"$tool" manifest rm --ignore "$staging" >/dev/null' EXIT
    "$tool" manifest create "$staging" "$@"
    "$tool" tag "$staging" "$ref"
)

build_image() (
    name=$1 ref=$2
    shift 2
    case "$name" in
    railway) context=linux/railway ;;
    node) context=freebsd/node/24 ;;
    openjdk) context=freebsd/openjdk/25 ;;
    postgres) context=freebsd/postgres/18 ;;
    dotnet) context=freebsd/dotnet/10 ;;
    *) context=freebsd/$name ;;
    esac
    dockerfile=$(pwd)/$context/Dockerfile
    # Language images share cross-toolchain sources and smoke tests under freebsd/cross.
    case "$name" in rust | odin | go | dotnet) context=. ;; esac
    if [ "$name" = rust ]; then
        set -- "$@" --build-arg "FREEBSD_VERSION=$freebsd"
    fi
    "$tool" build --no-cache "$@" \
        --file "$dockerfile" \
        --label "org.opencontainers.image.source=$source_url" \
        --label "org.opencontainers.image.revision=$(git rev-parse HEAD)" \
        --label "org.opencontainers.image.version=$(version "$name")" \
        --label "org.opencontainers.image.created=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --tag "$ref" "$context"
)

build_variant() (
    name=$1 arch=$2 ref=$3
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
        base=$(release_ref base)-$arch
        check_local_platform "$base" "$arch"
        digest=$("$tool" image inspect --format '{{index .Labels "tech.9dev.freebsd.upstream-digest"}}' "$base")
        base_arg=FREEBSD_CI_BASE
    fi
    build_image "$name" "$ref" "$@" --build-arg "$base_arg=$base" \
        --label "tech.9dev.freebsd.upstream-digest=$digest"

    check_local_platform "$ref" "$arch"
    case "$arch" in amd64) pkg_arch=amd64 ;; arm64) pkg_arch=aarch64 ;; esac
    expected_abi=FreeBSD:${freebsd%%.*}:$pkg_arch
    # Override service entrypoints (notably PostgreSQL) for this check.
    abi=$("$tool" run --rm "$@" --entrypoint /bin/sh "$ref" -c 'pkg config ABI')
    if [ "$abi" != "$expected_abi" ]; then
        echo "Expected $ref pkg ABI $expected_abi, found $abi" >&2
        exit 1
    fi
    printf 'Verified %s: platform=freebsd/%s, pkg ABI=%s\n' "$ref" "$arch" "$abi"
)

command=$1
shift
case "$command" in
tag)
    version "$1" && printf '\n'
    ;;
pull-base)
    validate base
    ref=$(release_ref base)
    for arch in $architectures; do
        copy_variant "$ref" "$ref-$arch" "$arch"
    done
    index_variants "$ref"
    ;;
check-tools)
    "$tool" info
    "$registry_tool" --version
    ;;
login)
    : "${REGISTRY_USER:?REGISTRY_USER is required}"
    : "${REGISTRY_TOKEN:?REGISTRY_TOKEN is required}"
    printf '%s' "$REGISTRY_TOKEN" | "$tool" login "$registry" --username "$REGISTRY_USER" --password-stdin
    ;;
build)
    target=$1
    name=$target
    if [ "$target" = base-arm64 ]; then name=base; fi
    validate "$name"
    ref=$(release_ref "$name")
    if [ "$name" = railway ]; then
        build_image railway "$ref" --os linux --pull=always \
            --volume "$(sysctl -n compat.linux.emul_path)/proc:/proc:ro" --build-arg "NODE_MAJOR=$BOOKWORM_NODE_MAJOR"
        exit 0
    fi
    if [ "$name" = base ]; then
        # Resolve the rolling upstream tag once, even if the two builds take hours.
        repo=ghcr.io/freebsd/freebsd-toolchain
        index_digest=$("$registry_tool" inspect --no-tags --format '{{.Digest}}' "docker://$repo:$freebsd")
        upstream=$repo@$index_digest
    fi
    if [ "$target" = base-arm64 ]; then
        build_variant base arm64 localhost/freebsd-base:arm64-test
        exit 0
    fi
    for arch in $architectures; do
        build_variant "$name" "$arch" "$ref-$arch"
    done
    index_variants "$ref"
    ;;
missing | publish)
    # Check every tag before pushing; fail closed on auth/network errors.
    error=$(mktemp)
    trap 'rm -f "$error"' EXIT HUP INT TERM
    for name; do
        validate "$name"
        ref=$(release_ref "$name")
        # Skopeo's docker transport always queries the registry, never local storage.
        if published "$ref"; then
            if [ "$command" = missing ]; then continue; fi
            echo "Release already exists: $ref (increment the $name revision)" >&2
            exit 1
        elif [ "$command" = missing ]; then
            printf '%s ' "$name"
        fi
    done
    if [ "$command" = missing ]; then exit 0; fi
    # Ensure the entire local release is available before the first push.
    for name; do
        ref=$(release_ref "$name")
        if [ "$name" = railway ]; then
            "$tool" image inspect "$ref" >/dev/null
            continue
        fi
        "$tool" manifest exists "$ref" || {
            echo "Missing local release index: $ref" >&2
            exit 1
        }
        for arch in $architectures; do
            # Resolve the index entry to a local image ID without contacting the registry.
            id=$("$tool" pull --policy=never --platform "freebsd/$arch" "$ref")
            check_local_platform "$id" "$arch"
        done
    done
    for name; do
        ref=$(release_ref "$name")
        if [ "$name" = railway ]; then
            "$tool" push "$ref"
            continue
        fi
        "$tool" manifest push --all --format oci "$ref" "docker://$ref"
        for arch in $architectures; do
            actual=$("$registry_tool" --override-os freebsd --override-arch "$arch" inspect \
                --no-tags --format "$platform_format" "docker://$ref")
            if [ "$actual" != "freebsd/$arch" ]; then
                echo "Expected remote $ref to provide freebsd/$arch, found $actual" >&2
                exit 1
            fi
        done
    done
    # Advance aliases only after all releases verify; retain the exact published index.
    for name; do
        ref=$(release_ref "$name")
        for alias in $(aliases "$name"); do
            destination=docker://$(image "$name"):$alias
            if [ "$name" = railway ]; then
                "$tool" push "$ref" "$destination"
            else
                "$registry_tool" copy --all --preserve-digests "docker://$ref" "$destination"
            fi
        done
    done
    ;;
*)
    echo "Unknown command: $command" >&2
    exit 1
    ;;
esac
