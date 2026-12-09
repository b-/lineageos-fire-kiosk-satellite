#!/usr/bin/env bash
# Komodo on_pull hook (lineage-ford-build). Runs on VM 140 via Periphery, from Komodo's
# clone of the fork. Fast-forwards the real build checkout to that commit and starts
# the existing detached docker build. Never discards local work: ff-only or fail.
set -euo pipefail

BUILD_USER="${LINEAGE_BUILD_USER:-ubuntu}"
BUILD_REPO="${LINEAGE_BUILD_REPO:-/home/ubuntu/ford-kiosk-satellite}"
FORK_REMOTE="${LINEAGE_FORK_REMOTE:-fork}"   # remote name for bri's fork in BUILD_REPO
BRANCH="${LINEAGE_BRANCH:-komodo-deploy}"

sha="$(git rev-parse HEAD)"                     # commit Komodo just pulled
echo "🔖 target ${sha}"

runuser -u "${BUILD_USER}" -- bash -euo pipefail -c '
  cd "${1}"
  if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    echo "🚫 ${1} has uncommitted changes; not touching it"; exit 1
  fi
  git fetch --quiet "${2}" "${3}"
  git switch --quiet "${3}"
  git merge --ff-only "${4}"
  # Existing entrypoint: stages and launches the detached build container.
  ./scripts/build-ford.sh
' _ "${BUILD_REPO}" "${FORK_REMOTE}" "${BRANCH}" "${sha}"

echo "🚀 build started; the Komodo Action watches the container"
