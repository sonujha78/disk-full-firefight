#!/usr/bin/env bash
# Stops all lab processes, unmounts the loop disks and deletes every lab file.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LAB_DIR="$HOME/ff-lab"

"$SCRIPT_DIR/incident_a_logfill.sh" stop 2>/dev/null || true
"$SCRIPT_DIR/incident_b_deleted_open.sh" stop 2>/dev/null || true

# remove the lab cron line if it is still there
if crontab -l 2>/dev/null | grep -q ff-lab; then
  crontab -l | grep -v ff-lab | crontab -
  echo "[ok] ff-lab cron removed"
fi

for m in /mnt/ff-data /mnt/ff-inodes; do
  if mountpoint -q "$m"; then
    sudo umount "$m" && echo "[ok] unmounted $m"
  fi
  sudo rmdir "$m" 2>/dev/null && echo "[ok] removed $m"
done

rm -rf "$LAB_DIR" && echo "[ok] removed $LAB_DIR"

echo
losetup -a | grep ff- || echo "[ok] no ff-lab loop devices left"
