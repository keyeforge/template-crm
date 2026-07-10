#!/usr/bin/env bash
# 首次部署预检：端口占用、远程目录占用、部署类型判定。
#
# 用法（项目根目录）:
#   bash scripts/pre-deploy-check.sh
#   bash scripts/pre-deploy-check.sh --json   # 机器可读输出
#
# 配置：deploy/deploy.env

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

JSON=0
if [ "${1:-}" = "--json" ]; then
  JSON=1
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
RSYNC_SSH="${RSYNC_SSH:-ssh}"

# shellcheck source=lib/deploy-log.sh
source "$ROOT/scripts/lib/deploy-log.sh"

LOCAL_DEPLOY_RECORDED=0
LOCAL_DEPLOY_INITIALIZED=0
LOCAL_RECORD_HOST=""
LOCAL_RECORD_PATH=""
LOCAL_RECORD_AT=""
LOCAL_RECORD_MODE=""
LOCAL_RECORD_INITIALIZED=0
read_deploy_log || true
if local_deploy_recorded; then
  LOCAL_DEPLOY_RECORDED=1
fi
if local_deploy_initialized; then
  LOCAL_DEPLOY_INITIALIZED=1
fi

SSH_TARGET="${DEPLOY_USER}@${DEPLOY_HOST}"

remote() {
  $RSYNC_SSH "$SSH_TARGET" "$@"
}

remote_bash() {
  # 专门用于执行 bash 脚本，正确传递参数
  $RSYNC_SSH "$SSH_TARGET" bash -s -- "$@"
}

log() {
  if [ "$JSON" -eq 0 ]; then
    echo "$@"
  fi
}

warn() {
  if [ "$JSON" -eq 0 ]; then
    echo "⚠️  $*" >&2
  fi
}

fail() {
  if [ "$JSON" -eq 0 ]; then
    echo "❌ $*" >&2
  fi
}

# ── SSH 连通性 ─────────────────────────────────────────────
log ">>> 检查 SSH 连通性: ${SSH_TARGET}"
if ! remote "echo ok" >/dev/null 2>&1; then
  fail "无法 SSH 连接 ${SSH_TARGET}，请检查密钥/网络/DEPLOY_HOST"
  exit 1
fi
log "✓ SSH 连通"

# ── 远程预检（单次 SSH 减少往返）────────────────────────────
REMOTE_SCRIPT=$(cat <<'REMOTE_EOF'
set -euo pipefail
DEPLOY_PATH="$1"
FRONTEND_PORT="$2"
DIRECTUS_PORT="$3"

port_in_use() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -tlnH 2>/dev/null | awk -v p=":${port}" '$4 ~ p"$" {found=1} END {exit !found}'
    return
  fi
  if command -v lsof >/dev/null 2>&1; then
    lsof -iTCP:"${port}" -sTCP:LISTEN -P -n >/dev/null 2>&1
    return
  fi
  if command -v netstat >/dev/null 2>&1; then
    netstat -tln 2>/dev/null | grep -q ":${port} "
    return
  fi
  return 2
}

port_owner() {
  local port="$1"
  if command -v ss >/dev/null 2>&1; then
    ss -tlnpH 2>/dev/null | awk -v p=":${port}" '$4 ~ p"$" {print; exit}'
    return
  fi
  if command -v lsof >/dev/null 2>&1; then
    lsof -iTCP:"${port}" -sTCP:LISTEN -P -n 2>/dev/null | tail -n +2 | head -1
    return
  fi
  echo "unknown"
}

dir_is_available() {
  local p="$1"
  if [ ! -e "$p" ]; then
    return 0
  fi
  if [ ! -d "$p" ]; then
    return 1
  fi
  if [ "$(ls -A "$p" 2>/dev/null | wc -l | tr -d ' ')" -eq 0 ]; then
    return 0
  fi
  return 1
}

# 远程目录状态（仅用于冲突检测，不用于判定首次/日常发版）
remote_dir_status="empty"
if [ -d "${DEPLOY_PATH}" ] && [ "$(ls -A "${DEPLOY_PATH}" 2>/dev/null | wc -l | tr -d ' ')" -gt 0 ]; then
  if [ -f "${DEPLOY_PATH}/docker-compose.yml" ] && [ -f "${DEPLOY_PATH}/.env" ]; then
    remote_dir_status="nodemp"
  else
    remote_dir_status="conflict"
  fi
