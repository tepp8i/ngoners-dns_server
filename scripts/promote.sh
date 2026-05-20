#!/bin/zsh
# Copy backup hôm nay từ Daily/ sang Monthly/ hoặc Weekly/.
# Usage: promote.sh Monthly | promote.sh Weekly
#
# Chạy SAU backup.sh để file của ngày hiện tại đã tồn tại.

set -euo pipefail

if [ $# -ne 1 ] || [[ "$1" != "Monthly" && "$1" != "Weekly" ]]; then
  echo "Usage: $0 <Monthly|Weekly>" >&2
  exit 2
fi

TARGET="$1"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DATE=$(date +%Y%m%d)
SRC="$PROJECT_DIR/backups/Daily/backup-${DATE}.tar.gz"
DST_DIR="$PROJECT_DIR/backups/$TARGET"
LOG_FILE="$PROJECT_DIR/backups/backup.log"

mkdir -p "$DST_DIR"

{
  echo "[$(date '+%F %T')] promote $TARGET START"
  if [ -f "$SRC" ]; then
    cp -f "$SRC" "$DST_DIR/"
    echo "[$(date '+%F %T')] promote $TARGET DONE: $(basename "$SRC") → $DST_DIR/"
  else
    echo "[$(date '+%F %T')] promote $TARGET FAILED: source not found: $SRC" >&2
    exit 1
  fi
} >> "$LOG_FILE" 2>&1
