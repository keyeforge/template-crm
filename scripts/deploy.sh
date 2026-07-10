#!/usr/bin/env bash
# 通过 SSH + rsync 部署到远程服务器（Docker Compose）。
#
# 用法（项目根目录）:
#   bash scripts/deploy.sh              # 日常发版（默认 release）
#   bash scripts/deploy.sh release                # 同步前后端；snapshot 变更时自动 migrate
#   bash scripts/deploy.sh frontend               # 仅前端（最快）
#   bash scripts/deploy.sh first                  # 首次部署（同步 + 建库 + compose up -d）
#   bash scripts/deploy.sh init                   # first 的别名
#   bash scripts/deploy.sh full                   # 全量同步 + compose up（同 release，不检测 snapshot）
#   bash scripts/deploy.sh migrate                # 强制同步 schema + 远程 migrate
#   bash scripts/deploy.sh backup                 # 远程仅备份数据库
#   bash scripts/deploy.sh up                     # 远程 docker compose up -d
#   bash scripts/deploy.sh --no-build frontend    # 跳过 npm run build
#   bash scripts/deploy.sh --skip-check first     # 跳过远程预检（端口/目录等）
#
# 除 backup 外，部署前自动运行 scripts/pre-deploy-check.sh（首次部署会阻塞端口/目录冲突）。
# 首次 / 日常判定：本机 deploy/deploy.log 中是否有当前 host+path 且 initialized=true 的记录。
#
# 配置：deploy/deploy.env（见 deploy/deploy.env.example）

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

NO_BUILD=0
SKIP_CHECK=0
while [ $# -gt 0 ] && [ "${1#-}" != "$1" ]; do
  case "$1" in
    --no-build) NO_BUILD=1; shift ;;
    --skip-check) SKIP_CHECK=1; shift ;;
    *) break ;;
  esac
done

MODE="${1:-release}"
if [ "$MODE" = "init" ]; then
  MODE="first"
fi

DEPLOY_ENV="${DEPLOY_ENV:-$ROOT/deploy/deploy.env}"
if [ ! -f "$DEPLOY_ENV" ]; then
  echo "错误: 缺少 $DEPLOY_ENV" >&2
  echo "请先执行: cp deploy/deploy.env.example deploy/deploy.env 并编辑" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "$DEPLOY_ENV"

DEPLOY_HOST="${DEPLOY_HOST:?请在 deploy/deploy.env 中设置 DEPLOY_HOST}"
DEPLOY_USER="${DEPLOY_USER:-root}"
DEPLOY_PATH="${DEPLOY_PATH:?请在 deploy/deploy.env 中设置 DEPLOY_PATH}"
FRONTEND_PORT="${FRONTEND_PORT:-8080}"
DIRECTUS_PORT="${DIRECTUS_PORT:-8055}"
PUBLIC_URL="${PUBLIC_URL:-http://${DEPLOY_HOST}:${FRONTEND_PORT}}"
DEPLOY_SYNC_ENV="${DEPLOY_SYNC_ENV:-0}"

# shellcheck source=lib/deploy-log.sh
source "$ROOT/scripts/lib/deploy-log.sh"

LOCAL_RECORD_INITIALIZED=0
read_deploy_log || true

SSH_TARGET="${DEPLOY_USER}@${DEPLOY_HOST}"
RSYNC_SSH="${RSYNC_SSH:-ssh}"
RSYNC_OPTS=(-avz --delete -e "$RSYNC_SSH")

INIT_RAN=0
RECORD_INITIALIZED=0
RECORD_SNAPSHOT_SHA=""

remote() {
  $RSYNC_SSH "$SSH_TARGET" "$@"
}

rsync_to() {
  local src="$1"
  local dest="$2"
  rsync "${RSYNC_OPTS[@]}" "$src" "${SSH_TARGET}:${dest}"
}

ensure_remote_dir() {
  remote "mkdir -p '${DEPLOY_PATH}/frontend/dist' '${DEPLOY_PATH}/database' '${DEPLOY_PATH}/uploads'"
}

