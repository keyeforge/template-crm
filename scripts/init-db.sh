#!/usr/bin/env bash
# 首次部署：创建 database/uploads 目录，初始化 Directus 系统库，应用 schema snapshot。
#
# 用法（项目根目录）:
#   bash scripts/init-db.sh          # 线上 / Docker（默认）
#   bash scripts/init-db.sh --local  # 本地 npm 包
#
# 行为:
#   - data.db 不存在 → directus bootstrap + schema apply + migrate:latest
#   - data.db 已存在但无用户 → 补建管理员（.env ADMIN_EMAIL / ADMIN_PASSWORD）
#   - data.db 已存在且有用户 → 仅 migrate-db（schema apply + migrate）

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

USE_LOCAL=0
if [ "${1:-}" = "--local" ]; then
  USE_LOCAL=1
fi

if [ ! -f .env ]; then
  echo "错误: 缺少 .env，请先 cp .env.example .env 并配置" >&2
  exit 1
fi

if [ ! -f schema/snapshot.yaml ]; then
  echo "错误: 缺少 schema/snapshot.yaml，请先运行 bash scripts/generate-snapshot.sh" >&2
  exit 1
fi

# shellcheck source=/dev/null
set -a
source .env
set +a

mkdir -p database uploads database/backups

if [ "$USE_LOCAL" -eq 0 ]; then
  # Directus 官方镜像以 node 用户 (uid 1000) 运行，root 创建的目录默认不可写
  if command -v chown >/dev/null 2>&1; then
    chown -R 1000:1000 database uploads 2>/dev/null || true
  fi
  chmod -R u+rwX,g+rwX database uploads 2>/dev/null || chmod 777 database uploads
fi

count_directus_users() {
  if [ ! -f database/data.db ]; then
    echo 0
    return
  fi
  if ! command -v sqlite3 >/dev/null 2>&1; then
    echo "错误: 需要 sqlite3 以检查 directus_users（Ubuntu: apt install sqlite3）" >&2
    exit 1
  fi
  sqlite3 database/data.db "SELECT COUNT(*) FROM directus_users;" 2>/dev/null || echo 0
}

run_bootstrap() {
  if [ "$USE_LOCAL" -eq 1 ]; then
    echo ">>> [本地] 执行 directus bootstrap..."
    if [ ! -d node_modules/directus ]; then
      npm install
    fi
    npx directus bootstrap
  else
    echo ">>> [Docker] 执行 directus bootstrap..."
    docker compose run --rm directus npx directus bootstrap
  fi
}

ensure_admin_user() {
  local email="${ADMIN_EMAIL:?请在 .env 中设置 ADMIN_EMAIL}"
  local password="${ADMIN_PASSWORD:?请在 .env 中设置 ADMIN_PASSWORD}"
  local role_id

  role_id=$(sqlite3 database/data.db "SELECT id FROM directus_roles WHERE name='Administrator' LIMIT 1;")
  if [ -z "$role_id" ]; then
    echo "错误: 未找到 Administrator 角色，无法补建管理员" >&2
    exit 1
  fi

  if [ "$USE_LOCAL" -eq 1 ]; then
    echo ">>> [本地] 补建管理员 ${email}..."
    npx directus users create --email "$email" --password "$password" --role "$role_id"
  else
    echo ">>> [Docker] 补建管理员 ${email}..."
    docker compose run --rm directus npx directus users create \
      --email "$email" --password "$password" --role "$role_id"
  fi
}

USER_COUNT=0
if [ -f database/data.db ]; then
  USER_COUNT=$(count_directus_users)
fi

if [ ! -f database/data.db ]; then
  run_bootstrap
elif [ "${USER_COUNT:-0}" -eq 0 ]; then
  echo ">>> 检测到 database/data.db 已存在但 directus_users 为空（常见于先 docker compose up 再 init）。"
  ensure_admin_user
else
  echo ">>> 检测到 database/data.db 已存在且有用户，跳过 bootstrap，仅执行 schema apply + migrate。"
fi

LOCAL_FLAG=""
if [ "$USE_LOCAL" -eq 1 ]; then
  LOCAL_FLAG="--local"
fi

bash scripts/migrate-db.sh $LOCAL_FLAG --skip-backup

# 远程部署标记（供本机无 deploy.log 时辅助判断；rsync 不同步 *.db，会保留此文件）
if [ "$USE_LOCAL" -eq 0 ]; then
  DEPLOYED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  cat > database/.initialized <<EOF
{"initialized":true,"deployed_at":"${DEPLOYED_AT}","admin_email":"${ADMIN_EMAIL}"}
EOF
  chown 1000:1000 database/.initialized 2>/dev/null || true
fi

if [ "$USE_LOCAL" -eq 1 ]; then
  echo ""
  echo ">>> [本地] 数据库初始化完成。请启动 Directus："
  echo "    npm run directus"
else
  echo ""
  echo "数据库初始化完成。"
  echo "  CRM:      http://localhost:\${FRONTEND_PORT:-8080}"
  echo "  Directus: http://localhost:\${DIRECTUS_PORT:-8055}"
fi

echo "  账号见 .env 中的 ADMIN_EMAIL / ADMIN_PASSWORD"
