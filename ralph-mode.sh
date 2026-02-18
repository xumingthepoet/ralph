#!/usr/bin/env bash

set -euo pipefail

RALPH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$RALPH_DIR/.." && pwd)"

# shellcheck source=./lib/config.sh
source "$RALPH_DIR/lib/config.sh"
# shellcheck source=./lib/git_ops.sh
source "$RALPH_DIR/lib/git_ops.sh"
# shellcheck source=./lib/jobs.sh
source "$RALPH_DIR/lib/jobs.sh"
# shellcheck source=./lib/parser.sh
source "$RALPH_DIR/lib/parser.sh"
# shellcheck source=./lib/runner.sh
source "$RALPH_DIR/lib/runner.sh"
# shellcheck source=./lib/learning_guard.sh
source "$RALPH_DIR/lib/learning_guard.sh"

usage() {
  cat <<'USAGE'
Usage:
  ./.ralph/ralph-mode.sh init --backend <claude|amp|codex> [--requirements <path> | --prompt "<text>"]
  ./.ralph/ralph-mode.sh run --requirements <path> --backend <claude|amp|codex> [--max-iterations N] [--max-retries N]
  ./.ralph/ralph-mode.sh resume --backend <claude|amp|codex> [--max-iterations N] [--max-retries N]
  ./.ralph/ralph-mode.sh status
  ./.ralph/ralph-mode.sh validate

Notes:
  - mock backend exists for tests only via RALPH_ENABLE_MOCK_BACKEND=1.
USAGE
}

ensure_baseline() {
  local backend="$1"

  ralph_init_env
  git_require_repo
  git_require_clean_start
  ralph_require_cmd jq
  runner_validate_backend "$backend"
}

run_validate() {
  ralph_init_env

  local ok=1

  if ! jobs_validate_structure "$JOBS_FILE"; then
    echo "Invalid task JSON structure at $JOBS_FILE"
    ok=0
  fi

  if ! jobs_validate_priority_order "$JOBS_FILE"; then
    echo "Task priorities are not in ascending order"
    ok=0
  fi

  if ! jq -e '
      type == "object" and
      (.current_iteration | type == "number") and
      (.current_job_id | type == "string") and
      (.attempts_by_job | type == "object") and
      (.last_successful_commit | type == "string") and
      (.status | type == "string" and test("^(idle|running|blocked|complete|failed)$"))
    ' "$RUN_STATE_FILE" >/dev/null; then
    echo "Invalid run_state.json structure at $RUN_STATE_FILE"
    ok=0
  fi

  if [[ ! -f "$AGENTS_FILE" ]]; then
    echo "Missing AGENTS.md at $AGENTS_FILE"
    ok=0
  fi

  if [[ ! -f "$TASKS_MD_FILE" ]]; then
    echo "Missing task list markdown at $TASKS_MD_FILE"
    ok=0
  fi

  if [[ "$ok" == "0" ]]; then
    return 1
  fi

  echo "Validation OK"
}

run_status() {
  ralph_init_env

  local status pending total iteration branch current_job
  status="$(state_status)"
  pending="$(jobs_pending_count)"
  total="$(jobs_total_count)"
  iteration="$(jq -r '.current_iteration' "$RUN_STATE_FILE")"
  current_job="$(jq -r '.current_job_id' "$RUN_STATE_FILE")"
  branch="$(jq -r '.branchName' "$JOBS_FILE")"

  cat <<STATUS
Ralph status
- Project root: $PROJECT_ROOT
- Branch target: ${branch:-<unset>}
- Run status: $status
- Iteration: $iteration
- Current job: ${current_job:-<none>}
- Progress: $((total - pending))/$total passed
- Pending jobs: $pending
- Tasks JSON: $JOBS_FILE
- Tasks Markdown: $TASKS_MD_FILE
- AGENTS file: $AGENTS_FILE
- Run state file: $RUN_STATE_FILE
- Log file: $RALPH_LOG_FILE
STATUS
}

