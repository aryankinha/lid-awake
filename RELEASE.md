# Release Runbook

LidAwake releases are source-built, ad-hoc-signed ZIPs. They are not notarized
unless a Developer ID certificate is supplied. This runbook is the checklist for
maintainers; the workflow is `.github/workflows/release.yml`.

## One-time repository setup

The release workflow fails closed until these are configured:

1. Create a GitHub environment named `release`.
2. Add required reviewers (at least one) to that environment.
3. Create a repository variable `RELEASE_ENVIRONMENT_CONFIGURED` with value
   `true`. This is a deliberate acknowledgement that the environment gate is
   configured; without it the release job exits before building.
4. Protect `main` with a ruleset requiring the CI workflow and review.
5. Enable Dependabot/Renovate for GitHub Actions (there are no package
   dependencies, but action pins and Homebrew tools still drift).

## Versioning

- Use semantic versions: `MAJOR.MINOR.PATCH`.
- `Resources/Info.plist` `CFBundleShortVersionString` must equal the tag without
  the `v` prefix (for example tag `v1.1.0` and plist `1.1.0`).
- `CHANGELOG.md` must contain a `## [1.1.0]` section.
- Bump `CFBundleVersion` for every build.

## Release steps

```sh
# 1. Clean tree, all tests, safe verification
git status --short
swift test
./scripts/verify.sh

# 2. Build and inspect the universal artifact
./scripts/build.sh --universal
lipo -archs dist/LidAwake.app/Contents/MacOS/LidAwake
lipo -archs dist/LidAwake.app/Contents/Resources/lidawake-ctl
codesign --verify --strict dist/LidAwake.app
shasum -a 256 dist/LidAwake-universal.zip

# 3. Commit, tag and push (never force-push)
git tag -a v1.1.0 -m "LidAwake 1.1.0"
git push origin audit/multi-agent-review
git push origin v1.1.0
```

The tag must point at a commit already on `main`; the workflow checks ancestry.
The release job runs tests, validates tag/plist/CHANGELOG, builds, verifies
signatures/architectures, writes `SHA256SUMS.txt` and publishes the GitHub
Release.

## Hardware sign-off (required before calling a release production-ready)

Run on a disposable MacBook with no active session:

- `scripts/test-monitor.sh` (read-only)
- `scripts/test-cli.sh`
- `scripts/test-timer.sh`
- `scripts/test-lid.sh` (physical lid)
- `scripts/test-trip.sh` (physical lid)
- `scripts/test-app-crash.sh`
- `scripts/test-clean-quit.sh`
- `scripts/test-crash-recovery.sh`
- Optional admin fallback: install, system-mode session, reboot, boot reset,
  uninstall, `visudo -c`.
- Low-battery and thermal cutoff observations.

Record OS, Mac model, date and raw output in `TEST_RESULTS.md`. Mark anything
not run **UNVERIFIED**.

## Signing / notarization

- Without a Developer ID certificate the artifact is ad-hoc signed; `spctl`
  rejects it and users must Open Anyway. Publish and sign the SHA-256/CDHash and
  state the limitation.
- With a certificate: sign with hardened runtime, notarize, staple, and verify
  `spctl --assess` before attaching the ZIP.

## Rollback

- The installer keeps the previous app at
  `~/Library/Application Support/LidAwakeRollback/LidAwake.app`.
- To roll back, quit LidAwake, replace `~/Applications/LidAwake.app` with that
  bundle, and reinstall the watchdog:
  `~/Applications/LidAwake.app/Contents/Resources/lidawake-ctl install-watchdog`.
- If a release is bad, delete the GitHub release and tag, publish a fixed patch
  release, and never force-push history.