fi

# 目录详情
dir_exists=0
dir_nonempty=0
has_compose=0
has_env=0
has_db=0
has_frontend_dist=0
file_count=0

if [ -d "${DEPLOY_PATH}" ]; then
  dir_exists=1
  file_count=$(find "${DEPLOY_PATH}" -mindepth 1 -maxdepth 2 2>/dev/null | wc -l | tr -d ' ')
  if [ "$file_count" -gt 0 ]; then
    dir_nonempty=1
  fi
  [ -f "${DEPLOY_PATH}/docker-compose.yml" ] && has_compose=1
  [ -f "${DEPLOY_PATH}/.env" ] && has_env=1
  [ -f "${DEPLOY_PATH}/database/data.db" ] && has_db=1
  [ -d "${DEPLOY_PATH}/frontend/dist" ] && [ "$(ls -A "${DEPLOY_PATH}/frontend/dist" 2>/dev/null | wc -l | tr -d ' ')" -gt 0 ] && has_frontend_dist=1
fi

# 端口
fe_port_used=0
fe_port_owner=""
du_port_used=0
du_port_owner=""

if port_in_use "${FRONTEND_PORT}"; then
  fe_port_used=1
  fe_port_owner=$(port_owner "${FRONTEND_PORT}")
fi
if port_in_use "${DIRECTUS_PORT}"; then
  du_port_used=1
  du_port_owner=$(port_owner "${DIRECTUS_PORT}")
fi

# Docker 前置
docker_ok=0
compose_ok=0
command -v docker >/dev/null 2>&1 && docker_ok=1
docker compose version >/dev/null 2>&1 && compose_ok=1

# 扫描可用端口（供 Agent 呈现给用户选择）
FE_CANDIDATES="8080 8081 8082 8090 8888 9000 9080 3000 5173"
DU_CANDIDATES="8055 8056 8057 9055 9056 9057"

available_fe_ports=""
available_fe_count=0
for p in $FE_CANDIDATES; do
  if ! port_in_use "$p"; then
    if [ -n "$available_fe_ports" ]; then
      available_fe_ports="${available_fe_ports},$p"
    else
      available_fe_ports="$p"
    fi
    available_fe_count=$((available_fe_count + 1))
  fi
done

available_du_ports=""
available_du_count=0
for p in $DU_CANDIDATES; do
  if ! port_in_use "$p"; then
    if [ -n "$available_du_ports" ]; then
      available_du_ports="${available_du_ports},$p"
    else
      available_du_ports="$p"
    fi
    available_du_count=$((available_du_count + 1))
  fi
done

base_name=$(basename "${DEPLOY_PATH}")
parent_dir=$(dirname "${DEPLOY_PATH}")

# 构建可用路径列表（须远程不存在或为空）
available_paths=""
first_path=""
first_fe_port=""
if [ -n "$available_fe_ports" ]; then
  first_fe_port=$(echo "$available_fe_ports" | cut -d',' -f1)
  first_path="${parent_dir}/${base_name}-${first_fe_port}"

  old_ifs="$IFS"
  IFS=','
  for p in $available_fe_ports; do
    candidate_path="${parent_dir}/${base_name}-${p}"
    if ! dir_is_available "$candidate_path"; then
      continue
    fi
    if [ -n "$available_paths" ]; then
      available_paths="${available_paths},${candidate_path}"
    else
      available_paths="$candidate_path"
    fi
  done
  IFS="$old_ifs"
fi

# 兼容旧字段：取第一个可用项
suggest_fe_port="${first_fe_port:-$FRONTEND_PORT}"
suggest_du_port=$(echo "$available_du_ports" | cut -d',' -f1)
[ -z "$suggest_du_port" ] && suggest_du_port="$DIRECTUS_PORT"
suggest_path="${first_path:-${parent_dir}/${base_name}-${suggest_fe_port}}"
if ! dir_is_available "$suggest_path"; then
  suggest_path=$(echo "$available_paths" | cut -d',' -f1)
fi

