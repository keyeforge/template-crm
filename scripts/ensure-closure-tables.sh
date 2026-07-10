#!/usr/bin/env bash
# 确保闭包物理表存在（复合主键表无法由 schema snapshot 管理，apply 可能删除后需重建）。
#
# 用法:
#   bash scripts/ensure-closure-tables.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DB_FILE="database/data.db"

if [ ! -f "$DB_FILE" ]; then
  echo "错误: 未找到 $DB_FILE" >&2
  exit 1
fi

if ! command -v sqlite3 >/dev/null 2>&1; then
  echo "错误: 未找到 sqlite3" >&2
  exit 1
fi

sqlite3 "$DB_FILE" <<'SQL'
CREATE TABLE IF NOT EXISTS department_closure (
  ancestor_id INTEGER NOT NULL,
  descendant_id INTEGER NOT NULL,
  PRIMARY KEY (ancestor_id, descendant_id)
);

CREATE TABLE IF NOT EXISTS user_reporting_closure (
  manager_id char(36) NOT NULL,
  subordinate_id char(36) NOT NULL,
  PRIMARY KEY (manager_id, subordinate_id)
);
SQL

echo ">>> 闭包表已就绪（department_closure、user_reporting_closure）"
