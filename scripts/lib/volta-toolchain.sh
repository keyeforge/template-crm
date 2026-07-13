#!/usr/bin/env bash
# 从 package.json 的 volta 字段安装/同步 Node 工具链（Volta 2.x 需显式 tool@version）。
#
# 用法（source 后）:
#   volta_node_spec "$root"
#   volta_npm_spec "$root"
#   volta_install_from_package "$root"

volta_node_spec() {
  local root="$1"
  grep -A6 '"volta"' "$root/package.json" \
    | grep '"node"' \
    | sed -E 's/.*"node"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/' \
    | head -1
}

volta_npm_spec() {
  local root="$1"
  grep -A6 '"volta"' "$root/package.json" \
    | grep '"npm"' \
    | sed -E 's/.*"npm"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/' \
    | head -1
}

volta_load_path() {
  export VOLTA_HOME="${VOLTA_HOME:-$HOME/.volta}"
  export PATH="$VOLTA_HOME/bin:$PATH"
}

volta_install_from_package() {
  local root="${1:-.}"
  local node_spec npm_spec

  if [[ ! -f "$root/package.json" ]]; then
    return 1
  fi
  if ! grep -q '"volta"' "$root/package.json" 2>/dev/null; then
    return 1
  fi

  node_spec="$(volta_node_spec "$root")"
  npm_spec="$(volta_npm_spec "$root")"
  [[ -n "$node_spec" ]] || return 1

  volta_load_path
  command -v volta >/dev/null 2>&1 || return 1

  if [[ -n "$npm_spec" ]]; then
    (cd "$root" && volta install "node@${node_spec}" "npm@${npm_spec}")
  else
    (cd "$root" && volta install "node@${node_spec}")
  fi
}
