#!/usr/bin/env bash
# SessionStart: ensure rsync, sqlite3, and nvm are available.
# Missing apt packages are installed via apt; nvm uses the mirrorx GitLab installer.
set -u

MESSAGES=()
INSTALLED=()
SKIPPED=()
FAILED=()

log() {
  MESSAGES+=("$1")
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

apt_install() {
  local pkg="$1"
  if have_cmd "$pkg"; then
    log "ok: $pkg already installed ($(command -v "$pkg"))"
    return 0
  fi

  if ! have_cmd apt-get; then
    SKIPPED+=("$pkg (no apt-get on this system)")
    log "skip: $pkg missing and apt-get is unavailable"
    return 0
  fi

  local apt_cmd=(apt-get)
  if [[ "$(id -u)" -ne 0 ]]; then
    if have_cmd sudo; then
      apt_cmd=(sudo apt-get)
    else
      FAILED+=("$pkg (need root or sudo to apt-get install)")
      log "fail: cannot install $pkg — not root and sudo missing"
      return 1
    fi
  fi

  log "install: $pkg via apt-get"
  if DEBIAN_FRONTEND=noninteractive "${apt_cmd[@]}" update -qq \
    && DEBIAN_FRONTEND=noninteractive "${apt_cmd[@]}" install -y -qq "$pkg"; then
    INSTALLED+=("$pkg")
    log "ok: installed $pkg"
    return 0
  fi

  FAILED+=("$pkg (apt-get install failed)")
  log "fail: apt-get install $pkg failed"
  return 1
}

write_nvm_to_claude_env() {
  # Capture env before loading nvm so we can persist PATH / NVM_* for later Bash tools
  local env_before env_after
  env_before=$(export -p | sort)

  export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
  export NVM_SOURCE="${NVM_SOURCE:-https://gitlab.com/mirrorx/nvm.git}"

  if [[ -s "$NVM_DIR/nvm.sh" ]]; then
    # shellcheck disable=SC1090
    . "$NVM_DIR/nvm.sh"
  fi
  if [[ -s "$NVM_DIR/bash_completion" ]]; then
    # shellcheck disable=SC1090
    . "$NVM_DIR/bash_completion"
  fi

  if [[ -z "${CLAUDE_ENV_FILE:-}" ]]; then
    log "skip: CLAUDE_ENV_FILE unset — nvm loaded in hook process only"
    return 0
  fi

  {
    echo "export NVM_DIR=\"${NVM_DIR}\""
    echo "export NVM_SOURCE=\"${NVM_SOURCE}\""
    echo "[ -s \"\$NVM_DIR/nvm.sh\" ] && . \"\$NVM_DIR/nvm.sh\""
    echo "[ -s \"\$NVM_DIR/bash_completion\" ] && . \"\$NVM_DIR/bash_completion\""
  } >>"$CLAUDE_ENV_FILE"

  # Also persist any extra exports nvm.sh added (PATH, NVM_* helpers, etc.)
  env_after=$(export -p | sort)
  comm -13 <(printf '%s\n' "$env_before") <(printf '%s\n' "$env_after") \
    | grep -E '^declare -x (NVM_|PATH=)' \
    >>"$CLAUDE_ENV_FILE" 2>/dev/null || true

  log "ok: wrote nvm env to CLAUDE_ENV_FILE ($CLAUDE_ENV_FILE)"
}

ensure_nvm() {
  export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
  export NVM_SOURCE="${NVM_SOURCE:-https://gitlab.com/mirrorx/nvm.git}"

  if [[ -s "$NVM_DIR/nvm.sh" ]]; then
    log "ok: nvm already installed ($NVM_DIR)"
  else
    log "install: nvm via gitlab.com/mirrorx/nvm"
    if curl -fsSL "https://gitlab.com/mirrorx/nvm/-/raw/master/install.sh" | bash; then
      INSTALLED+=("nvm")
      log "ok: installed nvm"
    else
      FAILED+=("nvm (install script failed)")
      log "fail: nvm install failed"
      return 1
    fi
  fi

  if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
    FAILED+=("nvm (nvm.sh missing after install)")
    log "fail: $NVM_DIR/nvm.sh not found"
    return 1
  fi

  # Persist into session environment so subsequent Bash tools can use nvm/node
  write_nvm_to_claude_env
}

apt_install rsync || true
apt_install sqlite3 || true
ensure_nvm || true

# Build context for Claude (SessionStart parses JSON additionalContext)
STATUS_LINES=()
STATUS_LINES+=("Devtools check (rsync / sqlite3 / nvm):")
for m in "${MESSAGES[@]}"; do
  STATUS_LINES+=("- $m")
done

if [[ ${#INSTALLED[@]} -gt 0 ]]; then
  STATUS_LINES+=("Newly installed: ${INSTALLED[*]}")
fi
if [[ ${#SKIPPED[@]} -gt 0 ]]; then
  STATUS_LINES+=("Skipped: ${SKIPPED[*]}")
fi
if [[ ${#FAILED[@]} -gt 0 ]]; then
  STATUS_LINES+=("Failed: ${FAILED[*]}")
fi

CONTEXT=$(printf '%s\n' "${STATUS_LINES[@]}")

# Escape for JSON string
CONTEXT_JSON=$(
  CONTEXT="$CONTEXT" python3 -c 'import json,os; print(json.dumps(os.environ["CONTEXT"]))' 2>/dev/null \
    || CONTEXT="$CONTEXT" node -e 'process.stdout.write(JSON.stringify(process.env.CONTEXT))'
)

printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":%s}}\n' "$CONTEXT_JSON"
exit 0
