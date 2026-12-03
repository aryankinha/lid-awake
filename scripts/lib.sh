#!/usr/bin/env bash
# Shared shell helpers for the LidAwake installer/uninstaller and tests.
# Sourcing this file has no side effects.

lidawake_support_dir() {
  printf '%s\n' "$HOME/Library/Application Support/LidAwake"
}

lidawake_has_lease() {
  [ -e "$(lidawake_support_dir)/session.json" ]
}

# Hardware-mutating tests must not run on top of a live session. The watchdog
# will clear a stale lease within ~20 s; ask the operator to retry after that.
require_no_active_session() {
  if [ "${CI:-}" = "true" ] && [ "${LIDAWAKE_ALLOW_POWER_MUTATION:-}" != "1" ]; then
    echo "REFUSING: hardware-mutating tests are disabled in CI." >&2
    exit 2
  fi
  if lidawake_has_lease; then
    echo "REFUSING: a LidAwake session is active or recovering." >&2
    echo "Turn it off, wait for the lease to clear, then rerun this test." >&2
    exit 2
  fi
}

# Print the PIDs whose full command line is exactly
# <app>/Contents/MacOS/LidAwake. Substring matches are deliberately rejected.
running_app_pids() {
  local app_path="$1"
  local target="$app_path/Contents/MacOS/LidAwake"
  local pid command
  while read -r pid command; do
    if [ "$command" = "$target" ]; then
      printf '%s\n' "$pid"
    fi
  done < <(ps -axo pid=,command=)
}

stop_app_at_path() {
  local app_path="$1"
  local pids
  pids="$(running_app_pids "$app_path")"
  [ -n "$pids" ] || return 0
  while IFS= read -r pid; do
    [ -n "$pid" ] || continue
    kill -TERM "$pid" 2>/dev/null || true
  done <<< "$pids"
}

force_stop_app_at_path() {
  local app_path="$1"
  local pids
  pids="$(running_app_pids "$app_path")"
  [ -n "$pids" ] || return 0
  while IFS= read -r pid; do
    [ -n "$pid" ] || continue
    kill -KILL "$pid" 2>/dev/null || true
  done <<< "$pids"
}

# Wait up to <timeout> seconds for every instance at <app_path> to exit.
wait_for_app_exit() {
  local app_path="$1"
  local timeout="${2:-8}"
  local deadline=$((SECONDS + timeout))
  while [ "$SECONDS" -lt "$deadline" ]; do
    if [ -z "$(running_app_pids "$app_path")" ]; then
      return 0
    fi
    sleep 0.1
  done
  [ -z "$(running_app_pids "$app_path")" ]
}
