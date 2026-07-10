#!/usr/bin/env bash
# 用户选定部署方案后，同步更新 deploy/deploy.env、根目录 .env 与 nginx 部署注释。
#
# 用法（项目根目录）:
#   bash scripts/apply-deploy-config.sh <DEPLOY_PATH> <FRONTEND_PORT> <DIRECTUS_PORT>
#   bash scripts/apply-deploy-config.sh --option 2   # 按预检 JSON 的 available_deploy_options 编号
#
# 示例:
#   bash scripts/apply-deploy-config.sh /root/web/nodemp-8081 8081 8056

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DEPLOY_ENV="${DEPLOY_ENV:-$ROOT/deploy/deploy.env}"
ENV_FILE="${ENV_FILE:-$ROOT/.env}"
NGINX_CONF="${NGINX_CONF:-$ROOT/deploy/nginx/default.conf}"

usage() {
  echo "用法: $0 <DEPLOY_PATH> <FRONTEND_PORT> <DIRECTUS_PORT>" >&2
  echo "  或: $0 --option <编号>   # 从 pre-deploy-check.sh --json 的 available_deploy_options 选取" >&2
  exit 1
}

set_kv() {
  local file="$1" key="$2" value="$3"
  if [ ! -f "$file" ]; then
    echo "错误: 文件不存在 $file" >&2
    exit 1
  fi
  if grep -q "^${key}=" "$file" 2>/dev/null; then
    if [[ "${OSTYPE:-}" == darwin* ]]; then
      sed -i '' "s|^${key}=.*|${key}=${value}|" "$file"
    else
      sed -i "s|^${key}=.*|${key}=${value}|" "$file"
    fi
  else
    echo "${key}=${value}" >>"$file"
  fi
}

set_kv_or_comment() {
  local file="$1" key="$2" value="$3"
  if grep -q "^${key}=" "$file" 2>/dev/null; then
    set_kv "$file" "$key" "$value"
  elif grep -q "^# ${key}=" "$file" 2>/dev/null; then
    if [[ "${OSTYPE:-}" == darwin* ]]; then
      sed -i '' "s|^# ${key}=.*|${key}=${value}|" "$file"
    else
      sed -i "s|^# ${key}=.*|${key}=${value}|" "$file"
    fi
  else
    echo "${key}=${value}" >>"$file"
  fi
}

update_nginx_deploy_comment() {
  local deploy_path="$1"
  local frontend_port="$2"
  local directus_port="$3"
  local public_url="$4"

  if [ ! -f "$NGINX_CONF" ]; then
    echo "警告: nginx 配置不存在 $NGINX_CONF，跳过" >&2
    return
  fi

  local marker="# nodemp deploy:"
  local comment="${marker} CRM ${public_url} | FE_PORT=${frontend_port} | DU_PORT=${directus_port} | PATH=${deploy_path}"

  if grep -q "^${marker}" "$NGINX_CONF"; then
    if [[ "${OSTYPE:-}" == darwin* ]]; then
      sed -i '' "s|^${marker}.*|${comment}|" "$NGINX_CONF"
    else
      sed -i "s|^${marker}.*|${comment}|" "$NGINX_CONF"
    fi
  else
    local tmp
    tmp="$(mktemp)"
    printf '%s\n' "$comment" >"$tmp"
    cat "$NGINX_CONF" >>"$tmp"
    mv "$tmp" "$NGINX_CONF"
  fi
}

if [ "${1:-}" = "--option" ]; then
  opt_index="${2:-}"
  [ -z "$opt_index" ] && usage
  if ! command -v jq >/dev/null 2>&1; then
    echo "错误: --option 需要 jq，请先安装 jq" >&2
    exit 1
  fi
  json=$(bash scripts/pre-deploy-check.sh --json)
  DEPLOY_PATH=$(echo "$json" | jq -r --argjson i "$opt_index" '.available_deploy_options[] | select(.index == $i) | .deploy_path')
  FRONTEND_PORT=$(echo "$json" | jq -r --argjson i "$opt_index" '.available_deploy_options[] | select(.index == $i) | .frontend_port')
  DIRECTUS_PORT=$(echo "$json" | jq -r --argjson i "$opt_index" '.available_deploy_options[] | select(.index == $i) | .directus_port')
  if [ -z "$DEPLOY_PATH" ] || [ "$DEPLOY_PATH" = "null" ]; then
    echo "错误: 预检结果中无编号 ${opt_index} 的部署方案" >&2
    exit 1
  fi
else
  DEPLOY_PATH="${1:-}"
  FRONTEND_PORT="${2:-}"
  DIRECTUS_PORT="${3:-}"
  if [ -z "$DEPLOY_PATH" ] || [ -z "$FRONTEND_PORT" ] || [ -z "$DIRECTUS_PORT" ]; then
    usage
  fi
fi

if [ ! -f "$DEPLOY_ENV" ]; then
  echo "错误: 缺少 $DEPLOY_ENV" >&2
  echo "请先执行: cp deploy/deploy.env.example deploy/deploy.env" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "$DEPLOY_ENV"
DEPLOY_HOST="${DEPLOY_HOST:?请在 deploy/deploy.env 中设置 DEPLOY_HOST}"
PUBLIC_URL="http://${DEPLOY_HOST}:${FRONTEND_PORT}"

echo ">>> 更新部署配置"
echo "    DEPLOY_PATH=${DEPLOY_PATH}"
echo "    FRONTEND_PORT=${FRONTEND_PORT}"
echo "    DIRECTUS_PORT=${DIRECTUS_PORT}"
echo "    PUBLIC_URL=${PUBLIC_URL}"

set_kv "$DEPLOY_ENV" DEPLOY_PATH "$DEPLOY_PATH"
set_kv "$DEPLOY_ENV" FRONTEND_PORT "$FRONTEND_PORT"
set_kv "$DEPLOY_ENV" DIRECTUS_PORT "$DIRECTUS_PORT"
set_kv "$DEPLOY_ENV" PUBLIC_URL "$PUBLIC_URL"

if [ -f "$ENV_FILE" ]; then
  set_kv "$ENV_FILE" FRONTEND_PORT "$FRONTEND_PORT"
  set_kv "$ENV_FILE" DIRECTUS_PORT "$DIRECTUS_PORT"
  set_kv_or_comment "$ENV_FILE" PUBLIC_URL "$PUBLIC_URL"
  echo ">>> 已更新 ${ENV_FILE}"
else
  echo "警告: ${ENV_FILE} 不存在，仅更新 deploy/deploy.env" >&2
fi

update_nginx_deploy_comment "$DEPLOY_PATH" "$FRONTEND_PORT" "$DIRECTUS_PORT" "$PUBLIC_URL"
echo ">>> 已更新 ${NGINX_CONF} 部署注释（容器内仍监听 80，反代 directus:8055；宿主机端口由 FRONTEND_PORT 映射）"

echo ""
echo "✅ 配置已同步。请重跑预检:"
echo "   bash scripts/pre-deploy-check.sh"
