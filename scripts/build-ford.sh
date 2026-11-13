#!/usr/bin/env bash
# Stage ford and launch its LineageOS 18.1 build in a detached container.
# BUILD_TARGET defaults to bacon. The log: docker logs -f lineage-18.1-ford-build
set -euo pipefail

IMAGE="lineage-18.1-ubuntu20:latest"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKSPACE_DIR="$(realpath "${ECHO_WORKSPACE:-$REPO_ROOT/workspace}")"
TREE="$(realpath "${LINEAGE_TREE:-$WORKSPACE_DIR/lineage-18.1}")"
CONTAINER="lineage-18.1-ford-build"
BUILD_TARGET="${BUILD_TARGET:-bacon}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
BUILD_HIGHMEM_JOBS="${BUILD_HIGHMEM_JOBS:-1}"
CCACHE_DIR="${CCACHE_DIR:-$WORKSPACE_DIR/ccache}"
CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-15G}"
# ro.echo.release and the build number.
BISCUIT_RELEASE="${BISCUIT_RELEASE:-0.1.0-ford}"

"$REPO_ROOT/scripts/stage-ford.sh"

# The tree's mke2fs fails on a host config with newer ext4 features (ford's
# README), so the build gets a plain one.
mkdir -p "$CCACHE_DIR"
cat >"$WORKSPACE_DIR/mke2fs.conf" <<'CONF'
[defaults]
	base_features = sparse_super,large_file,filetype,resize_inode,dir_index,ext_attr
	default_mntopts = acl,user_xattr
	blocksize = 4096
	inode_size = 256
	inode_ratio = 16384
[fs_types]
	ext4 = {
		features = has_journal,extent,huge_file,flex_bg,uninit_bg,dir_nlink,extra_isize
	}
CONF

docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
# The container runs as the user who owns the tree, who needs a passwd entry:
# Soong looks the user up.
{ echo "root:x:0:0:root:/root:/bin/bash"; echo "builder:x:$(id -u):$(id -g):builder:/tmp:/bin/bash"; } >"$WORKSPACE_DIR/passwd"
docker run -d --name "$CONTAINER" --user "$(id -u):$(id -g)" -e HOME=/tmp -e USER=builder \
  -v "$WORKSPACE_DIR/passwd:/etc/passwd:ro" \
  -v "$REPO_ROOT:$REPO_ROOT" -v "$WORKSPACE_DIR:$WORKSPACE_DIR" -w "$TREE" \
  "$IMAGE" bash -lc "
    set -e
    source build/envsetup.sh >/dev/null
    export LC_ALL=C
    export BISCUIT_RELEASE='$BISCUIT_RELEASE' BUILD_NUMBER='$BISCUIT_RELEASE'
    export NINJA_HIGHMEM_NUM_JOBS='$BUILD_HIGHMEM_JOBS'
    export MKE2FS_CONFIG='$WORKSPACE_DIR/mke2fs.conf' ALLOW_NINJA_ENV=true
    export USE_CCACHE=1 CCACHE_EXEC=/usr/bin/ccache CCACHE_DIR='$CCACHE_DIR'
    ccache -M '$CCACHE_MAXSIZE' >/dev/null
    lunch lineage_ford-userdebug
    m -j'$BUILD_JOBS' $BUILD_TARGET
  "
echo "Started $CONTAINER ($BUILD_TARGET, release $BISCUIT_RELEASE, $BUILD_JOBS jobs)."
