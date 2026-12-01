#!/bin/sh
set -eu

tool=${CONTAINER_TOOL:-podman}
registry_tool=${REGISTRY_TOOL:-skopeo}
registry=${REGISTRY:-git.9dev.tech}
owner=${OWNER:-9-developers}
freebsd=${FREEBSD_VERSION:-15.1}
source_url=https://git.9dev.tech/9-Developers/Docker-Images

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

command=$1
shift
case "$command" in
tag)
    version "$1" && printf '\n'
    ;;
pull-base)
    validate base
    "$tool" pull "$(image base):$(version base)"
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
    ref=$(image "$name"):$(version "$name")
    set --
    case "$name" in
    railway)
        context=linux/railway
        set -- --os linux --pull=always --volume "$(sysctl -n compat.linux.emul_path)/proc:/proc:ro" --build-arg "NODE_MAJOR=$BOOKWORM_NODE_MAJOR"
        ;;
    base)
        upstream=ghcr.io/freebsd/freebsd-toolchain:$freebsd
        if [ "$target" = base-arm64 ]; then
            platform=freebsd/arm64
            ref=localhost/freebsd-base:arm64-test
            set -- --platform "$platform"
            qemu_volume=
            if [ "$(uname -m)" = amd64 ]; then
                # QEMU re-execs itself by path when the emulated shell launches a program.
                qemu=${QEMU_AARCH64_STATIC:-/usr/local/bin/qemu-aarch64-static}
                qemu_volume="--volume=$qemu:$qemu:ro"
                set -- "$@" "$qemu_volume"
            fi
            # Keep the native upstream tag in Podman's store. Pin the copied ARM64 manifest.
            local_repo=localhost/freebsd-toolchain
            digest_file=$(mktemp)
            trap 'rm -f "$digest_file"' EXIT
            "$registry_tool" --override-os freebsd --override-arch arm64 copy --preserve-digests \
                --digestfile "$digest_file" "docker://$upstream" "containers-storage:$local_repo:$freebsd-arm64"
            digest=$(cat "$digest_file")
            base=$local_repo@$digest
            "$tool" run --rm --pull=never "$@" "$base" /bin/sh -c '/bin/ls -d /' >/dev/null || {
                echo "Cannot run /bin/ls from the FreeBSD ARM64 shell. On amd64, check the registered QEMU interpreter and its mount." >&2
                exit 1
            }
        else
            "$tool" pull "$upstream"
            digest=$("$tool" image inspect --format '{{index .RepoDigests 0}}' "$upstream")
            base=$digest
        fi
        context=freebsd/base
        ;;
    node | openjdk | postgres | rust | security | odin | go | dotnet)
        base=$(image base):$(version base)
        digest=$("$tool" image inspect --format '{{index .Labels "tech.9dev.freebsd.upstream-digest"}}' "$base")
        context=freebsd/$name
        case "$name" in node) context=$context/24 ;; openjdk) context=$context/25 ;; postgres) context=$context/18 ;; dotnet) context=$context/10 ;; esac
        ;;
    *)
        echo "Unknown image: $name" >&2
        exit 1
        ;;
    esac
    if [ "$name" != railway ]; then
        set -- "$@" --pull=never --build-arg "FREEBSD_BASE=$base" --build-arg "FREEBSD_CI_BASE=$base" \
            --label "tech.9dev.freebsd.upstream-digest=${digest##*@}"
    fi
    dockerfile=$(pwd)/$context/Dockerfile
    if [ "$name" = rust ]; then
        set -- "$@" --build-arg "FREEBSD_VERSION=$freebsd"
    fi
    # Language images share cross-toolchain sources and smoke tests under freebsd/cross.
    case "$name" in rust | odin | go | dotnet) context=. ;; esac
    "$tool" build --no-cache "$@" \
        --file "$dockerfile" \
        --label "org.opencontainers.image.source=$source_url" \
        --label "org.opencontainers.image.revision=$(git rev-parse HEAD)" \
        --label "org.opencontainers.image.version=$(version "$name")" \
        --label "org.opencontainers.image.created=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        --tag "$ref" "$context"
    if [ "$target" = base-arm64 ]; then
        actual_platform=$("$tool" image inspect --format '{{.Os}}/{{.Architecture}}' "$ref")
        if [ "$actual_platform" != "$platform" ]; then
            echo "Expected $ref to be $platform, found $actual_platform" >&2
            exit 1
        fi
        expected_abi=FreeBSD:${freebsd%%.*}:aarch64
        abi=$("$tool" run --rm --pull=never --platform "$platform" ${qemu_volume:+"$qemu_volume"} \
            "$ref" /bin/sh -c 'pkg config ABI')
        if [ "$abi" != "$expected_abi" ]; then
            echo "Expected pkg ABI $expected_abi, found $abi" >&2
            exit 1
        fi
        printf 'Verified %s: platform=%s, pkg ABI=%s\n' "$ref" "$actual_platform" "$abi"
    fi
    ;;
missing | publish)
    # Check every tag before pushing; fail closed on auth/network errors.
    error=$(mktemp)
    trap 'rm -f "$error"' EXIT HUP INT TERM
    for name; do
        validate "$name"
        ref=$(image "$name"):$(version "$name")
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
        "$tool" image inspect "$(image "$name"):$(version "$name")" >/dev/null
    done
    for name; do
        "$tool" push "$(image "$name"):$(version "$name")"
    done
    # Advance aliases only after all release pushes succeed.
    for name; do
        ref=$(image "$name"):$(version "$name")
        for alias in $(aliases "$name"); do
            "$tool" push "$ref" "docker://$(image "$name"):$alias"
        done
    done
    ;;
*)
    echo "Unknown command: $command" >&2
    exit 1
    ;;
esac
