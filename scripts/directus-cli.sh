#!/usr/bin/env bash
# 统一本地 / Docker 调用 Directus CLI 的 wrapper。
#
# 用法:
#   bash scripts/directus-cli.sh [--local] <directus 子命令...>
#
# 示例:
#   bash scripts/directus-cli.sh --local schema apply --yes ./schema/snapshot.yaml
#   bash scripts/directus-cli.sh schema apply --dry-run /directus/schema/snapshot.yaml

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

USE_LOCAL=0
if [ "${1:-}" = "--local" ]; then
  USE_LOCAL=1
  shift
fi

if [ $# -eq 0 ]; then
  echo "用法: bash scripts/directus-cli.sh [--local] <directus 子命令...>" >&2
  exit 1
fi

if [ ! -f .env ]; then
  echo "错误: 缺少 .env，请先 cp .env.example .env 并配置" >&2
  exit 1
fi

# shellcheck source=/dev/null
set -a
source .env
set +a

if [ "$USE_LOCAL" -eq 1 ]; then
  if [ ! -d node_modules/directus ]; then
    echo ">>> 安装 Directus npm 包..."
    npm install
  fi
  exec npx directus "$@"
else
  if ! docker compose ps directus >/dev/null 2>&1 && ! docker compose ps >/dev/null 2>&1; then
    echo "错误: Docker Compose 不可用，请检查 docker compose 是否已安装" >&2
    exit 1
  fi
  # migrate-db.sh 会先 stop directus 以避免 SQLite 锁；此时 exec 不可用，需 run 一次性容器
  if docker compose ps directus --status running -q 2>/dev/null | grep -q .; then
    exec docker compose exec -T directus npx directus "$@"
  else
    exec docker compose run --rm directus npx directus "$@"
  fi
fi
