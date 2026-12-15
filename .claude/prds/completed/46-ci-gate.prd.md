# [46]: CI Gate

Buttercup gets its first continuous integration. Every pull request into `main` runs the backend checks that today only run when someone remembers to run `verify.sh`: a fresh local Supabase stack, the pgTAP suite, `supabase db lint`, the Supabase security advisors, and the Edge Function tests whenever `supabase/functions/` changed. It also scans the whole repository for leaked secrets with gitleaks and runs CodeQL over the TypeScript Edge Functions. All of these jobs feed one required job, `gate`, and branch protection on `main` refuses any merge, and any direct push, until `gate` is green. That rule applies to admins too, so neither Adam nor an agent acting with Adam's credentials can get round it.

This is the first of five buttercup tickets (46–50) that turn the project's prose rules into checks the coding agent cannot skip. It covers only the backend and security layer. Swift build gates come in [47], lint in [48], agent hooks in [49] and auto-merge in [50].

## Summary
This ticket adds `.github/workflows/ci.yml`, a gitleaks config and branch protection on `main`. It changes no app code, migrations or tests. `verify.sh` stays the local entry point, and CI runs the same steps on GitHub's runners, so a check the agent skipped locally still blocks the merge.

## Users
- **Primary**: the developer agent and Adam when opening a PR. CI is the final gate that decides whether it can merge.
- **Not for**: the iOS app's users, who see no change.

## Problem
Every check buttercup has runs only when the agent or Adam chooses to run it. `main` is unprotected on a public repo, so a PR with failing pgTAP tests, a missing RLS policy or a committed secret can merge today. That makes "the agent verified its own work" impossible to trust.

## Evidence
- `.github/` has no `workflows/`. `gh api repos/AdamFilch/buttercup/branches/main/protection` returns 404 "Branch not protected".
- The repo is `PUBLIC`, so a leaked service-role key is exposed to everyone.
- CLAUDE.md lists the backend check loop as a manual procedure ("Run the loop in this order…").

## Hypothesis
We believe **a required CI gate on main** will **stop broken or insecure backend changes from merging** for **agent-written PRs**.
We'll know we're right when **no PR merges with a red check, and the canary PRs in AC7 are each blocked**.

