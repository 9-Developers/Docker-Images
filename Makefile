CONTAINER_TOOL ?= podman
REGISTRY_TOOL ?= skopeo
REGISTRY ?= git.9dev.tech
OWNER ?= 9-developers
FREEBSD_VERSION ?= 15.1
FREEBSD_TAG = freebsd$(FREEBSD_VERSION)
BASE_SOURCE ?= registry
BASE_REF = $(REGISTRY)/$(OWNER)/$(call image_repo,base):$(base_TAG)

BASE_REVISION ?= 1
base_TAG = $(FREEBSD_TAG)-r$(BASE_REVISION)

DOTNET_REVISION ?= 1
dotnet_TAG = 10-$(FREEBSD_TAG)-r$(DOTNET_REVISION)
dotnet_CONTEXT = freebsd/dotnet/10

GO_REVISION ?= 1
go_TAG = 1-$(FREEBSD_TAG)-r$(GO_REVISION)

NODE24_REVISION ?= 1
node24_REPO = node
node24_TAG = 24-$(FREEBSD_TAG)-r$(NODE24_REVISION)
node24_CONTEXT = freebsd/node/24

NODE26_REVISION ?= 1
node26_REPO = node
node26_TAG = 26-$(FREEBSD_TAG)-r$(NODE26_REVISION)
node26_CONTEXT = freebsd/node/26

ODIN_VERSION ?= dev-2026-10
ODIN_SHA256 ?= f72a045c956c6fe09937d8283b9a3a69ca11197993a6cee8bdaf1ed5205e9f13
ODIN_REVISION ?= 1
odin_TAG = $(ODIN_VERSION)-$(FREEBSD_TAG)-r$(ODIN_REVISION)
odin_BUILD_ARGS = ODIN_VERSION=$(ODIN_VERSION) ODIN_SHA256=$(ODIN_SHA256)
odin_ALIASES = $(FREEBSD_TAG)

OPENJDK_REVISION ?= 1
openjdk_TAG = 25-$(FREEBSD_TAG)-r$(OPENJDK_REVISION)
openjdk_CONTEXT = freebsd/openjdk/25

POSTGRES_REVISION ?= 1
postgres_TAG = 18-$(FREEBSD_TAG)-r$(POSTGRES_REVISION)
postgres_CONTEXT = freebsd/postgres/18

RUST_REVISION ?= 1
rust_TAG = 1-$(FREEBSD_TAG)-r$(RUST_REVISION)

SECURITY_REVISION ?= 1
security_TAG = $(FREEBSD_TAG)-r$(SECURITY_REVISION)

# These images build from upstream language images. Use the repository context
# so both OS families can exercise the same language smoke programs.
define linux_image
$(1)_REVISION ?= 1
$(1)_TAG = $(if $(3),$(3)-)$(4)-r$$($(1)_REVISION)
$(1)_REPO = $(2)
$(1)_OS = linux
$(1)_CONTEXT = .
$(1)_DOCKERFILE = linux/$(2)/Dockerfile
$(1)_BUILD_ARGS = $(5)
LINUX_IMAGES += $(1)
endef

$(eval $(call linux_image,dotnet-noble,dotnet,10,noble,SDK_DISTRO=noble NODE_DISTRO=bookworm))
$(eval $(call linux_image,dotnet-alpine,dotnet,10,alpine,SDK_DISTRO=alpine3.24 NODE_DISTRO=alpine3.24))
$(eval $(call linux_image,go-trixie,go,1,trixie))
$(eval $(call linux_image,node24-trixie,node,24,trixie,NODE_MAJOR=24 NODE_DISTRO=trixie))
$(eval $(call linux_image,node24-alpine,node,24,alpine,NODE_MAJOR=24 NODE_DISTRO=alpine3.24))
$(eval $(call linux_image,node26-trixie,node,26,trixie,NODE_MAJOR=26 NODE_DISTRO=trixie))
$(eval $(call linux_image,node26-alpine,node,26,alpine,NODE_MAJOR=26 NODE_DISTRO=alpine3.24))
$(eval $(call linux_image,odin-trixie,odin,$(ODIN_VERSION),trixie,$(odin_BUILD_ARGS)))
$(eval $(call linux_image,railway,railway,,trixie))
$(eval $(call linux_image,rust-trixie,rust,1,trixie))

FREEBSD_IMAGES = base dotnet go node24 node26 odin openjdk postgres rust security
IMAGES = $(FREEBSD_IMAGES) $(LINUX_IMAGES)
WORKFLOW_FILE ?= .forgejo/workflows/publish.yml
image_targets = $(foreach action,build push publish,$(addprefix $(action)-,$(IMAGES)))
image_action = $(firstword $(subst -, ,$*))
image_name = $(patsubst $(image_action)-%,%,$*)

export CONTAINER_TOOL REGISTRY_TOOL REGISTRY OWNER
image_repo = $(if $($(1)_REPO),$($(1)_REPO),$(1))
image_git_tag = $(call image_repo,$(1))/$($(1)_TAG)
run_image = IMAGE_NAME='$(1)' IMAGE_REPO='$(call image_repo,$(1))' IMAGE_TAG='$($(1)_TAG)' \
	IMAGE_CONTEXT='$(if $($(1)_CONTEXT),$($(1)_CONTEXT),freebsd/$(1))' \
	IMAGE_DOCKERFILE='$($(1)_DOCKERFILE)' \
	IMAGE_BUILD_ARGS='$($(1)_BUILD_ARGS)' IMAGE_ALIASES='$($(1)_ALIASES)' \
	IMAGE_OS='$(if $($(1)_OS),$($(1)_OS),freebsd)' BASE_REF='$(BASE_REF)' BASE_SOURCE='$(BASE_SOURCE)' \
	sh freebsd/images.sh $(2)

