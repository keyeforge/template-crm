#!/usr/bin/env bash
# 模版本地 ↔ 远程 rsync 同步（非部署）
# 使用 --delete：参与同步的文件树与源端一致；排除项（.env、deploy 状态等）各端保留。
#
# 用法（项目根目录）:
#   bash scripts/sync.sh push    # 本地 → 远程
#   bash scripts/sync.sh pull    # 远程 → 本地
#
# 配置：sync/sync.env（SYNC_HOST、SYNC_USER、SYNC_PATH）

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

MODE="${1:-}"
if [ "$MODE" != "push" ] && [ "$MODE" != "pull" ]; then
  echo "用法: bash scripts/sync.sh {push|pull}" >&2
  echo "  push  本地模版 → 远程" >&2
  echo "  pull  远程模版 → 本地" >&2
  exit 1
fi

SYNC_ENV="${SYNC_ENV:-$ROOT/sync/sync.env}"
if [ ! -f "$SYNC_ENV" ]; then
  echo "错误: 缺少 $SYNC_ENV" >&2
  echo "请先执行: cp sync/sync.env.example sync/sync.env 并编辑" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "$SYNC_ENV"

SYNC_HOST="${SYNC_HOST:?请在 sync/sync.env 中设置 SYNC_HOST}"
SYNC_USER="${SYNC_USER:-root}"
SYNC_PATH="${SYNC_PATH:?请在 sync/sync.env 中设置 SYNC_PATH}"

SSH_TARGET="${SYNC_USER}@${SYNC_HOST}"
RSYNC_SSH="${RSYNC_SSH:-ssh}"
RSYNC_OPTS=(-avz --delete -e "$RSYNC_SSH")

EXCLUDES=(
  --exclude '.git'
  --exclude 'node_modules'
  --exclude 'frontend/node_modules'
  --exclude 'package-lock.json'
  --exclude 'frontend/package-lock.json'
  --exclude '.env'
  --exclude 'frontend/.env'
  --exclude 'sync/sync.env'
  --exclude 'deploy/deploy.env'
  --exclude 'deploy/deploy.log'
  --exclude 'deploy/deployed.json'
)

case "$MODE" in
  push)
    echo ">>> 模版同步 本地 → 远程: ${SSH_TARGET}:${SYNC_PATH}/"
    $RSYNC_SSH "$SSH_TARGET" "mkdir -p '${SYNC_PATH}'"
    rsync "${RSYNC_OPTS[@]}" "${EXCLUDES[@]}" ./ "${SSH_TARGET}:${SYNC_PATH}/"
    ;;
  pull)
    echo ">>> 模版同步 远程 → 本地: ${SSH_TARGET}:${SYNC_PATH}/ → ./"
    rsync "${RSYNC_OPTS[@]}" "${EXCLUDES[@]}" "${SSH_TARGET}:${SYNC_PATH}/" ./
    ;;
esac

echo ""
echo "模版同步完成 (${MODE})。"
