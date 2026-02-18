#!/usr/bin/env bash

set -euo pipefail

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_eq() {
  local actual="$1"
  local expected="$2"
  local msg="$3"
  if [[ "$actual" != "$expected" ]]; then
    fail "$msg (expected '$expected', got '$actual')"
  fi
}

assert_true() {
  local cmd="$1"
  local msg="$2"
  if ! bash -lc "$cmd" >/dev/null 2>&1; then
    fail "$msg"
  fi
}

pass() {
  echo "PASS: $*"
}
