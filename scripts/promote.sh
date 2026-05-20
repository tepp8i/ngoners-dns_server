#!/bin/zsh
# Copy backup hôm nay từ Daily/ sang Monthly/ hoặc Weekly/,
# rồi xoá file cũ để retention: Weekly giữ 4 bản, Monthly giữ 3 bản.
#
# Usage: promote.sh Monthly | promote.sh Weekly
# Chạy SAU backup.sh để file của ngày hiện tại đã tồn tại.

set -euo pipefail

if [ $# -ne 1 ] || [[ "$1" != "Monthly" && "$1" != "Weekly" ]]; then
  echo "Usage: $0 <Monthly|Weekly>" >&2
  exit 2
fi

TARGET="$1"
case "$TARGET" in
  Weekly)  KEEP=4 ;;
  Monthly) KEEP=3 ;;
esac

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DATE=$(date +%Y%m%d)
SRC="$PROJECT_DIR/backups/Daily/backup-${DATE}.tar.gz"
DST_DIR="$PROJECT_DIR/backups/$TARGET"
LOG_FILE="$PROJECT_DIR/backups/backup.log"

mkdir -p "$DST_DIR"

{
  echo "[$(date '+%F %T')] promote $TARGET START"
  if [ ! -f "$SRC" ]; then
    echo "[$(date '+%F %T')] promote $TARGET FAILED: source not found: $SRC" >&2
    exit 1
  fi
  cp -f "$SRC" "$DST_DIR/"
  echo "[$(date '+%F %T')] promote $TARGET DONE: $(basename "$SRC") → $DST_DIR/"

  # Retention: sort theo filename (backup-YYYYMMDD.tar.gz), giữ KEEP file mới nhất, xoá phần còn lại.
  # Dùng filename sort thay vì mtime để stable khi cp ghi đè file đã tồn tại.
  DELETED=0
  while IFS= read -r old; do
    rm -f "$old"
    echo "[$(date '+%F %T')] promote $TARGET retention DELETE: $(basename "$old")"
    DELETED=$((DELETED + 1))
  done < <(ls -1 "$DST_DIR"/backup-*.tar.gz 2>/dev/null | sort -r | tail -n +$((KEEP + 1)))
  echo "[$(date '+%F %T')] promote $TARGET retention DONE: keep=$KEEP deleted=$DELETED"
} >> "$LOG_FILE" 2>&1