write_default_agents_file() {
  cat > "$AGENTS_FILE" <<'MD'
# AGENTS.md

## Ralph Loop Guidance
- Follow TASKS.json as the source of truth for pending/complete jobs.
- Complete one job per iteration.
- Worker phase must not edit AGENTS.md.
- Learning phase may update AGENTS.md only with reusable, actionable guidance.
MD
}

ensure_agents_file() {
  if [[ -f "$AGENTS_FILE" ]]; then
    return 1
  fi
  write_default_agents_file
  ralph_log "INFO" "Created baseline AGENTS.md at $AGENTS_FILE"
  return 0
}

sync_tasks_markdown() {
  jobs_write_task_list_markdown "$JOBS_FILE" "$TASKS_MD_FILE"
}

ensure_runtime_files() {
  local created_agents=0
  if ensure_agents_file; then
    created_agents=1
  fi

  if jobs_validate_structure "$JOBS_FILE"; then
    if [[ ! -f "$TASKS_MD_FILE" ]]; then
      sync_tasks_markdown
      ralph_log "INFO" "Created task list markdown at $TASKS_MD_FILE"
    fi
  fi

  if (( created_agents == 1 )); then
    git -C "$PROJECT_ROOT" add "$AGENTS_FILE_PATHSPEC"
    git_commit_if_staged "docs(agents): add baseline harness guidance" || true
  fi
}

initialize_jobs() {
  local requirements_file="$1"
  local backend="$2"

  local req_abs
  req_abs="$(ralph_abs_path "$requirements_file")"
  [[ -f "$req_abs" ]] || ralph_die "Requirements file not found: $requirements_file"

  ralph_log "INFO" "Initializing jobs from requirements: $req_abs"

  local prompt_file output_file candidate_jobs
  prompt_file="$(mktemp "$TMP_DIR/initializer-prompt.XXXXXX")"
  output_file="$LOGS_DIR/initializer-$(date +%Y%m%d-%H%M%S).log"
  candidate_jobs="$(json_tmp_file)"

  runner_prepare_initializer_prompt "$req_abs" "$prompt_file"

  if ! runner_run_phase "$backend" "initializer" "$prompt_file" "$output_file"; then
    ralph_die "Initializer phase failed. Check log: $output_file"
  fi

  if ! parser_extract_jobs_json "$output_file" "$candidate_jobs"; then
    ralph_die "Failed to parse initializer jobs output. Check log: $output_file"
  fi

  if ! jobs_validate_structure "$candidate_jobs"; then
    ralph_die "Initializer produced invalid TASKS.json structure"
  fi

  if ! jobs_validate_priority_order "$candidate_jobs"; then
    ralph_die "Initializer produced tasks not sorted by priority"
  fi

  cp "$candidate_jobs" "$JOBS_FILE"
  sync_tasks_markdown

  local branch
  branch="$(jq -r '.branchName' "$JOBS_FILE")"
  [[ "$branch" =~ ^ralph/[a-z0-9-]+$ ]] || ralph_die "Invalid branchName in jobs.json: $branch"

  git_checkout_or_create_branch "$branch"
  ensure_agents_file || true

  git -C "$PROJECT_ROOT" add "$JOBS_FILE_PATHSPEC" "$TASKS_MD_FILE_PATHSPEC" "$AGENTS_FILE_PATHSPEC" "$PROJECT_GITIGNORE_PATHSPEC"
  git_commit_if_staged "chore(tasks): initialize plan and baseline guidance" || true

  state_init "running"
  ralph_log "INFO" "Initialization complete: $(jobs_total_count) jobs created"
}

restore_agents_changes() {
  local files
  files="$(learning_changed_agents_files)"
  if [[ -n "$files" ]]; then
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      git_restore_paths "$f"
    done <<< "$files"
  fi
}

