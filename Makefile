# Top-level Makefile for the Dockerized OE4T tegra-demo-distro build.
# Targets the Jetson Orin NX 16GB (p3768-0000-p3767-0000) on a YAHBOOM
# (devkit-compatible) carrier. Mirrors the drone-os Docker build wrapper,
# adapted to tegra-demo-distro's git-submodule + setup-env workflow.

MKFILE_PATH := $(realpath $(lastword $(MAKEFILE_LIST)))
TEGRA_OS    := $(patsubst %/,%,$(dir $(MKFILE_PATH)))

# --- Build configuration (override via env or `make VAR=value`) ---
BRANCH        ?= wrynose
MACHINE       ?= p3768-0000-p3767-0000
DISTRO        ?= tegrademo
BB_TARGET     ?= demo-image-base
BUILDDIR_NAME ?= build-$(MACHINE)

# OE4T checkout, cloned by `make init`, bind-mounted as /workspace.
OE4T_DIR      ?= $(TEGRA_OS)/tegra-demo-distro
OE4T_REPO     ?= https://github.com/OE4T/tegra-demo-distro

DOCKER_IMAGE  ?= tegra/yocto-builder:24.04

# Home-based shared caches (no root/group setup).
SHARED_DL_DIR     ?= $(HOME)/yocto-cache/downloads
SHARED_SSTATE_DIR ?= $(HOME)/yocto-cache/sstate-cache

HOST_UID := $(shell id -u)
HOST_GID := $(shell id -g)

# Extra bitbake flags before the target. Default -k (keep going).
BB_FLAGS ?= -k

.DEFAULT_GOAL := help

# --- Help ---
.PHONY: help
help: ## Show this help
	@printf "\nTegra (Orin NX) Yocto build targets:\n\n"
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z0-9_.%-]+:.*## / {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@printf "\nPattern targets:\n"
	@printf "  \033[36mdk-<target>\033[0m       Run 'bitbake [BB_FLAGS] <target>' in a one-shot container\n"
	@printf "  \033[36mbb-<target>\033[0m       Run 'bitbake [BB_FLAGS] <target>' directly (inside docker-shell)\n"
	@printf "\nCurrent config:\n"
	@printf "  BRANCH=%s MACHINE=%s DISTRO=%s BB_TARGET=%s\n\n" "$(BRANCH)" "$(MACHINE)" "$(DISTRO)" "$(BB_TARGET)"

# --- Cache dirs ---
.PHONY: check-cache-dirs
check-cache-dirs:
	@mkdir -p "$(SHARED_DL_DIR)" "$(SHARED_SSTATE_DIR)"

# --- Bootstrap ---
.PHONY: init
init: ## Clone tegra-demo-distro @ $(BRANCH) + submodules into $(OE4T_DIR)
	@if [ -d "$(OE4T_DIR)/.git" ]; then \
	    echo "OE4T checkout present at $(OE4T_DIR); updating submodules..."; \
	    git -C "$(OE4T_DIR)" submodule update --init --recursive; \
	else \
	    git clone -b "$(BRANCH)" "$(OE4T_REPO)" "$(OE4T_DIR)"; \
	    git -C "$(OE4T_DIR)" submodule update --init --recursive; \
	fi
	@test -f "$(OE4T_DIR)/setup-env" && echo "OK: $(OE4T_DIR)/setup-env present"

# --- Guard: require the OE4T checkout ---
.PHONY: _check-oe4t
_check-oe4t:
	@if [ ! -f "$(OE4T_DIR)/setup-env" ]; then \
	    echo "ERROR: $(OE4T_DIR)/setup-env not found. Run 'make init' first." >&2; \
	    exit 1; \
	fi

# --- Diagnostics ---
.PHONY: print-config
print-config: ## Print resolved Make variables
	@echo "TEGRA_OS=$(TEGRA_OS)"
	@echo "BRANCH=$(BRANCH)"
	@echo "MACHINE=$(MACHINE)"
	@echo "DISTRO=$(DISTRO)"
	@echo "BB_TARGET=$(BB_TARGET)"
	@echo "BUILDDIR_NAME=$(BUILDDIR_NAME)"
	@echo "OE4T_DIR=$(OE4T_DIR)"
	@echo "DOCKER_IMAGE=$(DOCKER_IMAGE)"
	@echo "SHARED_DL_DIR=$(SHARED_DL_DIR)"
	@echo "SHARED_SSTATE_DIR=$(SHARED_SSTATE_DIR)"
	@echo "HOST_UID:HOST_GID=$(HOST_UID):$(HOST_GID)"

# --- Docker image ---
.PHONY: docker-build
docker-build: ## Build/refresh the $(DOCKER_IMAGE) builder image
	docker build -t $(DOCKER_IMAGE) -f $(TEGRA_OS)/docker/Dockerfile.builder $(TEGRA_OS)/docker

# --- Docker run plumbing ---
# Mount ~/.ssh read-only (if present) so bitbake's git fetcher can auth.
SSH_MOUNT  := $(if $(wildcard $(HOME)/.ssh/.),--volume $(HOME)/.ssh:$(HOME)/.ssh:ro,)
# TTY only when stdin is a terminal: interactive -> knotty UI; headless -> plain.
DOCKER_TTY := $(shell [ -t 0 ] && printf -- '--tty --interactive')

