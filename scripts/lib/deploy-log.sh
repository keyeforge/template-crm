# 本机部署日志（deploy/deploy.log，JSON Lines）
# 由 deploy.sh / pre-deploy-check.sh source，勿直接执行。
#
# 字段说明:
#   initialized   — 数据库是否已完成首次初始化（bootstrap + schema）；用于区分首次 / 日常发版
#   snapshot_sha  — 发版时 schema/snapshot.yaml 的 sha256；日常 deploy 据此判断是否 migrate

DEPLOY_LOG="${DEPLOY_LOG:-${ROOT:?ROOT}/deploy/deploy.log}"
LEGACY_DEPLOY_RECORD="${LEGACY_DEPLOY_RECORD:-${ROOT}/deploy/deployed.json}"
LEGACY_DEPLOY_ENV="${LEGACY_DEPLOY_ENV:-${ROOT}/deploy/deployed.env}"

read_deploy_log() {
  LOCAL_RECORD_HOST=""
  LOCAL_RECORD_PATH=""
  LOCAL_RECORD_AT=""
  LOCAL_RECORD_MODE=""
  LOCAL_RECORD_INITIALIZED=0
  LOCAL_RECORD_SNAPSHOT_SHA=""

  migrate_legacy_deploy_records

  if [ ! -f "$DEPLOY_LOG" ]; then
    return 1
  fi

  eval "$(DEPLOY_LOG_FILE="$DEPLOY_LOG" \
    DEPLOY_HOST="$DEPLOY_HOST" \
    DEPLOY_PATH="$DEPLOY_PATH" \
    node <<'NODE'
const fs = require('fs');
const file = process.env.DEPLOY_LOG_FILE;
const host = process.env.DEPLOY_HOST;
const path = process.env.DEPLOY_PATH;
const q = (v) => JSON.stringify(v ?? '');
let match = null;
let initialized = false;
for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
  if (!line.trim()) continue;
  try {
    const entry = JSON.parse(line);
    if (entry.host !== host || entry.path !== path) continue;
    match = entry;
    if (
      entry.initialized === true
      || entry.mode === 'init'
      || entry.mode === 'first'
    ) {
      initialized = true;
    }
  } catch {
    // skip malformed lines
  }
}
if (match) {
  console.log(`LOCAL_RECORD_HOST=${q(match.host)}`);
  console.log(`LOCAL_RECORD_PATH=${q(match.path)}`);
  console.log(`LOCAL_RECORD_AT=${q(match.deployed_at)}`);
  console.log(`LOCAL_RECORD_MODE=${q(match.mode)}`);
  console.log(`LOCAL_RECORD_INITIALIZED=${initialized ? 1 : 0}`);
  console.log(`LOCAL_RECORD_SNAPSHOT_SHA=${q(match.snapshot_sha || '')}`);
}
NODE
)"
}

append_deploy_log() {
  local mode="${1:-deploy}"
  local initialized="${2:-0}"
  local file="${3:-$DEPLOY_LOG}"
  mkdir -p "$(dirname "$file")"
  DEPLOY_LOG_FILE="$file" \
    DEPLOY_HOST="$DEPLOY_HOST" \
    DEPLOY_PATH="$DEPLOY_PATH" \
    FRONTEND_PORT="$FRONTEND_PORT" \
    DIRECTUS_PORT="$DIRECTUS_PORT" \
    PUBLIC_URL="$PUBLIC_URL" \
    DEPLOY_MODE="$mode" \
    DEPLOY_INITIALIZED="$initialized" \
    RECORD_SNAPSHOT_SHA="${RECORD_SNAPSHOT_SHA:-}" \
    node <<'NODE'
const fs = require('fs');
const entry = {
  host: process.env.DEPLOY_HOST,
  path: process.env.DEPLOY_PATH,
  frontend_port: Number(process.env.FRONTEND_PORT),
  directus_port: Number(process.env.DIRECTUS_PORT),
  public_url: process.env.PUBLIC_URL,
  mode: process.env.DEPLOY_MODE,
  initialized: process.env.DEPLOY_INITIALIZED === '1',
  deployed_at: new Date().toISOString(),
};
if (process.env.RECORD_SNAPSHOT_SHA) {
  entry.snapshot_sha = process.env.RECORD_SNAPSHOT_SHA;
}
fs.appendFileSync(process.env.DEPLOY_LOG_FILE, `${JSON.stringify(entry)}\n`);
NODE
}

