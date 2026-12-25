# [42]: Spike: storage read rules for an ex-partner

**Source:** [architecture/onboarding-pairing.md](../architecture/onboarding-pairing.md) Risks. **Blocks:** [34]. **Open item:** Row 4 in [open-items.md](../open-items.md).

A spike. It answers one question and changes no application code. It runs before the ticket it blocks so the answer is known before that ticket is built.

## Summary
Question: do the storage read policies for `notes` and `sounds`, written as `exists (select 1 from public.notes n where n.image_path = name)`, hide files from an ex-partner? Open item 4 asks whether table RLS applies inside a storage policy's `exists`.

## Users
- **Primary**: the developer agent building [34], and Adam reading the answer.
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
| D3 | A signed URL minted while paired still works after the pair ends | Accept it; no extra work in [34] | The app creates no signed links, an ex could already have saved the files, and the 7-day purge removes them | User |

## How to answer
Needs [33] merged (it provides `ended_at`, `current_pair_id()` and seed users 2A, 2B, 3B). In a throwaway pgTAP file, apply the draft policies and a draft `pair_id` column on a scratch copy, then query `storage.objects` as each of: 1B (the partner), 3A (the stranger), and 2A after leaving the 2A↔2B pair. Also check 2A and 2B after re-pairing within 7 days.

## Output
A written yes or no per user (partner, stranger, ex, ex after re-pair), with the exact policy text that passed. If it fails: the fallback to adopt in [34] (a pair-folder rule), stated precisely enough to build. Recorded in the architecture Risks row 'Storage policies with `exists`…' and in [34]'s Data Model if the policy text changes.

## Acceptance Criteria
- [x] AC1: The partner can read the pair's files; the stranger and the ex cannot; after a re-pair within 7 days both can again.
- [x] AC2: The written answer includes the policy text that passed, or the fallback.
- [x] AC3: The architecture Risks row is updated and no throwaway files remain.
- [x] AC4: `supabase db reset && supabase test db` passes with the repo unchanged.

---
*Status: COMPLETED — PR #77*
