#!/usr/bin/env bash
# Incident C: a job creates thousands of tiny files and never cleans up.
# df -h shows free space, but writes fail because inodes are exhausted.
set -uo pipefail

DIR="/mnt/ff-inodes/sessions"
mkdir -p "$DIR"

created=0
for i in $(seq 1 5000); do
  if ! echo "user=$i" 2>/dev/null > "$DIR/sess_$i"; then
    echo "[job] write FAILED at file #$i: No space left on device"
    break
  fi
  created=$((created + 1))
done
echo "[job] created $created tiny session files in $DIR"
