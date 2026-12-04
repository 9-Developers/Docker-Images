# Repository guidance

## Build and verification

- Linux images build natively with rootless Podman on Debian hosts, never on the
  FreeBSD runners. `linux/images.sh` builds the host architecture and pushes it as
  `<release>-<arch>`; `make index-NAME` combines both pushed architectures into the
  release index, verifies both platforms, then copies aliases. If the release already
  exists, `index-NAME` re-verifies it and re-copies aliases, so a failed alias update
  can be retried at the same revision.
- `linux_image` declarations use the repo root context for shared smoke sources,
  `linux/<repo>/Dockerfile`, and an explicit uppercase revision variable declared
  just above it (e.g. `RUST_TRIXIE_REVISION`). One revision covers both architectures.
- On both OSes, `push-NAME`/`publish-NAME` reuse an already pushed `<release>-<arch>` tag so a
  partial run can be retried. If the image changed after an architecture was pushed,
  bump the revision instead of retrying.
- Linux Dockerfiles can be checked locally with Podman or Docker on macOS (native
  arm64). Set `LINUX_ARCH` to override the architecture `linux/images.sh` targets.
- Node 24 keeps project and action runtimes separate; validate both distros on each
  architecture with `linux-node-smoke.yml`.

- The FreeBSD images are native FreeBSD OCI images: builds require a FreeBSD host with rootful Podman, not a Linux container VM on macOS. Use GNU make (`gmake`) from the repository root.
- FreeBSD images build natively per architecture, like Linux, with no QEMU emulation (arm64 under QEMU hit illegal instructions). `freebsd/images.sh` builds the host architecture as `<release>-<arch>`; `FREEBSD_ARCH` may name it but must match the host. `gmake index-NAME` combines both pushed architectures exactly as on Linux.
- Run `gmake check-tools`, then `gmake build-NAME` for a focused build (e.g. `gmake build-go`). FreeBSD builds disable caching.
- The base build copies the host's member of `ghcr.io/freebsd/freebsd-toolchain` pinned by index digest (`FREEBSD_UPSTREAM_DIGEST`, else resolved at build time; `gmake upstream-digest` prints it). Images record that index digest in the `tech.9dev.freebsd.upstream-index` label, inherited from base, and `index-NAME` refuses to combine architectures whose labels differ.
- A dependent build copies the host's member of the configured immutable base release from the registry to `localhost/base-for-<image>:<arch>`; it fails if the base release index is not yet published. `gmake build` builds base first and uses `BASE_SOURCE=local` (the local `<base release>-<arch>`) for the remaining FreeBSD images.
- After base, the aggregate `build` and `publish` targets process one image at a time by default. With `-j N`, up to N images build at once.
- Do not combine goals for the same image in one make invocation (e.g. `gmake -j build-rust push-rust`); both goals write the same local release tags.
- Unprivileged FreeBSD runners use `CONTAINER_TOOL=/usr/local/bin/ci-podman` and `REGISTRY_TOOL=/usr/local/bin/ci-skopeo`. See “Rootful Podman through doas” below; all container operations must share the same rootful storage/auth.
- The Rust, Odin, Go, and .NET Dockerfiles compile and run native smoke programs from their image's `smoke/` directory.
- There is no standalone test/lint target. For shell-only edits, `sh -n path/to/script` is a portable syntax check; full verification requires the affected FreeBSD image build.

### Validation scope and outstanding checks

- The existing documentation records Go/.NET image builds as still needing validation on the FreeBSD runners. Do not treat the presence of smoke scripts as evidence of a successful runner build.
- Rust smoke builds exercise C calls and threads; Odin exercises allocation, printing, and floating-point arithmetic. Go checks goroutines and cgo allocation/C calls. .NET checks tasks, cryptography, and ICU.

## Shared implementation

