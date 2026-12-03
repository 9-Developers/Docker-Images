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

- `railway:bookworm`: Railway deployment image with Railway CLI, crane, `psql`, SQLx CLI, Node 24, npm, and rustup-managed Rust on Debian Bookworm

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

### Testing the ARM64 base image

`gmake build-base-arm64` builds `localhost/base:freebsd15.1-arm64-test` in the
runner's rootful Podman storage. This is a local test of the FreeBSD base only;
it does not publish a release.

On the FreeBSD/amd64 publishing runner, install `emulators/qemu-user-static` and register
`qemu-aarch64-static` as a FreeBSD ARM64 interpreter. Follow the AARCH64
example in [binmiscctl(8)](<https://man.freebsd.org/binmiscctl(8)>) with
`--pre-open`. To let the emulated shell launch other programs, each ARM64 build
mounts `/usr/local/bin/qemu-aarch64-static` read-only at the same path inside
the jail. If your registered interpreter uses a different path, set
`QEMU_AARCH64_STATIC` to that absolute path in the environment for local builds
or as a repository Actions variable for the publish workflow.

From the repository root, using the runner's wrappers:

```sh
export CONTAINER_TOOL=/usr/local/bin/ci-podman
export REGISTRY_TOOL=/usr/local/bin/ci-skopeo
gmake check-tools
gmake build-base-arm64
```

The target runs `/bin/ls` from the upstream ARM64 shell before building. On success it
prints the finished image's `freebsd/arm64` platform and `pkg` ABI (for
FreeBSD 15, `FreeBSD:15:aarch64`).

### Publishing a FreeBSD image

To publish only the base, run **Publish CI images** from `main` and select `base`.
This publishes only `base`, building both architectures from the
upstream FreeBSD toolchain. The workflow checks that the registry serves both
platforms at the release tag before updating its `freebsd<version>` alias.
A single dependent image requires its configured base release to already be published.

Each image has its own revision in `Makefile`. For a Rust-only change, bump
`RUST_REVISION`, commit it with the change on `main`, and select `rust` in
**Publish CI images**, or push an image-specific Git tag:

```sh
tag="rust/$(gmake -s tag-rust)"
git tag "$tag"
git push origin "$tag"
```

On the configured FreeBSD runner, `gmake push-rust` fails before building if the
Rust release tag already exists. Otherwise, it pulls both variants of the immutable
base selected by `BASE_REVISION`, runs the Rust build and smoke checks against
each matching base, and publishes them
under one Rust release tag and moving alias. To adopt a changed base or shared
toolchain in other images, bump each affected image's revision too.

For a coordinated release, run **Publish CI images** from `main` and select
`all` (or run `gmake -j 4 publish` on the runner). This checks the registry and builds
and publishes only missing FreeBSD tags, building base first if its tag is missing.
To publish images already built by `gmake -j 4 build` on the runner, use
`gmake publish-existing`; it requires both architectures in each local release index.

### Railway deployments on Debian Bookworm

Use `git.9dev.tech/9-developers/railway:bookworm` for Linux jobs that build
and publish images for Railway. The `:bookworm` alias follows the latest published
build. To pin a release, choose a `bookworm-r<revision>` tag from [Packages][packages]. Use a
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

Run `gmake build-railway` on the FreeBSD runner with Linuxulator enabled.
The build uses native-architecture Linux binaries and tests Node, Rust, and both
SQLx CLI entry points during the build. To publish, select `railway` in **Publish CI images**.
This image is released separately from the aggregate FreeBSD build and publish.

Increment `BOOKWORM_REVISION` in the Makefile for each Bookworm rebuild,
including when changing `BOOKWORM_NODE_MAJOR`. Run `gmake tag-railway` to print
the release tag configured for this checkout. The publisher pushes the
immutable `bookworm-r<revision>` tag before advancing `bookworm`.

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
