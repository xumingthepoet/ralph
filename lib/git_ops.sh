#!/usr/bin/env bash

set -euo pipefail

git_require_repo() {
  git -C "$PROJECT_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || \
    ralph_die "Target directory is not a git repository: $PROJECT_ROOT"
}

git_has_repo() {
  git -C "$PROJECT_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1
}

git_ensure_harness_ignore() {
  local ignore_file="$PROJECT_GITIGNORE_FILE"
  local rules=(".ralph/" ".ralph-logs/")
  local created=0
  local added_any=0
  local rule

  if [[ ! -f "$ignore_file" ]]; then
    : > "$ignore_file"
    created=1
  fi

  for rule in "${rules[@]}"; do
    if grep -Fxq "$rule" "$ignore_file"; then
      continue
    fi
    if [[ -s "$ignore_file" ]]; then
      printf '\n' >> "$ignore_file"
    fi
    printf '%s\n' "$rule" >> "$ignore_file"
    added_any=1
  done

  if (( created == 1 )); then
    ralph_log "INFO" "Created .gitignore with runtime ignore rules"
  elif (( added_any == 1 )); then
    ralph_log "INFO" "Updated .gitignore with runtime ignore rules"
  fi
}

git_bootstrap_repo_for_init() {
  if git_has_repo; then
    git_ensure_harness_ignore
    return 0
  fi

  ralph_log "INFO" "Target is not a git repository. Initializing git at $PROJECT_ROOT"
  git -C "$PROJECT_ROOT" init >/dev/null
  git_ensure_harness_ignore
}

git_ensure_main_branch() {
  local current
  current="$(git -C "$PROJECT_ROOT" branch --show-current || true)"

  if [[ -z "$current" ]]; then
    # Unborn branch repo: force HEAD to main.
    git -C "$PROJECT_ROOT" symbolic-ref HEAD refs/heads/main >/dev/null 2>&1 || true
    current="$(git -C "$PROJECT_ROOT" branch --show-current || true)"
  fi

  if [[ "$current" == "main" ]]; then
    return 0
  fi

  if [[ "$current" == "master" ]]; then
    if git -C "$PROJECT_ROOT" show-ref --verify --quiet refs/heads/main; then
      git -C "$PROJECT_ROOT" checkout main >/dev/null
      return 0
    fi

    # Support both unborn repos and repos with existing commits.
    git -C "$PROJECT_ROOT" symbolic-ref HEAD refs/heads/main >/dev/null 2>&1 || true
    if [[ "$(git -C "$PROJECT_ROOT" branch --show-current || true)" == "main" ]]; then
      return 0
    fi

    git -C "$PROJECT_ROOT" branch -m master main >/dev/null 2>&1 || true
    if [[ "$(git -C "$PROJECT_ROOT" branch --show-current || true)" == "main" ]]; then
      return 0
    fi
  fi

  ralph_die "This harness must run on branch 'main'. Current branch: ${current:-<detached>}"
}

git_current_branch() {
  git -C "$PROJECT_ROOT" branch --show-current
}

git_current_head() {
  git -C "$PROJECT_ROOT" rev-parse --short HEAD
}

git_require_clean_start() {
  if [[ "${RALPH_ALLOW_DIRTY_START:-0}" == "1" ]]; then
    return
  fi

  if ! git -C "$PROJECT_ROOT" diff --quiet || ! git -C "$PROJECT_ROOT" diff --cached --quiet; then
    ralph_die "Working tree has uncommitted changes. Commit/stash first or set RALPH_ALLOW_DIRTY_START=1"
  fi
}

git_reset_clean_workspace() {
  ralph_log "INFO" "Resetting workspace to clean HEAD"
  if git -C "$PROJECT_ROOT" rev-parse --verify HEAD >/dev/null 2>&1; then
    git -C "$PROJECT_ROOT" reset --hard HEAD >/dev/null
  fi
  git -C "$PROJECT_ROOT" clean -fd \
    -e "$JOBS_FILE_PATHSPEC" \
    -e "$RUN_STATE_FILE_PATHSPEC" \
    -e "$AGENTS_FILE_PATHSPEC" \
    -e "${LOGS_DIR_PATHSPEC}/" \
    -e "${TMP_DIR_PATHSPEC}/" >/dev/null
}

git_stage_for_worker_commit() {
  git -C "$PROJECT_ROOT" add -A
  git -C "$PROJECT_ROOT" reset -q HEAD -- \
    "$JOBS_FILE_PATHSPEC" \
    "$RUN_STATE_FILE_PATHSPEC" \
    "${LOGS_DIR_PATHSPEC}" \
    "${TMP_DIR_PATHSPEC}" || true
}

git_stage_for_jobs_commit() {
  git -C "$PROJECT_ROOT" add "$JOBS_FILE_PATHSPEC" "$PROJECT_GITIGNORE_PATHSPEC"
}

git_stage_for_learning_commit() {
  local file
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    git -C "$PROJECT_ROOT" add "$file"
  done
}

git_commit_if_staged() {
  local message="$1"
  if git -C "$PROJECT_ROOT" diff --cached --quiet; then
    return 1
  fi

  git -C "$PROJECT_ROOT" commit -m "$message" >/dev/null
  return 0
}

git_restore_paths() {
  local path
  for path in "$@"; do
    [[ -n "$path" ]] || continue
    git -C "$PROJECT_ROOT" checkout -- "$path" 2>/dev/null || true
  done
}

git_has_path_changes() {
  local pathspec="$1"
  git -C "$PROJECT_ROOT" diff --name-only -- "$pathspec" | grep -q .
}
