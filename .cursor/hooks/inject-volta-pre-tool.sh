#!/usr/bin/env bash
# Cursor preToolUse (Shell): 在 Agent shell 命令前注入 Volta PATH。
set -euo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=inject-volta-shell.sh
source "$HOOK_DIR/inject-volta-shell.sh"

input="$(cat)"

emit_allow() {
  printf '%s\n' "$1"
  exit 0
}

if command -v python3 >/dev/null 2>&1; then
  emit_allow "$(INPUT="$input" VOLTA_HOME="$VOLTA_HOME" python3 <<'PY'
import json, os

data = json.loads(os.environ["INPUT"])
tool_input = data.get("tool_input") or {}
command = tool_input.get("command") or ""

if not command:
    print(json.dumps({"permission": "allow"}))
    raise SystemExit(0)

volta_home = os.environ["VOLTA_HOME"]
prefix = f'export VOLTA_HOME="{volta_home}"; export PATH="{volta_home}/bin:$PATH"; '
updated = dict(tool_input)
updated["command"] = prefix + command

print(json.dumps({"permission": "allow", "updated_input": updated}))
PY
)"
fi

if command -v node >/dev/null 2>&1; then
  emit_allow "$(INPUT="$input" VOLTA_HOME="$VOLTA_HOME" node <<'JS'
const data = JSON.parse(process.env.INPUT);
const toolInput = data.tool_input || {};
const command = toolInput.command || '';

if (!command) {
  process.stdout.write(JSON.stringify({ permission: 'allow' }));
  process.exit(0);
}

const voltaHome = process.env.VOLTA_HOME;
const prefix = `export VOLTA_HOME="${voltaHome}"; export PATH="${voltaHome}/bin:$PATH"; `;
process.stdout.write(JSON.stringify({
  permission: 'allow',
  updated_input: { ...toolInput, command: prefix + command },
}));
JS
)"
fi

emit_allow '{"permission":"allow"}'
