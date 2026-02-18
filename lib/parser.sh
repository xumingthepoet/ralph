#!/usr/bin/env bash

set -euo pipefail

extract_tag_block_from_file() {
  local start_tag="$1"
  local end_tag="$2"
  local file="$3"

  awk -v start="$start_tag" -v end="$end_tag" '
    index($0, start) { in_block = 1; next }
    index($0, end) { if (in_block) exit }
    in_block { print }
  ' "$file"
}

extract_tag_block_from_text() {
  local start_tag="$1"
  local end_tag="$2"
  local text="$3"

  printf '%s\n' "$text" | awk -v start="$start_tag" -v end="$end_tag" '
    index($0, start) { in_block = 1; next }
    index($0, end) { if (in_block) exit }
    in_block { print }
  '
}

block_get_field() {
  local block="$1"
  local key="$2"

  printf '%s\n' "$block" | awk -v key="$key" '
    index($0, key ":") == 1 {
      sub(/^[^:]*:[[:space:]]*/, "", $0)
      print
      exit
    }
  '
}

parser_extract_jobs_json() {
  local output_file="$1"
  local destination_file="$2"
  local block

  block="$(extract_tag_block_from_file "<JOBS_JSON>" "</JOBS_JSON>" "$output_file")"
  [[ -n "$block" ]] || {
    echo "Initializer output missing <JOBS_JSON> block" >&2
    return 1
  }

  printf '%s\n' "$block" | jq '.' > "$destination_file"
}

parser_parse_run_report() {
  local output_file="$1"
  local block
  local status job_id summary checks_run checks_result next_action

  block="$(extract_tag_block_from_file "<RUN_REPORT>" "</RUN_REPORT>" "$output_file")"
  [[ -n "$block" ]] || {
    echo "Missing <RUN_REPORT> block" >&2
    return 1
  }

  status="$(block_get_field "$block" "STATUS")"
  job_id="$(block_get_field "$block" "JOB_ID")"
  summary="$(block_get_field "$block" "SUMMARY")"
  checks_run="$(block_get_field "$block" "CHECKS_RUN")"
  checks_result="$(block_get_field "$block" "CHECKS_RESULT")"
  next_action="$(block_get_field "$block" "NEXT_ACTION")"

  [[ "$status" =~ ^(SUCCESS|RETRYABLE|BLOCKED|FATAL)$ ]] || {
    echo "RUN_REPORT has invalid STATUS: $status" >&2
    return 1
  }

  [[ "$job_id" =~ ^J-[0-9]{3}$ ]] || {
    echo "RUN_REPORT has invalid JOB_ID: $job_id" >&2
    return 1
  }

  [[ "$checks_result" =~ ^(PASS|FAIL)$ ]] || {
    echo "RUN_REPORT has invalid CHECKS_RESULT: $checks_result" >&2
    return 1
  }

  [[ -n "$summary" && -n "$checks_run" && -n "$next_action" ]] || {
    echo "RUN_REPORT missing required fields" >&2
    return 1
  }

  jq -cn \
    --arg status "$status" \
    --arg job_id "$job_id" \
    --arg summary "$summary" \
    --arg checks_run "$checks_run" \
    --arg checks_result "$checks_result" \
    --arg next_action "$next_action" \
    '{status: $status, job_id: $job_id, summary: $summary, checks_run: $checks_run, checks_result: $checks_result, next_action: $next_action}'
}

parser_parse_learning_report() {
  local output_file="$1"
  local block
  local scope job_id decision files_touched rationale

  block="$(extract_tag_block_from_file "<LEARNING_REPORT>" "</LEARNING_REPORT>" "$output_file")"
  [[ -n "$block" ]] || {
    echo "Missing <LEARNING_REPORT> block" >&2
    return 1
  }

  scope="$(block_get_field "$block" "SCOPE")"
  job_id="$(block_get_field "$block" "JOB_ID")"
  decision="$(block_get_field "$block" "DECISION")"
  files_touched="$(block_get_field "$block" "FILES_TOUCHED")"
  rationale="$(block_get_field "$block" "RATIONALE")"

  [[ "$scope" =~ ^(JOB|FINAL)$ ]] || {
    echo "LEARNING_REPORT has invalid SCOPE: $scope" >&2
    return 1
  }

  if [[ "$scope" == "JOB" ]]; then
    [[ "$job_id" =~ ^J-[0-9]{3}$ ]] || {
      echo "LEARNING_REPORT JOB scope requires JOB_ID J-###" >&2
      return 1
    }
  else
    [[ "$job_id" == "FINAL" ]] || {
      echo "LEARNING_REPORT FINAL scope requires JOB_ID FINAL" >&2
      return 1
    }
  fi

  [[ "$decision" =~ ^(UPDATE_APPLIED|NO_UPDATE)$ ]] || {
    echo "LEARNING_REPORT has invalid DECISION: $decision" >&2
    return 1
  }

  [[ -n "$files_touched" && -n "$rationale" ]] || {
    echo "LEARNING_REPORT missing required fields" >&2
    return 1
  }

  jq -cn \
    --arg scope "$scope" \
    --arg job_id "$job_id" \
    --arg decision "$decision" \
    --arg files_touched "$files_touched" \
    --arg rationale "$rationale" \
    '{scope: $scope, job_id: $job_id, decision: $decision, files_touched: $files_touched, rationale: $rationale}'
}
