#!/usr/bin/env bash
# Safe-by-default verification for LidAwake.
#
#   ./scripts/verify.sh              tests, build, signing, lint, secret scan
#   ./scripts/verify.sh --hardware   also runs real sleep-state integration tests
#
# The default path never toggles the clamshell or system sleep flag. Hardware
# tests refuse to run while a LidAwake lease is present.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1
# shellcheck source=scripts/lib.sh
source "$ROOT/scripts/lib.sh"

HARDWARE=0
case "${1:-}" in
  "")
    ;;
  --hardware)
    HARDWARE=1
    ;;
  -h|--help)
    sed -n '2,10p' "$0"
    exit 0
    ;;
  *)
    echo "usage: $0 [--hardware]" >&2
    exit 64
    ;;
esac

FAIL=0
run() {
  echo
  echo "==> $*"
  "$@" || FAIL=$((FAIL + 1))
}

require_tool() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: $1 is required (brew install shellcheck swiftlint gitleaks)" >&2
    FAIL=$((FAIL + 1))
  fi
}

run swift test
run ./scripts/build.sh
run plutil -lint Resources/Info.plist

for f in scripts/*.sh; do
  echo
  echo "==> bash -n $f"
  bash -n "$f" || FAIL=$((FAIL + 1))
done

require_tool shellcheck
require_tool swiftlint
require_tool gitleaks
if command -v shellcheck >/dev/null 2>&1; then
  run shellcheck -x scripts/*.sh
fi
if command -v swiftlint >/dev/null 2>&1; then
  run swiftlint lint --quiet
fi
if command -v gitleaks >/dev/null 2>&1; then
  run gitleaks detect --source . --no-banner --redact
fi

echo
echo "==> bundled uninstaller layout"
for bundled in uninstall.sh lib.sh install-pmset-fallback.sh uninstall-pmset-fallback.sh; do
  if [ ! -f "$ROOT/dist/LidAwake.app/Contents/Resources/$bundled" ]; then
    echo "missing bundled resource: $bundled" >&2
    FAIL=$((FAIL + 1))
  fi
done
bash -n "$ROOT/dist/LidAwake.app/Contents/Resources/uninstall.sh" || FAIL=$((FAIL + 1))

echo
echo "==> codesign --verify --strict"
codesign --verify --strict "$ROOT/dist/LidAwake.app" || FAIL=$((FAIL + 1))

# Read-only integration check: compares IOKit/battery readings with ioreg and
# pmset. It never changes sleep state, so it is safe with a session running.
run ./scripts/test-monitor.sh

if [ "$HARDWARE" -eq 1 ]; then
  require_no_active_session
  run ./scripts/test-cli.sh
  run ./scripts/test-timer.sh
else
  echo
  echo "Skipping hardware-mutating tests (pass --hardware when no session is active)."
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "VERIFY: PASS"
  exit 0
fi
echo "VERIFY: FAIL ($FAIL failing step(s))"
exit 1
