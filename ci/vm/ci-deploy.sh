#!/usr/bin/env bash
# Komodo on_pull hook (lineage-ford-deploy). Runs on VM 140 via Periphery.
# The tablet is on Wi-Fi adb and TWRP has no network adb, so we queue an
# OpenRecoveryScript: TWRP backs up, flashes, wipes caches and reboots by itself.
#
# Notes for this kiosk build:
# - /sdcard is a tmpfs in Android here, so the zip goes to /data/media/0 (persistent;
#   TWRP sees it as /sdcard too). adbd is root, so we can write there.
# - TWRP 3.2.3 waits at its menu after a script unless the script ends with `reboot`.
set -euo pipefail

OUT_DIR="${LINEAGE_OUT_DIR:-/home/ubuntu/ford-kiosk-satellite/workspace/lineage-18.1/out/target/product/ford}"
# The tablet's address moves (DHCP). find_tablet tries LINEAGE_TABLET, the last
# address that worked, then .25 and .19, then sweeps the LAN for the tablet's
# Wi-Fi MAC. A host only counts if its ro.serialno is the tablet's, so another
# adb device on the LAN is never flashed. The sweep connects only to the MAC
# match, so other devices never get an adb authorization prompt.
TABLET=""
TABLET_SERIAL="${LINEAGE_TABLET_SERIAL:-G000H40454270FC4}"
TABLET_MAC="${LINEAGE_TABLET_MAC:-84:d6:d0:65:80:9e}"
TABLET_KNOWN="${LINEAGE_TABLET_KNOWN:-192.168.1.25:5555 192.168.1.19:5555}"
TABLET_CACHE="${LINEAGE_TABLET_CACHE:-/home/ubuntu/.config/lineage-ci/tablet}"
LAN_PREFIX="${LINEAGE_LAN_PREFIX:-192.168.1}"
BACKUP="${LINEAGE_TWRP_BACKUP:-true}"     # boot+system backup (data skipped: small eMMC)
REMOTE_DIR="/data/media/0/lineage-ci"
BACKUP_GLOB="/data/media/0/TWRP/BACKUPS/*/ci-*"   # only CI-made backups; keep the newest
BOOT_TIMEOUT_S=900
# Optional machine-local steps run after the tablet is up (not part of this repo).
HOOK_DIR="${LINEAGE_POST_DEPLOY_DIR:-/home/ubuntu/.config/lineage-ci/post-deploy.d}"

adb_() { adb -s "${TABLET}" "${@}"; }
sh_()  { adb_ shell "${@}" | tr -d '\r'; }

# True if addr (ip:port) is the tablet, booted far enough for adb shell.
is_tablet() {
  local addr="${1}"
  timeout 10 adb connect "${addr}" >/dev/null 2>&1 || true
  if [[ "$(timeout 10 adb -s "${addr}" get-state 2>/dev/null)" == "device" &&
        "$(timeout 10 adb -s "${addr}" shell getprop ro.serialno 2>/dev/null | tr -d '\r')" == "${TABLET_SERIAL}" ]]; then
    return 0
  fi
  adb disconnect "${addr}" >/dev/null 2>&1 || true
  return 1
}

# Sets TABLET to the tablet's ip:port and caches it. Quiet with -q.
find_tablet() {
  local quiet="${1:-}" c ip seen=" "
  local cached=""; [[ -r "${TABLET_CACHE}" ]] && cached="$(cat "${TABLET_CACHE}")"
  for c in ${LINEAGE_TABLET:-} ${cached} ${TABLET_KNOWN}; do
    [[ "${seen}" == *" ${c} "* ]] && continue; seen+="${c} "
    [[ -z "${quiet}" ]] && echo "🔎 trying ${c}"
    if is_tablet "${c}"; then TABLET="${c}"; break; fi
  done
  if [[ -z "${TABLET}" ]]; then
    [[ -z "${quiet}" ]] && echo "🔎 sweeping ${LAN_PREFIX}.0/24 for ${TABLET_MAC}"
    for i in $(seq 1 254); do nc -z -w1 "${LAN_PREFIX}.${i}" 5555 >/dev/null 2>&1 & done; wait
    ip="$(ip neigh | awk -v m="${TABLET_MAC,,}" 'tolower($5) == m {print $1; exit}')"
    if [[ -n "${ip}" ]] && is_tablet "${ip}:5555"; then TABLET="${ip}:5555"; fi
  fi
  [[ -n "${TABLET}" ]] || return 1
  mkdir -p "$(dirname "${TABLET_CACHE}")" && echo "${TABLET}" > "${TABLET_CACHE}" || true
  [[ -z "${quiet}" ]] && echo "📍 tablet at ${TABLET}"
  return 0
}