# 捆绑部署方案：前端端口 + Directus 端口 + 部署目录（目录须可用、端口须空闲）
deploy_options=""
option_count=0
fe_ports_to_try="${FRONTEND_PORT} ${FE_CANDIDATES}"
du_ports_to_try="${DIRECTUS_PORT} ${DU_CANDIDATES}"
fe_seen=""
for fe_p in $fe_ports_to_try; do
  if [ -n "$fe_seen" ] && printf ' %s ' "$fe_seen" | grep -Fq " ${fe_p} "; then
    continue
  fi
  fe_seen="${fe_seen} ${fe_p}"
  if port_in_use "$fe_p"; then
    continue
  fi
  du_p=""
  for candidate_du in $du_ports_to_try; do
    if ! port_in_use "$candidate_du"; then
      du_p="$candidate_du"
      break
    fi
  done
  [ -z "$du_p" ] && continue
  opt_path="${parent_dir}/${base_name}-${fe_p}"
  if ! dir_is_available "$opt_path"; then
    continue
  fi
  if [ -n "$deploy_options" ]; then
    deploy_options="${deploy_options}|${fe_p}:${du_p}:${opt_path}"
  else
    deploy_options="${fe_p}:${du_p}:${opt_path}"
  fi
  option_count=$((option_count + 1))
done

printf 'REMOTE_DIR_STATUS=%s\n' "$remote_dir_status"
printf 'DIR_EXISTS=%s\n' "$dir_exists"
printf 'DIR_NONEMPTY=%s\n' "$dir_nonempty"
printf 'FILE_COUNT=%s\n' "$file_count"
printf 'HAS_COMPOSE=%s\n' "$has_compose"
printf 'HAS_ENV=%s\n' "$has_env"
printf 'HAS_DB=%s\n' "$has_db"
printf 'HAS_FRONTEND_DIST=%s\n' "$has_frontend_dist"
printf 'FE_PORT_USED=%s\n' "$fe_port_used"
printf 'FE_PORT_OWNER="%s"\n' "$fe_port_owner"
printf 'DU_PORT_USED=%s\n' "$du_port_used"
printf 'DU_PORT_OWNER="%s"\n' "$du_port_owner"
printf 'DOCKER_OK=%s\n' "$docker_ok"
printf 'COMPOSE_OK=%s\n' "$compose_ok"
printf 'SUGGEST_FE_PORT=%s\n' "$suggest_fe_port"
printf 'SUGGEST_DU_PORT=%s\n' "$suggest_du_port"
printf 'SUGGEST_PATH="%s"\n' "$suggest_path"
printf 'AVAILABLE_FE_PORTS="%s"\n' "$available_fe_ports"
printf 'AVAILABLE_DU_PORTS="%s"\n' "$available_du_ports"
printf 'AVAILABLE_PATHS="%s"\n' "$available_paths"
printf 'AVAILABLE_FE_COUNT=%s\n' "$available_fe_count"
printf 'AVAILABLE_DU_COUNT=%s\n' "$available_du_count"
printf 'DEPLOY_OPTIONS="%s"\n' "$deploy_options"
printf 'DEPLOY_OPTION_COUNT=%s\n' "$option_count"
REMOTE_EOF
)

RESULT=$(remote_bash "${DEPLOY_PATH}" "${FRONTEND_PORT}" "${DIRECTUS_PORT}" <<< "$REMOTE_SCRIPT")

eval "$RESULT"

# 首次 / 日常发版：本机 deploy/deploy.log 中 initialized=true（或 mode=first/init）
if [ "$LOCAL_DEPLOY_INITIALIZED" -eq 1 ]; then
  DEPLOY_TYPE="existing"
elif [ "${REMOTE_DIR_STATUS}" = "conflict" ]; then
  DEPLOY_TYPE="first_conflict"
else
  DEPLOY_TYPE="first"
fi

BLOCKERS=0
WARNINGS=0

