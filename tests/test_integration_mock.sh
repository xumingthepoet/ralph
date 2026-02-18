#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/tests/assert.sh"

project_dir="$(mktemp -d)"
mock_dir="$(mktemp -d)"
trap 'rm -rf "$project_dir" "$mock_dir"' EXIT

cp -R "$ROOT_DIR" "$project_dir/.ralph"
chmod +x "$project_dir/.ralph/ralph-mode.sh"

cd "$project_dir"
git init >/dev/null
git config user.email "test@example.com"
git config user.name "Test User"

echo "# Demo" > README.md
git add README.md .ralph
git commit -m "baseline" >/dev/null

cat > requirements.md <<'TXT'
Build a tiny CLI feature.
TXT

cat > "$mock_dir/01-initializer.txt" <<'TXT'
<JOBS_JSON>
{
  "project": "demo",
  "branchName": "ralph/demo-feature",
  "description": "demo run",
  "jobs": [
    {
      "id": "J-001",
      "category": "functional",
      "title": "Create output file",
      "description": "Create output.txt with demo text",
      "steps": ["Write output.txt", "Run checks"],
      "priority": 1,
      "passes": false,
      "notes": ""
    }
  ]
}
</JOBS_JSON>
TXT

cat > "$mock_dir/02-worker.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

echo "hello" > output.txt
jq '.jobs[0].passes = true' ./TASKS.json > ./TASKS.tmp
mv ./TASKS.tmp ./TASKS.json

cat <<'TXT'
<RUN_REPORT>
STATUS: SUCCESS
JOB_ID: J-001
SUMMARY: implemented job
CHECKS_RUN: smoke
CHECKS_RESULT: PASS
NEXT_ACTION: run learning
</RUN_REPORT>
TXT
SH
chmod +x "$mock_dir/02-worker.sh"

cat > "$mock_dir/03-learning-job.txt" <<'TXT'
<LEARNING_REPORT>
SCOPE: JOB
JOB_ID: J-001
DECISION: NO_UPDATE
FILES_TOUCHED: none
RATIONALE: no reusable pattern
</LEARNING_REPORT>
TXT

cat > "$mock_dir/04-learning-final.txt" <<'TXT'
<LEARNING_REPORT>
SCOPE: FINAL
JOB_ID: FINAL
DECISION: NO_UPDATE
FILES_TOUCHED: none
RATIONALE: no reusable final notes
</LEARNING_REPORT>
TXT

cat > "$mock_dir/responses.txt" <<TXT
$mock_dir/01-initializer.txt
$mock_dir/02-worker.sh
$mock_dir/03-learning-job.txt
$mock_dir/04-learning-final.txt
TXT

output="$(RALPH_ALLOW_DIRTY_START=1 RALPH_ENABLE_MOCK_BACKEND=1 RALPH_MOCK_RESPONSES_FILE="$mock_dir/responses.txt" ./.ralph/ralph-mode.sh run --requirements requirements.md --backend mock --max-iterations 5 --max-retries 2)"

if ! printf '%s' "$output" | grep -q "<promise>COMPLETE</promise>"; then
  fail "run should finish with COMPLETE promise"
fi
assert_eq "$(jq -r '.jobs[0].passes' ./TASKS.json)" "true" "job must be marked passed"
assert_eq "$(jq -r '.status' ./RUN_STATE.json)" "complete" "run_state status should be complete"
assert_true "test -f ./AGENTS.md" "AGENTS.md must exist in project root"
assert_true "test -f ./TASKS.md" "TASKS.md must exist in project root"
assert_true "git log --oneline | grep -q 'feat: J-001'" "worker commit should exist"

pass "test_integration_mock.sh"
