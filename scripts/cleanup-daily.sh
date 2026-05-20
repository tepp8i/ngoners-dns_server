#!/bin/zsh
# Xoá file backup-*.tar.gz trong Daily/ cũ hơn 3 ngày.
# Monthly/ và Weekly/ KHÔNG bị động vào — chỉ Daily/.

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DAILY_DIR="$PROJECT_DIR/backups/Daily"
LOG_FILE="$PROJECT_DIR/backups/backup.log"

if [ ! -d "$DAILY_DIR" ]; then
  exit 0
fi

{
  echo "[$(date '+%F %T')] cleanup START (Daily/ >3 days)"
  DELETED=$(find "$DAILY_DIR" -name "backup-*.tar.gz" -type f -mtime +3 -print -delete | wc -l | tr -d ' ')
  echo "[$(date '+%F %T')] cleanup DONE deleted=$DELETED"
} >> "$LOG_FILE" 2>&1
