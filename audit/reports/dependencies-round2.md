# Dependency & supply-chain re-review — LidAwake 1.1.0

HEAD `b31efcf`, 2026-12-03. Read-only; builds from `git archive HEAD` in `$TMPDIR` (concurrent working-tree edits ignored); no install, uninstall, sudo or power change.

## DEP2 verdicts

| ID | Verdict | Evidence |
|---|---|---|
| DEP2-001 | Partial | Release emits SHA256SUMS + tag/version gate (`release.yml:24-52`), but unsigned, ZIP-only, ad-hoc, no CDHash/commit/toolchain. |
| DEP2-002 | Open | Three clean same-path builds identical (`b01bedab…`, `7feb9d2d…`); cross-path `6042e266…` vs `b01bedab…`; ZIP rebuild `e2294964…` → `2c87ca26…`. |
| DEP2-003 | Fixed | Workflows committed, actions SHA-pinned, hardware tests excluded; residual: no Dependabot/dependency guard. |
| DEP2-004 | Partial | `macos-15`/`macos-15-intel` fixed and versions logged (`ci.yml:30-33`); no Xcode/Swift pin. |
| DEP2-005 | Partial | 1.1.0/build 2 + CHANGELOG + tag gate; zero tags, no commit key, 1.1.0 unpushed. |
| DEP2-006 | Open | `install.sh:39-40,70-77` still trusts the local dist (`codesign`/`cmp`); no published checksum. |
| DEP2-007 | Open | No SBOM and no `show-dependencies` guard in CI. |
| DEP2-008 | Open | Helper installed without LICENSE/notice. |
| DEP2-009 | Still clean | Zero packages, no networking, 55 Apple-only dylibs, gitleaks 11 commits clean. |
| DEP2-010 | Partial | Tests/codesign/environment/tag gate added; `contents: write` still workflow-wide, checksums unsigned, any `v*` tag accepted. |

## Pins, version, release gap

- **No wrong action SHA.** `checkout@11bd719…` = v4.2.2 and `upload-artifact@ea165f8…` = v4.6.2 (verified against GitHub tags); both are 3 majors behind v7.0.1/v7.0.2, with no Dependabot/Renovate config.
- **1.1.0 is unreleased.** `git tag -l` and `git ls-remote --tags` are empty; GitHub `/releases` is `[]`; `origin/main` is `f911828` (2026-11-23, Info.plist 1.0.0, no `.github`); 5 commits are unpushed.
- **Stale dist.** `dist/LidAwake-universal.zip` is 1.0.0/build 1 (3,393,680 B universal); current app is 1.1.0/build 2 and predates HEAD; no `dist/SHA256SUMS.txt`.
- Version 1.1.0/build 2 is consistent in Info.plist, CHANGELOG and CLI; `audit/PROJECT_MAP.md:42` still says 1.0.0.

## New findings (DEP3)

| ID | Sev | Finding |
|---|---|---|
| DEP3-001 | low | Stale `dist/` artifacts: ZIP is 1.0.0, app predates HEAD; `build.sh:64-68` only refreshes ZIP with `--universal`; no local SHA256SUMS. |
| DEP3-002 | medium | 1.1.0/workflows are local-only; remote main is 1.0.0 with no `.github`, no tags/releases, so CI/release never ran and no v1.1.0 checksum exists. |
| DEP3-003 | low | `ci.yml:61` unpinned `brew install shellcheck swiftlint gitleaks`; tool versions/scripts mutable, lint/secret results not reproducible. |
| DEP3-004 | low | CI never checks bundled `LICENSE`/`lib.sh`/uninstall/fallback resources; `build.sh:48-56` uses `cp ... || true`, so a missing resource is signed and shipped. |

## Reproducibility and checksums

- Same-path clean ×3: app `b01bedabf3c1b4d2ea6a952b0dde2c37d85428f7893bcf72425105b71143a11d`, ctl `7feb9d2d4d870ed80bbc11042df2e11d2ce4a74b5549d8275376591004794543` (identical).
- Cross-path clean: app `6042e266d9a7ecc773c3c7730e85ecae076aaec354fadff44f4db654ea1ff057`, ctl `00b9793658ac2c485880eb55b6b8995ee54d5b5f6255d3e3154f71d8f28fb78c` (differs).
- Universal HEAD: app `b8d07c718c2a7f6f2b71bf6660edf5f360aff8ab14b78e72e8f17a8a7bff6140`, ctl `2100f62a406b55c92ec221910f7521ceeff7630793812c619c7ae33a5957b6c2`, ZIP `e2294964…` → `2c87ca26…` on rebuild; CDHash `f9794015…`; ad-hoc, repo dist `spctl` rejected; `swift test` 167 passed.

## Scores (average 6.3/10, was 5.5)

| Dimension | /10 | Evidence | Dimension | /10 | Evidence |
|---|---:|---|---|---:|---|
| External dependency surface | 10 | Zero packages, no lockfile | Network/telemetry surface | 10 | No URLSession/CFNetwork; DTD URLs only |
| CVE/freshness exposure | 9 | No third-party runtime; action pins 3 majors old | Licence compliance | 9 | MIT bundled; helper lacks notice |
| Build provenance/authenticity | 3 | Ad-hoc, no Team ID/notarization/attestation | Artifact integrity | 3 | Unsigned ZIP-only sums; stale dist |
| Reproducibility | 5 | Same-path deterministic; cross-path/ZIP differ | Version/commit traceability | 3 | 1.1.0/build 2; zero tags, unpushed |
| CI/automation | 6 | Safe 3-job CI; never run; no Dependabot | SBOM/transparency | 5 | Zero-dep inventory; none emitted |
| Toolchain pinning | 4 | Fixed runners + version logs; no Xcode pin | Git history hygiene | 9 | gitleaks clean; unsigned commits |

DEP3 details in `audit/raw/dependencies-round2.jsonl`.

## Board messages

`[round 2][dependencies -> orchestrator][type: FINDING]` 1.1.0 is local-only: origin/main f911828 = 1.0.0, no tags/releases, 5 unpushed commits, and dist still holds a 1.0.0 ZIP. Push, signed-tag v1.1.0, publish signed SHA256SUMS/attestation, and label 1.1.0 unreleased until then (DEP3-001/002).
`[round 2][dependencies -> devops][type: ANSWER]` Both action SHAs are correct (no wrong pin) but 3 majors behind; CI is hardware-safe. Add Dependabot, pin brew tools, scope `contents: write` to publish, require main ancestry/CI success for tags, and add bundle-resource/dependency guards (DEP3-003/004).