run_learning_phase() {
  local backend="$1"
  local scope="$2"
  local job_id="$3"
  local max_retries="$4"

  local attempt
  for attempt in $(seq 1 "$max_retries"); do
    ralph_log "INFO" "Learning hook ($scope) for $job_id attempt $attempt/$max_retries"

    restore_agents_changes

    local prompt_file output_file report_json decision report_scope report_job
    prompt_file="$(mktemp "$TMP_DIR/learning-prompt.XXXXXX")"
    output_file="$LOGS_DIR/learning-${scope}-${job_id}-attempt${attempt}.log"

    runner_prepare_learning_prompt "$scope" "$job_id" "$prompt_file"

    if ! runner_run_phase "$backend" "learning" "$prompt_file" "$output_file"; then
      ralph_log "WARN" "Learning adapter call failed (attempt $attempt)"
      continue
    fi

    if ! report_json="$(parser_parse_learning_report "$output_file")"; then
      ralph_log "WARN" "Invalid LEARNING_REPORT format (attempt $attempt)"
      continue
    fi

    report_scope="$(jq -r '.scope' <<< "$report_json")"
    report_job="$(jq -r '.job_id' <<< "$report_json")"
    decision="$(jq -r '.decision' <<< "$report_json")"

    if [[ "$report_scope" != "$scope" ]]; then
      ralph_log "WARN" "Learning scope mismatch: expected $scope got $report_scope"
      continue
    fi

    if [[ "$report_job" != "$job_id" ]]; then
      ralph_log "WARN" "Learning job mismatch: expected $job_id got $report_job"
      continue
    fi

    if ! learning_validate_report_consistency "$decision"; then
      ralph_log "WARN" "Learning report/file consistency failed"
      restore_agents_changes
      continue
    fi

    if [[ "$decision" == "NO_UPDATE" ]]; then
      ralph_log "INFO" "Learning result: no reusable update"
      restore_agents_changes
      return 0
    fi

    if ! learning_validate_agents_rubric; then
      ralph_log "WARN" "AGENTS.md update failed rubric validation"
      restore_agents_changes
      continue
    fi

    local changed_agents
    changed_agents="$(learning_changed_agents_files)"
    if [[ -z "$changed_agents" ]]; then
      ralph_log "WARN" "No AGENTS files to commit despite UPDATE_APPLIED"
      continue
    fi

    git_stage_for_learning_commit <<< "$changed_agents"

    if [[ "$scope" == "FINAL" ]]; then
      git_commit_if_staged "docs(agents): final reusable knowledge capture" || true
    else
      git_commit_if_staged "docs(agents): reusable learnings after $job_id" || true
    fi

    ralph_log "INFO" "Learning update accepted and committed"
    return 0
  done

  ralph_log "ERROR" "Learning hook failed after $max_retries attempts"
  return 1
}

