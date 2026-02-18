#!/usr/bin/env bash

set -euo pipefail

learning_changed_agents_files() {
  git -C "$PROJECT_ROOT" diff --name-only | grep -E '(^|/)AGENTS\.md$' || true
}

learning_has_agents_changes() {
  learning_changed_agents_files | grep -q .
}

learning_validate_report_consistency() {
  local decision="$1"

  if [[ "$decision" == "UPDATE_APPLIED" ]]; then
    learning_has_agents_changes || {
      echo "Report says UPDATE_APPLIED but no AGENTS.md changes detected" >&2
      return 1
    }
  fi

  if [[ "$decision" == "NO_UPDATE" ]]; then
    if learning_has_agents_changes; then
      echo "Report says NO_UPDATE but AGENTS.md was modified" >&2
      return 1
    fi
  fi

  return 0
}

learning_validate_agents_rubric() {
  local file
  local changed_files
  local actionable_count=0

  changed_files="$(learning_changed_agents_files)"
  [[ -n "$changed_files" ]] || {
    echo "No AGENTS.md changes to validate" >&2
    return 1
  }

  while IFS= read -r file; do
    [[ -n "$file" ]] || continue

    while IFS= read -r line; do
      local trimmed
      local duplicate_count
      trimmed="$(printf '%s' "$line" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
      [[ -n "$trimmed" ]] || continue

      if (( ${#trimmed} < 12 )); then
        echo "AGENTS addition too short in $file: $trimmed" >&2
        return 1
      fi

      if printf '%s' "$trimmed" | grep -Eiq '(todo|debug|temporary|temp fix|fix later)'; then
        echo "AGENTS addition looks like temporary/debug content in $file: $trimmed" >&2
        return 1
      fi

      if printf '%s' "$trimmed" | grep -Eq '(J-[0-9]{3}|US-[0-9]{3})'; then
        echo "AGENTS addition appears story-specific in $file: $trimmed" >&2
        return 1
      fi

      duplicate_count="$(grep -Fxc -- "$trimmed" "$PROJECT_ROOT/$file" || true)"
      if (( duplicate_count > 1 )); then
        echo "AGENTS addition duplicates existing guidance in $file: $trimmed" >&2
        return 1
      fi

      if printf '%s' "$trimmed" | grep -Eiq '(always|never|must|when|if|use|avoid|ensure|prefer|remember)'; then
        actionable_count=$((actionable_count + 1))
      fi
    done < <(git -C "$PROJECT_ROOT" diff -U0 -- "$file" | awk '/^\+\+\+/{next} /^\+/{sub(/^\+/,""); print}')

  done <<< "$changed_files"

  if (( actionable_count == 0 )); then
    echo "AGENTS changes are not actionable enough (no reusable rules detected)" >&2
    return 1
  fi

  return 0
}
