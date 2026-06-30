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
