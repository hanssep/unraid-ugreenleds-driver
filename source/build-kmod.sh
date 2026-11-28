#!/bin/bash
# Build the led-ugreen kernel module package for one Unraid kernel.
# Usage: build-kmod.sh <Unraid kernel source dir> <output dir>
# The source dir (usr/src/linux-<release> from bzmodules) holds Unraid's config,
# patches and changed drivers. Approach as in RogerSik/unraid-ugreenleds-driver (MIT).
set -euo pipefail

UNRAID_SRC="$(cd "$1" && pwd)"
mkdir -p "$2"
OUT_DIR="$(cd "$2" && pwd)"
WORK_DIR="$(mktemp -d)"
PACKAGE="ugreen_leds"
DRIVER_REPO="https://github.com/miskcoo/ugreen_leds_controller"
# Reviewed commit. The module is loaded into the kernel, so never build a moving branch.
DRIVER_REF="f0fcd8192abdd92244aba9f6f0d10572f5561380"

KREL="$(basename "$UNRAID_SRC" | sed 's/^linux-//')"
KVER="${KREL%%-*}"
echo "Building ${PACKAGE} for kernel ${KREL}"

# vanilla kernel, checked against kernel.org's checksum list
cd "$WORK_DIR"
KERNEL_BASE="https://cdn.kernel.org/pub/linux/kernel/v${KVER%%.*}.x"
TARBALL="linux-${KVER}.tar.xz"
curl -sSfL -O "${KERNEL_BASE}/${TARBALL}"
curl -sSfL "${KERNEL_BASE}/sha256sums.asc" | grep "  ${TARBALL}\$" | sha256sum -c -
tar -xJf "$TARBALL"

# plus Unraid's drivers, patches and config
cd "linux-${KVER}"
cp -r "$UNRAID_SRC/drivers/." drivers/
for patch_file in "$UNRAID_SRC"/*.patch; do
  patch -p1 -s <"$patch_file"
done
cp "$UNRAID_SRC/config" .config
make -s olddefconfig
# Without Module.symvers the module only loads when symbol versioning is off.
if grep -q '^CONFIG_MODVERSIONS=y' .config; then
  echo "CONFIG_MODVERSIONS is on; this build method cannot produce a loadable module" >&2
  exit 1
fi
make -s -j"$(nproc)" modules_prepare
if [ "$(make -s kernelrelease)" != "$KREL" ]; then
  echo "kernelrelease $(make -s kernelrelease) does not match ${KREL}" >&2
  exit 1
fi

# driver module
cd "$WORK_DIR"
git clone -q "$DRIVER_REPO" driver
git -C driver checkout -q "$DRIVER_REF"
DRIVER_VERSION="$(git -C driver log -1 --format=%cs | sed 's/-//g')"
make -s -C "$WORK_DIR/linux-${KVER}" M="$WORK_DIR/driver/kmod" KBUILD_MODPOST_WARN=1 modules
if ! modinfo -F vermagic "$WORK_DIR/driver/kmod/led-ugreen.ko" | grep -q "^${KREL} "; then
  echo "vermagic does not match ${KREL}" >&2
  exit 1
fi

# Slackware package
PKG_DIR="$WORK_DIR/pkg"
mkdir -p "$PKG_DIR/lib/modules/${KREL}/extra" "$PKG_DIR/install"
cp "$WORK_DIR/driver/kmod/led-ugreen.ko" "$PKG_DIR/lib/modules/${KREL}/extra/"
xz --check=crc32 --lzma2 "$PKG_DIR/lib/modules/${KREL}/extra/led-ugreen.ko"
cat >"$PKG_DIR/install/slack-desc" <<EOF
       |-----handy-ruler------------------------------------------------------|
${PACKAGE}: ${PACKAGE} Package contents:
${PACKAGE}:
${PACKAGE}: Source: ${DRIVER_REPO}
${PACKAGE}: Commit: ${DRIVER_REF}
${PACKAGE}:
${PACKAGE}: Custom ${PACKAGE} package for Unraid Kernel v${KVER}
${PACKAGE}:
EOF
find "$PKG_DIR" -type d -exec chmod 755 {} +
find "$PKG_DIR" -type f -exec chmod 644 {} +
PKG_NAME="${PACKAGE}-${DRIVER_VERSION}-${KREL}-1.txz"
tar --owner=0 --group=0 --sort=name --xform='sx^\./\(.\)x\1x' -C "$PKG_DIR" -cJf "$OUT_DIR/$PKG_NAME" .
md5sum "$OUT_DIR/$PKG_NAME" | awk '{print $1}' >"$OUT_DIR/$PKG_NAME.md5"
echo "$OUT_DIR/$PKG_NAME"
