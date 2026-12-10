#!/usr/bin/env bash
# Creates two small loop-backed ext4 disks for the lab.
# Real laptop disk is never touched (only small image files in ~/ff-lab).
set -euo pipefail

LAB_DIR="$HOME/ff-lab"
DATA_IMG="$LAB_DIR/ff-data.img"     # 256 MB, normal inodes
INODE_IMG="$LAB_DIR/ff-inodes.img"  # 32 MB, only 1024 inodes
DATA_MNT="/mnt/ff-data"
INODE_MNT="/mnt/ff-inodes"

mkdir -p "$LAB_DIR"

make_disk() {
  local img="$1" size_mb="$2" mnt="$3" extra="$4"
  if mountpoint -q "$mnt"; then
    echo "[skip] $mnt already mounted"
    return
  fi
  [ -f "$img" ] || dd if=/dev/zero of="$img" bs=1M count="$size_mb" status=none
  mkfs.ext4 -q -F $extra "$img"
  sudo mkdir -p "$mnt"
  sudo mount -o loop "$img" "$mnt"
  sudo chown "$(id -u):$(id -g)" "$mnt"
  echo "[ok] $img -> $mnt"
}

make_disk "$DATA_IMG"  256 "$DATA_MNT"  ""
make_disk "$INODE_IMG" 32  "$INODE_MNT" "-N 1024"

echo
df -h "$DATA_MNT" "$INODE_MNT"
echo
df -i "$DATA_MNT" "$INODE_MNT"
echo
losetup -a | grep ff- || true
