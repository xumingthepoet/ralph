#!/usr/bin/env bash

set -euo pipefail

runner_adapter_path() {
  local backend="$1"
  local adapter="$ADAPTERS_DIR/${backend}.sh"
  [[ -x "$adapter" ]] || ralph_die "Backend adapter not found or not executable: $adapter"
  echo "$adapter"
}

runner_validate_backend() {
  local backend="$1"
  case "$backend" in
    claude|amp|codex)
      ;;
    mock)
      [[ "${RALPH_ENABLE_MOCK_BACKEND:-0}" == "1" ]] || ralph_die "mock backend is test-only. Set RALPH_ENABLE_MOCK_BACKEND=1"
      ;;
    *)
      ralph_die "Unsupported backend '$backend'. Use claude, amp, or codex."
      ;;
  esac
}

runner_run_phase() {
  local backend="$1"
  local phase="$2"
  local prompt_file="$3"
  local output_file="$4"
  local adapter

  adapter="$(runner_adapter_path "$backend")"
  ralph_log "INFO" "Running backend='$backend' phase='$phase'"

  if "$adapter" "$phase" "$prompt_file" > "$output_file" 2>&1; then
    :
  else
    local rc=$?
    ralph_log "WARN" "Adapter failed with exit code $rc (phase=$phase)"
    return "$rc"
  fi

  return 0
}

runner_prepare_initializer_prompt() {
  local requirements_file="$1"
  local out_file="$2"

  cat "$PROMPTS_DIR/initializer.md" > "$out_file"
  {
    echo
    echo "<PRODUCT_REQUIREMENT>"
    cat "$requirements_file"
    echo "</PRODUCT_REQUIREMENT>"
    echo
    echo "Return only one <JOBS_JSON> block and no extra markdown."
  } >> "$out_file"
}

runner_prepare_worker_prompt() {
  local job_id="$1"
  local out_file="$2"

  local job_json
  local pending_count
  local total_count
  job_json="$(jobs_get_job_json "$job_id")"
  pending_count="$(jobs_pending_count)"
  total_count="$(jobs_total_count)"

  cat "$PROMPTS_DIR/worker.md" > "$out_file"
  {
    echo
    echo "<RUN_CONTEXT>"
    echo "PROJECT_ROOT: $PROJECT_ROOT"
    echo "CURRENT_BRANCH: $(git_current_branch)"
    echo "TARGET_JOB_ID: $job_id"
    echo "PENDING_COUNT: $pending_count"
    echo "TOTAL_COUNT: $total_count"
    echo "TARGET_JOB_JSON: $job_json"
    echo "</RUN_CONTEXT>"
    echo
    echo "<JOBS_SNAPSHOT>"
    cat "$JOBS_FILE"
    echo "</JOBS_SNAPSHOT>"
  } >> "$out_file"
}

runner_prepare_learning_prompt() {
  local scope="$1"
  local job_id="$2"
  local out_file="$3"

  cat "$PROMPTS_DIR/learning.md" > "$out_file"
  {
    echo
    echo "<LEARNING_CONTEXT>"
    echo "SCOPE: $scope"
    echo "JOB_ID: $job_id"
    echo "CURRENT_BRANCH: $(git_current_branch)"
    echo "CURRENT_HEAD: $(git_current_head)"
    echo "</LEARNING_CONTEXT>"
  } >> "$out_file"
}
