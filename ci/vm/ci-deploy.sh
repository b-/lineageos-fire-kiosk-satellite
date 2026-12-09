#!/usr/bin/env bash
# Komodo on_pull hook (lineage-ford-deploy). Runs on VM 140 via Periphery.
# The tablet is on Wi-Fi adb and TWRP has no network adb, so we queue an
# OpenRecoveryScript: TWRP backs up, flashes, wipes caches and reboots by itself.
set -euo pipefail

OUT_DIR="${LINEAGE_OUT_DIR:-/home/ubuntu/ford-kiosk-satellite/workspace/lineage-18.1/out/target/product/ford}"
TABLET="${LINEAGE_TABLET:-192.168.1.19:5555}"
BACKUP="${LINEAGE_TWRP_BACKUP:-true}"     # boot+system backup (data skipped: small eMMC)
REMOTE_DIR="/sdcard/lineage-ci"
BOOT_TIMEOUT_S=900

adb_() { adb -s "${TABLET}" "${@}"; }

zip="$(ls -1t "${OUT_DIR}"/lineage-18.1-*-UNOFFICIAL-ford.zip 2>/dev/null | head -n 1)"
[[ -n "${zip}" ]] || { echo "❌ no zip in ${OUT_DIR}"; exit 1; }
name="$(basename "${zip}")"
echo "📦 ${name}"

adb connect "${TABLET}" >/dev/null
[[ "$(adb_ get-state 2>/dev/null)" == "device" ]] || { echo "❌ tablet not reachable at ${TABLET}"; exit 1; }
[[ "$(adb_ shell id -u | tr -d '\r')" == "0" ]] || { echo "❌ adbd isn't root; can't write the recovery script"; exit 1; }

old_ver="$(adb_ shell getprop ro.lineage.version | tr -d '\r')"
echo "📱 currently ${old_ver}"

adb_ shell mkdir -p "${REMOTE_DIR}"
adb_ push "${zip}" "${REMOTE_DIR}/${name}"

{
  [[ "${BACKUP}" == "true" ]] && echo "backup SB ci-$(date +%Y%m%d-%H%M%S)"
  echo "install ${REMOTE_DIR}/${name}"
  echo "wipe cache"
  echo "wipe dalvik"
} > /tmp/openrecoveryscript
adb_ push /tmp/openrecoveryscript /cache/recovery/openrecoveryscript
rm -f /tmp/openrecoveryscript

echo "🔁 rebooting to TWRP (it runs the script, then reboots)"
adb_ reboot recovery || true
adb disconnect "${TABLET}" >/dev/null || true

# Wait for Android + Wi-Fi adb to come back.
deadline=$(( $(date +%s) + BOOT_TIMEOUT_S ))
sleep 60
while (( $(date +%s) < deadline )); do
  adb connect "${TABLET}" >/dev/null 2>&1 || true
  if [[ "$(adb_ shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == "1" ]]; then
    new_ver="$(adb_ shell getprop ro.lineage.version | tr -d '\r')"
    adb_ shell rm -f "${REMOTE_DIR}/${name}" || true
    echo "✅ booted ${new_ver}"
    [[ "${new_ver}" != "${old_ver}" ]] || echo "⚠️ version string unchanged (same-day rebuild?)"
    exit 0
  fi
  sleep 15
done
echo "❌ tablet didn't come back within ${BOOT_TIMEOUT_S}s; it may be sitting in TWRP and need a hand 🫶"
exit 1