## Scope
**MVP**
- `ci.yml` with backend, security and `gate` jobs (see [Overview](#overview)).
- gitleaks over the full history, plus a reviewed `.gitleaks.toml` allowlist for real false positives only.
- CodeQL for `javascript-typescript` (the Edge Functions).
- Branch protection on `main`.
- A canary proof that each gate fails when it should (D38).

**Out of scope**
- Swift build, Swift tests and CodeQL for Swift: [47], because they need the macOS runner.
- SwiftLint, SwiftFormat and the convention scripts: [48].
- Claude Code hooks: [49].
- Auto-merge: [50].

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
| D1 | Scope | Global kit in claude-setup, proven on buttercup first | Every future project starts hardened | User |
| D2 | Final gate | GitHub Actions CI plus branch protection on `main` | The agent's local setup can't skip it | User |
| D5 | CI checks | SwiftLint + SwiftFormat; xcodebuild warnings-as-errors with Swift 6; pgTAP + db lint + Deno; gitleaks + Supabase RLS advisors + SAST | Every layer gets a deterministic check | User |
| D10 | Never auto-merged | Migrations, RLS and policies; auth, pairing, edge functions; config, secrets, build settings; guardrail files | Data, security and the trust boundary itself | User |
| D19 | SAST tool | CodeQL (Swift + TypeScript), with gitleaks and the Supabase advisors | Free on public repos, supports Swift | Claude — straightforward |
| D20 | macOS CI cost | One required `gate` job that always runs; heavy steps run only when their files change | A required check skipped by a path filter stays pending forever and blocks the merge | Claude — straightforward |
| D21 | Rollout | Backend CI, secrets and protection → warnings fix → SwiftLint baseline → hooks → statuses and auto-merge | Safety-critical checks first, auto-merge last | Claude — straightforward |
| D24 | Admin bypass | `enforce_admins` on | Agents act as Adam, so an admin bypass would also be an agent bypass | User |
| D27 | Function tests in CI | LiveKit Docker container, when anything under `supabase/**` or `.github/workflows/ci.yml` changed (revised after review: was only `supabase/functions/`, which missed migrations and seed changes the functions depend on) | Same check as local | User |
| D29 | RLS check | `supabase db advisors` against the local stack in CI | Available in CLI 2.121.0 | Claude — straightforward |
| D31 | CI layout | Linux job for backend and security, macOS job for Swift (added in [47]), one `gate` job; `verify.sh` stays the local entry point | Matches the steps verify.sh already runs | Claude — straightforward |
| D38 | Proof | Every gate is shown to fail on a canary PR before the ticket is done | A check never seen failing proves nothing | Claude — straightforward |
| D39 | CodeQL split | TypeScript in [46]; Swift in [47] with the macOS build | CodeQL for Swift needs a real build | Claude — straightforward |

## Overview
One workflow, `ci.yml`, runs on `pull_request` into `main` and on `push` to `main`. Jobs:

| Job | Runner | Runs when | Steps |
|---|---|---|---|
| `changes` | ubuntu | always | Set the `supabase` output when `supabase/**` or `.github/workflows/ci.yml` changed (revised after review) |
| `backend` | ubuntu | always (it's cheap and catches drift) | `supabase start`, `supabase db reset`, `supabase/seed-notes.sh`, `supabase/seed-sounds.sh`, `supabase test db`, `supabase db lint --fail-on error`, `supabase db advisors` (fails on any security-level finding) |
| `functions` | ubuntu | `supabase/**` or `ci.yml` changed (revised after review) | `supabase start`, start LiveKit in Docker (`livekit/livekit-server --dev`), `supabase functions serve`, wait for 502/503 to stop, then run the `deno test` command from CLAUDE.md |
| `secrets` | ubuntu | always | gitleaks over the full history (`fetch-depth: 0`) |
| `codeql` | ubuntu | always | CodeQL `javascript-typescript` |
| `gate` | ubuntu | always (`if: always()`) | `needs` every job above; fails if any needed job's result is `failure` or `cancelled`; `skipped` counts as a pass |

Questions the gate answers:
1. **Can this PR merge?** → `gate` succeeded on the PR's head SHA.
2. **Did a job skip because nothing relevant changed, or because it broke?** → the `changes` outputs, plus the `gate` step that checks each job's result.

Non-obvious design decisions:
1. **Only `gate` is a required check.** If path-filtered jobs were required, a PR that skips them would wait on a check that never reports, and could never merge (D20). `gate` always runs and judges the others.
2. **`backend` always runs.** It's cheap on Linux, and it catches problems like a migration that no longer applies after `main` moved.
3. **Branch protection settings:** a PR is required; the required status check is `gate`; the branch must be up to date before merging; `enforce_admins` is on (D24); force-pushes and deletions are blocked. No review requirement, because one GitHub account can't approve its own PRs (see [50] and D22 there).
4. **Advisors run against the local stack.** No hosted credentials go into CI. If `supabase db advisors` has no local mode, see Open Questions.

## End-to-End Flows
### Happy path: agent opens a backend PR
```
developer agent pushes branch, opens PR
  └─► ci.yml
        ├─ changes: supabase/ changed
        ├─ backend: reset + seed + pgTAP + lint + advisors ✅
        ├─ functions: Deno tests against LiveKit ✅
        ├─ secrets ✅  codeql ✅
        └─ gate ✅ → PR can merge
```

### Edge case: the agent tries to push to main directly
```
git push origin main
  └─► GitHub rejects it: protected branch, enforce_admins on
```

### Edge case: a policy without RLS slips in
```
migration creates a table without enabling RLS
  └─► backend: supabase db advisors reports a security issue ❌
        └─ gate ❌ → merge blocked
```

## Blast Radius
| Change | What breaks |
|---|---|
| Branch protection on with `enforce_admins` | Direct pushes to `main` stop working for everyone. PRD bookkeeping commits must go through PR branches, as the developer agent already does. |
| Required check name `gate` | Renaming the job without updating protection blocks every merge. |
| gitleaks over full history | A real secret already in history fails CI until it's rotated and allowlisted by fingerprint. |
| CI uses `supabase start` | A CLI upgrade that changes seed or start behaviour breaks CI and local runs alike. Pin the CLI version in the workflow. |

## File Reference
| File | Role |
|---|---|
| `.github/workflows/ci.yml` | **new**: the workflow |
| `.gitleaks.toml` | **new**: config and allowlist (a guardrail file per D10) |
| [.claude/skills/verify/verify.sh](.claude/skills/verify/verify.sh) | Unchanged. The local version of the same steps. |
| [claude.md](claude.md) | Add a "CI" section: what runs, the required check `gate`, that `main` is protected |

---

## Acceptance Criteria
- [x] AC1: A PR into `main` runs `ci.yml`, and `gate` reports on the head SHA.
- [x] AC2: `backend` runs reset, both seed scripts, `supabase test db`, `supabase db lint` and `supabase db advisors`, all green on current `main`.
- [x] AC3: `functions` runs the Deno tests against LiveKit in Docker when anything under `supabase/**` or `.github/workflows/ci.yml` changed, and is skipped otherwise. `gate` passes in both cases. (Revised after review, with D27.)
- [x] AC4: `secrets` scans the full history. Any real finding is reported to Adam as an incident and is never silently allowlisted.
- [x] AC5: CodeQL `javascript-typescript` results appear under the repo's Security tab.
- [x] AC6: `gh api repos/AdamFilch/buttercup/branches/main/protection` shows required check `gate`, strict (up to date), `enforce_admins: true`, and no force-pushes or deletions. A direct `git push origin main` is rejected.
- [x] AC7 (canaries, D38): each throwaway PR below turns `gate` red on the expected job. They are then closed and their branches deleted:
  - a failing pgTAP assertion → `backend`
  - a table without RLS → `backend` (advisors)
  - a fake AWS key in a file → `secrets`
  - a broken Edge Function test → `functions`
- [x] AC8: CLAUDE.md documents CI and the protected branch.

## Required Changes
- **Workflow**: `ci.yml` as in [Overview](#overview). Pin the Supabase CLI and Deno versions. Cache the Docker images if it's cheap to do.
- **Secrets scan**: `.gitleaks.toml`, allowlisting only reviewed false positives, each with a reason.
- **Protection**: apply it with `gh api -X PUT repos/AdamFilch/buttercup/branches/main/protection` after the workflow is green on the PR. Applying it earlier blocks this PR's own merge.
- **Docs**: a CLAUDE.md "CI" section.
- **Proof**: open and close the AC7 canary PRs, and record the links in the PR body.

## Features Catalog
- **Extends**: none. This is developer tooling, not an app feature.
- **Closes known gaps**: none

## Open Questions
- [x] Does `supabase db advisors` run against the local stack (`--local`), or only against a linked project? **Answered:** CLI 2.121.0 has `--local`, so D29 stands with no splinter fallback. CI runs `--type security --fail-on warn`: `main` already has one INFO finding (`pair_code_attempts` has RLS and no policies, deny-all by design), and a table without RLS is ERROR.
- [x] Do the seed scripts need any secret that isn't available in CI? **Answered:** no. Both ran green on the first CI run against the local stack.

## Risks
| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| gitleaks finds a real historical secret | Medium | High (public repo) | Treat it as an incident: rotate the key, then allowlist the old fingerprint |
| `supabase start` is slow or flaky on runners | Medium | Medium | Pin the CLI version, cache images, add a single retry on the start step only |
| Protection applied before CI is green blocks this PR | Low | Low | Apply protection as the last step |

---
*Status: COMPLETED — PR #39*
