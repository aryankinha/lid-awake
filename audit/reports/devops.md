# DevOps / CI-CD report — LidAwake

Audit: 2026-12-03 UTC, branch `audit/multi-agent-review`, HEAD `49659e8` plus an actively edited working tree. A CI baseline landed mid-audit (`.github/workflows/ci.yml`, `release.yml`, `.swiftlint.yml`); this report audits the current tree. Live session PID 94288 was not touched: no install, uninstall, hardware, launchctl or power command was run.

## Measured baseline
- `swift test` at 13:24 UTC: **107 tests pass** (96 core + 11 app), ~3.4 s warm. At audit start it was 76; round-2 edits are landing concurrently.
- `./scripts/build.sh --universal`: succeeds. 13.41 s first run, 2.10 s no-op; clean `universal-direct` 13.08 s.
- Artifact: app bundle 5.1 MB; ZIP 1.9 MB (2,041,785 B); Mach-O `x86_64 arm64`; `codesign --verify --strict` OK; `spctl --assess` rejects (ad-hoc, exit 3).
- Reproducibility: fixed tree, three consecutive builds gave the same Mach-O SHA-256 (`273c…` app, `7a5c…` ctl). ZIP differs (`3cd744be…` vs `7da06eed…`) for identical payload; mtime normalization made two `ditto` zips identical.
- `gitleaks`: 7 commits, no leaks. `shellcheck -x scripts/*.sh`: clean. `swiftlint --strict` with the new config exits 2 with 21 warnings.
- Existing CI matrix is `[macos-15, macos-latest]` (`ci.yml:23`); both are arm64 today, so no native Intel test runs. `macos-latest` also drifts.

## Safe vs unsafe
| Safe in hosted CI (no power change) | Hardware-only / unsafe |
|---|---|
| `swift test` (fakes, temp dirs; app tests are pure) | `./scripts/verify.sh --hardware` (`verify.sh:78-82`) |
| `./scripts/build.sh` / `--universal`; `plutil -lint`; `bash -n` | `test-cli.sh:24-27` — 20 real clamshell toggles |
| `shellcheck -x`; `swiftlint`; `gitleaks`; `codesign --verify`; `lipo`; `ditto`; `shasum` | `test-app-crash.sh:22,35`; `test-clean-quit.sh:17,24`; `test-crash-recovery.sh:20,32` |
| `test-monitor.sh` is read-only but needs a battery/lid; optional on runners | `test-timer.sh:18`; `test-trip.sh:19`; `test-lid.sh:25`; install/uninstall/fallback; `launchctl`; `open lidawake://` |

Why: `scripts/lib.sh:15-21` only checks for `session.json`. A fresh runner has no lease, so every guard passes and the test arms real sleep state. Require `LIDAWAKE_ALLOW_POWER_MUTATION=1` and refuse when `CI` is set; keep hardware tests in a separate manual job.

## Target CI (existing workflow is close)
```yaml
name: ci
on: { push: { branches: [main] }, pull_request: {}, workflow_dispatch: {} }
permissions: { contents: read }
concurrency: { group: "ci-${{ github.workflow }}-${{ github.ref }}", cancel-in-progress: true }
jobs:
  test:
    strategy: { fail-fast: false, matrix: { os: [macos-15, macos-15-intel] } } # native arm64 + x86_64
    runs-on: ${{ matrix.os }}
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5.1.0
        with: { persist-credentials: false }
      - uses: actions/cache@caa296126883cff596d87d8935842f9db880ef25 # v5.1.0
        with:
          path: ~/.swiftpm
          key: swiftpm-${{ runner.os }}-${{ runner.arch }}-${{ hashFiles('Package.swift') }}
      - run: swift --version && swift test && plutil -lint Resources/Info.plist
      - if: matrix.os == 'macos-15'
        run: |
          ./scripts/build.sh --universal
          lipo -archs dist/LidAwake.app/Contents/MacOS/LidAwake | grep -qw x86_64
          codesign --verify --strict --verbose=2 dist/LidAwake.app
          shasum -a 256 dist/LidAwake-universal.zip > dist/LidAwake-universal.zip.sha256
      - if: matrix.os == 'macos-15'
        uses: actions/upload-artifact@330a01c490aca151604b8cf639adc76d48f6c5d4 # v5.0.0
        with:
          name: LidAwake-universal-${{ github.sha }}
          path: dist/LidAwake-universal.zip*
          if-no-files-found: error
          retention-days: 14
  lint:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5.1.0
        with: { persist-credentials: false }
      - run: brew install shellcheck swiftlint && shellcheck -x scripts/*.sh
      - run: swiftlint lint --quiet  # flip to --strict after the 21-warning baseline
  secrets:
    runs-on: ubuntu-latest
    permissions: { contents: read, pull-requests: read }
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5.1.0
        with: { fetch-depth: 0, persist-credentials: false }
      - uses: gitleaks/gitleaks-action@ff98106e4c7b2bc287b24eaf42907196329070c7 # v2.3.9
        env: { GITHUB_TOKEN: "${{ secrets.GITHUB_TOKEN }}", GITLEAKS_ENABLE_COMMENTS: "false" }
```
No `.build` cache by default: a clean universal build is 13 s locally, so 219 MB of cache upload/restore is not worth it. Add it only if CI cold builds exceed ~2 min, keyed by Xcode version. Pin the release runner explicitly; `macos-latest` is not a stable contract.

## Release automation
Current `release.yml` builds a universal ZIP and calls `gh release create` for any `v*` tag, with no tests, tag/plist check, changelog check, signature verification, environment gate or `--verify-tag`.

