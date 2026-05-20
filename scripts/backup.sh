#!/bin/zsh
# Tạo full backup: adguard/ + npm/ → backups/Daily/backup-YYYYMMDD.tar.gz
# Hot backup — KHÔNG stop containers. SQLite của NPM có thể inconsistent
# nếu admin đang thao tác đúng lúc backup (xác suất thấp ở 12:00).

set -euo pipefail
# Force C locale để mute "tar: Failed to set default locale" trên macOS bsdtar.
# C locale luôn có sẵn trên mọi Unix → không phụ thuộc môi trường shell/cron.
export LC_ALL=C

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DAILY_DIR="$PROJECT_DIR/backups/Daily"
LOG_FILE="$PROJECT_DIR/backups/backup.log"
DATE=$(date +%Y%m%d)
ARCHIVE="$DAILY_DIR/backup-${DATE}.tar.gz"

mkdir -p "$DAILY_DIR"

{
  echo "[$(date '+%F %T')] backup START → $ARCHIVE"
  if tar -czf "$ARCHIVE" -C "$PROJECT_DIR" adguard npm; then
    SIZE=$(du -h "$ARCHIVE" | cut -f1)
    echo "[$(date '+%F %T')] backup DONE size=$SIZE"
  else
    echo "[$(date '+%F %T')] backup FAILED" >&2
    exit 1
  fi
} >> "$LOG_FILE" 2>&1
