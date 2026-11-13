#!/usr/bin/env bash
# Stage the Kiosk Satellite Edition layer and patches for the Fire 7 (2015,
# ford) into a LineageOS 18.1 tree synced with Yanny57's ford manifest.
#
# Order: ford's own platform patches (mt8127-common/patches/patch.sh), then
# patches/ford, which holds the platform patches of patches/common and the
# Echo Shows' frameworks/base patches, plus the patch that makes lineage_ford
# inherit the layer.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKSPACE_DIR="${ECHO_WORKSPACE:-$REPO_ROOT/workspace}"
TREE="${LINEAGE_TREE:-$WORKSPACE_DIR/lineage-18.1}"
STATE_DIR="$TREE/.repo/kiosk-satellite-state"

[[ -d "$TREE/build" ]] || { echo "ERROR: LineageOS 18.1 not synced at $TREE" >&2; exit 1; }
[[ -d "$TREE/device/amazon/mt8127-common" ]] || { echo "ERROR: ford sources missing" >&2; exit 1; }
mkdir -p "$STATE_DIR"

# ford's own patches, once: git am commits them, so a second run would fail.
if [[ ! -f "$STATE_DIR/ford-platform-patches" ]]; then
  (cd "$TREE" && bash device/amazon/mt8127-common/patches/patch.sh)
  touch "$STATE_DIR/ford-platform-patches"
fi

# The layer, without the parts that only build against an Echo's tree: the
# Echo Dots' layer, LED ring and sensors, and the echo canceller that loads
# into Amazon's MT8163 audio HAL.
mkdir -p "$TREE/vendor/kiosk-satellite" "$TREE/device/kiosk-satellite/ford"
rsync -a --delete --delete-excluded --exclude .git \
  --exclude /dot --exclude /leds --exclude /sensors --exclude /audio \
  --exclude /config/dot.mk \
  "$REPO_ROOT/common/" "$TREE/vendor/kiosk-satellite/"
rsync -a --delete "$REPO_ROOT/device/ford/" "$TREE/device/kiosk-satellite/ford/"

while IFS= read -r dir; do
  project="${dir#"$REPO_ROOT/patches/ford/"}"
  [[ -d "$TREE/$project" ]] || { echo "ERROR: patches for missing project $project" >&2; exit 1; }
  "$REPO_ROOT/scripts/apply-patches.sh" "$TREE/$project" 1 "$dir"
done < <(LC_ALL=C find "$REPO_ROOT/patches/ford" -type f -name '*.patch' -printf '%h\n' | LC_ALL=C sort -u)

echo "Staged the Kiosk Satellite Edition layer and patches for ford."
