#!/usr/bin/env bash

set -euo pipefail

phase="$1"
prompt_file="$2"

: "${RALPH_MOCK_RESPONSES_FILE:?Set RALPH_MOCK_RESPONSES_FILE to a newline-delimited list of response files}"

MOCK_STATE_DIR="${RALPH_MOCK_STATE_DIR:-$(dirname "$RALPH_MOCK_RESPONSES_FILE")/.ralph-mock-state}"
INDEX_FILE="$MOCK_STATE_DIR/mock_index"

mkdir -p "$MOCK_STATE_DIR"

idx=0
if [[ -f "$INDEX_FILE" ]]; then
  idx="$(cat "$INDEX_FILE")"
fi

total="$(wc -l < "$RALPH_MOCK_RESPONSES_FILE" | tr -d ' ')"
if (( idx >= total )); then
  echo "mock adapter exhausted responses at index $idx" >&2
  exit 1
fi

line_number=$((idx + 1))
response_path="$(sed -n "${line_number}p" "$RALPH_MOCK_RESPONSES_FILE")"
if [[ ! -f "$response_path" ]]; then
  echo "mock response file not found: $response_path" >&2
  exit 1
fi

if [[ -x "$response_path" ]]; then
  MOCK_PHASE="$phase" MOCK_PROMPT_FILE="$prompt_file" "$response_path"
else
  cat "$response_path"
fi
echo $((idx + 1)) > "$INDEX_FILE"
