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