`scripts/release.sh X.Y.Z`: require semver, clean `main`; set `CFBundleShortVersionString` with PlistBuddy; set `CFBundleVersion` to `git rev-list --count HEAD`; add `## [X.Y.Z]` to `CHANGELOG.md`; run tests, universal build, normalize mtimes, zip, `.sha256`; commit and tag `vX.Y.Z`.

`release.yml` should: use `contents: write` + `environment: release`; checkout full history; assert tag == plist and a non-empty changelog section; run `swift test`, `plutil -lint`, `codesign --verify --strict`; optionally sign/notarize; `gh release create --verify-tag` with the ZIP and checksum. Use `softprops/action-gh-release@3bb12739c298aeb8a4eeaf626c5b8d85266b0e65 # v2.6.2` only if `gh` is not preferred.

Without a Developer ID certificate and notarization credentials you cannot produce a Gatekeeper-accepted public build (`spctl` rejects the ad-hoc app). Secrets needed: `MACOS_CERT_P12`, `MACOS_CERT_PASSWORD`, `KEYCHAIN_PASSWORD`, plus `APPLE_ID`/`APPLE_TEAM_ID`/`APPLE_APP_PASSWORD` or an App Store Connect key (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY`). Steps: temporary keychain, `codesign --timestamp --options runtime`, `notarytool submit --wait`, `stapler staple`, re-zip, `spctl --assess`. Without them, publish an explicitly “ad-hoc, not notarized” ZIP; universal build and checksums still work.

Release checklist:
- [ ] `main` green; no active lease on the build/test Mac; version and changelog agreed.
- [ ] `scripts/release.sh X.Y.Z` bumps both plist keys, runs `swift test`, and builds the universal ZIP + `.sha256`.
- [ ] `lipo -archs` shows both slices; `plutil -lint` and `codesign --verify --strict` pass; archive SHA-256 recorded.
- [ ] Commit `release: vX.Y.Z`, create signed tag `vX.Y.Z`, push; release workflow validates tag == plist and changelog section.
- [ ] If certified: notarize, staple, re-zip, `spctl --assess` passes. If not: release notes say “ad-hoc, not notarized”.
- [ ] Download the asset on a clean Mac; verify checksum; test Gatekeeper path and the lid/battery behavior manually.
- [ ] Publish notes; add a new `## [Unreleased]` section and update README support matrix/test count.

## Hooks, automation, protection
- `.pre-commit-config.yaml`: `pre-commit/pre-commit-hooks@3e8a8703264a2f4a69428a0aa4dcb512790b2c8c # v6.0.0` for whitespace/EOF/YAML/JSON/large files; local hooks `shellcheck -x`, `swiftlint lint --quiet`, `plutil -lint`, `gitleaks git --staged --redact --no-banner`. Keep `swift test` out of commit hooks.
- Dependabot: `github-actions` + `pre-commit`, weekly, grouped. No SwiftPM dependencies, so value is keeping action/hook pins patched; CI validates each PR. Renovate equivalent: `pinDigests: true`.
- Branch protection: require PR, 0 approvals (solo), checks `test (macos-15)`, `test (macos-15-intel)`, `lint`, `secrets`; up-to-date + conversation resolution + linear history; block force-push/delete. Ruleset on `v*`; `release` environment reviewer. CODEOWNERS `* @aryankinha` is routing only — requiring code-owner review deadlocks a single maintainer.
- CI hazards: no hosted macOS 13, so min-OS runtime and physical lid/Intel hardware are manual; `macos-15-intel` is a VM without a lid/battery. App tests link AppKit but do not launch `NSApplication` — keep it that way. `test-monitor.sh` needs `ioreg`/`pmset`; make it optional on runners without a battery. Set `LLVM_PROFILE_FILE` if coverage is enabled (a stray `default.profraw` appeared locally). Toolchain: `Package.swift:1` is tools 5.9, but CI only exercises Swift 6.x Xcode images; a real Swift 5.9/macOS 13 build is not proven (`Task.sleep(for:)`/`some Sequence` need 5.7+, so it should compile).

## Scores (1–10, evidence-based)
| Area | Score | Evidence |
|---|---:|---|
| CI coverage | 5 | `ci.yml` exists; arm64-only matrix, no cache, no tag gate |
| Test safety isolation | 6 | Default `verify.sh` is power-free; `--hardware` is opt-in but not CI-guarded |
| Build reproducibility | 7 | Mach-O identical over 3 builds; ZIP needs mtime normalization |
| Release automation | 3 | `release.yml` publishes on any tag; no tests/version/checksum gate |
| Signing / notarization | 2 | Ad-hoc only; `spctl` exit 3; no Developer ID path |
| Supply-chain pinning | 5 | Actions pinned by SHA, but old versions and no Dependabot |
| Secret scanning | 6 | CI gitleaks over full history; no pre-commit |
| Lint / static analysis | 4 | shellcheck clean; SwiftLint 21 warnings, non-strict |
| Versioning / changelog | 1 | 1.0.0/1 hardcoded; no tags or CHANGELOG |
| macOS / toolchain matrix | 3 | Universal build works; no native Intel or macOS 13 CI |
| Release docs / checklist | 2 | README manual build only; no rollback/checklist |
| Governance / maintainability | 3 | No branch protection, CODEOWNERS, hooks or dependency automation |

12 findings are in `audit/raw/devops.jsonl` (`CI2-001`…`CI2-012`). Highest priority: `CI2-001` (ungated release) and `CI2-002`/`CI2-003` (power-mutating tests can run on a clean runner).
