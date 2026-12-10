#!/usr/bin/env bash
# Disk + inode monitor with thresholds. Exit: 0 OK, 1 WARN, 2 CRIT.
# Usage: ./check_disk.sh [mount ...]   (default: both lab mounts)
set -uo pipefail

WARN="${WARN:-80}"
CRIT="${CRIT:-90}"
MOUNTS=("$@")
[ ${#MOUNTS[@]} -eq 0 ] && MOUNTS=(/mnt/ff-data /mnt/ff-inodes)

status=0
bump() { [ "$1" -gt "$status" ] && status="$1"; }

level() {   # $1 = percent
  if   [ "$1" -ge "$CRIT" ]; then echo CRIT
  elif [ "$1" -ge "$WARN" ]; then echo WARN
  else echo OK; fi
}

for m in "${MOUNTS[@]}"; do
  if ! mountpoint -q "$m"; then
    echo "CRIT  $m is not mounted"; bump 2; continue
  fi
  blk=$(df --output=pcent "$m" | tail -1 | tr -dc '0-9')
  ino=$(df --output=ipcent "$m" | tail -1 | tr -dc '0-9')

  for kind in disk inode; do
    pct=$blk; [ "$kind" = inode ] && pct=$ino
    lvl=$(level "$pct")
    printf "%-5s %-15s %-5s %3s%%\n" "$lvl" "$m" "$kind" "$pct"
    case $lvl in CRIT) bump 2 ;; WARN) bump 1 ;; esac
  done

  held=$(lsof -a +L1 "$m" 2>/dev/null | tail -n +2 | wc -l)
  if [ "$held" -gt 0 ]; then
    echo "WARN  $m has $held deleted-but-open file(s): run 'lsof -a +L1 $m'"
    bump 1
  fi
done

exit "$status"
