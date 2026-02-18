#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/tests/assert.sh"

tmprepo="$(mktemp -d)"
trap 'rm -rf "$tmprepo"' EXIT

cd "$tmprepo"
git init >/dev/null
git config user.email "test@example.com"
git config user.name "Test User"

cat > AGENTS.md <<'TXT'
# Agent Notes
- Keep tests green.
TXT

git add AGENTS.md
git commit -m "init" >/dev/null

PROJECT_ROOT="$tmprepo"
RALPH_DIR="$ROOT_DIR"
source "$ROOT_DIR/lib/config.sh"
source "$ROOT_DIR/lib/learning_guard.sh"

echo "- Always update migrations and generated types together." >> AGENTS.md
learning_validate_agents_rubric

# Reset and test bad content
 git checkout -- AGENTS.md
echo "- TODO temp debug thing" >> AGENTS.md
if learning_validate_agents_rubric; then
  fail "learning rubric should reject temporary/debug content"
fi

pass "test_learning_guard.sh"
