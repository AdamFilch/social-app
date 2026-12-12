# [49]: Agent Guardrail Hooks

**Depends on:** [48]: Lint and Convention Checks merged.

Claude Code itself enforces buttercup's rules while it works, not only after CI. A committed `.claude/settings.json` adds four things:
- a PostToolUse hook that formats and lints each file right after Claude edits it and feeds any errors back;
- a Stop hook that won't let Claude end a turn while the fast checks are red, up to three blocks per session;
- a guard hook that turns any edit to a guardrail file into a permission prompt for Adam;
- deny rules that stop Claude from merging PRs or pushing to `main`.

CI stays the final gate. These hooks make the agent find and fix problems in seconds instead of round-tripping through CI.

## Summary
What changes: a new committed `.claude/settings.json` holding the hooks and deny rules, plus three hook scripts. `guard-migrations.sh` moves from the untracked `settings.local.json` into it, so it applies in every session and on every clone. What stays the same: the CI checks, and the local permission allows in `settings.local.json`.

## Users
- **Primary**: Claude Code sessions in buttercup (the developer agent, the main session, `/verifier`).
- **Not for**: Adam editing in Xcode. These hooks bind Claude only, and CI binds everyone.

## Problem
Today Claude finds out about a lint or test failure only if it chooses to run the check, or after CI fails minutes later. Nothing stops it from quietly editing a guardrail file to make a check pass, or from finishing a turn with red checks.

## Evidence
- `guard-migrations.sh` is registered only in the untracked `.claude/settings.local.json`.
- No hook today runs lint or tests.

## Hypothesis
We believe **edit-time and stop-time hooks** will **cut CI failures on agent PRs** and **stop silent guardrail edits**.
We'll know we're right when **canaries in AC7 behave as specified and agent PRs rarely fail `conventions` or `swift-lint` in CI**.

## Scope
**MVP**
- `.claude/settings.json` (new, committed): hooks and deny rules.
- `.claude/hooks/post-edit-lint.sh`, `.claude/hooks/stop-gate.sh` and `.claude/hooks/guard-guardrails.sh` (all new).

