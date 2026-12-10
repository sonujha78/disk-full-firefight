#!/usr/bin/env bash
# Incident B: a process holds a huge file open, someone deletes it to "free space".
# df still shows full, du shows almost nothing.
# Usage: ./incident_b_deleted_open.sh start | stop
set -euo pipefail

DIR="/mnt/ff-data/legacy"
FILE="$DIR/huge.log"
PID_FILE="$HOME/ff-lab/legacy.pid"

start() {
  mkdir -p "$DIR"
  setsid nohup bash -c '
    exec 3>"'"$FILE"'"                          # app opens its log
    cat /dev/zero >&3 2>/dev/null || true       # writes until the disk is full
    exec -a legacy-app sleep infinity           # keeps fd 3 open forever
  ' >/dev/null 2>&1 &
  echo $! > "$PID_FILE"
  sleep 3
  echo "[legacy-app] PID $(cat "$PID_FILE") is holding $FILE open"
  df -h /mnt/ff-data | tail -1
  echo "[engineer] 'disk is full, let me just delete the big log...'"
  rm -f "$FILE"
  echo "[engineer] deleted $FILE"
}

stop() {
  [ -f "$PID_FILE" ] && kill -- -"$(cat "$PID_FILE")" 2>/dev/null || true
  rm -f "$PID_FILE"
  echo "[legacy-app] stopped"
}

case "${1:-}" in
  start) start ;;
  stop)  stop ;;
  *) echo "Usage: $0 start|stop"; exit 1 ;;
esac
