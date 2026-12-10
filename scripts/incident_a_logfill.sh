#!/usr/bin/env bash
# Incident A: a fake app writes logs with NO rotation until the disk is full.
# Usage: ./incident_a_logfill.sh start | stop
set -euo pipefail

LOG_DIR="/mnt/ff-data/fakeapp"
LOG="$LOG_DIR/app.log"
PID_FILE="$HOME/ff-lab/fakeapp.pid"
ERR_FILE="$HOME/ff-lab/fakeapp.err"

start() {
  mkdir -p "$LOG_DIR"
  setsid nohup bash -c '
    exec 3>>"'"$LOG"'"                       # keep log open, like a real app
    LINE="$(date -Is) INFO GET /api/orders 200 $(head -c 400 /dev/zero | tr "\0" "x")"
    while true; do
      if ! yes "$LINE" | head -n 2000 >&3 2>/dev/null; then
        echo "$(date -Is) ERROR write failed: No space left on device" >> "'"$ERR_FILE"'"
        sleep 2
      fi
      sleep 0.1
    done
  ' >/dev/null 2>&1 &
  echo $! > "$PID_FILE"
  echo "[fakeapp] started, PID $(cat "$PID_FILE"), logging to $LOG"
}

stop() {
  [ -f "$PID_FILE" ] && kill -- -"$(cat "$PID_FILE")" 2>/dev/null || true
  rm -f "$PID_FILE"
  echo "[fakeapp] stopped"
}

case "${1:-}" in
  start) start ;;
  stop)  stop ;;
  *) echo "Usage: $0 start|stop"; exit 1 ;;
esac
