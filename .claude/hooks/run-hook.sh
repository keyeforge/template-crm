#!/usr/bin/env bash
# SessionStart 入口：记录 Claude 配置与会话上下文，再执行目标 hook。
# 用法: run-hook.sh <hook-name>   例如 run-hook.sh ensure-devtools
set -euo pipefail

HOOK_NAME="${1:?usage: run-hook.sh <hook-name>}"
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${CLAUDE_PROJECT_DIR:-$(cd "$HOOK_DIR/../.." && pwd)}"
TARGET="$HOOK_DIR/${HOOK_NAME}.sh"

# shellcheck source=_log.sh
source "$HOOK_DIR/_log.sh"
claude_log_init
claude_log_set_component session-start

claude_log "=== SessionStart ==="
claude_log "hook: $HOOK_NAME"
claude_log "project: $PROJECT_ROOT"
claude_log "platform: $(uname -s 2>/dev/null || echo unknown)"
claude_log "cwd: $(pwd)"
claude_log "user: $(whoami 2>/dev/null || echo unknown)"
claude_log "log file: $CLAUDE_LOG_FILE"
claude_log "CLAUDE_ENV_FILE=${CLAUDE_ENV_FILE:-<unset>}"

claude_log_config_snapshot "$PROJECT_ROOT"

read_hook_stdin() {
  if [[ -t 0 ]]; then
    echo ""
    return 0
  fi
  python3 - <<'PY' 2>/dev/null || true
import select
import sys

if select.select([sys.stdin], [], [], 1.0)[0]:
    sys.stdout.write(sys.stdin.read())
PY
}

HOOK_STDIN="$(read_hook_stdin)"
if [[ -n "$HOOK_STDIN" ]]; then
  claude_log "hook stdin: $HOOK_STDIN"
elif [[ -t 0 ]]; then
  claude_log "hook stdin: <none (manual run)>"
else
  claude_log "hook stdin: <empty>"
fi

if [[ ! -f "$TARGET" ]]; then
  claude_log "error: hook script not found: $TARGET"
  exit 1
fi

claude_log "executing: $TARGET"
exec bash "$TARGET"