run_worker_for_job() {
  local backend="$1"
  local job_id="$2"
  local max_retries="$3"

  local attempt
  for attempt in $(seq 1 "$max_retries"); do
    ralph_log "INFO" "Worker run for $job_id attempt $attempt/$max_retries"
    state_increment_attempt "$job_id"
    git_reset_clean_workspace

    local before_jobs
    before_jobs="$(json_tmp_file)"
    cp "$JOBS_FILE" "$before_jobs"

    local prompt_file output_file report_json status report_job checks_result
    prompt_file="$(mktemp "$TMP_DIR/worker-prompt.XXXXXX")"
    output_file="$LOGS_DIR/worker-${job_id}-attempt${attempt}.log"

    runner_prepare_worker_prompt "$job_id" "$prompt_file"

    if ! runner_run_phase "$backend" "worker" "$prompt_file" "$output_file"; then
      ralph_log "WARN" "Worker adapter call failed"
      continue
    fi

    if ! report_json="$(parser_parse_run_report "$output_file")"; then
      ralph_log "WARN" "Invalid RUN_REPORT format"
      continue
    fi

    status="$(jq -r '.status' <<< "$report_json")"
    report_job="$(jq -r '.job_id' <<< "$report_json")"
    checks_result="$(jq -r '.checks_result' <<< "$report_json")"

    if [[ "$report_job" != "$job_id" ]]; then
      ralph_log "WARN" "Worker reported wrong job ID: expected $job_id got $report_job"
      continue
    fi

    if [[ "$status" == "BLOCKED" ]]; then
      ralph_log "ERROR" "Job $job_id is blocked"
      return 2
    fi

    if [[ "$status" == "FATAL" ]]; then
      ralph_log "ERROR" "Job $job_id failed fatally"
      return 3
    fi

    if [[ "$status" != "SUCCESS" || "$checks_result" != "PASS" ]]; then
      ralph_log "WARN" "Worker did not complete successfully (status=$status checks=$checks_result)"
      continue
    fi

    if learning_has_agents_changes; then
      ralph_log "WARN" "Worker modified AGENTS.md; rejecting worker attempt"
      restore_agents_changes
      cp "$before_jobs" "$JOBS_FILE"
      continue
    fi

    if ! jobs_validate_mutation "$before_jobs" "$JOBS_FILE" "$job_id"; then
      ralph_log "WARN" "jobs.json mutation validation failed"
      cp "$before_jobs" "$JOBS_FILE"
      continue
    fi

    # Keep code changes from worker, but normalize jobs.json and mark pass ourselves.
    cp "$before_jobs" "$JOBS_FILE"

    git_stage_for_worker_commit
    local title
    title="$(jobs_get_title "$job_id")"
    if ! git_commit_if_staged "feat: $job_id - $title"; then
      ralph_log "WARN" "No code changes were committed for $job_id"
    else
      state_set_last_commit "$(git_current_head)"
    fi

    jobs_mark_passed "$JOBS_FILE" "$job_id"
    sync_tasks_markdown
    git_stage_for_jobs_commit
    git_commit_if_staged "chore(tasks): mark $job_id passed" || true
    state_set_last_commit "$(git_current_head)"

    ralph_log "INFO" "Job $job_id completed"
    return 0
  done

  ralph_log "ERROR" "Job $job_id exhausted retries ($max_retries)"
  return 1
}

run_loop() {
  local backend="$1"
  local max_iterations="$2"
  local max_retries="$3"

  local iteration
  iteration="$(jq -r '.current_iteration // 0' "$RUN_STATE_FILE")"
  state_set_status "running"

  while (( iteration < max_iterations )); do
    if jobs_all_passed; then
      ralph_log "INFO" "All jobs pass. Running final learning gate."
      if ! run_learning_phase "$backend" "FINAL" "FINAL" "$max_retries"; then
        state_set_status "failed"
        ralph_die "Final learning gate failed"
      fi

      state_set_status "complete"
      state_set_current_job ""
      ralph_log "INFO" "Run complete"
      echo "<promise>COMPLETE</promise>"
      return 0
    fi

    iteration=$((iteration + 1))
    state_set_iteration "$iteration"

    local job_id
    job_id="$(jobs_next_pending_id)"
    [[ -n "$job_id" ]] || ralph_die "No pending job found, but completion not reached"

    state_set_current_job "$job_id"
    ralph_log "INFO" "Iteration $iteration: selected job $job_id"

    if run_worker_for_job "$backend" "$job_id" "$max_retries"; then
      :
    else
      local worker_rc=$?
      if [[ "$worker_rc" == "2" || "$worker_rc" == "3" ]]; then
        state_set_status "blocked"
      else
        state_set_status "failed"
      fi
      ralph_die "Stopping after worker failure for $job_id"
    fi

    if ! run_learning_phase "$backend" "JOB" "$job_id" "$max_retries"; then
      state_set_status "failed"
      ralph_die "Stopping after learning failure for $job_id"
    fi

    local pending total
    pending="$(jobs_pending_count)"
    total="$(jobs_total_count)"
    ralph_log "INFO" "Progress: $((total - pending))/$total jobs complete"
  done

  state_set_status "failed"
  ralph_die "Reached max iterations ($max_iterations) with pending jobs remaining"
}

