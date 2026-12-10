# [48]: Lint and Convention Checks

**Depends on:** [47]: Swift Build Gate merged.

Buttercup's written conventions become checks that fail CI. SwiftLint (strict rules) and SwiftFormat (no style choices left open) run on every Swift change. Existing violations are frozen in a baseline that may only shrink, so new code must be clean without a big cleanup PR first. Five buttercup-specific rules from CLAUDE.md become a custom SwiftLint rule or small CI scripts. A suppression check fails any PR that adds a new disable comment, so the agent can't silence a rule instead of fixing the code.

## Summary
What changes: `.swiftlint.yml`, `.swiftformat`, a lint baseline, five convention checks, a suppression check, and their CI jobs. What stays the same: no app behaviour. Formatting is applied once in this PR so the formatter rule starts clean, and lint violations are baselined, not fixed.

## Users
- **Primary**: the developer agent. Convention breaks it would otherwise reproduce fail CI with a message saying what to do instead.
- **Not for**: app users.

## Problem
CLAUDE.md states rules (don't edit pushed migrations, cover the stranger in pgTAP, don't swap Debug and Release values) that only work if the agent reads and remembers them. Only one is enforced, and only for Claude (`.claude/hooks/guard-migrations.sh`). Swift style and quality are unchecked.

## Evidence
- CLAUDE.md "What to add with a change", the Debug/Release note, and "Schema changes always go in a new migration".
- `guard-migrations.sh` lives in the untracked `settings.local.json`, so other tools and sessions don't run it.
- No `.swiftlint.yml` or `.swiftformat` in the repo.

## Hypothesis
We believe **machine-checked conventions** will **stop agents from repeating known mistakes** in **buttercup PRs**.
We'll know we're right when **each canary in AC8 is blocked with an actionable message**.

