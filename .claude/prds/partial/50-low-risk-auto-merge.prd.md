# [50]: Low-Risk Auto-Merge

**Depends on:** [49]: Agent Guardrail Hooks merged, and claude-setup [1]: Agent Verdict Statuses merged (the `/verifier` and code-reviewer statuses this ticket reads).

A PR merges itself when every gate agrees and it touches nothing risky. A new workflow, `automerge.yml`, watches each PR's head commit. When all of the conditions below hold, it merges with a merge commit, matching the existing "Merge pull request #N" history:
- CI's `gate` is green;
- the `verifier` and `code-review` commit statuses are both `success` on that exact SHA;
- the verifier's PR comment is for that SHA and has zero ❌ and zero ⚠️ rows;
- no changed file is on the high-risk list.

Anything high-risk waits for Adam to merge it by hand. A new push makes both statuses stale, so the agents must re-verify before the PR can merge.

## Summary
What changes: `automerge.yml`, a high-risk path list, and a CLAUDE.md note. What stays the same: branch protection still requires only `gate`. The agent statuses are required by auto-merge, not by protection, so Adam can still merge by hand when the agents weren't run.

## Users
- **Primary**: Adam, who no longer clicks merge on routine, fully verified PRs.
- **Not for**: high-risk PRs, which always wait for Adam (D10).

## Problem
After [46]–[49], a green PR still waits for Adam to click merge even when CI, the reviewer and the verifier all agree. That makes Adam the bottleneck on low-risk work.

## Evidence
- Assumption — needs validation by counting the share of merged PRs that touch no high-risk path after this ships.

## Hypothesis
We believe **auto-merging fully verified low-risk PRs** will **remove Adam as the bottleneck** without **letting risky changes through**.
We'll know we're right when **low-risk PRs merge within minutes of their last status, and no high-risk PR ever auto-merges**.