build_frontend() {
  if [ "$NO_BUILD" -eq 1 ]; then
    echo ">>> 跳过前端构建 (--no-build)"
    return
  fi
  echo ">>> 构建前端..."
  npm run build --prefix frontend
}

deploy_frontend() {
  echo ">>> 同步 frontend/dist/ → ${DEPLOY_PATH}/frontend/dist/"
  rsync_to "frontend/dist/" "${DEPLOY_PATH}/frontend/dist/"
}

deploy_full() {
  echo ">>> 全量同步到 ${SSH_TARGET}:${DEPLOY_PATH}/"

  local excludes=(
    --exclude '.git'
    --exclude 'node_modules'
    --exclude 'frontend/node_modules'
    --exclude 'frontend/src'
    --exclude 'frontend/dist'
    --exclude 'deploy/deploy.env'
    --exclude 'deploy/deploy.log'
    --exclude 'deploy/deployed.json'
    --exclude '.env'
    --exclude 'database/data.db'
    --exclude 'database/*.db'
    --exclude 'database/backups'
    --exclude 'database/.initialized'
    --exclude 'uploads/*'
  )

  if [ "$DEPLOY_SYNC_ENV" = "1" ] && [ -f .env ]; then
    echo ">>> DEPLOY_SYNC_ENV=1，将同步本地 .env"
    rsync "${RSYNC_OPTS[@]}" "${excludes[@]}" ./ "${SSH_TARGET}:${DEPLOY_PATH}/"
    rsync "${RSYNC_OPTS[@]}" -e "$RSYNC_SSH" .env "${SSH_TARGET}:${DEPLOY_PATH}/.env"
  else
    rsync "${RSYNC_OPTS[@]}" "${excludes[@]}" ./ "${SSH_TARGET}:${DEPLOY_PATH}/"
  fi

  deploy_frontend

  echo ">>> 检查远程 .env..."
  if ! remote "test -f '${DEPLOY_PATH}/.env'"; then
    echo "警告: 远程 ${DEPLOY_PATH}/.env 不存在。" >&2
    echo "请在服务器创建 .env（参考 .env.example），至少设置：" >&2
    echo "  SECRET、ADMIN_EMAIL、ADMIN_PASSWORD" >&2
    echo "  PUBLIC_URL=${PUBLIC_URL}" >&2
    echo "  FRONTEND_PORT=${FRONTEND_PORT}" >&2
    echo "  DIRECTUS_PORT=${DIRECTUS_PORT}" >&2
  fi
}

remote_up() {
  echo ">>> 远程启动 Docker Compose（directus + frontend）..."
  remote "cd '${DEPLOY_PATH}' && docker compose up -d"
}

remote_init() {
  echo ">>> 远程初始化数据库（Docker）..."
  remote "cd '${DEPLOY_PATH}' && bash scripts/init-db.sh"
  INIT_RAN=1
  RECORD_INITIALIZED=1
}

maybe_remote_init() {
  if local_deploy_initialized; then
    echo ">>> 部署日志显示已初始化，跳过 init-db"
    return
  fi
  if remote "test -f '${DEPLOY_PATH}/database/.initialized'"; then
    echo ">>> 远程 database/.initialized 存在，跳过 init-db"
    RECORD_INITIALIZED=1
    return
  fi
  echo ">>> 检测到首次部署（无 initialized 记录），自动初始化数据库..."
  remote_init
}

remote_migrate() {
  echo ">>> 远程 Schema 迁移（Docker）..."
  remote "cd '${DEPLOY_PATH}' && bash scripts/migrate-db.sh"
}

remote_backup() {
  echo ">>> 远程数据库备份..."
  remote "cd '${DEPLOY_PATH}' && bash scripts/backup-db.sh"
}

remote_restart_frontend() {
  echo ">>> 重启 nginx 前端容器..."
  remote "cd '${DEPLOY_PATH}' && docker compose restart frontend"
}

snapshot_sha() {
  if [ ! -f schema/snapshot.yaml ]; then
    echo ""
    return
  fi
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 schema/snapshot.yaml | awk '{print $1}'
  else
    sha256sum schema/snapshot.yaml | awk '{print $1}'
  fi
}

