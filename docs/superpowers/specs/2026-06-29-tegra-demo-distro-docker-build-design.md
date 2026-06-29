# tegra-os — Dockerized build for OE4T tegra-demo-distro (Orin NX 16GB / YAHBOOM)

**Date:** 2026-06-29
**Status:** Approved design (pending user spec review)
**Author:** Kyle Fitzpatrick (with Claude)

## 1. Goal

Build the OE4T [`tegra-demo-distro`](https://github.com/OE4T/tegra-demo-distro)
for a **Jetson Orin NX 16GB** on a **YAHBOOM carrier board**, using a
Docker-driven workflow modeled on the existing `~/projects/yocto/drone-os`
build (a Makefile fronting `docker run`, host UID/GID mapping, bind-mounted
workspace + shared caches, an entrypoint that sources the build env).

This produces a reproducible, host-agnostic Yocto build that does not require
installing Yocto host dependencies on the developer's machine — only Docker.

## 2. Target hardware

| Item | Value |
|------|-------|
| Module | NVIDIA Jetson Orin NX 16GB (`p3767-0000`) |
| Carrier | YAHBOOM Orin NX carrier — mirrors NVIDIA `p3768` devkit (45×69.6 mm, same pin layout/thermal); flash via the standard module/devkit path |
| Yocto MACHINE | `p3768-0000-p3767-0000` (exists on the chosen branch; includes `orin-nx.inc` + `devkit-wifi.inc`) |
| Boot media | **NVMe SSD (M.2 Key-M)** — user will purchase and install. Orin NX has no eMMC and no usable microSD (SD slot works only with Orin *Nano* modules), so NVMe is the only practical rootfs target. |

## 3. Key difference from drone-os

drone-os uses Google's `repo` + a manifest, with the Makefile/docker symlinked
into the workspace root by manifest `<linkfile>` directives. **tegra-demo-distro
uses git submodules + a `setup-env` script instead.** Therefore:

- No `repo init` / `repo sync` / manifest. Bootstrap is `git clone` +
  `git submodule update --init`.
- The container entrypoint sources tegra's **`setup-env`** (which writes
  `MACHINE`/`DISTRO` into `conf/local.conf` and sources the OE build env),
  not poky's `oe-init-build-env` directly.
- The scaffold (Makefile, docker/) cannot be injected via a manifest, so it
  lives in a **separate wrapper repo** alongside the OE4T checkout.

What *is* replicated from drone-os: the Docker build wrapper pattern —
`DOCKER_RUN_BASE` plumbing (`--user $(id -u):$(id -g)`, `/etc/passwd` +
`/etc/group` read-only mounts, `HOME` redirected to a workspace-relative
writable path, conditional TTY, `BB_FLAGS`), shared-cache bind-mounts, and
`umask 0002`.

## 4. Build configuration (locked decisions)

| Variable | Default | Notes |
|----------|---------|-------|
| `BRANCH` | `wrynose` | OE4T branch. wrynose = **L4T R39.2 / JetPack 7.2** (newest, Thor-era line). Single variable so dropping to the proven `scarthgap` line (L4T R36.4 / JetPack 6.2) is one change + a clean re-`init`. |
| `MACHINE` | `p3768-0000-p3767-0000` | Orin NX 16GB on p3768/devkit-compatible carrier |
| `DISTRO` | `tegrademo` | tegra-demo-distro distro |
| `BB_TARGET` | `demo-image-base` | Minimal console image — fast first build to validate toolchain + flash path before committing to `demo-image-full`. Overridable. |
| `SHARED_DL_DIR` | `$(HOME)/yocto-cache/downloads` | Home-based; no root/group setup |
| `SHARED_SSTATE_DIR` | `$(HOME)/yocto-cache/sstate-cache` | Home-based |
| `DOCKER_IMAGE` | `tegra/yocto-builder:24.04` | Built by `make docker-build` |

