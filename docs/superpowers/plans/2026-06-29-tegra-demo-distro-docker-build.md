# Dockerized tegra-demo-distro Build (Orin NX 16GB / YAHBOOM) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build OE4T `tegra-demo-distro` for a Jetson Orin NX 16GB (YAHBOOM carrier) via a Docker-driven Makefile wrapper modeled on `drone-os`.

**Architecture:** A wrapper repo `~/projects/yocto/tegra-os/` holds a Makefile + a Docker builder image. `make init` clones the OE4T repo (git submodules) into `tegra-demo-distro/`, which is bind-mounted as `/workspace`. The container entrypoint sources tegra's `setup-env`, wires host caches via `conf/auto.conf`, and runs `bitbake`. Flashing runs on the host over USB recovery (NVMe).

**Tech Stack:** GNU Make, Docker (ubuntu:24.04), Yocto (wrynose / L4T R39.2 / JetPack 7.2), bitbake, OE4T meta-tegra.

## Global Constraints

- `BRANCH ?= wrynose` (OE4T branch; fallback `scarthgap` = L4T R36.4 is a one-var switch).
- `MACHINE ?= p3768-0000-p3767-0000` (Orin NX 16GB on p3768/devkit-compatible YAHBOOM carrier).
- `DISTRO ?= tegrademo`. `BB_TARGET ?= demo-image-base`. `BUILDDIR_NAME ?= build-$(MACHINE)`.
- Caches home-based: `SHARED_DL_DIR ?= $(HOME)/yocto-cache/downloads`, `SHARED_SSTATE_DIR ?= $(HOME)/yocto-cache/sstate-cache`.
- Docker image tag `tegra/yocto-builder:24.04`.
- Containers run `--user $(id -u):$(id -g)` with `/etc/passwd` + `/etc/group` mounted read-only and `HOME=/workspace/.cache/home`. `umask 0002`.
- `setup-env` invocation: `. ./setup-env --machine "$MACHINE" --distro "$DISTRO" "$BUILDDIR_NAME"` (BUILDDIR positional; bash passes args to sourced scripts).
- All scaffold files live in `tegra-os/`; the OE4T checkout (`tegra-os/tegra-demo-distro/`) is gitignored. NVMe-only boot; no SD/DTB/CI/QEMU/SDK scaffolding (YAGNI).

---

### Task 1: Makefile skeleton — variables, `help`, `print-config`, cache dirs

**Files:**
- Create: `/home/kyle/projects/yocto/tegra-os/Makefile`

**Interfaces:**
- Produces: variables `TEGRA_OS`, `BRANCH`, `MACHINE`, `DISTRO`, `BB_TARGET`, `BUILDDIR_NAME`, `OE4T_DIR`, `OE4T_REPO`, `DOCKER_IMAGE`, `SHARED_DL_DIR`, `SHARED_SSTATE_DIR`, `HOST_UID`, `HOST_GID`, `BB_FLAGS`; targets `help` (default goal), `print-config`, `check-cache-dirs`. Later tasks append targets to this file.

- [ ] **Step 1: Write the Makefile skeleton**

```makefile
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
```

- [ ] **Step 2: Verify `print-config` resolves variables**

Run: `cd /home/kyle/projects/yocto/tegra-os && make print-config`
Expected (paths may vary by `$HOME`):
```
TEGRA_OS=/home/kyle/projects/yocto/tegra-os
BRANCH=wrynose
MACHINE=p3768-0000-p3767-0000
DISTRO=tegrademo
BB_TARGET=demo-image-base
BUILDDIR_NAME=build-p3768-0000-p3767-0000
OE4T_DIR=/home/kyle/projects/yocto/tegra-os/tegra-demo-distro
DOCKER_IMAGE=tegra/yocto-builder:24.04
SHARED_DL_DIR=/home/kyle/yocto-cache/downloads
SHARED_SSTATE_DIR=/home/kyle/yocto-cache/sstate-cache
HOST_UID:HOST_GID=1001:1001
```

- [ ] **Step 3: Verify `help` lists targets and an override works**