DOCKER_RUN_BASE = docker run --rm \
    --user $(HOST_UID):$(HOST_GID) \
    --volume $(OE4T_DIR):/workspace \
    --volume $(SHARED_DL_DIR):/yocto-cache/downloads \
    --volume $(SHARED_SSTATE_DIR):/yocto-cache/sstate-cache \
    --volume /etc/passwd:/etc/passwd:ro \
    --volume /etc/group:/etc/group:ro \
    $(SSH_MOUNT) \
    --env MACHINE=$(MACHINE) \
    --env DISTRO=$(DISTRO) \
    --env BUILDDIR_NAME=$(BUILDDIR_NAME) \
    --env HOME=/workspace/.cache/home \
    --env TERM=xterm-256color

.PHONY: docker-shell
docker-shell: _check-oe4t check-cache-dirs ## Interactive bash in the builder, build env pre-sourced
	$(DOCKER_RUN_BASE) --tty --interactive $(DOCKER_IMAGE) bash

# --- Build targets ---
dk-%: _check-oe4t check-cache-dirs
	$(DOCKER_RUN_BASE) $(DOCKER_TTY) $(DOCKER_IMAGE) bitbake $(BB_FLAGS) $*

bb-%:
	bitbake $(BB_FLAGS) $*

.PHONY: build
build: _check-oe4t ## Build $(BB_TARGET) in a one-shot container
	$(MAKE) dk-$(BB_TARGET)

# --- Fetch a prebuilt image from a build host (run on the LOCAL flashing host) ---
# Wraps scripts/fetch-image.sh: rsync the tegraflash bundle from BUILD_HOST into
# the deploy path `make flash` expects, then verify its sha256. Use when you
# build on one machine and flash from another. No build/Docker needed locally.
BUILD_HOST ?=
.PHONY: fetch
fetch: ## Fetch+verify the image bundle from BUILD_HOST=user@host (local flashing host)
	@test -n "$(BUILD_HOST)" || { echo "ERROR: set BUILD_HOST=user@host (the build box). e.g. make fetch BUILD_HOST=kyle@BLACK" >&2; exit 1; }
	MACHINE="$(MACHINE)" IMAGE="$(BB_TARGET)" "$(TEGRA_OS)/scripts/fetch-image.sh" "$(BUILD_HOST)"

# --- Flash (host-side; USB recovery; NVMe via initrd-flash) ---
# On L4T R36+/R39 (wrynose) meta-tegra emits a self-contained
# *.tegraflash-tar.zst bundle whose entrypoint is `initrd-flash` (the older
# loose `doflash.sh` is gone). All flash targets extract the bundle first
# (flash-prepare), then run `initrd-flash` from inside it.
#
# Two flows:
#   make flash           full flash: QSPI boot firmware + external NVMe rootfs.
#                        Required for the FIRST flash of a module and whenever
#                        the boot firmware changes (L4T/branch bump, BSP/DT
#                        changes). This is the Orin NX (no-eMMC) first-bringup
#                        path.
#   make flash-external  rootfs-only (initrd-flash --external-only): writes just
#                        the NVMe, skipping QSPI. Use this for the dev loop once
#                        the bootloader is already flashed — faster, and avoids
#                        rewriting QSPI (small brick risk) on every iteration.
DEPLOY_DIR   = $(OE4T_DIR)/$(BUILDDIR_NAME)/tmp/deploy/images/$(MACHINE)
FLASH_BUNDLE = $(firstword $(wildcard $(DEPLOY_DIR)/*.rootfs.tegraflash-tar.zst))
FLASH_DIR    = $(DEPLOY_DIR)/flash-bundle

.PHONY: flash-prepare
flash-prepare: ## Extract the tegraflash bundle to $(FLASH_DIR) (no hardware needed)
	@test -n "$(FLASH_BUNDLE)" || { \
	    echo "ERROR: no *.rootfs.tegraflash-tar.zst in $(DEPLOY_DIR). Build an image first (make build)." >&2; \
	    exit 1; }
	@echo "Extracting $(notdir $(FLASH_BUNDLE)) -> $(FLASH_DIR)"
	@# A prior `sudo ./initrd-flash` writes signing/staging files into FLASH_DIR
	@# as root, so a user-level rm can't clean them. Try as the user first; fall
	@# back to sudo only when root-owned leftovers remain.
	rm -rf "$(FLASH_DIR)" 2>/dev/null || sudo rm -rf "$(FLASH_DIR)"
	mkdir -p "$(FLASH_DIR)"
	tar --zstd -xf "$(FLASH_BUNDLE)" -C "$(FLASH_DIR)"
	@chmod +x "$(FLASH_DIR)/initrd-flash"
	@test -x "$(FLASH_DIR)/initrd-flash" && echo "OK: $(FLASH_DIR)/initrd-flash ready"

.PHONY: flash
flash: flash-prepare ## Full flash (QSPI boot firmware + NVMe rootfs); first bringup / firmware change
	@echo "Board must be in RECOVERY mode with USB-OTG to host. Check: lsusb -d 0955:"
	cd "$(FLASH_DIR)" && sudo ./initrd-flash

.PHONY: flash-external
flash-external: flash-prepare ## Rootfs-only reflash (NVMe; skips QSPI). Dev loop after bootloader is flashed
	@echo "Board must be in RECOVERY mode with USB-OTG to host. Check: lsusb -d 0955:"
	cd "$(FLASH_DIR)" && sudo ./initrd-flash --external-only
