#!/usr/bin/env bash
# SessionStart: ensure sqlite3 and Volta are available.
# 支持 macOS / Linux / WSL；Windows 原生请使用 ensure-dev-env.ps1。

set -euo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_log.sh
source "$HOOK_DIR/_log.sh"
claude_log_init
claude_log_set_component ensure-devtools

log() { claude_log "$*"; }

INSTALLED=()
FAILED=()

detect_platform() {
  local uname_s
  uname_s="$(uname -s 2>/dev/null || echo unknown)"
  case "$uname_s" in
    Darwin*) echo "macos" ;;
    Linux*) echo "linux" ;;
    MINGW* | MSYS* | CYGWIN*) echo "windows" ;;
    *) echo "unknown" ;;
  esac
}

get_project_root() {
  if [[ -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    echo "$CLAUDE_PROJECT_DIR"
    return 0
  fi
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  (cd "$script_dir/../.." && pwd)
}

PLATFORM="$(detect_platform)"
PROJECT_ROOT="$(get_project_root)"

run_privileged() {
  if [[ "$(id -u 2>/dev/null || echo 1)" -eq 0 ]]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    return 1
  fi
}

brew_pkg_for() {
  local pkg="$1"
  if [[ "$PLATFORM" = "macos" && "$pkg" = "sqlite3" ]]; then
    echo "sqlite"
    return 0
  fi
  echo "$pkg"
}

ensure_pkg() {
  local pkg="$1"
  local brew_pkg

  if command -v "$pkg" >/dev/null 2>&1; then
    log "ok: $pkg already available"
    return 0
  fi

  case "$PLATFORM" in
    macos)
      if command -v brew >/dev/null 2>&1; then
        brew_pkg="$(brew_pkg_for "$pkg")"
        log "install: $pkg via brew ($brew_pkg)"
        if brew install "$brew_pkg"; then
          INSTALLED+=("$pkg")
          log "ok: installed $pkg"
          return 0
        fi
      fi
      ;;
    linux)
      if command -v apt-get >/dev/null 2>&1; then
        log "install: $pkg via apt"
        if run_privileged apt-get update -qq && run_privileged apt-get install -y -qq "$pkg"; then
          INSTALLED+=("$pkg")
          log "ok: installed $pkg"
          return 0
        fi
      elif command -v dnf >/dev/null 2>&1; then
        log "install: $pkg via dnf"
        if run_privileged dnf install -y "$pkg"; then
          INSTALLED+=("$pkg")
          log "ok: installed $pkg"
          return 0
        fi
      elif command -v pacman >/dev/null 2>&1; then
        log "install: $pkg via pacman"
        if run_privileged pacman -Sy --noconfirm "$pkg"; then
          INSTALLED+=("$pkg")
          log "ok: installed $pkg"
          return 0
        fi
      fi
      ;;
    windows)
      log "skip: $pkg on Windows native — use WSL or ensure-dev-env.ps1"
      return 1
      ;;
  esac

  FAILED+=("$pkg (install unavailable)")
  log "fail: could not install $pkg on $PLATFORM"
  return 1
}

write_volta_to_claude_env() {
  export VOLTA_HOME="${VOLTA_HOME:-$HOME/.volta}"
  export PATH="$VOLTA_HOME/bin:$PATH"

  if [[ -z "${CLAUDE_ENV_FILE:-}" ]]; then
    log "skip: CLAUDE_ENV_FILE unset — Volta loaded in hook process only"
    return 0
  fi

  {
    echo "export VOLTA_HOME=\"${VOLTA_HOME}\""
    echo "export PATH=\"${VOLTA_HOME}/bin:\$PATH\""
  } >>"$CLAUDE_ENV_FILE"

  log "ok: wrote Volta env to CLAUDE_ENV_FILE ($CLAUDE_ENV_FILE)"
}

install_volta_via_script() {
  log "install: Volta via https://get.volta.sh"
  if ! (
    set +eo pipefail
    if command -v curl >/dev/null 2>&1; then
      curl -fsSL "https://get.volta.sh" | bash -s -- --skip-setup
    else
      wget -qO- "https://get.volta.sh" | bash -s -- --skip-setup
    fi
  ); then
    FAILED+=("volta (install script failed)")
    log "fail: Volta install script failed"
    return 1
  fi
  INSTALLED+=("volta")
  log "ok: installed Volta (install script)"
}

install_volta_unix() {
  if command -v brew >/dev/null 2>&1; then
    log "install: Volta via brew"
    if brew install volta; then
      volta setup >/dev/null 2>&1 || true
      INSTALLED+=("volta")
      log "ok: installed Volta (brew)"
      return 0
    fi
    log "warn: brew install volta failed, trying install script"
  fi

  if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    FAILED+=("volta (curl/wget unavailable)")
    log "fail: need curl or wget to install Volta"
    return 1
  fi

  install_volta_via_script
}

