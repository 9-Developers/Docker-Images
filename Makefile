CONTAINER_TOOL ?= podman
REGISTRY_TOOL ?= skopeo
REGISTRY ?= git.9dev.tech
OWNER ?= 9-developers
FREEBSD_VERSION ?= 15.1
FREEBSD_TAG = freebsd$(FREEBSD_VERSION)
BASE_SOURCE ?= registry
BASE_REF = $(REGISTRY)/$(OWNER)/$(call image_repo,base):$(base_TAG)

BASE_REVISION ?= 2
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
# Arguments: name, repository, version prefix, distro, revision variable, build arguments.
define linux_image
$(1)_TAG = $(if $(3),$(3)-)$(4)-r$$($(5))
$(1)_REPO = $(2)
$(1)_OS = linux
$(1)_CONTEXT = .
$(1)_DOCKERFILE = linux/$(2)/Dockerfile
$(1)_BUILD_ARGS = $(6)
LINUX_IMAGES += $(1)
endef

DOTNET_NOBLE_REVISION ?= 1
$(eval $(call linux_image,dotnet-noble,dotnet,10,noble,DOTNET_NOBLE_REVISION,SDK_DISTRO=noble NODE_DISTRO=bookworm))

DOTNET_ALPINE_REVISION ?= 1
$(eval $(call linux_image,dotnet-alpine,dotnet,10,alpine,DOTNET_ALPINE_REVISION,SDK_DISTRO=alpine3.24 NODE_DISTRO=alpine3.24))

GO_TRIXIE_REVISION ?= 1
$(eval $(call linux_image,go-trixie,go,1,trixie,GO_TRIXIE_REVISION))

NODE24_TRIXIE_REVISION ?= 1
$(eval $(call linux_image,node24-trixie,node,24,trixie,NODE24_TRIXIE_REVISION,NODE_MAJOR=24 NODE_DISTRO=trixie))

NODE24_ALPINE_REVISION ?= 1
$(eval $(call linux_image,node24-alpine,node,24,alpine,NODE24_ALPINE_REVISION,NODE_MAJOR=24 NODE_DISTRO=alpine3.24))

NODE26_TRIXIE_REVISION ?= 1
$(eval $(call linux_image,node26-trixie,node,26,trixie,NODE26_TRIXIE_REVISION,NODE_MAJOR=26 NODE_DISTRO=trixie))

NODE26_ALPINE_REVISION ?= 1
$(eval $(call linux_image,node26-alpine,node,26,alpine,NODE26_ALPINE_REVISION,NODE_MAJOR=26 NODE_DISTRO=alpine3.24))

ODIN_TRIXIE_REVISION ?= 1
$(eval $(call linux_image,odin-trixie,odin,$(ODIN_VERSION),trixie,ODIN_TRIXIE_REVISION,$(odin_BUILD_ARGS)))

RAILWAY_REVISION ?= 1
$(eval $(call linux_image,railway,railway,,trixie,RAILWAY_REVISION))

RUST_TRIXIE_REVISION ?= 1
$(eval $(call linux_image,rust-trixie,rust,1,trixie,RUST_TRIXIE_REVISION))

FREEBSD_IMAGES = base dotnet go node24 node26 odin openjdk postgres rust security
IMAGES = $(FREEBSD_IMAGES) $(LINUX_IMAGES)
WORKFLOW_FILE ?= .forgejo/workflows/publish.yml
image_targets = $(foreach action,build push publish index,$(addprefix $(action)-,$(IMAGES)))
image_action = $(firstword $(subst -, ,$*))
image_name = $(patsubst $(image_action)-%,%,$*)

export CONTAINER_TOOL REGISTRY_TOOL REGISTRY OWNER
image_repo = $(if $($(1)_REPO),$($(1)_REPO),$(1))
image_os = $(if $($(1)_OS),$($(1)_OS),freebsd)
image_git_tag = $(call image_repo,$(1))/$($(1)_TAG)
run_image = IMAGE_NAME='$(1)' IMAGE_REPO='$(call image_repo,$(1))' IMAGE_TAG='$($(1)_TAG)' \
	IMAGE_CONTEXT='$(if $($(1)_CONTEXT),$($(1)_CONTEXT),freebsd/$(1))' \
	IMAGE_DOCKERFILE='$($(1)_DOCKERFILE)' \
	IMAGE_BUILD_ARGS='$($(1)_BUILD_ARGS)' IMAGE_ALIASES='$($(1)_ALIASES)' \
	IMAGE_OS='$(call image_os,$(1))' BASE_REF='$(BASE_REF)' BASE_SOURCE='$(BASE_SOURCE)' \
	sh $(call image_os,$(1))/images.sh $(2)

.PHONY: all help login check-tools list-images list-linux-images build publish publish-existing index upstream-digest ci-matrix ci-validate check-workflow \
	$(image_targets) $(addprefix tag-,$(IMAGES)) $(addprefix ci-target-,$(IMAGES))
