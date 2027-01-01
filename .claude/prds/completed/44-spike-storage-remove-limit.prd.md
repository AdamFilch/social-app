# [44]: Spike: storage.remove paths per call

**Source:** [architecture/onboarding-pairing.md](../../architecture/onboarding-pairing.md) Risks. **Blocks:** [34], and [32] (its immediate purge reuses the same helper). **Open item:** Row 6 in [open-items.md](../../open-items.md).

A spike. It answers one question and changes no application code. It runs before the ticket it blocks so the answer is known before that ticket is built.

## Summary
Question: how many paths does `storage.from(bucket).remove(paths)` accept in one call? The architecture assumes chunks of 100.

## Users
- **Primary**: the developer agent building [34], and [32] (its immediate purge reuses the same helper), and Adam reading the answer.
- **Not for**: end users. Nothing ships from this ticket.

## Scope
**MVP**
- Answer the question below with evidence
- Record the answer in the architecture doc's Risks table, replacing the TBD
- Report the answer to the user so the open-items row can be deleted

**Out of scope**
- Building the blocked ticket, or any migration, function or screen that stays in the repo. Throwaway test files and scripts are fine and are deleted afterwards

---

## Table of Contents
1. [Decision Log](#decision-log)
2. [How to answer](#how-to-answer)
3. [Output](#output)
4. [Acceptance Criteria](#acceptance-criteria)

---

## Decision Log
| #  | Decision | Choice | Why | Decided by |
|----|----------|--------|-----|------------|
| D1 | Spikes are separate tickets | Run before the tickets they block | The answer arrives before the build starts, so a finding can't change a plan mid-ticket | User |
| D2 | Where the answer lives | The architecture doc's Risks row, plus the blocked PRD if the answer changes it | CLAUDE.md: settled items leave open-items.md and are recorded where they belong | Claude — straightforward |

## How to answer
Against the local Storage API, upload small files to a scratch bucket path and call `remove` with 50, 100, 500, 1000 and 5000 paths; note where it errors, truncates or times out. Check the Storage API docs for a documented limit and that the hosted limit matches. Use the Deno client the Edge Functions use.

## Output
The safe chunk size to use (the largest tested size that works, with margin), the observed limit, and whether a missing file in the list fails the whole call. Recorded in the architecture Risks row 'storage.remove limit…', in [34] Decision Log A4, and in [32]'s reuse note for the storage helper.

## Acceptance Criteria
- [x] AC1: The answer states the tested sizes, where the first failure happened and the chunk size to use.
- [x] AC2: It states whether a missing path fails the call.
- [x] AC3: The architecture Risks row, [34] A4 and [32] are updated, and no throwaway files remain.

---
*Status: COMPLETED — PR #79*
