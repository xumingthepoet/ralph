#!/usr/bin/env bash

set -euo pipefail

phase="$1"
prompt_file="$2"

if [[ -n "${RALPH_AMP_CMD:-}" ]]; then
  cat "$prompt_file" | bash -lc "$RALPH_AMP_CMD"
  exit 0
fi

command -v amp >/dev/null 2>&1 || {
  echo "amp CLI not found. Install it or set RALPH_AMP_CMD." >&2
  exit 127
}

cat "$prompt_file" | amp --dangerously-allow-all