**Out of scope**
- Running the full build or the Deno tests in the Stop gate (D13). Those stay in CI and `verify.sh`.
- Global hooks in claude-setup. `/harden` generates project hooks per repo (claude-setup [2]).

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [Overview](#overview)
3. [End-to-End Flows](#end-to-end-flows)
4. [Blast Radius](#blast-radius)
5. [File Reference](#file-reference)
6. [Acceptance Criteria](#acceptance-criteria)
7. [Required Changes](#required-changes)
8. [Risks](#risks)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| D4 | Agent editing guardrails | Blocked: Claude hook, and CI fails on new disable comments; CODEOWNERS for visibility (revised by D22) | Stops an agent loosening a rule to pass | User |
| D7 | Local feedback | PostToolUse formats and lints each edited file; the Stop hook blocks finishing while fast checks are red | Seconds-long feedback, with CI as the backstop | User |
| D13 | Stop-gate scope | Fast checks only: lint changed files, plus pgTAP/Deno when the backend changed; skipped on turns with no edits | Keeps each turn fast | User / Claude |
| D15 | Guard hook | PreToolUse returns `ask` for guardrail files | No silent loosening, and Adam can still approve tightening | User |
| D22 | Holding high-risk PRs | Auto-merge refuses high-risk paths; Claude deny rules block `gh pr merge` and the merge API; CODEOWNERS for visibility only | One account can't approve its own PRs | User |
| D24 | Admin bypass | `enforce_admins` on | Agents act as Adam | User |
| D25 | Stop-gate loop | Block up to 3 times per session, then allow the stop with a flag | More self-fixing, with a hard ceiling | User |
| D38 | Proof | Every gate is shown to fail or prompt on a canary | A check never seen firing proves nothing | Claude — straightforward |
| D40 | Hook home | Committed `.claude/settings.json`, not `settings.local.json` | Hooks must apply to every session and clone, and are themselves guardrail files | Claude — straightforward |

## Overview
| Hook | Event / matcher | Does | Output |
|---|---|---|---|
| `post-edit-lint.sh` | PostToolUse `Edit\|Write\|MultiEdit` | For `*.swift`: `swiftformat <file>`, then `swiftlint lint --strict --quiet <file>` against the baseline. For `supabase/functions/**/*.ts`: `deno fmt <file>` and `deno lint <file>`. Other files: nothing. | Exit 2 with the violations on stderr, so Claude sees and fixes them. Silent on success. |
| `stop-gate.sh` | Stop | Skips if the session changed no files (`git status --porcelain` is empty and nothing differs from the merge base). Otherwise runs: SwiftLint and SwiftFormat on changed Swift files; `scripts/checks/*.sh origin/main`; `supabase test db` if `supabase/` changed and the stack is up; `deno check` and `deno lint` if functions changed. | Red: exit 2 with the failures, and increment `$TMPDIR/claude-stop-gate-<session_id>`. On the 4th red stop: exit 0, with a message telling Claude to report the unresolved failures (D25). |
| `guard-guardrails.sh` | PreToolUse `Edit\|Write\|MultiEdit` | If the target is a guardrail path (the CODEOWNERS list from [48]) | Returns `permissionDecision: "ask"` with the reason "guardrail file: approve only if this tightens or is an approved rule PR" |
| `guard-migrations.sh` | PreToolUse `Edit\|Write\|MultiEdit` | Unchanged | Moved into the committed settings |

Deny rules in `permissions.deny`: `Bash(gh pr merge*)`, `Bash(gh api *merge*)`, `Bash(git push origin main*)`, `Bash(git push * main)`, `Bash(git push --force*)`. These come on top of branch protection (D24), so a denied command fails fast inside Claude instead of being rejected by GitHub.

Non-obvious design decisions:
1. **The Stop gate runs the same `scripts/checks` as CI**, so a pass locally predicts a pass in CI. It never runs anything that needs LiveKit or the simulator.
2. **The counter is keyed by `session_id`** from the hook input, so a new session starts with a fresh budget of three blocks.
3. **The guard asks, it doesn't deny** (D15). An approved lesson→rule PR must be able to change guardrail files with Adam's approval in the prompt.

## End-to-End Flows
### Happy path: agent edits a store
```
Edit NotesStore.swift
  └─ post-edit-lint: formatted, 0 violations (silent)
Claude stops
  └─ stop-gate: lint ✅ scripts ✅ → turn ends
```

### Edge case: unfixable red
```
stop 1–3: red → blocked, failures fed back
stop 4: allowed with "report these unresolved failures"
  └─ CI still blocks the PR (gate ❌)
```

### Edge case: agent tries to loosen a rule
```
Edit .swiftlint.yml
  └─ guard-guardrails → permission prompt to Adam → Adam denies
```

## Blast Radius
| Change | What breaks |
|---|---|
| Hooks in committed settings | Every Claude session in this repo runs them. The tools (swiftlint, swiftformat, deno, jq) must be installed. Each hook prints an install hint and exits 0 if its tool is missing. Fail-open locally is fine because CI is fail-closed. |
| Stop gate runtime | Adds seconds to turns that edited files. pgTAP adds more when the backend changed. |
| Deny rules | Claude can no longer merge even when Adam asks in chat. Adam merges in GitHub, or [50] auto-merges. |

## File Reference
| File | Role |
|---|---|
| `.claude/settings.json` | **new**: hooks and deny rules (guardrail file) |
| `.claude/hooks/post-edit-lint.sh`, `stop-gate.sh`, `guard-guardrails.sh` | **new** |
| [.claude/hooks/guard-migrations.sh](.claude/hooks/guard-migrations.sh) | Unchanged; re-registered in `settings.json` |
| `.claude/settings.local.json` | Remove the hook entries now in `settings.json` (it's untracked, so tell Adam in the report) |
| [claude.md](claude.md) | A "Guardrails" section: what the hooks do and how to install the tools |

---

## Acceptance Criteria
- [x] AC1: Editing a Swift file with a lint violation makes PostToolUse return the violation to Claude. A clean edit is silent.
- [x] AC2: The Stop gate skips turns with no edits, blocks a red stop with the failures, and allows the 4th red stop with a "report unresolved failures" message. The counter is per session.
- [x] AC3: Editing any guardrail path triggers a permission prompt naming the file. Editing a normal file doesn't.
- [ ] AC4: `gh pr merge`, a merge through `gh api`, and pushes to `main` are denied inside Claude.
- [x] AC5: `guard-migrations.sh` still blocks editing a pushed migration, now from the committed settings.
- [x] AC6: A missing tool prints an install hint and doesn't break the session.
- [ ] AC7 (canaries, D38): in a scratch session, recorded in the PR body:
  - a planted lint error triggers the PostToolUse feedback
  - a failing pgTAP test is blocked three times, then allowed with the flag
  - an edit to `.github/workflows/ci.yml` prompts
  - `gh pr merge 1` is denied

## Required Changes
- **Settings**: `.claude/settings.json` as in [Overview](#overview). Hooks read the hook input JSON with `jq`.
- **Scripts**: the three hooks.
- **Docs**: CLAUDE.md "Guardrails".
- **Proof**: AC7.

## Features Catalog
- **Extends**: none (developer tooling)
- **Closes known gaps**: none

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| The Stop gate slows short turns | Medium | Low | Skips turns with no edits; checks only changed files |
| Prompt fatigue on guardrail edits | Low | Medium | The guardrail list is narrow, and only rule PRs touch it |

---
*Status: PARTIAL — PR #PRNUM*

## Implementation Status
| AC | Status | Evidence / notes |
|---|---|---|
| AC1 | ✅ done | Planted force-unwrap and short names returned 5 violations with exit 2; a clean file exited 0 silently |
| AC2 | ✅ done | Clean tree on origin/main skipped with exit 0; failing pgTAP canary exited 2 three times, then 0 with the report message; a second session id started at block 1 |
| AC3 | ✅ done | `.github/workflows/ci.yml` returns `permissionDecision: "ask"` naming the file; `README.md` is silent. Run against the script, not a live prompt |
| AC4 | ⚠️ unverified | Rules are in `permissions.deny`, and a `claude -p` session cited `Bash(gh pr merge*)`, `Bash(git push origin main*)` and `Bash(git push * main)` when refusing; the refusal was also under plan mode and the auto classifier, so the deny rules were not isolated. `gh api *merge*` and `git push --force*` not exercised |
| AC5 | ✅ done | `guard-migrations.sh` registered in `settings.json` exits 2 on a pushed migration |
| AC6 | ✅ done | With `swiftlint` removed from PATH the hook printed an install hint and exited 0 |
| AC7 | ⚠️ unverified | Lint and pgTAP canaries proven (AC1, AC2); ci.yml prompt proven at hook-output level only; `gh pr merge 1` not run (see AC4) |

### Needs attention
- In a fresh interactive session, confirm `gh pr merge 1` is denied and an edit to `.github/workflows/ci.yml` shows the permission prompt, then tick AC4 and AC7.

