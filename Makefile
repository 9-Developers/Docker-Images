CONTAINER_TOOL ?= podman
REGISTRY_TOOL ?= skopeo
REGISTRY ?= git.9dev.tech
OWNER ?= 9-developers
FREEBSD_VERSION ?= 15.1
BASE_REVISION ?= 1
DOTNET_REVISION ?= 2
GO_REVISION ?= 2
NODE_REVISION ?= 1
ODIN_VERSION ?= dev-2026-10
ODIN_SHA256 ?= f72a045c956c6fe09937d8283b9a3a69ca11197993a6cee8bdaf1ed5205e9f13
ODIN_REVISION ?= 2
OPENJDK_REVISION ?= 1
POSTGRES_REVISION ?= 1
RUST_REVISION ?= 2
SECURITY_REVISION ?= 1

export CONTAINER_TOOL REGISTRY_TOOL REGISTRY OWNER FREEBSD_VERSION
export ODIN_VERSION ODIN_SHA256
export BASE_REVISION DOTNET_REVISION GO_REVISION NODE_REVISION ODIN_REVISION OPENJDK_REVISION POSTGRES_REVISION RUST_REVISION SECURITY_REVISION
BOOKWORM_NODE_MAJOR ?= 24
BOOKWORM_REVISION ?= 1
export BOOKWORM_NODE_MAJOR BOOKWORM_REVISION
FREEBSD_IMAGES = base dotnet go node odin openjdk postgres rust security
IMAGES = $(FREEBSD_IMAGES) railway

.PHONY: all help railway-tag login check-tools build build-base-arm64 pull-base publish publish-existing $(addprefix tag-,$(IMAGES)) $(addprefix build-,$(IMAGES)) $(addprefix push-,$(IMAGES))
all: build
help:
	@echo "Use gmake on FreeBSD (GNU make required)."
	@echo "build / publish / publish-existing operate on the FreeBSD release"
	@echo "build-NAME: build one FreeBSD image for amd64 and arm64 (railway builds a single Linux image)"
	@echo "build-base-arm64: build and test the base image for freebsd/arm64 locally"
	@echo "railway-tag: print the configured Railway release tag"
	@echo "publish: build and publish missing FreeBSD release tags and their aliases"
	@echo "publish-existing: publish missing FreeBSD tags from complete local amd64/arm64 indexes"
	@echo "check-tools: verify Podman and Skopeo access"
	@echo "push-NAME: build and publish one image"
	@echo "login: authenticate using REGISTRY_USER and REGISTRY_TOKEN"
	@echo "Names for build-NAME, push-NAME, and tag-NAME: $(IMAGES)"
	@echo "tag-NAME: print the configured release tag for one image"
railway-tag: tag-railway
$(addprefix tag-,$(IMAGES)): tag-%:
	@sh freebsd/images.sh tag $*
login:
	@sh freebsd/images.sh login
check-tools:
	@sh freebsd/images.sh check-tools
build:
	@$(MAKE) BASE_TARGET=build-base $(addprefix build-,$(FREEBSD_IMAGES))
BASE_TARGET = pull-base
pull-base:
	@sh freebsd/images.sh pull-base
build-railway:
	@sh freebsd/images.sh build railway
build-base:
	@sh freebsd/images.sh build base
build-base-arm64:
	@sh freebsd/images.sh build base-arm64
$(addprefix build-,$(filter-out base,$(FREEBSD_IMAGES))): $(BASE_TARGET)
	@sh freebsd/images.sh build $(@:build-%=%)
publish:
	@set -eu; missing=$$(sh freebsd/images.sh missing $(FREEBSD_IMAGES)); \
	test -n "$$missing" || exit 0; \
	base_target=pull-base; \
	for image in $$missing; do \
		if test "$$image" = base; then base_target=build-base; fi; \
	done; \
	$(MAKE) BASE_TARGET=$$base_target PENDING_IMAGES="$$missing" publish-selected
.PHONY: publish-selected
publish-selected: $(addprefix build-,$(PENDING_IMAGES))
	@sh freebsd/images.sh publish $(PENDING_IMAGES)
publish-existing: check-tools
	@set -eu; missing=$$(sh freebsd/images.sh missing $(FREEBSD_IMAGES)); \
	test -n "$$missing" || exit 0; sh freebsd/images.sh publish $$missing
$(addprefix push-,$(IMAGES)): push-%: build-%
	@sh freebsd/images.sh publish $*
