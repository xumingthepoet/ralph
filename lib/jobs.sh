#!/usr/bin/env bash

set -euo pipefail

jobs_validate_structure() {
  local file="$1"
  jq -e '
    type == "object" and
    (.project | type == "string") and
    (.branchName | type == "string") and
    (.description | type == "string") and
    (.jobs | type == "array" and length > 0) and
    ([.jobs[] |
      (.id | type == "string") and
      (.id | test("^J-[0-9]{3}$")) and
      (.category | type == "string" and test("^(functional|style|infra|quality)$")) and
      (.title | type == "string" and length > 0) and
      (.description | type == "string" and length > 0) and
      (.steps | type == "array" and length > 0 and all(.[]; type == "string" and length > 0)) and
      (.priority | type == "number") and
      (.passes | type == "boolean") and
      (.notes | type == "string")
    ] | all)
  ' "$file" >/dev/null
}

jobs_validate_priority_order() {
  local file="$1"
  jq -e '(.jobs | map(.priority)) == ((.jobs | map(.priority)) | sort)' "$file" >/dev/null
}

jobs_get_branch() {
  jq -r '.branchName' "$JOBS_FILE"
}

jobs_next_pending_id() {
  jq -r '.jobs | map(select(.passes == false)) | sort_by(.priority) | .[0].id // ""' "$JOBS_FILE"
}

jobs_all_passed() {
  jq -e '(.jobs | length > 0) and (.jobs | all(.[]; .passes == true))' "$JOBS_FILE" >/dev/null
}

jobs_pending_count() {
  jq -r '[.jobs[] | select(.passes == false)] | length' "$JOBS_FILE"
}

jobs_total_count() {
  jq -r '.jobs | length' "$JOBS_FILE"
}

jobs_get_title() {
  local job_id="$1"
  jq -r --arg id "$job_id" '.jobs[] | select(.id == $id) | .title // ""' "$JOBS_FILE"
}

jobs_get_job_json() {
  local job_id="$1"
  jq -c --arg id "$job_id" '.jobs[] | select(.id == $id)' "$JOBS_FILE"
}

jobs_mark_passed() {
  local file="$1"
  local job_id="$2"
  local tmp
  tmp="$(json_tmp_file)"

  jq --arg id "$job_id" '
    .jobs = (.jobs | map(if .id == $id then (.passes = true) else . end))
  ' "$file" > "$tmp"
  mv "$tmp" "$file"
}

jobs_write_task_list_markdown() {
  local file="${1:-$JOBS_FILE}"
  local out_file="${2:-$TASKS_MD_FILE}"

  jq -r '
    "# Ralph Tasks",
    "",
    "- Project: " + .project,
    "- Branch: " + .branchName,
    "- Description: " + .description,
    "",
    "## Jobs",
    (.jobs | sort_by(.priority)[] |
      "- [" + (if .passes then "x" else " " end) + "] " + .id + " (P" + (.priority | tostring) + ") " + .title,
      "  - category: " + .category,
      "  - description: " + .description,
      "  - steps: " + (.steps | join("; ")),
      "  - notes: " + (if (.notes | length) > 0 then .notes else "-" end)
    )
  ' "$file" > "$out_file"
}

jobs_validate_mutation() {
  local before_file="$1"
  local after_file="$2"
  local job_id="$3"

  local before_count after_count before_pass after_pass
  before_count="$(jq -r --arg id "$job_id" '[.jobs[] | select(.id == $id)] | length' "$before_file")"
  after_count="$(jq -r --arg id "$job_id" '[.jobs[] | select(.id == $id)] | length' "$after_file")"

  [[ "$before_count" == "1" && "$after_count" == "1" ]] || {
    echo "Selected job missing or duplicated in jobs.json" >&2
    return 1
  }

  before_pass="$(jq -r --arg id "$job_id" '.jobs[] | select(.id == $id) | .passes' "$before_file")"
  after_pass="$(jq -r --arg id "$job_id" '.jobs[] | select(.id == $id) | .passes' "$after_file")"

  [[ "$before_pass" == "false" ]] || {
    echo "Selected job was not pending before worker run" >&2
    return 1
  }

  [[ "$after_pass" == "true" ]] || {
    echo "Worker did not mark selected job as passing" >&2
    return 1
  }

  local before_norm after_norm
  before_norm="$(jq -S --arg id "$job_id" '(.jobs[] | select(.id == $id) | .passes) = "__PASS__"' "$before_file")"
  after_norm="$(jq -S --arg id "$job_id" '(.jobs[] | select(.id == $id) | .passes) = "__PASS__"' "$after_file")"

  if [[ "$before_norm" != "$after_norm" ]]; then
    echo "jobs.json changed beyond allowed selected-job pass flip" >&2
    return 1
  fi

  return 0
}

state_init() {
  local status="${1:-idle}"
  cat > "$RUN_STATE_FILE" <<JSON
{
  "current_iteration": 0,
  "current_job_id": "",
  "attempts_by_job": {},
  "last_successful_commit": "",
  "status": "$status"
}
JSON
}

_state_update() {
  local jq_expr="${@: -1}"
  local tmp
  tmp="$(json_tmp_file)"
  if (( $# > 1 )); then
    jq "${@:1:$#-1}" "$jq_expr" "$RUN_STATE_FILE" > "$tmp"
  else
    jq "$jq_expr" "$RUN_STATE_FILE" > "$tmp"
  fi
  mv "$tmp" "$RUN_STATE_FILE"
}

state_set_status() {
  local status="$1"
  _state_update --arg status "$status" '.status = $status'
}

state_set_iteration() {
  local iteration="$1"
  _state_update --argjson i "$iteration" '.current_iteration = $i'
}

state_set_current_job() {
  local job_id="$1"
  _state_update --arg id "$job_id" '.current_job_id = $id'
}

state_set_last_commit() {
  local commit="$1"
  _state_update --arg c "$commit" '.last_successful_commit = $c'
}

state_increment_attempt() {
  local job_id="$1"
  _state_update --arg id "$job_id" '
    .attempts_by_job[$id] = ((.attempts_by_job[$id] // 0) + 1)
  '
}

state_get_attempts() {
  local job_id="$1"
  jq -r --arg id "$job_id" '.attempts_by_job[$id] // 0' "$RUN_STATE_FILE"
}

state_status() {
  jq -r '.status' "$RUN_STATE_FILE"
}