ensure_volta() {
  export VOLTA_HOME="${VOLTA_HOME:-$HOME/.volta}"
  export PATH="$VOLTA_HOME/bin:$PATH"

  if [[ -x "$VOLTA_HOME/bin/volta" ]] || command -v volta >/dev/null 2>&1; then
    log "ok: Volta already installed ($VOLTA_HOME)"
  else
    case "$PLATFORM" in
      macos | linux) install_volta_unix || return 1 ;;
      windows)
        log "skip: Volta on Windows native — run scripts/ensure-dev-env.ps1"
        return 1
        ;;
      *)
        FAILED+=("volta (unknown platform)")
        return 1
        ;;
    esac
    export PATH="$VOLTA_HOME/bin:$PATH"
  fi

  if [[ ! -x "$VOLTA_HOME/bin/volta" ]] && ! command -v volta >/dev/null 2>&1; then
    FAILED+=("volta (volta binary missing after install)")
    log "fail: $VOLTA_HOME/bin/volta not found"
    return 1
  fi

  write_volta_to_claude_env
}

ensure_project_toolchain() {
  local lib="$PROJECT_ROOT/scripts/lib/volta-toolchain.sh"
  if [[ ! -f "$lib" ]]; then
    log "skip: missing $lib"
    return 0
  fi
  # shellcheck source=../../scripts/lib/volta-toolchain.sh
  source "$lib"

  log "sync: volta install ($PROJECT_ROOT)"
  if volta_install_from_package "$PROJECT_ROOT"; then
    log "ok: project toolchain synced"
  else
    warn_msg="volta install failed (run: bash scripts/ensure-dev-env.sh)"
    FAILED+=("$warn_msg")
    log "warn: $warn_msg"
  fi
}

emit_session_start_json() {
  local context system_message context_json

  STATUS_LINES=()
  STATUS_LINES+=("Devtools check ($PLATFORM / sqlite3 / Volta):")
  if ((${#INSTALLED[@]})); then
    STATUS_LINES+=("  installed: ${INSTALLED[*]}")
  fi
  if ((${#FAILED[@]})); then
    STATUS_LINES+=("  failed: ${FAILED[*]}")
  fi
  if ((${#INSTALLED[@]} == 0 && ${#FAILED[@]} == 0)); then
    STATUS_LINES+=("  all ok")
  fi

  context=$(printf '%s\n' "${STATUS_LINES[@]}")
  log "status summary:"
  printf '%s\n' "${STATUS_LINES[@]}" | while IFS= read -r line; do log "  $line"; done

  if ((${#FAILED[@]})); then
    system_message="Devtools: sqlite3/Volta 检查完成（有失败项）"
  elif ((${#INSTALLED[@]})); then
    system_message="Devtools: sqlite3/Volta 检查完成（已安装: ${INSTALLED[*]}）"
  else
    system_message="Devtools: sqlite3/Volta 检查完成"
  fi

  if command -v python3 >/dev/null 2>&1; then
    JSON_OUT=$(
      SYSTEM_MESSAGE="$system_message" CONTEXT="$context" python3 -c '
import json, os
print(json.dumps({
  "systemMessage": os.environ["SYSTEM_MESSAGE"],
  "hookSpecificOutput": {
    "hookEventName": "SessionStart",
    "additionalContext": os.environ["CONTEXT"],
  },
}))
'
    )
    log "hook stdout: $JSON_OUT"
    printf '%s\n' "$JSON_OUT"
    return 0
  fi

  if command -v node >/dev/null 2>&1; then
    JSON_OUT=$(
      SYSTEM_MESSAGE="$system_message" CONTEXT="$context" node -e '
process.stdout.write(JSON.stringify({
  systemMessage: process.env.SYSTEM_MESSAGE,
  hookSpecificOutput: {
    hookEventName: "SessionStart",
    additionalContext: process.env.CONTEXT,
  },
}));
'
    )
    log "hook stdout: $JSON_OUT"
    printf '%s\n' "$JSON_OUT"
    return 0
  fi

  context_json=$(
    CONTEXT="$context" python3 -c 'import json,os; print(json.dumps(os.environ["CONTEXT"]))' 2>/dev/null \
      || CONTEXT="$context" node -e 'process.stdout.write(JSON.stringify(process.env.CONTEXT))'
  )
  JSON_OUT=$(printf '{"systemMessage":"%s","hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":%s}}' \
    "$system_message" "$context_json")
  log "hook stdout: $JSON_OUT"
  printf '%s\n' "$JSON_OUT"
}

ensure_pkg sqlite3 || true
ensure_volta || true
ensure_project_toolchain || true

log "devtools check finished (installed=${INSTALLED[*]:-none} failed=${FAILED[*]:-none})"
emit_session_start_json
exit 0
