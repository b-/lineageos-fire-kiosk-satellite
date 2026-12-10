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
TABLET="${LINEAGE_TABLET:-192.168.1.19:5555}"
BACKUP="${LINEAGE_TWRP_BACKUP:-true}"     # boot+system backup (data skipped: small eMMC)
REMOTE_DIR="/data/media/0/lineage-ci"
BACKUP_GLOB="/data/media/0/TWRP/BACKUPS/*/ci-*"   # only CI-made backups; keep the newest
BOOT_TIMEOUT_S=900
# Optional machine-local steps run after the tablet is up (not part of this repo).
HOOK_DIR="${LINEAGE_POST_DEPLOY_DIR:-/home/ubuntu/.config/lineage-ci/post-deploy.d}"

adb_() { adb -s "${TABLET}" "${@}"; }
sh_()  { adb_ shell "${@}" | tr -d '\r'; }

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

adb connect "${TABLET}" >/dev/null
[[ "$(adb_ get-state 2>/dev/null)" == "device" ]] || { echo "❌ tablet not reachable at ${TABLET}"; exit 1; }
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
  adb connect "${TABLET}" >/dev/null 2>&1 || true
  if [[ "$(sh_ getprop sys.boot_completed 2>/dev/null)" == "1" ]]; then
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