## Scope
**MVP**
- SwiftLint strict config plus baseline; SwiftFormat config, applied once.
- The custom rules and scripts in [Overview](#overview).
- `scripts/checks/no-new-suppressions.sh`.
- `.github/CODEOWNERS` listing the guardrail files, for visibility only (D22).

**Out of scope**
- Fixing baselined lint violations. They shrink over time; the baseline only ever shrinks.
- The lesson→rule pipeline itself (the agents' side is claude-setup [1]). This ticket only provides the places new rules go.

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
| D3 | Strictness | Strict rules now; today's violations recorded as a baseline that can only shrink | No big-bang cleanup, and never worse | User |
| D4 | Agent editing guardrails | Blocked: Claude hook, and CI fails on new disable comments; CODEOWNERS for visibility (revised by D22) | Stops an agent loosening a rule to pass | User |
| D5 | CI checks | SwiftLint + SwiftFormat; xcodebuild warnings-as-errors with Swift 6; pgTAP + db lint + Deno; gitleaks + Supabase RLS advisors + SAST | Every layer gets a deterministic check | User |
| D12 | Conventions | CLAUDE.md prose rules become custom checks; bug classes found later become new rules | Machine-checked, not advice | User |
| D18 | New rule vs existing code | A new rule's existing violations go into the baseline in the same PR | Same mechanism as D3 | Claude — straightforward |
| D20 | macOS CI cost | One required `gate` job that always runs; heavy steps run only when their files change | A required check skipped by a path filter blocks the merge forever | Claude — straightforward |
| D22 | Holding high-risk PRs | Auto-merge refuses high-risk paths, which wait for Adam; Claude deny rules block `gh pr merge` and the merge API; CODEOWNERS for visibility only | One account can't approve its own PRs | User |
| D26 | Convention checks | Supabase/LiveKit imports only in Kit; new policy/table/RPC needs a stranger test; pushed migrations can't change; Release/Debug config check; function change needs a function test | Prose rules become gates | User |
| D38 | Proof | Every gate is shown to fail on a canary PR | A check never seen failing proves nothing | Claude — straightforward |

## Overview
| Check | Kind | Fails when | Message tells the agent |
|---|---|---|---|
| SwiftLint | lint, `--strict`, against the baseline | A violation not in `.swiftlint-baseline.json` | The rule and the fix |
| SwiftFormat | `--lint` | Any file isn't formatted | Run `swiftformat .` |
| `kit_only_network_imports` | SwiftLint custom rule (regex) | `import Supabase` or `import LiveKit` in `Buttercup/**` | Go through a `ButtercupKit` store |
| `migrations-immutable.sh` | CI script | A file under `supabase/migrations/` that exists on `origin/main` is modified or deleted | `supabase migration new <name>` |
| `policy-needs-stranger-test.sh` | CI script | Added migration lines contain `create policy`, `create table` or `create (or replace) function`, and no changed file under `supabase/tests/database/` mentions `33333333-3333-3333-3333-333333333333` or `stranger@example.com` | Add a pgTAP case where the stranger is denied |
| `config-environments.sh` | CI script | `Config/Release.xcconfig` contains `127.0.0.1`, or `Config/Debug.xcconfig` doesn't | Debug is local and Release is hosted (CLAUDE.md) |
| `function-needs-test.sh` | CI script | `supabase/functions/**` changed (outside `tests/`) with no change under `supabase/functions/tests/` | Add a case using `signIn`/`call`/`reset` |
| `no-new-suppressions.sh` | CI script | Added lines contain `swiftlint:disable`, `swiftformat:disable`, `gitleaks:allow`, `deno-lint-ignore` or `@ts-ignore` | Fix the code. Suppressions need a guardrail PR (a high-risk path) |

All the scripts live in `scripts/checks/`, take the base ref as their first argument, and print `file:line: problem → fix`. They run in one Linux job, `conventions`. SwiftLint and SwiftFormat run in a `swift-lint` job, also on Linux, using the official SwiftLint and SwiftFormat Docker images. Both jobs join `gate`'s `needs`.

Non-obvious design decisions:
1. **The baseline is a guardrail file.** Shrinking it is allowed in any PR. Growing it only happens in a rule-adding PR (D18), which is high-risk, so it never auto-merges ([50]).
2. **The scripts read the diff, not the whole tree.** That's what makes "new code must be clean" possible without fixing the past.
3. **`guard-migrations.sh` stays.** It gives Claude instant feedback, and `migrations-immutable.sh` is the CI version that binds everyone.

## End-to-End Flows
### Edge case: agent adds a policy without a stranger test
```
PR adds "create policy … on notes" in a new migration
  └─ conventions: policy-needs-stranger-test.sh ❌
       "supabase/migrations/2026…_x.sql:12: new policy without a stranger-denied pgTAP case → add one to supabase/tests/database/"
        └─ gate ❌
```

### Edge case: agent silences a lint rule
```
PR adds "// swiftlint:disable force_unwrapping"
  └─ conventions: no-new-suppressions.sh ❌ → gate ❌
```

## Blast Radius
| Change | What breaks |
|---|---|
| The one-time SwiftFormat pass | Touches many files. Open branches will conflict, so land it when few PRs are open. |
| The stranger-test regex | A migration that adds a function with no access concern still needs a test touch. That's accepted, and the message explains why. |
| Docker images for lint | Version drift between CI and local. Pin the versions and document the local `brew` install in CLAUDE.md. |

## File Reference
| File | Role |
|---|---|
| `.swiftlint.yml`, `.swiftlint-baseline.json`, `.swiftformat` | **new** (guardrail files) |
| `scripts/checks/*.sh` | **new**: the five scripts in [Overview](#overview) |
| `.github/CODEOWNERS` | **new**: guardrail paths → `@AdamFilch` |
| `.github/workflows/ci.yml` | Add the `conventions` and `swift-lint` jobs |
| [.claude/hooks/guard-migrations.sh](.claude/hooks/guard-migrations.sh) | Unchanged |
| [claude.md](claude.md) | Each prose rule links to the check that enforces it |

---

## Acceptance Criteria
- [ ] AC1: SwiftLint runs with `--strict` against the baseline and passes on `main`. Removing a baseline entry without fixing the code fails it.
- [ ] AC2: SwiftFormat `--lint` passes on `main` after the one-time format pass. That pass changes formatting only (`git diff -w` shows no token changes beyond whitespace and ordering the formatter controls).
- [ ] AC3: The five convention checks and the suppression check behave as in the [Overview](#overview) table, and each prints `file:line: problem → fix`.
- [ ] AC4: Every script works locally with `scripts/checks/<name>.sh origin/main`.
- [ ] AC5: `conventions` and `swift-lint` are in `gate`'s `needs`.
- [ ] AC6: CODEOWNERS lists `.github/**`, `.swiftlint*`, `.swiftformat`, `.gitleaks.toml`, `scripts/checks/**`, `.claude/hooks/**` and `.claude/settings.json`.
- [ ] AC7: CLAUDE.md links each rule to its check, and documents local SwiftLint and SwiftFormat.
- [ ] AC8 (canaries, D38): one throwaway PR per check, each turning `gate` red on the expected job with the expected message. The checks are: Supabase import in a view; editing a pushed migration; a policy without a stranger test; `127.0.0.1` in Release; a function change without a test; a new `swiftlint:disable`; a new lint violation; an unformatted file.

## Required Changes
- **Configs and baseline**: generate the baseline from `main`, and say in the PR body which rule set was chosen and why.
- **Scripts**: [Overview](#overview).
- **CI**: two jobs, both feeding `gate`.
- **Docs**: CLAUDE.md links.
- **Proof**: AC8.

## Features Catalog
- **Extends**: none (developer tooling)
- **Closes known gaps**: none

## Open Questions
- [ ] Is the SwiftLint baseline format stable across the version pinned in CI and Homebrew locally? (TBD — needs validation by generating it with both.)

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Regex rules give false positives | Medium | Low | Each message explains the rule; tune it with a guardrail PR |
| A large format diff hides a real change | Low | Medium | The format pass is its own commit, with no other changes in it |

---
*Status: READY — ticket [48]*