all: build
help:
	@echo "GNU make is required (gmake on FreeBSD)."
	@echo "build: build base, then the other FreeBSD images against that local base (host architecture)"
	@echo "build-NAME: build one image for the host architecture as RELEASE-ARCH"
	@echo "publish: publish missing FreeBSD base and images for the host architecture, indexing base first"
	@echo "publish-existing: publish missing FreeBSD RELEASE-ARCH images from local storage"
	@echo "push-NAME: build and push the host architecture as RELEASE-ARCH; fail if the release exists"
	@echo "publish-NAME: like push-NAME, but skip an existing release"
	@echo "  (an already pushed RELEASE-ARCH is reused)"
	@echo "index-NAME: combine an image's pushed amd64 and arm64 images into its release"
	@echo "index: run index-NAME for every FreeBSD image"
	@echo "upstream-digest: print the upstream FreeBSD toolchain index digest for the base"
	@echo "check-tools: verify Podman and Skopeo access"
	@echo "login: authenticate using REGISTRY_USER and REGISTRY_TOKEN"
	@echo "list-images: list the image names ($(IMAGES))"
	@echo "tag-NAME: print the configured release tag for one image"
	@echo "ci-target-NAME: print the CI publication target for one image, if selected"
	@echo "ci-matrix: print the CI job selection as GITHUB_OUTPUT lines"
	@echo "ci-validate / check-workflow: validate the CI selection and workflow dispatch options"
list-images:
	@printf '%s\n' '$(IMAGES)'
list-linux-images:
	@printf '%s\n' '$(LINUX_IMAGES)'
$(addprefix tag-,$(IMAGES)): tag-%:
	@printf '%s\n' '$($*_TAG)'
login:
	@sh freebsd/images.sh login
check-tools:
	@sh freebsd/images.sh check-tools

build: build-base
	@$(MAKE) BASE_SOURCE=local $(addprefix build-,$(filter-out base,$(FREEBSD_IMAGES)))
upstream-digest:
	@$(call run_image,base,upstream-digest)
$(image_targets): %:
	@$(call run_image,$(image_name),$(if $(filter publish,$(image_action)),publish-if-missing,$(image_action)))
publish: publish-base
	@$(MAKE) --no-print-directory index-base
	@$(MAKE) -k $(addprefix publish-,$(filter-out base,$(FREEBSD_IMAGES)))
index:
	@$(MAKE) -k $(addprefix index-,$(FREEBSD_IMAGES))
publish-existing: check-tools
	@set -e; $(foreach image,$(FREEBSD_IMAGES),$(call run_image,$(image),publish-existing);)

$(addprefix ci-target-,$(IMAGES)): ci-target-%:
	@case "$${GITHUB_REF-}" in \
		refs/tags/'$(call image_git_tag,$*)') printf '%s\n' 'push-$*' ;; \
		refs/tags/*) ;; \
		*) case "$${PUBLISH_IMAGE-}" in \
			'$*') printf '%s\n' 'push-$*' ;; \
			all) printf '%s\n' 'publish-$*' ;; \
		esac ;; \
	esac

# Print GITHUB_OUTPUT lines for the selected publish jobs. Forgejo can block a run on an
# empty dynamic matrix, so an unselected matrix gets a placeholder and its job's if skips it.
ci-matrix:
	@set -e; \
	selected() { \
		items=; \
		for image in "$$@"; do \
			target=$$($(MAKE) -s --no-print-directory "ci-target-$$image"); \
			if [ -n "$$target" ]; then items="$${items:+$$items,}\"$$image\""; fi; \
		done; \
		printf '%s' "$$items"; \
	}; \
	output() { \
		if [ -n "$$2" ]; then printf '%s=true\n%s_images=[%s]\n' "$$1" "$$1" "$$2"; \
		else printf '%s=false\n%s_images=["none"]\n' "$$1" "$$1"; fi; \
	}; \
	if [ -n "$$(selected base)" ]; then echo base=true; else echo base=false; fi; \
	output freebsd "$$(selected $(filter-out base,$(FREEBSD_IMAGES)))"; \
	output linux "$$(selected $(LINUX_IMAGES))"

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
	@awk -v options='all $(IMAGES)' '\
		function count(label, actual, expected) { \
			if (actual == expected) return 0; \
			printf "%s: %s list count mismatch\n- expected: %d\n+ actual:   %d\n", FILENAME, label, expected, actual; \
			return 1; \
		} \
		function list(    values) { \
			values = $$0; sub(/^[^[]*\[/, "", values); sub(/\][[:space:]]*$$/, "", values); return values; \
		} \
		function check(label, values, expected,    items, wanted, n, m, i, j, found, valid) { \
			n = split(values, items, /[[:space:]]*,[[:space:]]*/); \
			m = split(expected, wanted, " "); \
			valid = (n == m); \
			for (i = 1; i <= m; i++) { \
				found = 0; \
				for (j = 1; j <= n; j++) if (items[j] == wanted[i]) found++; \
				if (found != 1) valid = 0; \
			} \
			if (valid) return 0; \
			printf "%s:%d: %s list mismatch\n- expected: %s\n+ actual:   %s\n", FILENAME, FNR, label, expected, values; \
			return 1; \
		} \
		/^[[:space:]]*options: \[[^]]*\][[:space:]]*$$/ { \
			options_count++; failed += check("options", list(), options); \
		} \
		END { \
			failed += count("options", options_count, 1); \
			if (failed) exit 1; \
		}' '$(WORKFLOW_FILE)' >&2
