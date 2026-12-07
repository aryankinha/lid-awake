# DevOps / CI-CD round-2 re-review — LidAwake

HEAD `b31efcf` + uncommitted audit/docs, 2026-12-03 UTC. No install/uninstall/hardware script, sudo, launchctl or power command was run; no `session.json` lease existed, so nothing was disturbed.

Measured: `swift test` **167 pass / 0 fail**; `./scripts/build.sh --universal` 2.09 s warm, both slices (`x86_64 arm64`), `codesign --verify --strict` OK, `spctl` exit 3 (ad-hoc), ZIP 5.3 MB unpacked / 5 `__MACOSX` entries, mtimes preserved; `shellcheck -x` clean; SwiftLint 0.65.1 **23 warnings**, `--strict` exit 2; `git tag -l` empty; remote `main` is `f911828` and has no `.github/workflows` (API 404), so neither workflow has ever run.

Pins verified against the GitHub API: `actions/checkout@11bd719…` = **v4.2.2** ✓, `actions/upload-artifact@ea165f8…` = **v4.6.2** ✓. `macos-15-intel` is a current public/private runner label (Intel, 4 vCPU) ✓. YAML parses; both workflows have job timeouts and least-privilege checkout (`persist-credentials: false`).

## CI2 verdicts

| ID | Verdict | Check |
|---|---|---|
| CI2-001 | **FIXED\*** | release.yml runs tests, tag==plist, CHANGELOG section, `codesign`, checksums, `--verify-tag`, `environment: release`. \*Gate inert → CI3-001 |
| CI2-002 | **FIXED** | `scripts/lib.sh:16-19` refuses `CI=true` unless `LIDAWAKE_ALLOW_POWER_MUTATION=1`; verified exit 2, override exit 0 |
| CI2-003 | **FIXED** | all 7 mutating tests call `require_no_active_session` (`test-cli:12`, `-timer:13`, `-lid:12`, `-trip:13`, `-app-crash:17`, `-clean-quit:14`, `-crash-recovery:13`); `test-monitor.sh` is read-only |
| CI2-004 | **OPEN** | still ad-hoc (`build.sh:59-60`); `spctl --assess` exit 3; no Developer ID/notarize path. External credential blocker |
| CI2-005 | **PARTIAL** | plist 1.1.0/build 2 and `CHANGELOG.md` `## [1.1.0]` align; no `scripts/release.sh`, no tag exists |
| CI2-006 | **OPEN** | `build.sh:64-68` `ditto` preserves mtimes; no SOURCE_DATE_EPOCH and no `.sha256` from build; ZIP not byte-reproducible |
| CI2-007 | **OPEN** | `ci.yml:69` still `swiftlint lint --quiet`; 23 warnings; `--strict` exit 2; version unpinned |
| CI2-008 | **PARTIAL** | gitleaks full history in CI; CODEOWNERS + SECURITY.md exist; still no `.pre-commit-config.yaml` |
| CI2-009 | **FIXED** | matrix is `[macos-15, macos-15-intel]` (`ci.yml:23`) → native arm64 + x86_64 tests |
| CI2-010 | **OPEN** | minos is correctly 13.0 (`vtool`), but no macOS 13 image or documented manual min-OS smoke |
| CI2-011 | **OPEN** | `build.sh:41` `rm -rf "$APP"` then assemble/sign; no staging dir, no rollback |
| CI2-012 | **PARTIAL** | CODEOWNERS added; environments/rulesets 0, no Dependabot/Renovate, no pre-commit |

## Remaining blockers
1. **Release gate is inert**: 0 environments, 0 rulesets. Configure `release` required reviewers + `v*` and `main` rulesets.
2. **Workflows unproven**: not on `origin/main`, no run, no tag; first green CI and first release are unverified. Merge/push the branch before claiming CI.
3. **Distribution**: ad-hoc only, `spctl` rejects; needs Developer ID + notarization or an explicit source-build-only policy (already stated in README).
4. **Artifact integrity**: non-reproducible ZIP and non-atomic build (`CI2-006`, `-011`); add mtime normalization + post-assembly arch check.
5. **Lint gate**: 23 SwiftLint warnings, non-strict CI; pin tool versions.

New findings: `audit/raw/devops-round2.jsonl` → `CI3-001`…`CI3-005` (env inert, tag not tied to main/CI, workflow-wide write token, unpinned brew tools, no post-assembly verification).

## Scores (1–10)

| Area | Score | Evidence |
|---|---:|---|
| CI coverage | 7 | test(matrix) + lint + universal jobs; no coverage upload; never run remotely |
| Test safety isolation | 9 | CI refusal verified exit 2; opt-in override; all mutating scripts guarded |
| Build reproducibility | 4 | Mach-O stable; ZIP mtimes/`__MACOSX` and no build-time checksum |
| Release automation | 7 | tests/version/changelog/codesign/checksums/`--verify-tag`; env unprotected, tag ancestry unchecked |
| Signing / notarization | 2 | ad-hoc only; `spctl` exit 3; no cert path |
| Supply-chain pinning | 7 | SHAs verified correct; old action majors; no Dependabot |
| Secret scanning | 7 | CI gitleaks over full history; no pre-commit |
| Lint / static analysis | 4 | shellcheck clean; 23 SwiftLint warnings, `--strict` exit 2 |
| Versioning / changelog | 6 | 1.1.0/build 2 matches CHANGELOG; no release.sh, no tag |
| macOS / toolchain matrix | 5 | native arm64 + Intel; macOS 13 and Xcode version not exercised |
| Release docs / checklist | 5 | README install/limits + report checklist; no release runbook in repo |
| Governance / maintainability | 4 | CODEOWNERS, SECURITY.md; no rulesets, env protection or dependency automation |

## Board messages
- `[round 2][devops -> orchestrator][type: FINDING]` CI2-001/002/003/009 fixed. Verified: hardware guard exits 2 under `CI=true`; matrix is `macos-15` + `macos-15-intel`; release.yml now gates tests, tag==plist, CHANGELOG, codesign, checksums and `--verify-tag`. Remaining CI2: 004/006/007/010/011 open, 005/008/012 partial.
- `[round 2][devops -> orchestrator][type: FINDING]` Action pins are correct (`checkout` v4.2.2 `11bd719…`, `upload-artifact` v4.6.2 `ea165f8…`); `macos-15-intel` is valid. But `origin/main` lacks `.github/workflows` (API 404), there are 0 environments and 0 rulesets, so the `release` gate is inert and no workflow has ever run. New `CI3-001`…`CI3-005`.
- `[round 2][devops -> orchestrator][type: REQUEST]` Before any release claim: configure `release` reviewers + rulesets, merge and get a green CI run, normalize ZIP mtimes, add post-assembly `lipo` checks, and pin ShellCheck/SwiftLint. No hardware or live-session action was taken.