Run: `cd /home/kyle/projects/yocto/tegra-os && make help && make print-config BRANCH=scarthgap | grep '^BRANCH='`
Expected: help prints a target list including `print-config`; the last line is `BRANCH=scarthgap`.

- [ ] **Step 4: Commit**

```bash
cd /home/kyle/projects/yocto/tegra-os
git add Makefile
git commit -m "Add Makefile skeleton: config vars, help, print-config, check-cache-dirs"
```

---

### Task 2: `make init` — clone OE4T + submodules

**Files:**
- Modify: `/home/kyle/projects/yocto/tegra-os/Makefile` (append `init` + `_check-oe4t`)

**Interfaces:**
- Consumes: `OE4T_DIR`, `OE4T_REPO`, `BRANCH` (Task 1).
- Produces: targets `init` (clone + submodules, idempotent) and `_check-oe4t` (guard used by docker targets in Tasks 4–5); populated checkout at `$(OE4T_DIR)` with `setup-env` + `layers/`.

- [ ] **Step 1: Append `init` and `_check-oe4t` to the Makefile**

Insert after the `check-cache-dirs` block:

```makefile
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
```

- [ ] **Step 2: Verify the guard fails before init**

Run: `cd /home/kyle/projects/yocto/tegra-os && make _check-oe4t; echo "rc=$?"`
Expected: prints the `ERROR: ... Run 'make init' first.` message and `rc=2`.

- [ ] **Step 3: Run init (network; clones OE4T + submodules — several minutes, hundreds of MB)**

Run: `cd /home/kyle/projects/yocto/tegra-os && make init`
Expected: clone proceeds, submodules check out, final line `OK: .../tegra-demo-distro/setup-env present`.

- [ ] **Step 4: Verify checkout shape and that the guard now passes**

Run:
```bash
cd /home/kyle/projects/yocto/tegra-os
ls tegra-demo-distro/setup-env tegra-demo-distro/scripts-setup/setup-env-internal
ls tegra-demo-distro/layers | head
test -f tegra-demo-distro/layers/meta-tegra/conf/machine/p3768-0000-p3767-0000.conf && echo "MACHINE conf OK"
make _check-oe4t && echo "guard OK"
```
Expected: `setup-env` and `setup-env-internal` exist; `layers/` lists submodules (e.g. `meta-tegra`, `openembedded-core`, `meta-openembedded`); `MACHINE conf OK`; `guard OK`. (If `layers/meta-tegra` is empty, re-run `make init` — submodules failed to fetch.)

- [ ] **Step 5: Commit**

```bash
cd /home/kyle/projects/yocto/tegra-os
git add Makefile
git commit -m "Add make init (clone OE4T @ BRANCH + submodules) and _check-oe4t guard"
```

---

### Task 3: Docker builder image

**Files:**
- Create: `/home/kyle/projects/yocto/tegra-os/docker/Dockerfile.builder`
- Create: `/home/kyle/projects/yocto/tegra-os/docker/builder-bashrc.sh`
- Create: `/home/kyle/projects/yocto/tegra-os/docker/entrypoint.sh`
- Modify: `/home/kyle/projects/yocto/tegra-os/Makefile` (append `docker-build`)

