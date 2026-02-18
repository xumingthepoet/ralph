#!/usr/bin/env bash

set -euo pipefail

if [[ -z "${RALPH_DIR:-}" ]]; then
  _ralph_config_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  RALPH_DIR="$_ralph_config_dir"
fi

PROJECT_ROOT="${PROJECT_ROOT:-$(cd "$RALPH_DIR/.." && pwd)}"
LIB_DIR="$RALPH_DIR/lib"
ADAPTERS_DIR="$RALPH_DIR/adapters"
PROMPTS_DIR="$RALPH_DIR/prompts"
SCHEMAS_DIR="$RALPH_DIR/schemas"
TESTS_DIR="$RALPH_DIR/tests"

RUNTIME_ROOT="${RALPH_RUNTIME_ROOT:-$PROJECT_ROOT}"
JOBS_FILE="${RALPH_TASKS_FILE:-$RUNTIME_ROOT/TASKS.json}"
TASKS_MD_FILE="${RALPH_TASKS_MD_FILE:-$RUNTIME_ROOT/TASKS.md}"
RUN_STATE_FILE="${RALPH_RUN_STATE_FILE:-$RUNTIME_ROOT/RUN_STATE.json}"
AGENTS_FILE="${RALPH_AGENTS_FILE:-$RUNTIME_ROOT/AGENTS.md}"
LOGS_DIR="${RALPH_LOGS_DIR:-$RUNTIME_ROOT/RALPH_LOGS}"
TMP_DIR="${RALPH_TMP_DIR:-$RUNTIME_ROOT/.ralph-tmp}"

LEGACY_STATE_DIR="$RALPH_DIR/state"
LEGACY_JOBS_FILE="$LEGACY_STATE_DIR/jobs.json"
LEGACY_RUN_STATE_FILE="$LEGACY_STATE_DIR/run_state.json"

ralph_pathspec() {
  local path="$1"
  if [[ "$path" == "$PROJECT_ROOT/"* ]]; then
    echo "${path#$PROJECT_ROOT/}"
  else
    echo "$path"
  fi
}

JOBS_FILE_PATHSPEC="$(ralph_pathspec "$JOBS_FILE")"
TASKS_MD_FILE_PATHSPEC="$(ralph_pathspec "$TASKS_MD_FILE")"
RUN_STATE_FILE_PATHSPEC="$(ralph_pathspec "$RUN_STATE_FILE")"
AGENTS_FILE_PATHSPEC="$(ralph_pathspec "$AGENTS_FILE")"
LOGS_DIR_PATHSPEC="$(ralph_pathspec "$LOGS_DIR")"
TMP_DIR_PATHSPEC="$(ralph_pathspec "$TMP_DIR")"
PROJECT_GITIGNORE_FILE="$PROJECT_ROOT/.gitignore"
PROJECT_GITIGNORE_PATHSPEC="$(ralph_pathspec "$PROJECT_GITIGNORE_FILE")"

DEFAULT_BACKEND="claude"
DEFAULT_MAX_ITERATIONS=1000
DEFAULT_MAX_RETRIES=3

: "${RALPH_LOG_FILE:=$LOGS_DIR/run-$(date +%Y%m%d-%H%M%S).log}"

ralph_timestamp() {
  date +"%Y-%m-%d %H:%M:%S"
}

ralph_migrate_legacy_state() {
  if [[ ! -f "$JOBS_FILE" && -f "$LEGACY_JOBS_FILE" ]]; then
    cp "$LEGACY_JOBS_FILE" "$JOBS_FILE"
  fi

  if [[ ! -f "$RUN_STATE_FILE" && -f "$LEGACY_RUN_STATE_FILE" ]]; then
    cp "$LEGACY_RUN_STATE_FILE" "$RUN_STATE_FILE"
  fi
}

ralph_init_env() {
  mkdir -p "$RUNTIME_ROOT" "$LOGS_DIR" "$TMP_DIR"
  ralph_migrate_legacy_state

  if [[ ! -f "$JOBS_FILE" ]]; then
    cat > "$JOBS_FILE" <<'JSON'
{
  "project": "",
  "branchName": "",
  "description": "",
  "jobs": []
}
JSON
  fi

  if [[ ! -f "$TASKS_MD_FILE" ]]; then
    cat > "$TASKS_MD_FILE" <<'MD'
# Ralph Tasks

Task plan not initialized yet. Run:
`./.ralph/ralph-mode.sh run --requirements <path> --backend <backend>`
MD
  fi

  if [[ ! -f "$RUN_STATE_FILE" ]]; then
    cat > "$RUN_STATE_FILE" <<'JSON'
{
  "current_iteration": 0,
  "current_job_id": "",
  "attempts_by_job": {},
  "last_successful_commit": "",
  "status": "idle"
}
JSON
  fi

  : > "$RALPH_LOG_FILE"
}

ralph_log() {
  local level="$1"
  shift
  local msg="$*"
  local line="[$(ralph_timestamp)] [$level] $msg"
  echo "$line" | tee -a "$RALPH_LOG_FILE"
}

ralph_die() {
  local msg="$*"
  ralph_log "ERROR" "$msg"
  exit 1
}

ralph_require_cmd() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 || ralph_die "Required command not found: $cmd"
}

ralph_abs_path() {
  local input="$1"
  if [[ "$input" = /* ]]; then
    echo "$input"
  else
    echo "$(cd "$PROJECT_ROOT" && cd "$(dirname "$input")" && pwd)/$(basename "$input")"
  fi
}

json_tmp_file() {
  mktemp "$TMP_DIR/.tmp.XXXXXX"
}