if [ "$JSON" -eq 1 ]; then
  echo "{"
  echo "  \"ssh_target\": \"${SSH_TARGET}\","
  echo "  \"deploy_path\": \"${DEPLOY_PATH}\","
  echo "  \"frontend_port\": ${FRONTEND_PORT},"
  echo "  \"directus_port\": ${DIRECTUS_PORT},"
  echo "  \"public_url\": \"${PUBLIC_URL}\","
  echo "  \"deploy_type\": \"${DEPLOY_TYPE}\","
  echo "  \"remote_dir_status\": \"${REMOTE_DIR_STATUS}\","
  echo "  \"local_deploy_recorded\": $([ "$LOCAL_DEPLOY_RECORDED" -eq 1 ] && echo true || echo false),"
  echo "  \"local_deploy_initialized\": $([ "$LOCAL_DEPLOY_INITIALIZED" -eq 1 ] && echo true || echo false),"
  echo "  \"recorded_deploy_host\": \"${LOCAL_RECORD_HOST}\","
  echo "  \"recorded_deploy_path\": \"${LOCAL_RECORD_PATH}\","
  echo "  \"dir_exists\": ${DIR_EXISTS},"
  echo "  \"dir_nonempty\": ${DIR_NONEMPTY},"
  echo "  \"has_compose\": ${HAS_COMPOSE},"
  echo "  \"has_env\": ${HAS_ENV},"
  echo "  \"has_db\": ${HAS_DB},"
  echo "  \"has_frontend_dist\": ${HAS_FRONTEND_DIST},"
  echo "  \"frontend_port_used\": ${FE_PORT_USED},"
  echo "  \"directus_port_used\": ${DU_PORT_USED},"
  echo "  \"docker_ok\": ${DOCKER_OK},"
  echo "  \"compose_ok\": ${COMPOSE_OK},"
  echo "  \"suggest_frontend_port\": ${SUGGEST_FE_PORT},"
  echo "  \"suggest_directus_port\": ${SUGGEST_DU_PORT},"
  echo "  \"suggest_deploy_path\": \"${SUGGEST_PATH}\""
  # 第二个块会追加更多字段
fi

log ""
log "═══════════════════════════════════════════════════════"
log " nodemp 部署预检 — ${SSH_TARGET}"
log "═══════════════════════════════════════════════════════"
log ""
log "配置摘要:"
log "  远程目录:   ${DEPLOY_PATH}"
log "  前端端口:   ${FRONTEND_PORT}  (nginx → CRM)"
log "  Directus:   ${DIRECTUS_PORT}"
log "  PUBLIC_URL: ${PUBLIC_URL}"
if [ "$LOCAL_DEPLOY_INITIALIZED" -eq 1 ]; then
  log "  部署日志:   ✓ 已初始化（${DEPLOY_LOG}）"
  log "              ${LOCAL_RECORD_HOST}:${LOCAL_RECORD_PATH}"
  [ -n "${LOCAL_RECORD_AT:-}" ] && log "              最近: ${LOCAL_RECORD_AT}"
elif [ "$LOCAL_DEPLOY_RECORDED" -eq 1 ]; then
  log "  部署日志:   ⚠ 有发版记录但未标记 initialized（可能只跑过 frontend/full 未 init）"
  log "              ${LOCAL_RECORD_HOST}:${LOCAL_RECORD_PATH}"
  [ -n "${LOCAL_RECORD_AT:-}" ] && log "              最近: ${LOCAL_RECORD_AT} (mode=${LOCAL_RECORD_MODE:-?})"
elif [ -n "$LOCAL_RECORD_HOST" ]; then
  log "  部署日志:   ⚠ 与当前配置不一致（${LOCAL_RECORD_HOST}:${LOCAL_RECORD_PATH}）"
else
  log "  部署日志:   无（${DEPLOY_LOG} 不存在或尚无匹配记录）"
fi
log ""

case "$DEPLOY_TYPE" in
  existing)
    log "部署类型: 日常发版（deploy/deploy.log 已标记 initialized）"
    log "  ✓ ${LOCAL_RECORD_HOST}:${LOCAL_RECORD_PATH}"
    [ -n "${LOCAL_RECORD_AT:-}" ] && log "  最近部署: ${LOCAL_RECORD_AT}"
    ;;
  first)
    log "部署类型: 首次部署（deploy/deploy.log 尚无 initialized 记录）"
    if [ "${REMOTE_DIR_STATUS}" = "nodemp" ]; then
      warn "  远程目录已有 nodemp 项目文件；若曾 deploy:full 未 init，deploy.sh 会自动补初始化"
    fi
    if [ "$LOCAL_DEPLOY_RECORDED" -eq 1 ]; then
      warn "  本机有发版记录但未 initialized，请执行 npm run deploy:first 完成建库"
    fi
    ;;
  first_conflict)
    log "部署类型: 首次部署 — 但目标目录非空且不是 nodemp 项目"
    ;;
