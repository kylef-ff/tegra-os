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

## Flashing from a separate host (build on one machine, flash on another)
If you build on a headless/remote box but flash from a local machine wired to
the board, you only need the one `*.tegraflash-tar.zst` bundle (it's
self-contained). On the **local** machine, clone this repo, then:

```bash
make fetch BUILD_HOST=kyle@<build-host>     # wrapper around scripts/fetch-image.sh
# or call the script directly:
scripts/fetch-image.sh kyle@<build-host>
```

That rsyncs the bundle from the build host into the path `make flash` expects
and verifies its sha256 (computed live on the build host, so it works for any
rebuild). `make fetch` passes the current `MACHINE` / `BB_TARGET` through; with
the script directly, override `MACHINE` / `IMAGE` via env if needed. Then run
`make flash` as below. The local host must be **native Linux x86_64 with USB**
(the initrd-flash USB phase is unreliable under WSL/macOS/VMs).

## Flashing (NVMe, over USB recovery)
Flashing needs host USB + sudo, so it runs on the host, not in the container.
On L4T R36+/R39 (wrynose), the build emits a self-contained
`*.tegraflash-tar.zst` bundle whose entrypoint is `initrd-flash` (the older
loose `doflash.sh` is gone). `make flash` extracts the bundle and runs
`initrd-flash` from inside it — no args means it writes the QSPI boot firmware
**and** the external NVMe rootfs, which is exactly the Orin NX (no-eMMC) path.

1. Install the M.2 NVMe SSD on the carrier.
2. Put the board in **recovery mode**: power off, hold the FORCE-RECOVERY (REC)
   button, apply power (or tap RESET while holding REC), then release.
3. Connect the carrier's USB-OTG (recovery) port to the host.
4. Confirm the host sees it: `lsusb -d 0955:` should list the NVIDIA APX device
   (`0955` is NVIDIA's USB vendor ID; per the OE4T flashing docs).
5. Flash:
   ```bash
   make flash
   ```
   This runs `make flash-prepare` (extract the bundle to
   `…/deploy/images/<machine>/flash-bundle/`) then `sudo ./initrd-flash`, which
   boots an initrd ramdisk on the target to write QSPI + the NVMe rootfs. When
   it finishes, the board boots from NVMe.

### Full flash vs. rootfs-only
`make flash` rewrites the **QSPI boot firmware** *and* the NVMe rootfs every
time. That's required for the **first** flash of a module and whenever the boot
firmware changes (L4T/branch bump, BSP or device-tree changes) — but it's
wasteful (and carries a small QSPI brick-on-interrupt risk) for routine
iteration.

For the dev loop, once the bootloader is already flashed, use:
```bash
make flash-external      # initrd-flash --external-only: writes only the NVMe rootfs
```
This skips QSPI entirely and is faster. Rule of thumb: **`make flash` once**,
then **`make flash-external`** for subsequent rootfs rebuilds (unless boot
firmware changed).

`make flash-prepare` alone just extracts the bundle (no hardware needed).
Other `initrd-flash` options (run from `flash-bundle/`): `--qspi-only`
(boot firmware only), `--erase-nvme`.

## Notes
- JetPack 7 (wrynose / L4T R39) on Orin NX is the newest line. If first boot
  misbehaves, switch to `BRANCH=scarthgap` and re-init in a clean checkout.
- The stock `p3768` machine is assumed to drive the YAHBOOM carrier's
  peripherals. If a specific peripheral misbehaves, a device-tree overlay is a
  follow-up — out of scope here.