cmd_init() {
  local backend="$DEFAULT_BACKEND"
  local requirements=""
  local prompt_text=""
  local requirements_from_prompt=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --requirements)
        requirements="$2"
        shift 2
        ;;
      --prompt)
        prompt_text="$2"
        shift 2
        ;;
      --backend)
        backend="$2"
        shift 2
        ;;
      -h|--help)
        usage
        return 0
        ;;
      *)
        ralph_die "Unknown argument for init: $1"
        ;;
    esac
  done

  ralph_init_env
  git_bootstrap_repo_for_init
  ensure_baseline "$backend"

  if [[ -n "$requirements" && -n "$prompt_text" ]]; then
    ralph_die "init accepts only one source: --requirements or --prompt"
  fi

  if [[ -z "$requirements" && -z "$prompt_text" ]]; then
    ralph_die "init requires --requirements <path> or --prompt \"<text>\""
  fi

  if [[ -n "$prompt_text" ]]; then
    requirements_from_prompt="$(mktemp "$TMP_DIR/init-prompt.XXXXXX")"
    printf '%s\n' "$prompt_text" > "$requirements_from_prompt"
    requirements="$requirements_from_prompt"
    ralph_log "INFO" "Initializing jobs from inline prompt text"
  fi

  initialize_jobs "$requirements" "$backend"
  state_set_status "idle"
  state_set_current_job ""
  ralph_log "INFO" "Init finished. Use resume/run to execute tasks."
}

cmd_run() {
  local backend="$DEFAULT_BACKEND"
  local requirements=""
  local max_iterations="$DEFAULT_MAX_ITERATIONS"
  local max_retries="$DEFAULT_MAX_RETRIES"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --requirements)
        requirements="$2"
        shift 2
        ;;
      --backend)
        backend="$2"
        shift 2
        ;;
      --max-iterations)
        max_iterations="$2"
        shift 2
        ;;
      --max-retries)
        max_retries="$2"
        shift 2
        ;;
      -h|--help)
        usage
        return 0
        ;;
      *)
        ralph_die "Unknown argument for run: $1"
        ;;
    esac
  done

  [[ -n "$requirements" ]] || ralph_die "run requires --requirements <path>"

  ensure_baseline "$backend"

  if ! jobs_validate_structure "$JOBS_FILE"; then
    ralph_log "WARN" "Existing TASKS.json is invalid or empty; re-initializing"
    initialize_jobs "$requirements" "$backend"
  elif [[ "$(jobs_total_count)" == "0" ]]; then
    initialize_jobs "$requirements" "$backend"
  else
    ralph_log "INFO" "TASKS.json already exists; skipping initializer"
    ensure_runtime_files
  fi

  run_loop "$backend" "$max_iterations" "$max_retries"
}

cmd_resume() {
  local backend="$DEFAULT_BACKEND"
  local max_iterations="$DEFAULT_MAX_ITERATIONS"
  local max_retries="$DEFAULT_MAX_RETRIES"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --backend)
        backend="$2"
        shift 2
        ;;
      --max-iterations)
        max_iterations="$2"
        shift 2
        ;;
      --max-retries)
        max_retries="$2"
        shift 2
        ;;
      -h|--help)
        usage
        return 0
        ;;
      *)
        ralph_die "Unknown argument for resume: $1"
        ;;
    esac
  done

  ensure_baseline "$backend"

  if ! jobs_validate_structure "$JOBS_FILE"; then
    ralph_die "Cannot resume: TASKS.json is invalid"
  fi

  ensure_runtime_files
  run_loop "$backend" "$max_iterations" "$max_retries"
}

main() {
  local cmd="${1:-}"
  if [[ -z "$cmd" ]]; then
    usage
    exit 1
  fi
  shift || true

  case "$cmd" in
    init)
      cmd_init "$@"
      ;;
    run)
      cmd_run "$@"
      ;;
    resume)
      cmd_resume "$@"
      ;;
    status)
      run_status
      ;;
    validate)
      run_validate
      ;;
    -h|--help)
      usage
      ;;
    *)
      ralph_die "Unknown command: $cmd"
      ;;
  esac
}

main "$@"