- `Makefile` defines each image's repository, tag, build context, optional Dockerfile path, build arguments, aliases, and OS. Make passes these settings to `freebsd/images.sh` or `linux/images.sh` by OS, which handle building, labeling, and publishing. `login` and `check-tools` always use `freebsd/images.sh`, which is portable.
- Declare Linux images with `linux_image` and list FreeBSD images in `FREEBSD_IMAGES`. `IMAGES` combines both sets. Add each image to the dispatch `options` in the publish workflow; its job matrices come from `gmake ci-matrix`.
- Update the .NET SDK version and both architecture hashes together in `freebsd/dotnet/10/install-sdk.sh`.

## Publishing and CI

- `gmake push-NAME` checks the registry before building and publishing; it fails if the release tag exists. `gmake publish-NAME` does the same but skips an existing release. Login requires `REGISTRY_USER` and `REGISTRY_TOKEN`.
- `gmake publish` publishes the host's base architecture if the release is missing, then runs `index-base`. If either fails (including when the other architecture is not yet pushed), dependent images are not attempted. Otherwise a dependent image failure does not stop the others, but the run fails overall. `gmake publish-existing` pushes missing `<release>-<arch>` images from local storage. `gmake index` runs `index-NAME` for every FreeBSD image.
- Releases are OCI indexes of the two pushed `<release>-<arch>` images. Both platforms are verified in the registry before copying the release index to aliases. Release tags are immutable. Bump the affected image's revision if it needs republishing.
- `.forgejo/workflows/publish.yml` (**Publish CI images**) accepts an `image` choice on dispatch (`all` selects every image) or verifies a pushed `<repo>/<release tag>` against the Makefile. Its `validate` job (on `image/freebsd/amd64`) requires the tagged commit to be on `main`; every other job depends on it. Keep shell-based steps: JavaScript actions can assume unsupported platform-specific Node binaries.
- `validate` runs `gmake ci-matrix` and passes the selected images to the `freebsd`, `freebsd-index`, `linux`, and `linux-index` matrices, so unselected images start no jobs (and never check out the repository). Forgejo can block a run on an empty dynamic matrix, so an OS with no selected image gets a `["none"]` placeholder matrix that its job-level `if` skips.
- When base is selected, `validate` resolves the upstream toolchain index digest once and passes it to both `base` jobs as `FREEBSD_UPSTREAM_DIGEST`.
- FreeBSD jobs run with `gmake`: `base` (per arch on `image/freebsd/<arch>`) and `base-index` (on `image/freebsd/amd64`) run only when base is selected. The `freebsd` matrix (image × arch, on `image/freebsd/amd64` and `image/freebsd/arm64`) runs after `base-index` succeeds, or when base was not selected, never after a base failure. `freebsd-index` then runs on `image/freebsd/amd64` for every selected image even if another image failed. Linux jobs run with `make` and do not depend on `base`; they are skipped entirely when no Linux image is selected, so FreeBSD-only releases never wait on the Debian runners: the `linux` matrix (image × arch) runs on `image/debian/amd64` and `image/debian/arm64`, then `linux-index` runs on `image/debian/amd64` for every selected image even if another image failed. All matrices use `fail-fast: false`, and each publishing job uses its own registry auth file.
- The workflow-level group `image-publish` (`cancel-in-progress: false`) queues simultaneous runs, including runs triggered by multiple release tags. Do not publish concurrently outside the workflow: local `gmake publish` or `gmake push-NAME` on a runner shares Podman storage and release tags with an active workflow run.
- Keep dispatch `options` at `all` plus `IMAGES`. `gmake check-workflow`, run by `gmake ci-validate` at the start of every workflow run, fails on drift.

## Release tags

Read current release values from `Makefile` or `gmake tag-NAME`. Examples below use
placeholders rather than tracking published revisions. Available published tags
are listed at https://git.9dev.tech/9-Developers/Docker-Images/packages.

