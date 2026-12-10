# [47]: Swift Build Gate

**Depends on:** [46]: CI Gate merged.

The compiler becomes the strictest reviewer of every app change. This ticket clears the warnings the app and `ButtercupKit` currently build with, then sets `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`, so any new warning fails the build. It adds buttercup's first test target, a Swift Testing target in the `ButtercupKit` package, and a CI rule: a PR that changes logic in `ButtercupKit/Sources/` must also change its tests. A new macOS CI job builds the app, runs the tests and runs CodeQL for Swift. It reports into the same required `gate` job from [46], so Swift checks block merges without adding a new required check.

## Summary
What changes: warnings become errors; a `ButtercupKitTests` target is added with its first tests; a CI rule ties logic changes to test changes; CI gets a macOS `swift` job and CodeQL for Swift. What stays the same: no behaviour change in the app. The warning fixes are mechanical (Sendable, actor isolation, unused values) and must not alter what any screen does. Swift 6 language mode is already on (`SWIFT_VERSION = 6.0`).

## Users
- **Primary**: the developer agent writing Swift. The build and tests now fail on the mistakes agents make most often (concurrency, ignored results, untested store logic).
- **Not for**: app users. Behaviour must be identical.

## Problem
Warnings cost nothing today, so they pile up and agents copy the patterns that cause them. There's no way to test `ButtercupKit` logic (`CallStore`, `NotesStore`, `Outbox`, `InviteCode`…): CLAUDE.md says "There is no Xcode test target yet". Store logic is only checked by tapping through the simulator.

## Evidence
- CLAUDE.md: "There is no Xcode test target yet; app changes are checked by building and a manual simulator run."
- `project.pbxproj` sets `SWIFT_VERSION = 6.0` and doesn't set `SWIFT_TREAT_WARNINGS_AS_ERRORS`.
- Current warning count: TBD — needs validation by running `xcodebuild … build` and counting `warning:` lines.

## Hypothesis
We believe **warnings-as-errors plus required logic tests** will **stop concurrency bugs and untested store changes from merging** for **agent-written Swift**.
We'll know we're right when **the canary PRs in AC6 are blocked and no logic PR merges without a test diff**.

## Scope
**MVP**
- Fix every current warning, with no behaviour change.
- `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES` in the app target (Debug and Release) and in `ButtercupKit` (`swiftSettings: [.treatAllWarnings(as: .error)]` or an unsafe-flags equivalent, whichever the tools-version 6.2 manifest supports).
- A `ButtercupKitTests` Swift Testing target, with tests for `InviteCode` (pure logic) as the first suite.
- A CI script, `scripts/checks/logic-needs-tests.sh`, plus the `swift` and `codeql-swift` jobs in `ci.yml`.

