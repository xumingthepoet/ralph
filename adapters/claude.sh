#!/usr/bin/env bash

set -euo pipefail

phase="$1"
prompt_file="$2"

if [[ -n "${RALPH_CLAUDE_CMD:-}" ]]; then
  cat "$prompt_file" | bash -lc "$RALPH_CLAUDE_CMD"
  exit 0
fi

command -v claude >/dev/null 2>&1 || {
  echo "claude CLI not found. Install it or set RALPH_CLAUDE_CMD." >&2
  exit 127
}

cat "$prompt_file" | claude --dangerously-skip-permissions --print
