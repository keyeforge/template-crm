#!/usr/bin/env bash
# 将 Volta 加入当前 shell PATH（可被其他 hook / 脚本 source）。
export VOLTA_HOME="${VOLTA_HOME:-$HOME/.volta}"
export PATH="$VOLTA_HOME/bin:$PATH"