esac

log ""
log "── 远程环境 ──"
if [ "$DOCKER_OK" -eq 1 ] && [ "$COMPOSE_OK" -eq 1 ]; then
  log "  ✓ Docker + Docker Compose 可用"
else
  BLOCKERS=$((BLOCKERS + 1))
  fail "  缺少 Docker 或 docker compose，请先安装"
fi

log ""
if [ "$DEPLOY_TYPE" = "first" ] || [ "$DEPLOY_TYPE" = "first_conflict" ]; then
  log "── 首次部署必查（目录与端口）──"
  if [ "${REMOTE_DIR_STATUS}" = "conflict" ]; then
    BLOCKERS=$((BLOCKERS + 1))
    fail "  部署目录 ${DEPLOY_PATH} 已被占用（${FILE_COUNT} 项，非 nodemp 项目）"
  elif [ "$DIR_EXISTS" -eq 0 ] || [ "$DIR_NONEMPTY" -eq 0 ]; then
    log "  ✓ 部署目录 ${DEPLOY_PATH} 可用（不存在或为空）"
  elif [ "${REMOTE_DIR_STATUS}" = "nodemp" ]; then
    warn "  部署目录 ${DEPLOY_PATH} 已有 nodemp 项目文件（可继续 deploy:first 补初始化）"
  fi

  if [ "$FE_PORT_USED" -eq 1 ]; then
    BLOCKERS=$((BLOCKERS + 1))
    fail "  前端端口 ${FRONTEND_PORT} 已被占用"
    [ -n "$FE_PORT_OWNER" ] && fail "    占用者: ${FE_PORT_OWNER}"
  else
    log "  ✓ 前端端口 ${FRONTEND_PORT} 可用"
  fi

  if [ "$DU_PORT_USED" -eq 1 ]; then
    BLOCKERS=$((BLOCKERS + 1))
    fail "  Directus 端口 ${DIRECTUS_PORT} 已被占用"
    [ -n "$DU_PORT_OWNER" ] && fail "    占用者: ${DU_PORT_OWNER}"
  else
    log "  ✓ Directus 端口 ${DIRECTUS_PORT} 可用"
  fi
elif [ "$DEPLOY_TYPE" = "existing" ]; then
  log "── 目录与端口（日常发版）──"
  if [ "$DIR_EXISTS" -eq 0 ]; then
    BLOCKERS=$((BLOCKERS + 1))
    fail "  部署目录 ${DEPLOY_PATH} 不存在"
  elif [ "${REMOTE_DIR_STATUS}" = "conflict" ]; then
    BLOCKERS=$((BLOCKERS + 1))
    fail "  部署目录 ${DEPLOY_PATH} 被其他项目占用（${FILE_COUNT} 项）"
  else
    log "  ✓ 部署目录 ${DEPLOY_PATH} 就绪"
    [ "$HAS_DB" -eq 1 ] && log "    · 已有 database/data.db"
    [ "$HAS_FRONTEND_DIST" -eq 1 ] && log "    · 已有 frontend/dist"
  fi
  [ "$FE_PORT_USED" -eq 1 ] && log "  · 前端端口 ${FRONTEND_PORT} 监听中（预期）" || warn "  前端端口 ${FRONTEND_PORT} 未监听，容器可能未运行"
  [ "$DU_PORT_USED" -eq 1 ] && log "  · Directus 端口 ${DIRECTUS_PORT} 监听中" || log "  · Directus 端口 ${DIRECTUS_PORT} 未监听（可选）"
fi

