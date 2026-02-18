#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/tests/assert.sh"
source "$ROOT_DIR/lib/parser.sh"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

cat > "$tmpdir/run_ok.txt" <<'TXT'
<RUN_REPORT>
STATUS: SUCCESS
JOB_ID: J-001
SUMMARY: implemented feature
CHECKS_RUN: typecheck,test
CHECKS_RESULT: PASS
NEXT_ACTION: move to next job
</RUN_REPORT>
TXT

report_json="$(parser_parse_run_report "$tmpdir/run_ok.txt")"
assert_eq "$(jq -r '.status' <<< "$report_json")" "SUCCESS" "run report status parse"
assert_eq "$(jq -r '.job_id' <<< "$report_json")" "J-001" "run report job id parse"

cat > "$tmpdir/learning_ok.txt" <<'TXT'
<LEARNING_REPORT>
SCOPE: JOB
JOB_ID: J-001
DECISION: NO_UPDATE
FILES_TOUCHED: none
RATIONALE: no reusable pattern found
</LEARNING_REPORT>
TXT

learning_json="$(parser_parse_learning_report "$tmpdir/learning_ok.txt")"
assert_eq "$(jq -r '.scope' <<< "$learning_json")" "JOB" "learning scope parse"
assert_eq "$(jq -r '.decision' <<< "$learning_json")" "NO_UPDATE" "learning decision parse"

pass "test_parser.sh"
