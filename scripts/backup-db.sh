#!/usr/bin/env bash
# 备份 database/data.db 到 database/backups/data-YYYYMMDD-HHMMSS.db
#
# 用法:
#   bash scripts/backup-db.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DB_FILE="database/data.db"
BACKUP_DIR="database/backups"

if [ ! -f "$DB_FILE" ]; then
  echo "错误: 未找到 $DB_FILE，无法备份" >&2
  exit 1
fi

mkdir -p "$BACKUP_DIR"

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_FILE="${BACKUP_DIR}/data-${TIMESTAMP}.db"

cp "$DB_FILE" "$BACKUP_FILE"
echo ">>> 已备份: $BACKUP_FILE ($(du -h "$BACKUP_FILE" | cut -f1))"
