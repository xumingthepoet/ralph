#!/usr/bin/env bash

set -euo pipefail

git_require_repo() {
  git -C "$PROJECT_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || \
    ralph_die "Target directory is not a git repository: $PROJECT_ROOT"
}

git_default_base_branch() {
  if git -C "$PROJECT_ROOT" show-ref --verify --quiet refs/heads/main; then
    echo "main"
    return
  fi

  if git -C "$PROJECT_ROOT" show-ref --verify --quiet refs/heads/master; then
    echo "master"
    return
  fi

  git -C "$PROJECT_ROOT" branch --show-current
}

git_checkout_or_create_branch() {
  local branch="$1"
  [[ -n "$branch" ]] || ralph_die "Branch name is empty"

  if git -C "$PROJECT_ROOT" show-ref --verify --quiet "refs/heads/$branch"; then
    ralph_log "INFO" "Checking out existing branch: $branch"
    git -C "$PROJECT_ROOT" checkout "$branch" >/dev/null
    return
  fi

  local base
  base="$(git_default_base_branch)"
  ralph_log "INFO" "Creating branch '$branch' from '$base'"

  if [[ -n "$base" ]]; then
    git -C "$PROJECT_ROOT" checkout -b "$branch" "$base" >/dev/null
  else
    git -C "$PROJECT_ROOT" checkout -b "$branch" >/dev/null
  fi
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
  git -C "$PROJECT_ROOT" reset --hard HEAD >/dev/null
  git -C "$PROJECT_ROOT" clean -fd \
    -e "$JOBS_FILE_PATHSPEC" \
    -e "$TASKS_MD_FILE_PATHSPEC" \
    -e "$RUN_STATE_FILE_PATHSPEC" \
    -e "$AGENTS_FILE_PATHSPEC" \
    -e "${LOGS_DIR_PATHSPEC}/" \
    -e "${TMP_DIR_PATHSPEC}/" >/dev/null
}

git_stage_for_worker_commit() {
  git -C "$PROJECT_ROOT" add -A
  git -C "$PROJECT_ROOT" reset -q HEAD -- \
    "$JOBS_FILE_PATHSPEC" \
    "$TASKS_MD_FILE_PATHSPEC" \
    "$RUN_STATE_FILE_PATHSPEC" \
    "${LOGS_DIR_PATHSPEC}" \
    "${TMP_DIR_PATHSPEC}" || true
}

git_stage_for_jobs_commit() {
  git -C "$PROJECT_ROOT" add "$JOBS_FILE_PATHSPEC" "$TASKS_MD_FILE_PATHSPEC"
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
