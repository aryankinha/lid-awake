#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The repo copy lives next to lib.sh in scripts/; the bundled copy has lib.sh
# copied into Contents/Resources/ by build.sh.
# shellcheck source=scripts/lib.sh
source "$SCRIPT_DIR/lib.sh"
APP="$HOME/Applications/LidAwake.app"
CTL="$APP/Contents/Resources/lidawake-ctl"
WATCHDOG_PLIST="$HOME/Library/LaunchAgents/com.aryankinha.LidAwake.watchdog.plist"
LOGIN_PLIST="$HOME/Library/LaunchAgents/com.aryankinha.LidAwake.login.plist"
SUPPORT="$HOME/Library/Application Support/LidAwake"
SUDOERS="/etc/sudoers.d/lidawake-disablesleep"
BOOT_PLIST="/Library/LaunchDaemons/com.aryankinha.LidAwake.bootreset.plist"
BOOT_SCRIPT="/Library/PrivilegedHelperTools/lidawake-bootreset.sh"

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this uninstaller as your logged-in user, not with sudo." >&2
  echo "It will ask for admin authorization only for the optional fallback." >&2
  exit 1
fi

echo "LidAwake uninstaller"

# Stop the GUI first. The watchdog remains the safety layer until we have
# cleared the lease below. Match the exact executable path, not a substring,
# and give the app a bounded chance to disarm before forcing termination.
echo "==> Stopping LidAwake"
stop_app_at_path "$APP"
if ! wait_for_app_exit "$APP" 8; then
  echo "    LidAwake did not exit; terminating it so the watchdog can recover."
  force_stop_app_at_path "$APP"
  if ! wait_for_app_exit "$APP" 2; then
    echo "REFUSING to remove recovery: LidAwake is still running." >&2
    exit 1
  fi
fi

if [ -x "$CTL" ]; then
  echo "==> Clearing owned sleep state"
  if ! "$CTL" disarm; then
    echo "REFUSING to remove recovery: the restore command failed." >&2
    echo "Keep the watchdog/app installed and fix the error first." >&2
    exit 1
  fi
  # Recover only state proven by a LidAwake ownership marker. This clears an
  # orphaned clamshell override or a system-mode pmset flag without touching an
  # external clamshell override that has no marker.
  if ! "$CTL" recover >/dev/null 2>&1; then
    echo "REFUSING to remove recovery: an orphaned sleep override could not be cleared." >&2
    exit 1
  fi
  if ! "$CTL" uninstall-watchdog >/dev/null 2>&1; then
    echo "REFUSING to remove recovery: watchdog did not exit." >&2
    exit 1
  fi
else
  echo "REFUSING to remove recovery: lidawake-ctl is missing." >&2
  echo "Restore the app or clear the clamshell bit manually, then retry." >&2
  exit 1
fi

echo "==> Removing login item and watchdog launch agents"
launchctl bootout "gui/$(id -u)/com.aryankinha.LidAwake.login" >/dev/null 2>&1 || true
launchctl bootout "gui/$(id -u)/com.aryankinha.LidAwake.watchdog" >/dev/null 2>&1 || true
rm -f "$LOGIN_PLIST" "$WATCHDOG_PLIST"

if [ -f "$SUDOERS" ] || [ -f "$BOOT_PLIST" ] || [ -f "$BOOT_SCRIPT" ]; then
  echo "==> Removing optional system-wide fallback (admin required)"
  sudo launchctl bootout "system/com.aryankinha.LidAwake.bootreset" >/dev/null 2>&1 || true
  if ! sudo rm -f "$SUDOERS" "$BOOT_PLIST" "$BOOT_SCRIPT"; then
    echo "REFUSING to claim success: optional fallback files could not be removed." >&2
    exit 1
  fi
  sudo visudo -c >/dev/null 2>&1 && echo "    sudoers still parses cleanly"
  # Do not clear an external SleepDisabled flag here. An owned system session
  # was already restored by `lidawake-ctl disarm` above; anything still set is
  # external and is reported below instead of silently changed.
fi

echo "==> Removing app"
if ! rm -rf "$APP"; then
  echo "error: could not remove $APP" >&2
  exit 1
fi
if [ -d "/Applications/LidAwake.app" ]; then
  echo "    /Applications/LidAwake.app exists; remove it manually or with sudo."
fi

echo "==> Removing local support files and preferences"
if ! rm -rf "$SUPPORT"; then
  echo "error: could not remove $SUPPORT" >&2
  exit 1
fi
rm -rf "$HOME/Library/Application Support/LidAwakeRollback"
rm -rf "$HOME/Library/Caches/com.aryankinha.LidAwake"
rm -rf "$HOME/Library/Saved Application State/com.aryankinha.LidAwake.savedState"
defaults delete com.aryankinha.LidAwake >/dev/null 2>&1 || true

echo "==> Current system no-sleep state"
pmset -g | grep -i SleepDisabled || echo "    SleepDisabled is not set (normal sleep)."

cat <<EOF

LidAwake has been removed.

If the line above says "SleepDisabled 1", a system-wide flag is still set
outside LidAwake. Restore normal sleep with:

  sudo pmset -a disablesleep 0
EOF