Image target options for later: `demo-image-base`, `demo-image-egl`,
`demo-image-weston`, `demo-image-sato`, `demo-image-full` (Sato + CUDA/OpenCV +
multimedia samples + nvidia-container).

**JetPack 7 caveat:** wrynose/L4T R39 on Orin NX is the bleeding-edge line. If
first boot misbehaves, set `BRANCH=scarthgap` and re-init in a clean checkout
for the proven R36.4 path — no other changes.

## 5. Directory layout

```
~/projects/yocto/tegra-os/                  ← NEW wrapper git repo (scaffold)
├── .gitignore                              (ignores tegra-demo-distro/, yocto-cache)
├── Makefile                                ← trimmed drone-os clone
├── README.md
├── docs/superpowers/specs/                 ← this spec
├── docker/
│   ├── Dockerfile.builder
│   ├── Makefile                            (builds the image)
│   ├── entrypoint.sh
│   └── builder-bashrc.sh
└── tegra-demo-distro/                      ← OE4T checkout (gitignored)
    ├── setup-env                           (upstream)
    ├── layers/                             (upstream submodules)
    └── build-p3768-0000-p3767-0000/        (created by first build)
```

The OE4T checkout (`tegra-demo-distro/`) is bind-mounted as `/workspace`.
The Makefile and `docker/` build context live in the wrapper repo, outside the
bind-mount (the docker build context is `tegra-os/docker`, independent of the
workspace mount).

## 6. Components

### 6.1 Docker builder image (`docker/Dockerfile.builder`)

A **trimmed** version of drone-os's builder:

- `FROM ubuntu:24.04`; the same Yocto host-dependency apt set (build-essential,
  chrpath, cpio, diffstat, gawk, git, lz4/lzop/zstd, python3 + pexpect,
  texinfo, wget, xz, locales, etc.).
- `/bin/sh` → bash (oe-init-build-env uses `source`).
- `locale-gen en_US.UTF-8`; `LANG`/`LC_ALL`.
- `git config --system --add safe.directory "*"`.
- Project wget User-Agent in `/etc/wgetrc`.
- `builder-bashrc.sh` appended to `/etc/bash.bashrc` for prompt/aliases.
- `entrypoint.sh` as `ENTRYPOINT`; `WORKDIR /workspace`; no baked `USER`.

**Dropped** vs drone-os (full-mirror only): the `repo` tool, actionlint,
shellcheck, the Python style venv (black/isort/flake8/oelint), and all
CI-runner/test-runner Dockerfiles.

### 6.2 Entrypoint (`docker/entrypoint.sh`)

```sh
set -e
umask 0002
cd /workspace
[ -f setup-env ] || { echo "setup-env not found — is tegra-demo-distro cloned?" >&2; exit 1; }
mkdir -p "${HOME:-/workspace/.cache/home}"
BUILDDIR="build-${MACHINE}"
. ./setup-env --machine "$MACHINE" --distro "$DISTRO" "$BUILDDIR" >/dev/null
# Point downloads/sstate at the bind-mounted host caches WITHOUT fighting
# setup-env's local.conf templating: write them into conf/auto.conf, which
# bitbake auto-reads and which survives setup-env re-runs.
AUTO="${BUILDDIR}/conf/auto.conf"
grep -q '^DL_DIR' "$AUTO" 2>/dev/null     || echo 'DL_DIR ?= "/yocto-cache/downloads"' >> "$AUTO"
grep -q '^SSTATE_DIR' "$AUTO" 2>/dev/null || echo 'SSTATE_DIR ?= "/yocto-cache/sstate-cache"' >> "$AUTO"
exec "$@"
```

(Exact `setup-env` flag syntax to be confirmed against the wrynose branch
during implementation; the build-dir may be positional or `--builddir`.)

### 6.3 Makefile (`Makefile`)

Trimmed-core target set:

| Target | Action |
|--------|--------|
| `make init` | Clone `tegra-demo-distro` @ `$(BRANCH)` into `tegra-demo-distro/` + `git submodule update --init` (idempotent: skip clone if present) |
| `make docker-build` | Build/refresh `$(DOCKER_IMAGE)` via `docker/Makefile` |
| `make docker-shell` | Interactive bash in the builder, build env pre-sourced |
| `make build` | `bitbake $(BB_TARGET)` in a one-shot container (= `dk-$(BB_TARGET)`) |
| `make dk-<target>` | Pattern: `bitbake $(BB_FLAGS) <target>` in a one-shot container |
| `make bb-<target>` | Pattern: `bitbake $(BB_FLAGS) <target>` directly (inside `docker-shell`) |
| `make flash` | Run `doflash.sh` **on the host** (USB recovery; not in container) — see 6.4 |
| `make check-cache-dirs` | Create `$(SHARED_DL_DIR)`/`$(SHARED_SSTATE_DIR)` if missing |
| `make print-config` | Dump resolved variables |
| `make help` | List targets (awk over `## ` comments, like drone-os) |

`DOCKER_RUN_BASE` mirrors drone-os: `--rm`, `--user $(HOST_UID):$(HOST_GID)`,
`--volume $(OE4T_DIR):/workspace`, cache volumes to `/yocto-cache/*`,
`/etc/passwd` + `/etc/group` read-only, `--env MACHINE/DISTRO`,
`--env HOME=/workspace/.cache/home`, conditional `--tty --interactive`.
No `yocto` group / `--group-add` (home-based caches, single user). Optional
`~/.ssh` read-only mount retained for private git fetches.

### 6.4 Flashing (`make flash`)

The Orin NX flashes over **USB recovery mode**, which needs host USB access +
sudo — **not** possible from the build container. `make flash` therefore runs
on the host:

```
sudo $(OE4T_DIR)/build-$(MACHINE)/tmp/deploy/images/$(MACHINE)/doflash.sh
```

README documents: install the M.2 NVMe SSD; put the YAHBOOM board in recovery
mode (hold REC/FORCE-RECOVERY, apply power / press reset); connect USB-C to the
host; verify `lsusb | grep -i nvidia` shows the APX device; then `make flash`.
`doflash.sh` writes the QSPI bootloader on the module + the rootfs onto the NVMe.

## 7. Build & flash flow (developer journey)

```
cd ~/projects/yocto/tegra-os
make init            # clone OE4T @ wrynose + submodules  (network, one-time)
make docker-build    # build the builder image            (one-time / on Dockerfile change)
make build           # bitbake demo-image-base in container (long first build; warms caches)
# ... install NVMe SSD, put board in recovery mode, USB-C to host ...
make flash           # doflash.sh on host → NVMe
# boot the Orin NX; iterate (later: BB_TARGET=demo-image-full)
```

## 8. Out of scope (YAGNI)

- CI runner, OEQA test runners, QEMU (not meaningful for Tegra GPU), SDK,
  lint/format — all drone-os full-mirror features, intentionally dropped.
- Custom device-tree / YAHBOOM-specific DTB overlays. The stock `p3768`
  machine is expected to boot and drive peripherals; if a specific peripheral
  (fan, a CSI connector, the WiFi module) misbehaves, a DTB overlay is a
  follow-up, not part of initial bring-up.
- SD-card / USB-mass-storage boot paths (NVMe only).
- Multi-user shared `/var/cache/yocto` group cache (home-based only).

## 9. Risks / open items

1. **JetPack 7 on Orin NX** (wrynose / L4T R39.2) is bleeding edge — fallback is
   `BRANCH=scarthgap`. (Documented; one-variable switch.)
2. **`setup-env` flag syntax** must be confirmed against the wrynose branch
   during implementation (build-dir positional vs `--builddir`; whether
   `--distro` is the right flag name).
3. **Disk + time:** a full Yocto Tegra build needs tens of GB and a long first
   build; `demo-image-base` keeps the first pass small.
4. **YAHBOOM carrier peripheral parity** with stock `p3768` is assumed from
   YAHBOOM's "devkit-compatible" claim; unverified per-peripheral.
