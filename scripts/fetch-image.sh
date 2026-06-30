#!/usr/bin/env bash
#
# fetch-image.sh — pull the flashable tegraflash bundle from the build host
# onto this (local) machine and verify its integrity, placing it in the path
# `make flash` expects inside this checkout.
#
# Run this on the LOCAL machine (the one physically connected to the board).
# It does NOT build anything — it only transfers + verifies the prebuilt image.
#
# Usage:
#   scripts/fetch-image.sh [SSH_TARGET]
#
# Examples:
#   scripts/fetch-image.sh                 # uses defaults below
#   scripts/fetch-image.sh kyle@10.0.0.5   # build host by IP
#   MACHINE=p3768-0000-p3767-0000 IMAGE=demo-image-full scripts/fetch-image.sh kyle@build
#
# Overridable via environment:
#   SSH_TARGET    ssh target of the build box        (default: kyle@BLACK)
#   REMOTE_ROOT   tegra-os path on the build box,
#                 relative to the remote home dir    (default: projects/yocto/tegra-os)
#   MACHINE       Yocto MACHINE                       (default: p3768-0000-p3767-0000)
#   IMAGE         image recipe name                   (default: demo-image-base)
#
set -euo pipefail

SSH_TARGET="${1:-${SSH_TARGET:-kyle@BLACK}}"
REMOTE_ROOT="${REMOTE_ROOT:-projects/yocto/tegra-os}"
MACHINE="${MACHINE:-p3768-0000-p3767-0000}"
IMAGE="${IMAGE:-demo-image-base}"

# --- Resolve paths --------------------------------------------------------
# Local repo root = the parent of this script's directory, so the bundle lands
# exactly where the Makefile's DEPLOY_DIR points regardless of where we're run.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

REL="tegra-demo-distro/build-${MACHINE}/tmp/deploy/images/${MACHINE}"
BUNDLE="${IMAGE}-${MACHINE}.rootfs.tegraflash-tar.zst"

REMOTE_PATH="${REMOTE_ROOT}/${REL}/${BUNDLE}"   # relative to remote $HOME
LOCAL_DIR="${REPO_ROOT}/${REL}"
LOCAL_PATH="${LOCAL_DIR}/${BUNDLE}"

# --- Preflight ------------------------------------------------------------
for tool in ssh rsync sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: '$tool' not found on this host. Install it and retry." >&2; exit 1; }
done

echo ">> build host : ${SSH_TARGET}"
echo ">> remote file: ~/${REMOTE_PATH}"
echo ">> local file : ${LOCAL_PATH}"
echo

mkdir -p "$LOCAL_DIR"

# --- 1) Reference checksum, computed live on the build host ----------------
# (sha256sum follows the symlink to the real timestamped artifact by default.)
echo ">> [1/3] computing reference sha256 on ${SSH_TARGET} ..."
REMOTE_SUM="$(ssh "$SSH_TARGET" "sha256sum '${REMOTE_PATH}'" | awk '{print $1}')"
if [ -z "${REMOTE_SUM}" ]; then
    echo "ERROR: could not read the remote bundle at ~/${REMOTE_PATH}" >&2
    echo "       Check SSH_TARGET / REMOTE_ROOT / MACHINE / IMAGE, and that a build exists." >&2
    exit 1
fi
echo "   remote sha256: ${REMOTE_SUM}"
echo

# --- 2) Transfer (resumable; -L turns the symlink into a real file) --------
echo ">> [2/3] rsync (resumable) ..."
rsync -aLP "${SSH_TARGET}:${REMOTE_PATH}" "${LOCAL_DIR}/"
echo

# --- 3) Verify ------------------------------------------------------------
echo ">> [3/3] verifying local sha256 ..."
LOCAL_SUM="$(sha256sum "$LOCAL_PATH" | awk '{print $1}')"
echo "   local  sha256: ${LOCAL_SUM}"
echo

if [ "${REMOTE_SUM}" = "${LOCAL_SUM}" ]; then
    echo "✅ MATCH — transfer verified."
    echo
    echo "Ready to flash (board in recovery, USB-OTG to this host):"
    echo "    cd '${REPO_ROOT}'"
    echo "    lsusb -d 0955:        # confirm the NVIDIA APX device is present"
    echo "    make flash            # first bringup (QSPI + NVMe); later: make flash-external"
else
    echo "❌ MISMATCH — the local copy is corrupt. Re-run this script (rsync resumes)." >&2
    echo "   Do NOT flash a mismatched image." >&2
    exit 1
fi