| Image | Release tag pattern | Moving alias |
| --- | --- | --- |
| base, security | `freebsd<version>-r<revision>` | `freebsd<version>` |
| odin | `<odin-version>-freebsd<version>-r<revision>` | `<odin-version>-freebsd<version>`, `freebsd<version>` |
| dotnet | `10-freebsd<version>-r<revision>` | `10-freebsd<version>` |
| go, rust | `1-freebsd<version>-r<revision>` | `1-freebsd<version>` |
| node24 | `24-freebsd<version>-r<revision>` | `24-freebsd<version>` |
| node26 | `26-freebsd<version>-r<revision>` | `26-freebsd<version>` |
| openjdk | `25-freebsd<version>-r<revision>` | `25-freebsd<version>` |
| postgres | `18-freebsd<version>-r<revision>` | `18-freebsd<version>` |
| railway | `trixie-r<revision>` | `trixie` |
| Linux toolchains | `<toolchain-version>-<distro>-r<revision>` | `<toolchain-version>-<distro>` |

Linux releases also leave per-architecture staging tags, `<release tag>-amd64` and
`<release tag>-arm64`, in the registry. Consumers should use the release tag or alias.

- For each image and base release, increment the image's revision in `Makefile` for every published rebuild. Pin consuming CI jobs to full release tags or digests.
- Node 24 and 26 use `NODE24_REVISION` and `NODE26_REVISION`. Both publish to the `node` repository and use `node/<release tag>` for Git tags.
- The base pulls `ghcr.io/freebsd/freebsd-toolchain` by FreeBSD release and pins the resolved digest for the build. It uses FreeBSD's rolling `quarterly` package repository and upgrades inherited packages before installing more.
- OCI labels record the source repository and commit, release tag, creation time, and upstream base digest. `/usr/local/share/ci-packages.txt` records installed FreeBSD packages. npm, rustup, and source-built tools have independent versions; public packages can change during builds, so these are not bit-for-bit reproducible snapshots.

## Toolchain maintenance

- Update `ODIN_VERSION` and its source archive's `ODIN_SHA256` together in `Makefile`. Pin a compatible formatter commit and checksum in `freebsd/odin/build-toolchain.sh`; bump `ODIN_REVISION` for formatter-only updates.
- The .NET installer selects a FreeBSD 15 x64 or ARM64 SDK archive using the image's package ABI and verifies its SHA-256 digest. The SDK lives under `/opt/dotnet`; `/usr/local/share/ci-dotnet-sdk.txt` records its version, URL, and checksum. The Dockerfile selects ports OpenSSL ABI `.17`.

For a direct Rust build from the repository root, use the base tag matching
your release settings:

```sh
ci-podman build -f freebsd/rust/Dockerfile \
  --build-arg 'FREEBSD_CI_BASE=git.9dev.tech/9-developers/base:<base-release-tag>' \
  -t localhost/rust:1-freebsd15.1-test freebsd/rust
```

## Local release builds

The host needs Git, GNU make, native rootful Podman configured for FreeBSD
containers, and Skopeo for platform-specific pulls, registry checks, and index copies. After installing the
wrappers below:

```sh
export CONTAINER_TOOL=/usr/local/bin/ci-podman
export REGISTRY_TOOL=/usr/local/bin/ci-skopeo
gmake check-tools
gmake -j 4 build
# Or build one image against its published base:
gmake build-node24 # or gmake build-node26
```

`gmake help` lists targets; `gmake list-images` lists image names. Override release settings through make, for example
`gmake RUST_REVISION=<next-revision> push-rust` (replace the placeholder). Login reads `REGISTRY_USER` and `REGISTRY_TOKEN`
from the environment and sends the token through stdin; the account needs package
write access to `9-Developers`.

To publish images already built in the same host's Podman storage:

```sh
# Keep the same tool and release settings as the original build.
# REGISTRY_USER and REGISTRY_TOKEN must be set in your environment.
export REGISTRY_AUTH_FILE="$(mktemp -d)/auth.json"
gmake login
gmake publish-existing
rm -f "$REGISTRY_AUTH_FILE"
rmdir "$(dirname "$REGISTRY_AUTH_FILE")"
```