.PHONY: all help login check-tools list-images build build-base-arm64 publish publish-existing ci-validate check-workflow \
	$(image_targets) $(addprefix tag-,$(IMAGES)) $(addprefix ci-target-,$(IMAGES))
all: build
help:
	@echo "Use gmake on FreeBSD (GNU make required)."
	@echo "build: build base, then the other FreeBSD images against that local base"
	@echo "build-NAME: build one image (FreeBSD: amd64 and arm64; Linux: host architecture)"
	@echo "build-base-arm64: build and test the base image for freebsd/arm64 locally"
	@echo "publish: build and publish missing FreeBSD releases, base first"
	@echo "publish-existing: publish missing FreeBSD releases from complete local indexes"
	@echo "push-NAME: build and publish one image; fail if its release already exists"
	@echo "publish-NAME: build and publish one image if its release is missing"
	@echo "check-tools: verify Podman and Skopeo access"
	@echo "login: authenticate using REGISTRY_USER and REGISTRY_TOKEN"
	@echo "list-images: list the image names ($(IMAGES))"
	@echo "tag-NAME: print the configured release tag for one image"
	@echo "ci-target-NAME: print the CI publication target for one image, if selected"
	@echo "ci-validate / check-workflow: validate the CI selection and workflow image lists"
list-images:
	@printf '%s\n' '$(IMAGES)'
$(addprefix tag-,$(IMAGES)): tag-%:
	@printf '%s\n' '$($*_TAG)'
login:
	@sh freebsd/images.sh login
check-tools:
	@sh freebsd/images.sh check-tools

build: build-base
	@$(MAKE) BASE_SOURCE=local $(addprefix build-,$(filter-out base,$(FREEBSD_IMAGES)))
build-base-arm64:
	@$(call run_image,base,build-base-arm64)
$(image_targets): %:
	@$(call run_image,$(image_name),$(if $(filter publish,$(image_action)),publish-if-missing,$(image_action)))
publish: publish-base
	@$(MAKE) -k $(addprefix publish-,$(filter-out base,$(FREEBSD_IMAGES)))
publish-existing: check-tools
	@set -e; $(foreach image,$(FREEBSD_IMAGES),$(call run_image,$(image),publish-existing);)

$(addprefix ci-target-,$(IMAGES)): ci-target-%:
	@case "$${GITHUB_REF-}" in \
		refs/tags/'$(call image_git_tag,$*)') printf '%s\n' 'push-$*' ;; \
		refs/tags/*) ;; \
		*) case "$${PUBLISH_IMAGE-}" in \
			'$*') printf '%s\n' 'push-$*' ;; \
			all) $(if $(filter $*,$(FREEBSD_IMAGES)),printf '%s\n' 'publish-$*',:) ;; \
		esac ;; \
	esac

ci-validate: check-workflow
	@case "$${GITHUB_REF-}" in \
		refs/tags/*) \
			tag=$${GITHUB_REF#refs/tags/}; \
			for release in $(foreach image,$(IMAGES),'$(call image_git_tag,$(image))'); do \
				if [ "$$tag" = "$$release" ]; then exit 0; fi; \
			done; \
			printf 'No configured image release matches Git tag: %s\n' "$$tag" >&2; exit 1 ;; \
		*) \
			for image in all $(IMAGES); do \
				if [ "$${PUBLISH_IMAGE-}" = "$$image" ]; then exit 0; fi; \
			done; \
			printf 'Invalid PUBLISH_IMAGE: "%s" (expected all or one of: %s)\n' "$${PUBLISH_IMAGE-}" '$(IMAGES)' >&2; exit 1 ;; \
	esac

check-workflow:
	@awk -v matrix='$(filter-out base,$(IMAGES))' -v options='all $(IMAGES)' '\
		function check(label, count, values, expected,    items, wanted, n, m, i, j, found, valid) { \
			if (count != 1) { \
				printf "%s: %s list count mismatch\n- expected: 1\n+ actual:   %d\n", FILENAME, label, count; \
				return 1; \
			} \
			n = split(values, items, /[[:space:]]*,[[:space:]]*/); \
			m = split(expected, wanted, " "); \
			valid = (n == m); \
			for (i = 1; i <= m; i++) { \
				found = 0; \
				for (j = 1; j <= n; j++) if (items[j] == wanted[i]) found++; \
				if (found != 1) valid = 0; \
			} \
			if (valid) return 0; \
			printf "%s: %s list mismatch\n- expected: %s\n+ actual:   %s\n", FILENAME, label, expected, values; \
			return 1; \
		} \
		/^[[:space:]]*image: \[[^]]*\][[:space:]]*$$/ { \
			matrix_count++; sub(/^[^[]*\[/, ""); sub(/\][[:space:]]*$$/, ""); matrix_values = $$0; \
		} \
		/^[[:space:]]*options: \[[^]]*\][[:space:]]*$$/ { \
			options_count++; sub(/^[^[]*\[/, ""); sub(/\][[:space:]]*$$/, ""); options_values = $$0; \
		} \
		END { \
			failed = check("image", matrix_count, matrix_values, matrix); \
			failed += check("options", options_count, options_values, options); \
			if (failed) exit 1; \
		}' '$(WORKFLOW_FILE)' >&2
