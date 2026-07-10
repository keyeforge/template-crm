#!/usr/bin/env bash
# 从当前 database/data.db 导出 schema snapshot（CLI 直连 DB，无需 Directus 进程）。
#
# 用法:
#   bash scripts/generate-snapshot.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DB_FILE="database/data.db"
SNAPSHOT_FILE="schema/snapshot.yaml"

if [ ! -f "$DB_FILE" ]; then
  echo "错误: 未找到 $DB_FILE，请先初始化数据库" >&2
  exit 1
fi

if [ ! -f .env ]; then
  echo "错误: 缺少 .env，请先 cp .env.example .env 并配置" >&2
  exit 1
fi

mkdir -p schema

# 检测 Directus 是否在运行（避免 SQLite 锁）
if pgrep -f "directus start" >/dev/null 2>&1; then
  echo "错误: 检测到 Directus 进程正在运行，请先停止（Ctrl+C 或 docker compose stop directus）" >&2
  exit 1
fi

if docker compose ps directus 2>/dev/null | grep -q "Up"; then
  echo ">>> 停止 Docker Directus 以避免 SQLite 锁..."
  docker compose stop directus
  RESTART_DOCKER=1
else
  RESTART_DOCKER=0
fi

if [ ! -d node_modules/directus ]; then
  echo ">>> 安装 Directus npm 包..."
  npm install
fi

echo ">>> 导出 schema snapshot → $SNAPSHOT_FILE"
npx directus schema snapshot "$SNAPSHOT_FILE"

if [ "$RESTART_DOCKER" -eq 1 ]; then
  echo ">>> 重新启动 Docker Directus..."
  docker compose up -d directus
fi

FILE_SIZE="$(du -h "$SNAPSHOT_FILE" | cut -f1)"
COLLECTION_COUNT="$(grep -c '^  - collection:' "$SNAPSHOT_FILE" 2>/dev/null || echo 0)"

echo ""
echo ">>> Snapshot 导出完成"
echo "    文件: $SNAPSHOT_FILE ($FILE_SIZE)"
echo "    Collections: $COLLECTION_COUNT"