**Out of scope**
- Backfilling tests for every store. Tests are required only for logic that's new or changed from now on (D6).
- UI tests and snapshot tests, because SwiftUI views are covered by `/verifier` (D6).
- SwiftLint and SwiftFormat: [48].

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Overview](#overview)
3. [End-to-End Flows](#end-to-end-flows)
4. [Blast Radius](#blast-radius)
5. [File Reference](#file-reference)
6. [Acceptance Criteria](#acceptance-criteria)
7. [Required Changes](#required-changes)
8. [Open Questions](#open-questions)
9. [Risks](#risks)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| D2 | Final gate | GitHub Actions CI plus branch protection on `main` | The agent's local setup can't skip it | User |
| D5 | CI checks | SwiftLint + SwiftFormat; xcodebuild warnings-as-errors with Swift 6; pgTAP + db lint + Deno; gitleaks + Supabase RLS advisors + SAST | Every layer gets a deterministic check | User |
| D6 | Test rule | New view models and services ship with tests; SwiftUI views are covered by /verifier | Covers the logic agents get wrong, without brittle UI tests | User |
| D11 | Compiler warnings | One PR clears existing warnings, then warnings-as-errors (Swift 6 mode already on) | Warnings can't be put in a baseline | User |
| D19 | SAST tool | CodeQL (Swift + TypeScript), with gitleaks and the Supabase advisors | Free on public repos, supports Swift | Claude — straightforward |
| D20 | macOS CI cost | One required `gate` job that always runs; heavy steps run only when their files change | A required check skipped by a path filter blocks the merge forever | Claude — straightforward |
| D30 | Swift tests | Swift Testing target `ButtercupKit/Tests/ButtercupKitTests`, run with `xcodebuild test` on a simulator (the package is iOS-only); a change under `ButtercupKit/Sources/**` needs a change under `ButtercupKit/Tests/**` | D6 applied to where the logic lives | Claude — straightforward |
| D31 | CI layout | Linux job for backend and security, macOS job for Swift, one `gate` job; `verify.sh` stays the local entry point | Matches what verify.sh already runs | Claude — straightforward |
| D38 | Proof | Every gate is shown to fail on a canary PR | A check never seen failing proves nothing | Claude — straightforward |
| D39 | CodeQL split | TypeScript in [46]; Swift here, with the macOS build | CodeQL for Swift needs a real build | Claude — straightforward |

## Overview
New jobs in `ci.yml`, all added to `gate`'s `needs`:

| Job | Runner | Runs when | Steps |
|---|---|---|---|
| `swift` | macos (Xcode 26) | `*.swift`, `.xcodeproj/`, `.xcconfig`, `Info.plist`, `ButtercupKit/**` changed (the same list `verify.sh` uses) | `xcodebuild … build` (warnings are errors); `xcodebuild test -scheme ButtercupKit -destination 'platform=iOS Simulator,name=iPhone 17'` |
| `logic-tests` | ubuntu | always | `scripts/checks/logic-needs-tests.sh origin/main`: fails if `ButtercupKit/Sources/**` changed and `ButtercupKit/Tests/**` didn't |
| `codeql-swift` | macos | same as `swift` | CodeQL `swift` with a manual build |

Non-obvious design decisions:
1. **The tests run through `xcodebuild`, not `swift test`.** The package declares `platforms: [.iOS(.v18)]` and depends on LiveKit, so it only builds for iOS. Running on a simulator matches the platform the app ships on.
2. **The test rule is a file-diff check, not a coverage percentage.** A coverage gate trains agents to write empty tests. A required diff plus code-review judges the test's quality.
3. **The rule is about logic in `ButtercupKit`.** Views under `Buttercup/` don't need tests (D6).

## End-to-End Flows
### Happy path: agent changes `NotesStore`
```
PR changes ButtercupKit/Sources/ButtercupKit/NotesStore.swift + Tests/…/NotesStoreTests.swift
  ├─ logic-tests ✅ (test diff present)
  ├─ swift: build with 0 warnings ✅, tests ✅
  └─ gate ✅
```

### Edge case: logic change without tests
```
PR changes Outbox.swift only
  └─ logic-tests ❌ "ButtercupKit/Sources changed without a test change"
        └─ gate ❌
```

## Blast Radius
| Change | What breaks |
|---|---|
| Warnings-as-errors | Any Xcode or SDK upgrade that adds deprecation warnings breaks the build until they're fixed. That's intended, but upgrades now carry a cost. |
| The new test target | The `ButtercupKit` scheme gains a test action. Local `verify.sh` should run it too. |
| `logic-needs-tests.sh` | A pure rename or refactor in Sources needs a test touch. A PR body line can't bypass it, which is deliberate. |

## File Reference
| File | Role |
|---|---|
| [ButtercupKit/Package.swift](ButtercupKit/Package.swift) | Add the test target and warnings-as-errors settings |
| `ButtercupKit/Tests/ButtercupKitTests/InviteCodeTests.swift` | **new**: first suite |
| [Buttercup.xcodeproj/project.pbxproj](Buttercup.xcodeproj/project.pbxproj) | `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES` in both configurations |
| `scripts/checks/logic-needs-tests.sh` | **new** |
| `.github/workflows/ci.yml` | Add the `swift`, `logic-tests` and `codeql-swift` jobs |
| [.claude/skills/verify/verify.sh](.claude/skills/verify/verify.sh) | Add the test step after the app build |
| [claude.md](claude.md) | Replace "no Xcode test target yet" with the test command and rule |

---

## Acceptance Criteria
- [x] AC1: `xcodebuild … build` on `main` (as in CLAUDE.md) reports 0 warnings, with warnings-as-errors on in Debug and Release and in `ButtercupKit`.
- [ ] AC2: The warning fixes change no behaviour. `/verifier` on the PR walks sign-in, pairing, notes, sounds and a call, and finds no regressions.
- [ ] AC3: `ButtercupKitTests` exists, uses Swift Testing, has `InviteCode` tests, and passes with `xcodebuild test`.
- [ ] AC4: The `swift`, `logic-tests` and `codeql-swift` jobs run as specified and are in `gate`'s `needs`. The Swift jobs are skipped on a backend-only PR, and `gate` stays green.
- [x] AC5: `verify.sh` runs the Kit tests when app files changed. CLAUDE.md documents the test target and the rule.
- [ ] AC6 (canaries, D38): each throwaway PR turns `gate` red on the expected job, then is closed:
  - an unused variable → `swift`
  - a failing test → `swift`
  - a `NotesStore.swift` change without a test change → `logic-tests`

## Required Changes
- **Warnings**: build, list them, fix them mechanically, and record the before and after counts in the PR body.
- **Settings**: see the [File Reference](#file-reference).
- **Tests**: the target and the `InviteCode` suite.
- **CI**: jobs as in [Overview](#overview).
- **Proof**: the AC6 canaries, with links in the PR body.

## Features Catalog
- **Extends**: none (developer tooling)
- **Closes known gaps**: "There is no Xcode test target yet" (CLAUDE.md)

## Open Questions
- [ ] Which tools-version 6.2 setting turns warnings into errors for an SPM target without `unsafeFlags` blocking the build? (TBD — needs validation against Xcode 26's SwiftPM.)
- [ ] Does the macOS runner have an iPhone 17 simulator, or does the destination need to be resolved dynamically? (TBD — needs validation on the first run.)

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| A warning fix changes concurrency behaviour (e.g. moving work to MainActor) | Medium | High | AC2 walkthrough; each non-trivial fix gets a one-line note in the PR body |
| macOS runner minutes or speed | Low (public repo is free) | Medium | Path-filtered, with a DerivedData cache |

---
*Status: PARTIAL — PR #PRNUM*

## Implementation Status
| AC | Status | Evidence / notes |
|---|---|---|
| AC1 | ✅ done | Clean Debug and Release builds: 0 compiler warnings before and after (only the AppIntents tooling note). `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES` in both app configs; an unused-variable canary in the app failed the build. For ButtercupKit see the deviation below. |
| AC2 | ⚠️ unverified | No Swift source changed (there were no warnings to fix), so behaviour is identical by construction. `/verifier` walkthrough not run. |
| AC3 | ⚠️ unverified | Target and Swift Testing suite exist; `build-for-testing` succeeds for iOS Simulator; the same suite passes via `swift test` on macOS. `xcodebuild test` could not run on this Mac: the simulator test runner hangs ("failed to bless service hub"), also for a trivial package. |
| AC4 | ⚠️ unverified | Jobs written and wired into `gate`; they run for the first time on this PR. |
| AC5 | ✅ done | `verify.sh` runs the Kit tests after the app build; CLAUDE.md documents the target, rule and warnings policy. |
| AC6 | ⚠️ unverified | Canary PRs not opened. Locally: the app and Kit unused-variable canaries fail the build, and a `NotesStore.swift`-only change makes `logic-needs-tests.sh` exit 1. |

### Needs attention
- Confirm the `swift`, `logic-tests` and `codeql-swift` jobs are green on this PR (runner `macos-26`, simulator name `iPhone 17`, closes the open questions).
- Open the three AC6 canary PRs and close them.
- Run `/verifier` for AC2.
- Deviation: ButtercupKit warnings-as-errors is opt-in via `BUTTERCUP_WERROR=1` (set in CI and `verify.sh`). An always-on `treatAllWarnings(as: .error)` breaks the app build, because Xcode compiles package dependencies with `-suppress-warnings`.
