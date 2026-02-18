# .ralph Harness

Long-running autonomous coding harness that combines:
- Ralph-style one-job-per-iteration loop
- Strict parseable agent response contracts
- Mandatory learning hooks after each completed job and again at final completion

## Install Into a Target Project

1. Copy this folder into the target project root as `.ralph`.
2. Make runner executable.

```bash
cp -R /path/to/this-harness /path/to/target-project/.ralph
cd /path/to/target-project
chmod +x ./.ralph/ralph-mode.sh
```

## Commands

```bash
./.ralph/ralph-mode.sh init
./.ralph/ralph-mode.sh build --backend claude --prompt "Build a tiny CLI feature that prints hello"
./.ralph/ralph-mode.sh resume --backend claude
./.ralph/ralph-mode.sh status
./.ralph/ralph-mode.sh validate
```

Command behavior:
- `init`: setup only (git/bootstrap/runtime files), no AI task generation.
- `build`: AI task planning only (`--requirements` or `--prompt`), no execution loop.
- `resume`: execute pending tasks from current `TASKS.json`.
- `build` is blocked when current task list has unfinished jobs.

`init` bootstrap behavior:
- If target project root is not a git repository, `init` will run `git init` automatically.
- It also ensures project-root `.gitignore` includes `.ralph/` and `.ralph-logs/`.

Options:
- `--max-iterations N` (default `1000`)
- `--max-retries N` (default `3`)

Important:
- Each worker attempt performs `git reset --hard HEAD` and `git clean -fd`.
- Harness runs only on `main`. Do not use feature branches with this harness.

## Backends

Supported values:
- `claude`
- `codex`

Environment overrides:
- `RALPH_CLAUDE_CMD`
- `RALPH_CODEX_CMD`

## State Files

- `TASKS.json`: canonical job list and `passes` state
- `AGENTS.md`: reusable guidance memory for learning hooks
- `CLAUDE.md`: symlink to `AGENTS.md` for tool compatibility
- `RUN_STATE.json`: runtime iteration/retry state
- `.ralph-logs/*`: phase logs and temporary runtime files

## Strict Contracts

Worker must return:

```text
<RUN_REPORT>
STATUS: SUCCESS|RETRYABLE|BLOCKED|FATAL
JOB_ID: J-###
SUMMARY: ...
CHECKS_RUN: ...
CHECKS_RESULT: PASS|FAIL
NEXT_ACTION: ...
</RUN_REPORT>
```

Learning hook must return:

```text
<LEARNING_REPORT>
SCOPE: JOB|FINAL
JOB_ID: J-###|FINAL
DECISION: UPDATE_APPLIED|NO_UPDATE
FILES_TOUCHED: ...
RATIONALE: ...
</LEARNING_REPORT>
```

## Development Tests

```bash
bash ./.ralph/tests/run.sh
```
