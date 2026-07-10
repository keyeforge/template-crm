#!/usr/bin/env bash
# backup → stop → dry-run → schema apply → migrate:latest → up
# Docker 模式：stop 后 directus-cli.sh 会用 compose run（非 exec）执行 CLI
#
# 用法:
#   bash scripts/migrate-db.sh [--local] [--skip-backup]
#
# 示例:
#   bash scripts/migrate-db.sh --local          # 本地 npm 包模式
#   bash scripts/migrate-db.sh                  # Docker 模式
#   bash scripts/migrate-db.sh --skip-backup    # 跳过备份（init-db 内部调用）

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

USE_LOCAL=0
SKIP_BACKUP=0

for arg in "$@"; do
  case "$arg" in
    --local) USE_LOCAL=1 ;;
    --skip-backup) SKIP_BACKUP=1 ;;
    *)
      echo "未知参数: $arg" >&2
      echo "用法: bash scripts/migrate-db.sh [--local] [--skip-backup]" >&2
      exit 1
      ;;
  esac
done

if [ ! -f .env ]; then
  echo "错误: 缺少 .env，请先 cp .env.example .env 并配置" >&2
  exit 1
fi

SNAPSHOT_LOCAL="./schema/snapshot.yaml"
SNAPSHOT_DOCKER="/directus/schema/snapshot.yaml"

if [ ! -f "$SNAPSHOT_LOCAL" ]; then
  echo "错误: 未找到 $SNAPSHOT_LOCAL，请先运行 bash scripts/generate-snapshot.sh" >&2
  exit 1
fi

CLI_LOCAL_FLAG=""
SNAPSHOT_PATH="$SNAPSHOT_DOCKER"
if [ "$USE_LOCAL" -eq 1 ]; then
  CLI_LOCAL_FLAG="--local"
  SNAPSHOT_PATH="$SNAPSHOT_LOCAL"
fi

if [ "$SKIP_BACKUP" -eq 0 ] && [ -f database/data.db ]; then
  echo ">>> 备份数据库..."
  bash scripts/backup-db.sh
fi

# 停止 Directus（避免 SQLite 锁）
if [ "$USE_LOCAL" -eq 1 ]; then
  if pgrep -f "directus start" >/dev/null 2>&1; then
    echo "错误: 检测到 Directus 进程正在运行，请先停止（Ctrl+C）后再执行 migrate" >&2
    exit 1
  fi
else
  echo ">>> 停止 Docker Directus..."
  docker compose stop directus 2>/dev/null || true
fi

echo ">>> schema apply --dry-run"
bash scripts/directus-cli.sh $CLI_LOCAL_FLAG schema apply --dry-run "$SNAPSHOT_PATH"

echo ">>> schema apply --yes"
bash scripts/directus-cli.sh $CLI_LOCAL_FLAG schema apply --yes "$SNAPSHOT_PATH"

echo ">>> 确保闭包表存在"
bash scripts/ensure-closure-tables.sh

echo ">>> database migrate:latest"
bash scripts/directus-cli.sh $CLI_LOCAL_FLAG database migrate:latest

if [ "$USE_LOCAL" -eq 1 ]; then
  echo ""
  echo ">>> Schema 迁移完成。请启动 Directus："
  echo "    npm run directus"
else
  echo ">>> 启动 Docker Directus..."
  docker compose up -d directus
  echo ""
  echo ">>> Schema 迁移完成。"
fi
