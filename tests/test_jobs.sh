#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_ROOT="$(mktemp -d)"
RALPH_DIR="$ROOT_DIR"

source "$ROOT_DIR/tests/assert.sh"
source "$ROOT_DIR/lib/config.sh"
source "$ROOT_DIR/lib/jobs.sh"

trap 'rm -rf "$PROJECT_ROOT"' EXIT

STATE_DIR="$PROJECT_ROOT/state"
mkdir -p "$STATE_DIR"

cat > "$STATE_DIR/before.json" <<'JSON'
{
  "project": "demo",
  "branchName": "ralph/demo",
  "description": "demo",
  "jobs": [
    {"id":"J-001","category":"functional","title":"a","description":"a","steps":["x"],"priority":1,"passes":false,"notes":""},
    {"id":"J-002","category":"quality","title":"b","description":"b","steps":["x"],"priority":2,"passes":false,"notes":""}
  ]
}
JSON

cat > "$STATE_DIR/after_ok.json" <<'JSON'
{
  "project": "demo",
  "branchName": "ralph/demo",
  "description": "demo",
  "jobs": [
    {"id":"J-001","category":"functional","title":"a","description":"a","steps":["x"],"priority":1,"passes":true,"notes":""},
    {"id":"J-002","category":"quality","title":"b","description":"b","steps":["x"],"priority":2,"passes":false,"notes":""}
  ]
}
JSON

cat > "$STATE_DIR/after_bad.json" <<'JSON'
{
  "project": "demo",
  "branchName": "ralph/demo",
  "description": "demo",
  "jobs": [
    {"id":"J-001","category":"functional","title":"a changed","description":"a","steps":["x"],"priority":1,"passes":true,"notes":""},
    {"id":"J-002","category":"quality","title":"b","description":"b","steps":["x"],"priority":2,"passes":false,"notes":""}
  ]
}
JSON

jobs_validate_mutation "$STATE_DIR/before.json" "$STATE_DIR/after_ok.json" "J-001"

if jobs_validate_mutation "$STATE_DIR/before.json" "$STATE_DIR/after_bad.json" "J-001"; then
  fail "jobs_validate_mutation should fail on non-pass-field change"
fi

pass "test_jobs.sh"