**Interfaces:**
- Consumes: `TEGRA_OS`, `DOCKER_IMAGE` (Task 1).
- Produces: target `docker-build`; image `tegra/yocto-builder:24.04` with Yocto host deps, `entrypoint.sh` as ENTRYPOINT, `WORKDIR /workspace`. (The entrypoint's runtime behavior is exercised in Task 4.)

- [ ] **Step 1: Write `docker/entrypoint.sh`**

```bash
#!/usr/bin/env bash
# Container entrypoint for the tegra/yocto-builder image.
# Sources tegra-demo-distro's setup-env (writes MACHINE/DISTRO into local.conf
# and sources the OE build env), wires the bind-mounted host caches via
# conf/auto.conf, then execs the passed command from inside the build dir.
set -e
umask 0002
cd /workspace

if [ ! -f setup-env ]; then
  echo "entrypoint: /workspace/setup-env not found — is tegra-demo-distro cloned? (make init)" >&2
  exit 1
fi

mkdir -p "${HOME:-/workspace/.cache/home}"

BUILDDIR_NAME="${BUILDDIR_NAME:-build-${MACHINE:-p3768-0000-p3767-0000}}"

# bash passes args to sourced scripts, so the flags below are honored.
# shellcheck source=/dev/null
. ./setup-env --machine "${MACHINE:-p3768-0000-p3767-0000}" \
              --distro "${DISTRO:-tegrademo}" \
              "${BUILDDIR_NAME}" >/dev/null

# After setup-env, $BUILDDIR is set and cwd == the build dir. Point
# downloads/sstate at the bind-mounted host caches via auto.conf, which
# bitbake auto-reads and which survives setup-env re-runs (no local.conf fight).
AUTO_CONF="${BUILDDIR:-/workspace/${BUILDDIR_NAME}}/conf/auto.conf"
mkdir -p "$(dirname "$AUTO_CONF")"
grep -q '^DL_DIR'     "$AUTO_CONF" 2>/dev/null || echo 'DL_DIR ?= "/yocto-cache/downloads"'        >> "$AUTO_CONF"
grep -q '^SSTATE_DIR' "$AUTO_CONF" 2>/dev/null || echo 'SSTATE_DIR ?= "/yocto-cache/sstate-cache"' >> "$AUTO_CONF"

exec "$@"
```

- [ ] **Step 2: Write `docker/builder-bashrc.sh`**

```bash
# Appended to /etc/bash.bashrc in the builder image for a friendlier
# `make docker-shell`. Sourced by every interactive bash regardless of UID.
PS1='\[\033[01;32m\]tegra-builder\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ '
alias ls='ls --color=auto'
alias ll='ls -alF'
alias grep='grep --color=auto'
```

- [ ] **Step 3: Write `docker/Dockerfile.builder`**

```dockerfile
# Tegra Yocto builder image. Trimmed clone of the drone-os builder: just the
# Yocto host dependencies + the setup-env entrypoint. Run with
# --user $(id -u):$(id -g) so bind-mounted files are host-owned (no baked USER).
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        bc \
        build-essential \
        ca-certificates \
        chrpath \
        cpio \
        curl \
        debianutils \
        diffstat \
        file \
        gawk \
        gcc-multilib \
        git-core \
        git-lfs \
        gnupg \
        iproute2 \
        iputils-ping \
        libacl1 \
        liblz4-tool \
        libgnutls28-dev \
        libssl-dev \
        locales \
        lzop \
        net-tools \
        openssh-client \
        python3 \
        python3-git \
        python3-jinja2 \
        python3-pexpect \
        python3-pip \
        python3-subunit \
        rsync \
        socat \
        sudo \
        tar \
        texinfo \
        unzip \
        vim \
        wget \
        xz-utils \
        zstd \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

RUN locale-gen en_US.UTF-8 && update-locale LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
ENV LANG=en_US.UTF-8
ENV LC_ALL=en_US.UTF-8

# Yocto's setup-env uses `source`, so /bin/sh must be bash, not dash.
RUN rm /bin/sh && ln -s bash /bin/sh

# Some CDNs block the default Wget UA.
RUN printf 'user_agent = yocto-fetch (tegra-os)\n' >> /etc/wgetrc

# Trust all dirs so bitbake's git fetcher works across the --user mapping.
RUN git config --system --add safe.directory "*"

COPY builder-bashrc.sh /tmp/builder-bashrc.sh
RUN cat /tmp/builder-bashrc.sh >> /etc/bash.bashrc && rm /tmp/builder-bashrc.sh

COPY entrypoint.sh /entrypoint.sh
RUN chmod 755 /entrypoint.sh

WORKDIR /workspace
ENTRYPOINT ["/entrypoint.sh"]
CMD ["bash"]
```

- [ ] **Step 4: Append `docker-build` to the Makefile**

Insert after the `print-config` block (or anywhere among the targets):

```makefile
# --- Docker image ---
.PHONY: docker-build
docker-build: ## Build/refresh the $(DOCKER_IMAGE) builder image
	docker build -t $(DOCKER_IMAGE) -f $(TEGRA_OS)/docker/Dockerfile.builder $(TEGRA_OS)/docker
```

- [ ] **Step 5: Build the image (network; several minutes)**

Run: `cd /home/kyle/projects/yocto/tegra-os && make docker-build`
Expected: build completes; final line resembles `naming to docker.io/tegra/yocto-builder:24.04`.

- [ ] **Step 6: Verify the image exists and carries expected tools**

Run:
```bash
docker image inspect tegra/yocto-builder:24.04 >/dev/null && echo "image OK"
docker run --rm --entrypoint bash tegra/yocto-builder:24.04 -c \
  'readlink -f /bin/sh; gawk --version | head -1; python3 --version; git --version'
```
Expected: `image OK`; `/usr/bin/bash` (sh→bash); gawk/python3/git versions print without error.

- [ ] **Step 7: Commit**

```bash
cd /home/kyle/projects/yocto/tegra-os
git add docker/Dockerfile.builder docker/builder-bashrc.sh docker/entrypoint.sh Makefile
git commit -m "Add Docker builder image (Yocto host deps + setup-env entrypoint) and docker-build"
```

---

### Task 4: `docker-shell` + entrypoint integration (build env sources, caches wired)

**Files:**
- Modify: `/home/kyle/projects/yocto/tegra-os/Makefile` (append `DOCKER_RUN_BASE` plumbing + `docker-shell`)

**Interfaces:**
- Consumes: `OE4T_DIR`, `SHARED_DL_DIR`, `SHARED_SSTATE_DIR`, `MACHINE`, `DISTRO`, `BUILDDIR_NAME`, `HOST_UID`, `HOST_GID`, `DOCKER_IMAGE` (Task 1); `_check-oe4t` (Task 2); the image + entrypoint (Task 3).
- Produces: `DOCKER_RUN_BASE` (used by `dk-%` / `build` in Task 5), `SSH_MOUNT`, `DOCKER_TTY`; target `docker-shell`.

- [ ] **Step 1: Append the docker-run plumbing and `docker-shell`**

Insert after the `docker-build` block:

```makefile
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
```

- [ ] **Step 2: Verify the entrypoint sources the build env and bitbake is on PATH**

Run (one-shot, headless; first run parses base metadata — a minute or two):
```bash
cd /home/kyle/projects/yocto/tegra-os && make check-cache-dirs
docker run --rm \
  --user "$(id -u):$(id -g)" \
  --volume "$PWD/tegra-demo-distro:/workspace" \
  --volume "$HOME/yocto-cache/downloads:/yocto-cache/downloads" \
  --volume "$HOME/yocto-cache/sstate-cache:/yocto-cache/sstate-cache" \
  --volume /etc/passwd:/etc/passwd:ro --volume /etc/group:/etc/group:ro \
  --env MACHINE=p3768-0000-p3767-0000 --env DISTRO=tegrademo \
  --env BUILDDIR_NAME=build-p3768-0000-p3767-0000 \
  --env HOME=/workspace/.cache/home \
  tegra/yocto-builder:24.04 bash -c 'command -v bitbake && bitbake --version'
```
Expected: a path like `/workspace/layers/openembedded-core/bitbake/bin/bitbake` and a line like `BitBake Build Tool Core version <x.y.z>`. (This confirms `setup-env` sourced and put bitbake on PATH.)

- [ ] **Step 3: Verify the host caches were wired into `auto.conf`**

Run:
```bash
cat /home/kyle/projects/yocto/tegra-os/tegra-demo-distro/build-p3768-0000-p3767-0000/conf/auto.conf
```
Expected (order/quotes as written by the entrypoint):
```
DL_DIR ?= "/yocto-cache/downloads"
SSTATE_DIR ?= "/yocto-cache/sstate-cache"
```

- [ ] **Step 4: Verify local.conf got MACHINE/DISTRO from setup-env**

Run:
```bash
grep -E '^(MACHINE|DISTRO)' \
  /home/kyle/projects/yocto/tegra-os/tegra-demo-distro/build-p3768-0000-p3767-0000/conf/local.conf
```
Expected: lines setting `MACHINE ?= "p3768-0000-p3767-0000"` and `DISTRO ?= "tegrademo"`.

- [ ] **Step 5: Commit**

```bash
cd /home/kyle/projects/yocto/tegra-os
git add Makefile
git commit -m "Add docker-run plumbing + docker-shell; entrypoint sources setup-env and wires caches"
```

---

### Task 5: Build/flash targets, README, integration parse

**Files:**
- Modify: `/home/kyle/projects/yocto/tegra-os/Makefile` (append `dk-%`, `bb-%`, `build`, `flash`)
- Create: `/home/kyle/projects/yocto/tegra-os/README.md`

**Interfaces:**
- Consumes: `DOCKER_RUN_BASE`, `DOCKER_TTY`, `_check-oe4t`, `check-cache-dirs`, `BB_FLAGS`, `BB_TARGET`, `OE4T_DIR`, `BUILDDIR_NAME`, `MACHINE` (Tasks 1–4).
- Produces: targets `dk-%`, `bb-%`, `build`, `flash`; `DEPLOY_DIR` var; user-facing README.

- [ ] **Step 1: Append build, pattern, and flash targets**

Insert after the `docker-shell` block:

```makefile
# --- Build targets ---
dk-%: _check-oe4t check-cache-dirs
	$(DOCKER_RUN_BASE) $(DOCKER_TTY) $(DOCKER_IMAGE) bitbake $(BB_FLAGS) $*

bb-%:
	bitbake $(BB_FLAGS) $*

.PHONY: build
build: _check-oe4t ## Build $(BB_TARGET) in a one-shot container
	$(MAKE) dk-$(BB_TARGET)

# --- Flash (host-side; USB recovery; NVMe) ---
DEPLOY_DIR = $(OE4T_DIR)/$(BUILDDIR_NAME)/tmp/deploy/images/$(MACHINE)
.PHONY: flash
flash: ## Flash the Orin NX over USB recovery (runs doflash.sh on the HOST; needs sudo)
	@test -f "$(DEPLOY_DIR)/doflash.sh" || { \
	    echo "ERROR: $(DEPLOY_DIR)/doflash.sh not found. Build an image first (make build)." >&2; \
	    exit 1; }
	@echo "Board must be in RECOVERY mode with USB-C to host. Check: lsusb | grep -i nvidia"
	cd "$(DEPLOY_DIR)" && sudo ./doflash.sh
```

- [ ] **Step 2: Verify the build command assembles correctly (dry run, no build)**

Run: `cd /home/kyle/projects/yocto/tegra-os && make -n build`
Expected: the printed recipe shows `$(MAKE) dk-demo-image-base`, expanding to a `docker run ... tegra/yocto-builder:24.04 bitbake -k demo-image-base` command with the `/workspace` and `/yocto-cache/*` volume mounts and `--user`/`--env` flags. No build runs.

- [ ] **Step 3: Verify the flash guard fails cleanly before any image exists**

Run: `cd /home/kyle/projects/yocto/tegra-os && make flash; echo "rc=$?"`
Expected: `ERROR: .../doflash.sh not found. Build an image first (make build).` and `rc=2`. (No sudo prompt — the guard exits first.)

- [ ] **Step 4: Write `README.md`**

```markdown
# tegra-os — Dockerized OE4T tegra-demo-distro build (Orin NX 16GB / YAHBOOM)

Builds [`tegra-demo-distro`](https://github.com/OE4T/tegra-demo-distro) for a
**Jetson Orin NX 16GB** (`p3768-0000-p3767-0000`) on a YAHBOOM
devkit-compatible carrier, using Docker — no Yocto host deps on your machine,
only Docker. Modeled on the sibling `drone-os` build.

## Prerequisites
- Docker (your user in the `docker` group), git, GNU make on the host.
- Tens of GB free disk; a long first build.
- For flashing: an **M.2 NVMe SSD** installed on the carrier (Orin NX has no
  eMMC and no usable microSD — NVMe is the only practical rootfs target).

## Quick start
```bash
cd ~/projects/yocto/tegra-os
make init            # clone OE4T @ wrynose + submodules (one-time, network)
make docker-build    # build the builder image (one-time / on Dockerfile change)
make build           # bitbake demo-image-base in a container (long first build)
```

Run `make help` for all targets and `make print-config` for resolved settings.

## Configuration
Override any variable on the command line, e.g.:
```bash
make build BB_TARGET=demo-image-full     # full Sato + CUDA/OpenCV image
make print-config BRANCH=scarthgap       # see the fallback L4T R36.4 line
```
| Var | Default | Notes |
|-----|---------|-------|
| `BRANCH` | `wrynose` | OE4T branch (L4T R39.2 / JetPack 7.2). Fallback: `scarthgap` (L4T R36.4) — set it and re-`init` in a clean checkout. |
| `MACHINE` | `p3768-0000-p3767-0000` | Orin NX 16GB on p3768/devkit carrier |
| `DISTRO` | `tegrademo` | |
| `BB_TARGET` | `demo-image-base` | Also: `demo-image-egl`, `demo-image-weston`, `demo-image-sato`, `demo-image-full` |

Caches default to `$HOME/yocto-cache/{downloads,sstate-cache}` (override
`SHARED_DL_DIR` / `SHARED_SSTATE_DIR`).

## Flashing (NVMe, over USB recovery)
Flashing needs host USB + sudo, so it runs on the host, not in the container.
1. Install the M.2 NVMe SSD on the carrier.
2. Put the board in **recovery mode**: power off, hold the FORCE-RECOVERY (REC)
   button, apply power (or tap RESET while holding REC), then release.
3. Connect the carrier's USB-C (recovery) port to the host.
4. Confirm the host sees it: `lsusb | grep -i nvidia` should show the APX device.
5. Flash:
   ```bash
   make flash
   ```
   `doflash.sh` writes the QSPI bootloader on the module and the root
   filesystem onto the NVMe. When it finishes, the board boots from NVMe.

## Notes
- JetPack 7 (wrynose / L4T R39) on Orin NX is the newest line. If first boot
  misbehaves, switch to `BRANCH=scarthgap` and re-init in a clean checkout.
- The stock `p3768` machine is assumed to drive the YAHBOOM carrier's
  peripherals. If a specific peripheral misbehaves, a device-tree overlay is a
  follow-up — out of scope here.
```

- [ ] **Step 5: Integration check — parse the image recipe end-to-end (validates layers + MACHINE + distro)**

Run (parse-only, no compilation; first run pulls metadata and may take several minutes):
```bash
cd /home/kyle/projects/yocto/tegra-os && make dk-demo-image-base BB_FLAGS=-p
```
Expected: bitbake parses all recipes for `MACHINE=p3768-0000-p3767-0000` / `DISTRO=tegrademo` and exits `0` with a `Parsing of N .bb files complete` summary and no parse/ERROR lines. (This confirms the whole wiring — checkout, image, entrypoint, layers, machine, distro — without a full build.)

- [ ] **Step 6: Commit**

```bash
cd /home/kyle/projects/yocto/tegra-os
git add Makefile README.md
git commit -m "Add build/dk-/bb-/flash targets and README; integration parse passes"
```

---

## Notes for the implementer

- **Deviation from spec §6.3:** `docker-build` runs `docker build` directly from the top Makefile rather than a separate `docker/Makefile`. One fewer moving part; update the spec if a dedicated docker Makefile is later wanted.
- **`make build` is the real deliverable** the user runs (hours, tens of GB). The plan's automated checks stop at the parse-only integration test (Step 5 of Task 5) so verification stays bounded; running a full `demo-image-base` build to a flashable artifact is the post-plan acceptance step.
- **Network/size:** Tasks 2, 3, and Task 5 Step 5 hit the network and are not instant. Don't treat their runtime as a failure.
```
