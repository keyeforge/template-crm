#!/usr/bin/env bash
# Cursor sessionStart: 加载 Volta，同步工具链，输出 session env JSON。
set -euo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$HOOK_DIR/../.." && pwd)"

# shellcheck source=inject-volta-shell.sh
source "$HOOK_DIR/inject-volta-shell.sh"

CONTEXT_LINES=("Volta dev environment loaded for nodemp.")
NODE_INFO="node unavailable"

if [[ -f "$PROJECT_ROOT/package.json" ]] && grep -q '"volta"' "$PROJECT_ROOT/package.json" 2>/dev/null; then
  VOLTA_LIB="$PROJECT_ROOT/scripts/lib/volta-toolchain.sh"
  if [[ -f "$VOLTA_LIB" ]]; then
    # shellcheck source=../../scripts/lib/volta-toolchain.sh
    source "$VOLTA_LIB"
    if volta_install_from_package "$PROJECT_ROOT" >/dev/null 2>&1; then
      CONTEXT_LINES+=("Project toolchain synced via volta install.")
    else
      CONTEXT_LINES+=("volta install skipped or failed — run: bash scripts/ensure-dev-env.sh")
    fi
    # shellcheck source=inject-volta-shell.sh
    source "$HOOK_DIR/inject-volta-shell.sh"
  elif command -v volta >/dev/null 2>&1; then
    CONTEXT_LINES+=("volta toolchain helper missing — run: bash scripts/ensure-dev-env.sh")
  else
    CONTEXT_LINES+=("Volta not found — run: bash scripts/ensure-dev-env.sh")
  fi
fi

if command -v node >/dev/null 2>&1; then
  NODE_INFO="$(node -v 2>/dev/null) (npm $(npm -v 2>/dev/null))"
fi
CONTEXT_LINES+=("Active toolchain: $NODE_INFO")

CONTEXT=$(printf '%s\n' "${CONTEXT_LINES[@]}")

emit_json() {
  local ctx="$1"
  if command -v python3 >/dev/null 2>&1; then
    VOLTA_HOME="$VOLTA_HOME" PATH="$PATH" CONTEXT="$ctx" python3 -c '
import json, os
print(json.dumps({
  "env": {
    "VOLTA_HOME": os.environ["VOLTA_HOME"],
    "PATH": os.environ["PATH"],
  },
  "additional_context": os.environ["CONTEXT"],
}))
'
    return 0
  fi
  if command -v node >/dev/null 2>&1; then
    VOLTA_HOME="$VOLTA_HOME" PATH="$PATH" CONTEXT="$ctx" node -e '
process.stdout.write(JSON.stringify({
  env: { VOLTA_HOME: process.env.VOLTA_HOME, PATH: process.env.PATH },
  additional_context: process.env.CONTEXT,
}))
'
    return 0
  fi
  printf '{"env":{"VOLTA_HOME":"%s","PATH":"%s"},"additional_context":"%s"}\n' \
    "$VOLTA_HOME" "$PATH" "$ctx"
}

emit_json "$CONTEXT"
exit 0