deploy_release() {
  build_frontend
  deploy_full

  RECORD_SNAPSHOT_SHA="$(snapshot_sha)"
  read_deploy_log || true
  local last_sha="${LOCAL_RECORD_SNAPSHOT_SHA:-}"

  if ! local_deploy_initialized \
    && ! remote "test -f '${DEPLOY_PATH}/database/.initialized'"; then
    echo ">>> 尚未首次初始化，执行 init-db..."
    remote_init
    remote_up
    return
  fi

  if [ -n "$last_sha" ] \
    && [ -n "$RECORD_SNAPSHOT_SHA" ] \
    && [ "$RECORD_SNAPSHOT_SHA" != "$last_sha" ]; then
    echo ">>> schema/snapshot.yaml 已变更（${last_sha:0:8}… → ${RECORD_SNAPSHOT_SHA:0:8}…），执行 migrate..."
    remote_migrate
    return
  fi

  if [ -z "$last_sha" ] && [ -n "$RECORD_SNAPSHOT_SHA" ]; then
    echo ">>> 首次记录 snapshot 版本，跳过 migrate（若需强制迁移请用 deploy:migrate）"
  else
    echo ">>> snapshot 未变更，同步后端文件并重启 compose..."
  fi
  remote_up
}

record_deployment() {
  local initialized="$RECORD_INITIALIZED"
  if [ "$MODE" = "first" ] || [ "${INIT_RAN:-0}" -eq 1 ]; then
    initialized=1
  fi
  append_deploy_log "$MODE" "$initialized"
  echo ">>> 已写入部署记录: ${DEPLOY_LOG} (mode=${MODE}, initialized=${initialized})"
}

run_preflight_check() {
  if [ "$SKIP_CHECK" -eq 1 ]; then
    echo ">>> 跳过部署预检 (--skip-check)"
    return 0
  fi
  echo ">>> 运行部署预检 (scripts/pre-deploy-check.sh)..."
  bash "$ROOT/scripts/pre-deploy-check.sh"
}

case "$MODE" in
  release)
    run_preflight_check
    ensure_remote_dir
    deploy_release
    ;;
  frontend)
    run_preflight_check
    ensure_remote_dir
    build_frontend
    deploy_frontend
    remote_restart_frontend
    ;;
  first)
    run_preflight_check
    ensure_remote_dir
    build_frontend
    deploy_full
    remote_init
    remote_up
    ;;
  full)
    run_preflight_check
    ensure_remote_dir
    build_frontend
    deploy_full
    maybe_remote_init
    remote_up
    ;;
  migrate)
    run_preflight_check
    ensure_remote_dir
    deploy_full
    remote_migrate
    ;;
  backup)
    ensure_remote_dir
    remote_backup
    ;;
  up)
    run_preflight_check
    ensure_remote_dir
    remote_up
    ;;
  *)
    echo "用法: bash scripts/deploy.sh [--no-build] [--skip-check] {release|frontend|first|full|migrate|backup|up}" >&2
    exit 1
    ;;
esac

case "$MODE" in
  release|frontend|first|full|migrate|up)
    if [ -z "$RECORD_SNAPSHOT_SHA" ] && [ -f schema/snapshot.yaml ]; then
      RECORD_SNAPSHOT_SHA="$(snapshot_sha)"
    fi
    record_deployment
    ;;
esac

echo ""
echo "部署完成。"
echo "  CRM:      ${PUBLIC_URL}"
echo "  Directus: http://${DEPLOY_HOST}:${DIRECTUS_PORT}（可选，管理/调试）"
echo "  远程目录: ${DEPLOY_PATH}"
if [ "$RECORD_INITIALIZED" -eq 1 ] || [ "$MODE" = "first" ]; then
  echo "  部署类型: 首次初始化已完成（deploy/deploy.log initialized=true）"
elif local_deploy_initialized; then
  echo "  部署类型: 日常发版"
else
  echo "  部署类型: 同步完成（数据库尚未初始化，请执行 bash scripts/deploy.sh first）"
fi
