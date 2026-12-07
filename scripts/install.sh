#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this installer as your logged-in user without sudo." >&2
  exit 1
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib.sh
source "$ROOT/scripts/lib.sh"
DIST="$ROOT/dist/LidAwake.app"
DEST_DIR="$HOME/Applications"
DEST="$DEST_DIR/LidAwake.app"
SUPPORT="$HOME/Library/Application Support/LidAwake"
BACKUP_DIR="$HOME/Library/Application Support/LidAwakeRollback"
CTL="$DEST/Contents/Resources/lidawake-ctl"

check_idle() {
  if [ -e "$SUPPORT/session.json" ]; then
    echo "A LidAwake session is active or restoring sleep. Wait for it to end before installing." >&2
    exit 1
  fi

  # Some Macs omit this line entirely when normal sleep is enabled.
  POWER_SETTINGS="$(/usr/bin/pmset -g)"
  if printf '%s\n' "$POWER_SETTINGS" | awk '$1 == "SleepDisabled" && $2 != "0" { found=1 } END { exit !found }'; then
    echo "System-wide sleep is disabled. Restore normal sleep before installing." >&2
    exit 1
  fi
}

check_idle
"$ROOT/scripts/build.sh" "$@"

echo "==> Preparing the signed app"
mkdir -p "$DEST_DIR" "$BACKUP_DIR"
STAGE="$(mktemp -d "$DEST_DIR/.lidawake-update.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ditto "$DIST" "$STAGE/LidAwake.app"
codesign --verify --strict "$STAGE/LidAwake.app"

echo "==> Quitting the running copy"
check_idle
quit_failed=0
for app_path in "$DIST" "$DEST"; do
  stop_app_at_path "$app_path"
  if ! wait_for_app_exit "$app_path" 8; then
    quit_failed=1
  fi
done
if [ "$quit_failed" -ne 0 ]; then
  echo "LidAwake did not quit cleanly. Quit it from the menu bar and try again." >&2
  exit 1
fi
check_idle

echo "==> Installing to $DEST"
BACKUP=""
if [ -e "$DEST" ]; then
  BACKUP="$BACKUP_DIR/LidAwake.app"
  rm -rf "$BACKUP"
  mv "$DEST" "$BACKUP"
  printf 'Previous app saved at %s\n' "$BACKUP"
fi

rollback_install() {
  echo "==> Install failed; restoring the previous app" >&2
  stop_app_at_path "$DEST"
  wait_for_app_exit "$DEST" 3 || true
  rm -rf "$DEST"
  if [ -n "$BACKUP" ] && [ -d "$BACKUP" ]; then
    mv "$BACKUP" "$DEST"
    "$DEST/Contents/Resources/lidawake-ctl" install-watchdog >/dev/null 2>&1 || true
    open "$DEST" >/dev/null 2>&1 || true
    echo "Restored $DEST" >&2
  fi
  exit 1
}

if ! mv "$STAGE/LidAwake.app" "$DEST"; then
  rollback_install
fi

echo "==> Starting LidAwake and its safety helper"
if ! codesign --verify --strict "$DEST"; then
  rollback_install
fi
if ! "$CTL" install-watchdog; then
  rollback_install
fi
if ! open "$DEST"; then
  rollback_install
fi

echo "==> Verifying the installation"
INSTALL_OK=1
cmp "$DIST/Contents/MacOS/LidAwake" "$DEST/Contents/MacOS/LidAwake" || INSTALL_OK=0
cmp "$CTL" "$SUPPORT/bin/lidawake-ctl" || INSTALL_OK=0
cmp "$ROOT/README.md" "$DEST/Contents/Resources/README.md" || INSTALL_OK=0
if [ "$INSTALL_OK" -eq 1 ]; then
  for _ in {1..20}; do
    if ps -axo command | awk -v path="$DEST/Contents/MacOS/LidAwake" '$0 == path { found=1 } END { exit !found }' &&
       "$CTL" status | awk '$1 == "watchdogLoaded:" && $2 == "true" { found=1 } END { exit !found }' &&
       [ -s "$SUPPORT/watchdog-health.json" ]; then
      echo "LidAwake is installed and running from $DEST"
      exit 0
    fi
    sleep 0.5
  done
  INSTALL_OK=0
fi

if [ "$INSTALL_OK" -ne 1 ]; then
  rollback_install
fi
