#!/usr/bin/env bash
# Claude 项目 hook 共享日志 → .claude/logs/claude-YYYY-MM-DD.log

_claude_project_root() {
  if [[ -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    echo "$CLAUDE_PROJECT_DIR"
    return 0
  fi
  local hook_dir
  hook_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  (cd "$hook_dir/../.." && pwd)
}

claude_log_init() {
  if [[ -n "${CLAUDE_LOG_FILE:-}" ]]; then
    return 0
  fi

  local root logs_dir
  root="$(_claude_project_root)"
  logs_dir="$root/.claude/logs"
  mkdir -p "$logs_dir"
  CLAUDE_LOG_FILE="$logs_dir/claude-$(date +%Y-%m-%d).log"
  export CLAUDE_LOG_FILE
}

claude_log_set_component() {
  CLAUDE_LOG_COMPONENT="${1:-hook}"
  export CLAUDE_LOG_COMPONENT
}

claude_log() {
  claude_log_init
  local component="${CLAUDE_LOG_COMPONENT:-hook}"
  local line="[$(date '+%Y-%m-%d %H:%M:%S')] [${component}] $*"
  echo "$line" >>"$CLAUDE_LOG_FILE"
  echo "$line" >&2
}

claude_log_config_snapshot() {
  local root="$1"
  local f path

  claude_log "config snapshot (project: $root)"
  for f in settings.json settings.local.json; do
    path="$root/.claude/$f"
    if [[ -f "$path" ]]; then
      claude_log "  $f: $(tr '\n' ' ' <"$path" | sed 's/  */ /g')"
    else
      claude_log "  $f: <missing>"
    fi
  done
}