## Scope
**MVP**
- `automerge.yml` and `.github/high-risk-paths.txt`.
- The conditions in [Overview](#overview).

**Out of scope**
- Posting the statuses and putting the SHA in the verifier comment: claude-setup [1].
- Running the AI review inside CI, rejected in D9 for now.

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
| D8 | Merging | Auto-merge low-risk PRs | Throughput once the gates are trusted | User |
| D9 | Trusting agent verdicts | verifier and code-reviewer post a commit status on the head SHA; CI requires the verifier comment for that SHA with zero ❌; new pushes make them stale | Tied to the SHA and auditable; still self-reported | User |
| D10 | Never auto-merged | Migrations, RLS and policies; auth, pairing, edge functions; config, secrets, build settings; guardrail files | Data, security and the trust boundary | User |
| D21 | Rollout | Backend CI, secrets and protection → warnings fix → SwiftLint baseline → hooks → statuses and auto-merge | Auto-merge only once the gates have proven themselves | Claude — straightforward |
| D22 | Holding high-risk PRs | Auto-merge refuses high-risk paths, which wait for Adam; Claude deny rules block agent merges; CODEOWNERS for visibility only | One account can't approve its own PRs | User |
| D32 | Auto-merge mechanism | Workflow merges with `GITHUB_TOKEN` as a merge commit once checks, both statuses and the path filter pass | Matches the existing merge history | Claude — straightforward |
| D34 | Status names | `verifier` and `code-review`, posted with `gh api .../statuses/<sha>` | Commit statuses on the head SHA (D9) | Claude — straightforward |
| D41 | ⚠️ inconclusive | Blocks auto-merge, the same as ❌ | An unproven check isn't a pass | Claude — straightforward |
| D43 | Triggers | `status`, `workflow_run` (CI completed), `pull_request: [ready_for_review, unlabeled]`, in place of `check_suite` and `synchronize` | `check_suite` never fires for suites that Actions creates; a fresh push never has statuses | Claude — straightforward |
| D44 | Trusting the verifier comment | Only comments by the owner, members or collaborators count; fork PRs are refused | The repo is public, so anyone can comment | Claude — straightforward |
| D45 | Re-checking `main` after merge | No PAT; the strict up-to-date rule means the PR's own `gate` ran against `main`'s head | Closes the open question without a long-lived secret | Claude — straightforward |
| D42 | Statuses vs protection | The agent statuses are required by auto-merge only, not by branch protection | Adam can still merge by hand without running the agents | Claude — straightforward |

## Overview
`automerge.yml` triggers on `status`, `check_suite: completed` and `pull_request: [synchronize, ready_for_review]`. For each open, non-draft PR whose head SHA matches the event:

| # | Condition | Source |
|---|---|---|
| 1 | `gate` check run concluded `success` | `gh api repos/:o/:r/commits/<sha>/check-runs` |
| 2 | Status `verifier` = `success` and `code-review` = `success` | `gh api repos/:o/:r/commits/<sha>/status` |
| 3 | The PR comment containing `<!-- verifier-report sha=<sha> -->` exists, and its table has no ❌ or ⚠️ rows | Issue comments |
| 4 | No changed file matches `.github/high-risk-paths.txt` | `gh pr diff --name-only` |
| 5 | The PR isn't labelled `hold` | Labels |

If all of these hold: `gh pr merge <n> --merge` using `GITHUB_TOKEN` (`contents: write`, `pull-requests: write`). Otherwise the workflow writes one summary line naming the first failing condition and exits 0. Not merging isn't a failure.

High-risk paths (D10), as globs:
```
supabase/migrations/**
supabase/functions/**
supabase/seed.sql
Buttercup/Pair/**
Buttercup/SignInSheet.swift
ButtercupKit/Sources/ButtercupKit/SessionStore.swift
ButtercupKit/Sources/ButtercupKit/InviteCode.swift
Config/**
Buttercup/Info.plist
Buttercup/*.entitlements
Buttercup.xcodeproj/**
.mcp.json
.github/**
.swiftlint*
.swiftformat
.gitleaks.toml
scripts/checks/**
.claude/hooks/**
.claude/settings.json
```

Non-obvious design decisions:
1. **Merges by `GITHUB_TOKEN` don't trigger other workflows.** That's fine: `ci.yml` also runs on `push` to `main` via the merge, and if it doesn't, see Open Questions.
2. **The high-risk list is itself high-risk.** `.github/**` covers it, so loosening it always needs Adam.
3. **SHA binding:** a status or comment for an older SHA never counts (D9).

## End-to-End Flows
### Happy path: a UI copy tweak
```
developer PR → gate ✅
/verifier → comment sha=abc, 0 ❌ 0 ⚠️ → status verifier ✅
code-reviewer → status code-review ✅
  └─ automerge: all 5 conditions hold → merged
```

### Edge case: a push after verification
```
new commit def → statuses on abc no longer apply → automerge waits
```

### Edge case: touches a migration
```
all green, but supabase/migrations/** changed
  └─ automerge: "high-risk path: supabase/migrations/…" → waits for Adam
```

## Blast Radius
| Change | What breaks |
|---|---|
| Renaming a status in claude-setup [1] | Auto-merge silently never fires. Both sides must use `verifier` and `code-review`. |
| Changing the verifier comment marker | Condition 3 never holds. |
| The high-risk list going stale as files move | A risky file could auto-merge. Review the list when sign-in or pairing files move. |

## File Reference
| File | Role |
|---|---|
| `.github/workflows/automerge.yml` | **new** |
| `.github/high-risk-paths.txt` | **new** (guardrail file) |
| [claude.md](claude.md) | An "Auto-merge" section: the conditions and the `hold` label |

---

## Acceptance Criteria
- [ ] AC1: A low-risk test PR with `gate` ✅, both statuses ✅ and a clean verifier comment for its head SHA is merged by the workflow with a merge commit.
- [ ] AC2: The same PR with any one condition missing (no `verifier` status, a ⚠️ row, a comment for an older SHA, the `hold` label) isn't merged, and the run summary names the condition.
- [ ] AC3: A PR touching a path from each high-risk group (migration, functions, Config, `.github`) is never auto-merged, even with everything green.
- [ ] AC4: A new push after verification blocks merging until both statuses are re-posted for the new SHA.
- [ ] AC5: Branch protection still requires only `gate`, and Adam can merge a high-risk PR by hand.
- [ ] AC6: CLAUDE.md documents the conditions and the `hold` label.

## Required Changes
- **Workflow and path list**: as in [Overview](#overview).
- **Proof**: AC1–AC4 test PRs, with links in the PR body.

## Features Catalog
- **Extends**: none (developer tooling)
- **Closes known gaps**: none

## Open Questions
- [x] Does a `GITHUB_TOKEN` merge trigger `ci.yml`'s `push` run on `main`? GitHub says events from `GITHUB_TOKEN` don't start new workflow runs. If `main` must be re-checked after merge, either use a fine-grained PAT stored as a secret or accept that the PR's own `gate` run is enough. Settled by D45: no PAT.

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| A self-reported agent verdict is wrong | Medium | Medium | High-risk paths excluded, SHA binding, the evidence column in the grid |
| A risky file isn't on the list | Low | High | Broad globs; code-reviewer flags new sensitive files |

---
## Results
| AC | Result | Evidence |
|---|---|---|
| AC1 | ⚠️ dry run only | `would merge #58` on a green canary. A live merge needs the workflow on `main` |
| AC2 | ✅ | `labelled hold`, `verifier comment has 1 ❌/⚠️ rows`, `verifier status is missing`, `no verifier comment for <new sha>` (PR #63 body) |
| AC3 | ✅ | #59–#62 (migration, functions, Config, `.github`) all green → `high-risk path: …` |
| AC4 | ✅ | push to #58 → missing statuses → re-posted on the new SHA → `would merge` |
| AC5 | ✅ | protection `{"checks":["gate"],"strict":true}`; #63 is high-risk, so Adam merges it by hand |
| AC6 | ✅ | `claude.md` Auto-merge section |

**Remaining:** after #63 merges, open one low-risk PR, run the verifier and code-reviewer, and confirm the workflow merges it with a merge commit. Then move this file to `completed/`.

---
*Status: PARTIAL — ticket [50], PR #63*