append_deploy_log_entry() {
  local host="$1"
  local path="$2"
  local fe="${3:-8080}"
  local du="${4:-8055}"
  local url="${5:-}"
  local mode="${6:-import}"
  local at="${7:-}"
  local initialized="${8:-0}"

  DEPLOY_LOG_FILE="$DEPLOY_LOG" \
    DEPLOY_HOST="$host" \
    DEPLOY_PATH="$path" \
    FRONTEND_PORT="$fe" \
    DIRECTUS_PORT="$du" \
    PUBLIC_URL="$url" \
    DEPLOY_MODE="$mode" \
    DEPLOYED_AT="$at" \
    DEPLOY_INITIALIZED="$initialized" \
    node <<'NODE'
const fs = require('fs');
const entry = {
  host: process.env.DEPLOY_HOST,
  path: process.env.DEPLOY_PATH,
  frontend_port: Number(process.env.FRONTEND_PORT),
  directus_port: Number(process.env.DIRECTUS_PORT),
  public_url: process.env.PUBLIC_URL || null,
  mode: process.env.DEPLOY_MODE,
  initialized:
    process.env.DEPLOY_INITIALIZED === '1'
    || process.env.DEPLOY_MODE === 'init'
    || process.env.DEPLOY_MODE === 'first',
  deployed_at: process.env.DEPLOYED_AT || new Date().toISOString(),
};
if (entry.host && entry.path) {
  fs.appendFileSync(process.env.DEPLOY_LOG_FILE, `${JSON.stringify(entry)}\n`);
}
NODE
}

migrate_legacy_deploy_records() {
  if [ -f "$LEGACY_DEPLOY_RECORD" ]; then
    local host path fe du url at
    host=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).host||"")' "$LEGACY_DEPLOY_RECORD")
    path=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).path||"")' "$LEGACY_DEPLOY_RECORD")
    fe=$(node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); console.log(d.frontend_port??8080)' "$LEGACY_DEPLOY_RECORD")
    du=$(node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); console.log(d.directus_port??8055)' "$LEGACY_DEPLOY_RECORD")
    url=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).public_url||"")' "$LEGACY_DEPLOY_RECORD")
    at=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).deployed_at||"")' "$LEGACY_DEPLOY_RECORD")
    if [ -n "$host" ] && [ -n "$path" ]; then
      append_deploy_log_entry "$host" "$path" "$fe" "$du" "$url" "import" "$at" 0
    fi
    rm -f "$LEGACY_DEPLOY_RECORD"
  fi

  if [ -f "$LEGACY_DEPLOY_ENV" ]; then
    local host path fe du url at
    host=$(grep -E '^RECORDED_DEPLOY_HOST=' "$LEGACY_DEPLOY_ENV" | tail -1 | cut -d= -f2-)
    path=$(grep -E '^RECORDED_DEPLOY_PATH=' "$LEGACY_DEPLOY_ENV" | tail -1 | cut -d= -f2-)
    fe=$(grep -E '^FRONTEND_PORT=' "$LEGACY_DEPLOY_ENV" | tail -1 | cut -d= -f2-)
    du=$(grep -E '^DIRECTUS_PORT=' "$LEGACY_DEPLOY_ENV" | tail -1 | cut -d= -f2-)
    url=$(grep -E '^PUBLIC_URL=' "$LEGACY_DEPLOY_ENV" | tail -1 | cut -d= -f2-)
    at=$(grep -E '^DEPLOYED_AT=' "$LEGACY_DEPLOY_ENV" | tail -1 | cut -d= -f2-)
    if [ -n "$host" ] && [ -n "$path" ]; then
      append_deploy_log_entry "$host" "$path" "${fe:-8080}" "${du:-8055}" "$url" "import" "$at" 0
    fi
    rm -f "$LEGACY_DEPLOY_ENV"
  fi
}

local_deploy_recorded() {
  [ -n "${LOCAL_RECORD_HOST:-}" ] \
    && [ -n "${LOCAL_RECORD_PATH:-}" ] \
    && [ "$LOCAL_RECORD_HOST" = "$DEPLOY_HOST" ] \
    && [ "$LOCAL_RECORD_PATH" = "$DEPLOY_PATH" ]
}

local_deploy_initialized() {
  [ "${LOCAL_RECORD_INITIALIZED:-0}" -eq 1 ]
}
