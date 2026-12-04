# CI Images

[![Discord][badge-discord]][link-discord]
[![License][badge-bsd-3]][link-bsd-3]

9 Developers CI images.

Canonical repository:
[https://git.9dev.tech/9-Developers/Docker-Images][canonical-repo]

Packages:
[https://git.9dev.tech/9-Developers/Docker-Images/packages][packages]

## Images

### FreeBSD images

- `base:freebsd15.1`: FreeBSD 15.1 image on the quarterly ports tree
- `dotnet:10-freebsd15.1`: .NET 10 LTS toolchain
- `go:1-freebsd15.1`: Go 1.x toolchain
- `node:24-freebsd15.1`: Node 24 LTS and npm
- `node:26-freebsd15.1`: Node 26 and npm
- `odin:dev-2026-10-freebsd15.1`: Odin `dev-2026-10` and `odinfmt`
- `openjdk:25-freebsd15.1`: OpenJDK 25 LTS
- `postgres:18-freebsd15.1`: PostgreSQL 18 database service for integration tests
- `rust:1-freebsd15.1`: Rust 1.x managed by rustup
- `security:freebsd15.1`: gitleaks, semgrep, socket, and trivy security scanning

### Linux images

- `dotnet:10-noble`, `dotnet:10-alpine`: .NET 10 SDK on Ubuntu (glibc) or Alpine (musl)
- `go:1-trixie`, `rust:1-trixie`: Debian toolchains with native glibc and same-architecture static musl builds
- `node:24-trixie`, `node:24-alpine`, `node:26-trixie`, `node:26-alpine`: Node and npm on Debian or Alpine
- `odin:dev-2026-10-trixie`: Odin and `odinfmt` on Debian
- `railway:trixie`: Railway deployment image with Railway CLI, crane, `psql`, SQLx CLI, Tailwind CSS, Node 26, npm, and rustup-managed Rust on Debian Trixie

The Linux images include Git, Bash, curl, CA certificates, and Node 26
at `/opt/node26/bin/node`. On Node 24 images the default `node` and `npm` use
24. To select 26 for a Forgejo JavaScript action, set `PATH` on **that step**:

```yaml
steps:
  - uses: actions/checkout@v4
    env:
      PATH: /opt/node26/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  - run: node --version   # v24 on the Node 24 images
```

Go and Rust default to glibc. To build a static executable for Alpine on the
same architecture, run the appropriate command in the toolchain image:

```sh
# Go (including cgo)
CGO_ENABLED=1 CC=musl-gcc go build -ldflags='-linkmode external -extldflags -static' -o app .
# Rust
cargo build --release --target "$(uname -m)-unknown-linux-musl"
```

Projects linking additional C libraries need musl builds of those libraries.
To exercise the shipped Go binary, for example, run this on the container host:
`podman run --rm -v "$PWD/app:/app:ro" alpine:3.24 /app --version`.

Each Linux release provides `linux/amd64` and `linux/arm64`; Podman and Docker
select the matching platform automatically.

To build a Linux image locally, run `make build-go-trixie` (any image name from
`make list-images`) on a Linux host or a Podman machine. It builds for the
host's architecture as `<release>-<arch>`. Each Linux image has its own
revision in `Makefile`, such as `RUST_TRIXIE_REVISION` or `RAILWAY_REVISION`.
To publish, bump that revision on `main` and select the image (or `all`) in
**Publish CI images**. After publishing the two Node 24 variants, run
**Test Node 24 images with Forgejo checkout** once for each architecture's
Linux container runner to check checkout and the project runtime.

## Using the images

The FreeBSD images require a native FreeBSD host with rootful Podman configured for
FreeBSD containers. They do not run in a standard Linux container VM.

Prefix each reference above with `git.9dev.tech/9-developers/`. The listed
tags follow the newest published build for that base and toolchain line.
Append `-r<revision>` to pin an immutable release in CI, or pin its digest.
Each renamed image starts at `-r1`. See [Packages][packages] for published tags.

When migrating from OS-prefixed image names, update the image references in
your Forgejo runner configuration and service containers. Every new tag names
its base. FreeBSD tags select `freebsd/amd64` or `freebsd/arm64` automatically.

For example, build a Go project as root on either FreeBSD architecture:

```sh
podman run --rm -it \
  -v "$PWD:/workspace" -w /workspace \
  git.9dev.tech/9-developers/go:1-freebsd15.1-r2 \
  sh -c 'go build ./...'
```

For multi-platform applications, build and test each artifact on a runner
matching its target OS and architecture. For example, run the Go command
above on FreeBSD/amd64 for an amd64 artifact and on FreeBSD/arm64 for arm64.

### Publishing a FreeBSD image

FreeBSD images build natively: the FreeBSD/amd64 runner builds amd64 and the
FreeBSD/arm64 runner builds arm64, with no emulation. Each pushes
`<release tag>-amd64` or `<release tag>-arm64`, and an index step then combines
both into the release tag and updates its aliases. Consumers should use the
release tag or alias, not the per-architecture tags.

To publish only the base, run **Publish CI images** from `main` and select `base`.
Both architectures build from the same upstream FreeBSD toolchain digest. The
workflow checks that the registry serves both platforms at the release tag
before updating its `freebsd<version>` alias. A single dependent image requires
its configured base release to already be published.

Each image has its own revision in `Makefile`. For a Rust-only change, bump
`RUST_REVISION`, commit it with the change on `main`, and select `rust` in
**Publish CI images**, or push an image-specific Git tag:

```sh
tag="rust/$(gmake -s tag-rust)"
git tag "$tag"
git push origin "$tag"
```

On a FreeBSD runner, `gmake push-rust` fails before building if the Rust release
tag already exists. Otherwise, it pulls the host architecture's variant of the
immutable base selected by `BASE_REVISION`, runs the Rust build and smoke checks,
and pushes `<release tag>-<arch>`. If that architecture was already pushed, it is
reused. After both runners have pushed, `gmake index-rust` publishes the release
tag and moving alias; if the release already exists, it re-verifies it and
copies the aliases again. To adopt a changed base or shared toolchain in other
images, bump each affected image's revision too.

For a coordinated release, run **Publish CI images** from `main` and select
`all`. This checks the registry and builds and publishes only missing FreeBSD
and Linux tags, building base first if its tag is missing.

To publish the FreeBSD images by hand, first pin the upstream FreeBSD toolchain
so both runners build base from the same image: run `gmake -s upstream-digest`
once and export its output as `FREEBSD_UPSTREAM_DIGEST` on both runners. Then
run `gmake -j 4 publish` on each runner.
It publishes the host's base architecture, indexes base, then publishes the
host's architecture of every other image. Indexing base fails until both
architectures are pushed, so rerun `gmake -j 4 publish` on the runner that
finished first. Then run `gmake index` on either runner to publish the remaining
releases. To push images already built by `gmake -j 4 build` instead, run
`gmake publish-existing` on each runner, then `gmake index` on either runner.

### Railway deployments on Debian Trixie

Use `git.9dev.tech/9-developers/railway:trixie` for Linux jobs that build
and publish images for Railway. The `:trixie` alias follows the latest published
Trixie build. To pin a release, choose a `trixie-r<revision>` tag from [Packages][packages].
Node 26 is the default for both project scripts and Forgejo actions. Use a
`rust-toolchain.toml` to select a Rust release; jobs installing extra toolchains
need network access and write access to the rustup directories (root by default).

The image includes `psql` and SQLx CLI 0.8.6 with PostgreSQL and Rustls support.
Use `sqlx migrate run` for migrations or `cargo sqlx prepare` to generate offline
query metadata. Supply `DATABASE_URL` at job runtime.

The standalone `tailwindcss` CLI can
compile stylesheets containing `@import "tailwindcss";` without a project-local
npm install. For example: `tailwindcss -i src/style/main.css -o main.css --minify`.

The `railway` command is preinstalled. For CI deployments, supply a Railway
project token through the job's `RAILWAY_TOKEN` secret at runtime.
Use `crane` to inspect or copy registry images without a local container daemon.

For a new release, increment `RAILWAY_REVISION`, check the tag with `make tag-railway`,
and select `railway` in **Publish CI images**.

### PostgreSQL in Forgejo Actions

Configure the Forgejo runner label `rust/freebsd/amd64` to use
`git.9dev.tech/9-developers/rust:1-freebsd15.1-r1`. Inside that job, use the service
name `postgres` as the hostname in SQLx's `DATABASE_URL`. No host port mapping is needed.

```yaml
jobs:
  test:
    runs-on: rust/freebsd/amd64
    services:
      postgres:
        image: git.9dev.tech/9-developers/postgres:18-freebsd15.1-r1
        env:
          POSTGRES_USER: ci
          POSTGRES_PASSWORD: ci
          POSTGRES_DB: app_test
    env:
      DATABASE_URL: postgres://ci:ci@postgres:5432/app_test
    # Add checkout, database readiness, migrations, and test steps here.
```

On first startup the image requires `POSTGRES_PASSWORD`; `POSTGRES_USER`
defaults to `postgres`, and `POSTGRES_DB` defaults to the user name. A new
service container gets an empty cluster. The moving alias is `18-freebsd15.1`.
To publish just this image, run **Publish CI images**
from `main` and select `postgres`. This pulls the configured base and pushes
only Postgres. After publishing, run **Test PostgreSQL service from Rust on FreeBSD**
to check DNS, readiness, and an authenticated `SELECT 1` against the moving alias.

## Native application builds

From the project directory in the corresponding FreeBSD image, use
`cargo build --release`, `odin build .`, or `go build ./...`.

Pin `odin:dev-2026-10-freebsd15.1-r2` to select an exact compiler and formatter
build. The `odin:freebsd15.1` alias follows compiler updates. To format a file
to stdout, run `odinfmt -stdin < main.odin`. The formatter's source commit is
listed in `/usr/local/share/ci-odin-toolchain.txt`.

### C# / .NET 10

The FreeBSD `dotnet` image includes .NET 10 LTS using the community-maintained
[FreeBSD SDK](https://github.com/sec/dotnet-core-freebsd-source-build).

```sh
# Portable managed build, runnable with the installed FreeBSD runtime.
dotnet build -c Release -p:UseAppHost=false
dotnet bin/Release/net10.0/MyApp.dll
```

[badge-discord]: https://img.shields.io/discord/452233740408717313?color=b4befe&label=discord&labelColor=1e1e2e&logo=discord&style=flat
[link-discord]: https://discord.gg/KTgshSbEUU
[badge-bsd-3]: https://img.shields.io/badge/License-BSD_3--Clause-89b4fa?labelColor=1e1e2e&logo=bsd&logoColor=white&style=flat
[link-bsd-3]: https://opensource.org/license/bsd-3-clause
[canonical-repo]: https://git.9dev.tech/9-Developers/Docker-Images
[packages]: https://git.9dev.tech/9-Developers/Docker-Images/packages
