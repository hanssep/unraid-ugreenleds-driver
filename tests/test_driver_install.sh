#!/bin/bash
# Tests for the kernel module download in ugreenleds-driver.plg.
# The functions are taken from the .plg itself; network and package tools are replaced
# by shell functions, and all files live in a temporary directory.
# Needs: bash, xmllint, jq, md5sum. Run: bash tests/test_driver_install.sh

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLG="${ROOT}/ugreenleds-driver.plg"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
FAILURES=0

resolved="$(xmllint --noent "${PLG}")" || exit 1
printf '%s\n' "${resolved}" |
  awk '/^# --- driver functions begin/{f=1} f{print} /^# --- driver functions end/{f=0}' |
  sed 's/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g; s#/sbin/##g' >"${TMP}/functions.sh"
grep -q '^get_driver()' "${TMP}/functions.sh" || { echo "FAIL: driver functions not found in the .plg"; exit 1; }
source "${TMP}/functions.sh"

DRIVER_REPO="$(printf '%s\n' "${resolved}" | sed -n 's/^DRIVER_REPO="\(.*\)"$/\1/p')"
KERNEL_V="9.9.9-Unraid"
PACKAGE="ugreen_leds"
MODULE="ugreen_leds-20260101-${KERNEL_V}-1.txz"

# --- fakes ---------------------------------------------------------------------
# PUBLISHED=1: there is a release for this kernel. CORRUPT=1: wrong checksum.
wget() {
  local out="" url=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -O) out="$2"; shift ;;
      -qO-) out="-" ;;
      -T) shift ;;
      -*) ;;
      *) url="$1" ;;
    esac
    shift
  done
  echo "${url}" >>"${TMP}/requests"
  [ "${PUBLISHED}" = 1 ] || return 8
  case "${url}" in
    *api.github.com*) printf '{"assets":[{"name":"%s"},{"name":"%s.md5"}]}' "${MODULE}" "${MODULE}" ;;
    *.md5) if [ "${CORRUPT}" = 1 ]; then echo 0000 >"${out}"; else echo "module" | md5sum | awk '{print $1}' >"${out}"; fi ;;
    *) echo "module" >"${out}" ;;
  esac
}
installpkg() { echo "$1" >>"${TMP}/installed"; }
depmod() { :; }
modinfo() { [ -s "${TMP}/installed" ]; }

# --- helpers -------------------------------------------------------------------
# A flash drive with settings and the module of an older kernel
setup() {
  FLASH="${TMP}/flash"
  rm -rf "${FLASH}" "${TMP}/requests" "${TMP}/installed"
  PACKAGES_DIR="${FLASH}/packages"
  DRIVER_DIR="${PACKAGES_DIR}/${KERNEL_V%%-*}"
  mkdir -p "${PACKAGES_DIR}/1.1.1"
  echo 'BRIGHTNESS_NIGHT="50"' >"${FLASH}/settings.cfg"
  echo old >"${PACKAGES_DIR}/1.1.1/ugreen_leds-old.txz"
  touch "${TMP}/requests"
  PUBLISHED=0
  CORRUPT=0
}
check() { # description command...
  local what="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "ok   - ${what}"; else echo "FAIL - ${what}"; FAILURES=$((FAILURES + 1)); fi
}
no_module_saved() { [ -z "$(ls "${DRIVER_DIR}")" ]; }
older_kept() { [ -f "${PACKAGES_DIR}/1.1.1/ugreen_leds-old.txz" ]; }
settings_kept() { grep -q BRIGHTNESS_NIGHT "${FLASH}/settings.cfg"; }
only_own_repo() { ! grep -v "/hanssep/unraid-ugreenleds-driver/" "${TMP}/requests"; }

# --- tests ---------------------------------------------------------------------
setup; PUBLISHED=1
ensure_driver >/dev/null; rc=$?
check "release exists: succeeds" [ "${rc}" = 0 ]
check "release exists: saves and installs the module" grep -q "${MODULE}" "${TMP}/installed"
check "release exists: asks only this repository" only_own_repo
check "after success the older kernel's module is removed" [ ! -e "${PACKAGES_DIR}/1.1.1" ]

setup
ensure_driver >/dev/null; rc=$?
check "no release: reports failure" [ "${rc}" != 0 ]
check "no release: asks only this repository" only_own_repo
check "no release: makes one request, tries nothing else" [ "$(wc -l <"${TMP}/requests")" -eq 1 ]
check "no release: keeps the settings" settings_kept
check "no release: keeps the older module" older_kept
check "no release: installs nothing" [ ! -e "${TMP}/installed" ]

setup; PUBLISHED=1; CORRUPT=1
ensure_driver >/dev/null; rc=$?
check "bad checksum: reports failure" [ "${rc}" != 0 ]
check "bad checksum: saves nothing" no_module_saved
check "bad checksum: keeps the settings" settings_kept
check "bad checksum: keeps the older module" older_kept

setup; mkdir -p "${DRIVER_DIR}"; echo local >"${DRIVER_DIR}/${MODULE}"
ensure_driver >/dev/null; rc=$?
check "module already on the flash drive: succeeds" [ "${rc}" = 0 ]
check "module already on the flash drive: no network requests" [ ! -s "${TMP}/requests" ]

# The plugin folder may only be removed when the plugin is uninstalled.
install_part="$(printf '%s\n' "${resolved}" | awk '/Method="remove"/{exit} {print}')"
removes_plugin_dir() { printf '%s\n' "${install_part}" | grep -qE 'rm -rf +/boot/config/plugins/ugreenleds-driver( |;|$)'; }
check "install never removes the plugin folder" eval '! removes_plugin_dir'

echo
if [ "${FAILURES}" = 0 ]; then echo "All tests passed"; else echo "${FAILURES} test(s) failed"; exit 1; fi