run_hooks() {
  [[ -d "${HOOK_DIR}" ]] || return 0
  local h
  for h in "${HOOK_DIR}"/*; do
    [[ -f "${h}" && -x "${h}" ]] || continue
    echo "🪝 $(basename "${h}")"
    LINEAGE_TABLET="${TABLET}" "${h}" || { echo "❌ hook $(basename "${h}") failed"; return 1; }
  done
}

# The dated zips in out/ are often hard links to the same newest build, so pick
# the newest *name* (dates sort lexically), not the newest mtime.
zip="$(ls -1 "${OUT_DIR}"/lineage-18.1-*-UNOFFICIAL-ford.zip 2>/dev/null | sort | tail -n 1)"
[[ -n "${zip}" ]] || { echo "❌ no zip in ${OUT_DIR}"; exit 1; }
name="$(basename "${zip}")"
size="$(stat -c %s "${zip}")"
# Build timestamp from the OTA metadata, to prove afterwards that this build booted.
want_ts="$(unzip -p "${zip}" META-INF/com/android/metadata 2>/dev/null | sed -n 's/^post-timestamp=//p')"
echo "📦 ${name} (${size} bytes, build ts ${want_ts:-unknown})"

find_tablet || { echo "❌ tablet (serial ${TABLET_SERIAL}) not found at ${LINEAGE_TABLET:-} ${TABLET_KNOWN} or by MAC ${TABLET_MAC} on ${LAN_PREFIX}.0/24"; exit 1; }
[[ "$(sh_ id -u)" == "0" ]] || { echo "❌ adbd isn't root; can't write the recovery script"; exit 1; }

old_ts="$(sh_ getprop ro.build.date.utc)"
echo "📱 currently $(sh_ getprop ro.lineage.version) (ts ${old_ts})"
if [[ -n "${want_ts}" && "${want_ts}" == "${old_ts}" ]]; then
  echo "✅ tablet already runs this build; nothing to flash"; run_hooks; exit 0
fi

# Make room: drop old CI backups and leftover zips (each backup is ~900 MB).
sh_ "rm -rf ${BACKUP_GLOB} ${REMOTE_DIR}" || true
free_kb="$(sh_ df -k /data | awk 'NR==2 {print $4}')"
need_kb=$(( size / 1024 + 1100000 ))      # zip + ~1.1 GB for the backup
if (( free_kb < need_kb )); then
  echo "❌ only $(( free_kb / 1024 )) MB free on /data, need ~$(( need_kb / 1024 )) MB"; exit 1
fi

sh_ mkdir -p "${REMOTE_DIR}"
adb_ push "${zip}" "${REMOTE_DIR}/${name}"
got="$(sh_ stat -c %s "${REMOTE_DIR}/${name}")"
[[ "${got}" == "${size}" ]] || { echo "❌ pushed size ${got} != ${size}"; exit 1; }

ors="$(mktemp)"
{
  if [[ "${BACKUP}" == "true" ]]; then echo "backup SB ci-$(date +%Y%m%d-%H%M%S)"; fi
  echo "install ${REMOTE_DIR}/${name}"
  echo "wipe cache"
  echo "wipe dalvik"
  echo "reboot"
} > "${ors}"
adb_ push "${ors}" /cache/recovery/openrecoveryscript
rm -f "${ors}"

echo "🔁 rebooting to TWRP (it runs the script, then reboots)"
adb_ reboot recovery || true
adb disconnect "${TABLET}" >/dev/null || true

# Wait for Android + Wi-Fi adb to come back.
deadline=$(( $(date +%s) + BOOT_TIMEOUT_S ))
sleep 60
while (( $(date +%s) < deadline )); do
  # It may come back on another address: look for it again each time.
  TABLET=""
  if find_tablet -q && [[ "$(sh_ getprop sys.boot_completed 2>/dev/null)" == "1" ]]; then
    echo "📍 tablet back at ${TABLET}"
    new_ts="$(sh_ getprop ro.build.date.utc)"
    echo "📱 booted $(sh_ getprop ro.lineage.version) (ts ${new_ts})"
    sh_ rm -rf "${REMOTE_DIR}" || true
    if [[ -n "${want_ts}" && "${new_ts}" != "${want_ts}" ]]; then
      echo "❌ booted, but not the new build (TWRP install likely failed; see /cache/recovery/last_log)"
      exit 1
    fi
    echo "✅ flashed and booted the new build"
    run_hooks
    exit 0
  fi
  sleep 15
done
echo "❌ tablet didn't come back within ${BOOT_TIMEOUT_S}s; it may be sitting in TWRP and need a hand 🫶"
exit 1