print_bundled_deploy_options() {
  local options_csv="$1"
  local i=1
  log ""
  log "── 可用部署方案（请整组选择，前端端口 + Directus 端口 + 目录）──"
  if [ -z "$options_csv" ]; then
    fail "  未找到可用部署方案，请手动指定或释放占用的目录/端口"
    return
  fi
  IFS='|' read -r -a option_items <<< "$options_csv"
  for opt in "${option_items[@]}"; do
    IFS=':' read -r fe_p du_p opt_path <<< "$opt"
    log "  [${i}] 前端 ${fe_p} · Directus ${du_p} · ${opt_path}"
    log "      CRM: http://${DEPLOY_HOST}:${fe_p}"
    i=$((i + 1))
  done
}

json_deploy_options_array() {
  local options_csv="$1"
  if [ -z "$options_csv" ]; then
    echo "[]"
    return
  fi
  local out="["
  local first=1
  local i=1
  IFS='|' read -r -a option_items <<< "$options_csv"
  for opt in "${option_items[@]}"; do
    IFS=':' read -r fe_p du_p opt_path <<< "$opt"
    [ "$first" -eq 1 ] || out+=", "
    out+="{"
    out+="\"index\": ${i}, "
    out+="\"deploy_path\": \"${opt_path}\", "
    out+="\"frontend_port\": ${fe_p}, "
    out+="\"directus_port\": ${du_p}, "
    out+="\"public_url\": \"http://${DEPLOY_HOST}:${fe_p}\""
    out+="}"
    first=0
    i=$((i + 1))
  done
  out+="]"
  echo "$out"
}

json_array_from_csv() {
  local csv="$1"
  if [ -z "$csv" ]; then
    echo "[]"
    return
  fi
  local out="["
  local first=1
  IFS=',' read -r -a items <<< "$csv"
  for item in "${items[@]}"; do
    [ "$first" -eq 1 ] || out+=", "
    out+="\"${item}\""
    first=0
  done
  out+="]"
  echo "$out"
}

if [ "$BLOCKERS" -gt 0 ] || [ "$WARNINGS" -gt 0 ]; then
  if [ "$FE_PORT_USED" -eq 1 ] || [ "$DU_PORT_USED" -eq 1 ] || [ "${REMOTE_DIR_STATUS}" = "conflict" ] || [ "$DEPLOY_TYPE" = "first_conflict" ]; then
    print_bundled_deploy_options "${DEPLOY_OPTIONS:-}"
    log ""
    log "⏸  预检发现冲突 — 请 Agent 将上述捆绑方案呈现给用户，等待用户选择编号后再继续。"
    log "   不要自动修改配置；用户确认后执行:"
    log "   bash scripts/apply-deploy-config.sh <目录> <前端端口> <Directus端口>"
    log "   然后重跑 bash scripts/pre-deploy-check.sh"
  fi
fi

if [ "$JSON" -eq 1 ]; then
  echo "  ,\"available_deploy_options\": $(json_deploy_options_array "${DEPLOY_OPTIONS:-}")"
  echo "  ,\"available_frontend_ports\": $(json_array_from_csv "${AVAILABLE_FE_PORTS:-}")"
  echo "  ,\"available_directus_ports\": $(json_array_from_csv "${AVAILABLE_DU_PORTS:-}")"
  echo "  ,\"available_deploy_paths\": $(json_array_from_csv "${AVAILABLE_PATHS:-}")"
  echo "  ,\"blockers\": ${BLOCKERS}"
  echo "  ,\"warnings\": ${WARNINGS}"
  echo "  ,\"needs_user_choice\": $([ "$BLOCKERS" -gt 0 ] || [ "$WARNINGS" -gt 0 ] && echo true || echo false)"
  echo "  ,\"ready\": $([ "$BLOCKERS" -eq 0 ] && echo true || echo false)"
  echo "}"
fi

log ""
if [ "$BLOCKERS" -eq 0 ]; then
  log "✅ 预检通过，可继续部署。"
  case "$DEPLOY_TYPE" in
    first) log "   下一步: npm run deploy:first（同步 + 建库 + 启动 compose，一步完成）" ;;
    existing) log "   下一步: npm run deploy（日常：前后端同步，snapshot 变更时自动 migrate）" ;;
  esac
  exit 0
else
  log "❌ 预检未通过（${BLOCKERS} 项阻塞）。请先解决冲突再部署。"
  exit 1
fi