Use `gmake -j 4 publish` instead of `publish-existing` to build and publish a fresh
release of the images with missing tags.

## Forgejo Actions setup

1. Enable Actions and register the Kirrahe (FreeBSD/amd64) runner at the Docker-Images repository scope. Configure this mapping-style runner label:

   ```yaml
   labels:
     image/freebsd/amd64:
       backend: host
   ```

2. Register a native FreeBSD/arm64 runner the same way with the label `image/freebsd/arm64`. Each FreeBSD image job builds one architecture; set each runner's `capacity` for its host (for example 4 on the current 12-core amd64 host) and watch memory and disk on a full run before raising it.
3. Give each runner account access to Git, GNU make, standard shell utilities, and the privileged container wrappers below. Builds execute directly on the FreeBSD hosts.
4. Register the Debian runners at the same repository scope with host-backed labels `image/debian/amd64` (the Bhyve VM on the FreeBSD host) and `image/debian/arm64`. See “Debian Linux runners” below.
5. Set repository secrets `REGISTRY_USER` and `REGISTRY_TOKEN` for an account with package write access to `9-Developers`.
6. Commit release settings to `main` and run **Publish CI images** manually from `main`. Select `all` for every image (base publishes first if missing), or select a single FreeBSD or Linux image by name. A single dependent FreeBSD image requires its configured base release to already be published. A Linux release waits for both Debian runners. To trigger publication with a Git tag, tag a commit on `main`:

   ```sh
   release=node/$(gmake -s tag-node24)
   git tag "$release"
   git push origin "$release"
   ```

The workflow checks tool access and removes each job's temporary registry
authentication file at the end of the job.

## Debian Linux runners

Linux jobs run directly on each Debian VM as the runner account, using rootless
Podman without wrappers. Keep these runners scoped to this repository: host jobs
can read each other's files. Each VM needs Git, GNU make, Podman, and Skopeo:

```sh
apt-get install -y git make podman skopeo
loginctl enable-linger RUNNER_USER
```

Give the runner account `/etc/subuid` and `/etc/subgid` ranges, and make sure the
runner service has `XDG_RUNTIME_DIR` set (for example `/run/user/<uid>`). Check
as the runner service, not an interactive shell:

```sh
podman info --format '{{.Host.Arch}}'   # amd64 or arm64, matching the label
make check-tools
```

Pushed per-architecture images are removed from local storage, but upstream base
images and build layers accumulate; run `podman system prune` periodically. The
amd64 VM shares CPU, memory, and disk with the FreeBSD/amd64 runner, so start it at
capacity 1 and watch a full `all` run before raising it. If the arm64 runner is
offline, arm64 jobs and every Linux index job wait in the queue.

## Rootful Podman through doas

Run once as root on each FreeBSD runner host, from this checkout:

```sh
install -o root -g wheel -m 0755 freebsd/podman-doas.sh /usr/local/bin/ci-podman
pkg install -y skopeo
install -o root -g wheel -m 0755 freebsd/skopeo-doas.sh /usr/local/bin/ci-skopeo
```

Add to `/usr/local/etc/doas.conf`, replacing `RUNNER_USER` with the runner account:

```text
permit nopass setenv { REGISTRY_AUTH_FILE } RUNNER_USER as root cmd /usr/local/bin/podman
permit nopass setenv { REGISTRY_AUTH_FILE } RUNNER_USER as root cmd /usr/local/bin/skopeo
```

The wrappers use `doas -n` to fail immediately if noninteractive access is missing.
Preserving `REGISTRY_AUTH_FILE` keeps login, pull, build, inspect, and push on the
same credentials. Place the auth file directly in a runner-owned temporary
directory so the runner can unlink it even if Podman creates it as root.

Check as the runner account:

```sh
/usr/local/bin/ci-podman info
/usr/local/bin/ci-skopeo --version
```
