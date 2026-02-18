#!/usr/bin/env bash

set -euo pipefail

phase="$1"
prompt_file="$2"
timeout_secs="${RALPH_CODEX_TIMEOUT_SECONDS:-240}"

if [[ -n "${RALPH_CODEX_CMD:-}" ]]; then
  cat "$prompt_file" | bash -lc "$RALPH_CODEX_CMD"
  exit 0
fi

command -v codex >/dev/null 2>&1 || {
  echo "codex CLI not found. Install it or set RALPH_CODEX_CMD." >&2
  exit 127
}

tmp_file="$(mktemp)"
codex_log="$(mktemp)"
cleanup() {
  rm -f "$tmp_file" "$codex_log"
}
trap cleanup EXIT

timeout_bin=""
if command -v timeout >/dev/null 2>&1; then
  timeout_bin="timeout"
elif command -v gtimeout >/dev/null 2>&1; then
  timeout_bin="gtimeout"
fi

run_with_timeout=0
if [[ -n "$timeout_bin" ]]; then
  run_with_timeout=1
fi

rc=0
if (( run_with_timeout )); then
  if "$timeout_bin" "${timeout_secs}s" codex exec \
    --skip-git-repo-check \
    --dangerously-bypass-approvals-and-sandbox \
    --ephemeral \
    -c model_reasoning_effort='"medium"' \
    --output-last-message "$tmp_file" \
    - < "$prompt_file" >"$codex_log" 2>&1; then
    rc=0
  else
    rc=$?
  fi
else
  if codex exec \
    --skip-git-repo-check \
    --dangerously-bypass-approvals-and-sandbox \
    --ephemeral \
    -c model_reasoning_effort='"medium"' \
    --output-last-message "$tmp_file" \
    - < "$prompt_file" >"$codex_log" 2>&1; then
    rc=0
  else
    rc=$?
  fi
fi

if (( rc == 124 )) && [[ -s "$tmp_file" ]]; then
  rc=0
fi

if (( rc != 0 )); then
  cat "$codex_log" >&2
  exit "$rc"
fi

if [[ -s "$tmp_file" ]]; then
  cat "$tmp_file"
else
  cat "$codex_log"
fi
