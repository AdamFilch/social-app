---
name: pr-autopilot
description: One pass over buttercup's open PRs that runs the code-reviewer agent and the verifier on any head commit that hasn't been checked yet, so every PR gets a chance to auto-merge. Start it with `/loop 10m /pr-autopilot`. Use when the user asks to run, start or check the PR autopilot.
---

Run one pass, then stop. `/loop` calls it again on the next tick.

## 1. Pick at most one PR

```bash
gh pr list --state open --json number,isDraft,isCrossRepository,labels,headRefOid,mergeStateStatus,createdAt
```

Skip drafts, forks and PRs labelled `hold`. Go through the rest oldest first and take the first one that needs work:

- **Behind `main`** (`mergeStateStatus` is `BEHIND`): run `gh pr update-branch <n>` and stop this pass. The new head commit gets checked on a later tick, once CI has started on it. If GitHub reports a conflict, skip the PR and say so in the summary.
- **Missing a check:** read `gh api repos/{owner}/{repo}/commits/<head sha>/status` and look at the `code-review` and `verifier` contexts. A check needs work when its context is missing, or when it is `pending` with the description `autopilot: running` and is more than 60 minutes old (a run that died).

Any other state, a real `pending` from the verifier ("needs sign-off") included, means a person or CI is next, so leave the PR alone.

If no PR needs work, reply with one line, "autopilot: nothing to do", and stop.

## 2. Claim it

Before starting a check, post a pending status for it on the head SHA so the next tick doesn't start a second copy:

```bash
gh api repos/{owner}/{repo}/statuses/<head sha> -f state=pending -f context=<code-review|verifier> -f description="autopilot: running"
```

## 3. Run the checks, one after the other

1. **Code review**, if it's needed: launch the `code-reviewer` agent on the PR ("use the code-reviewer agent on PR <n>"). It posts the `code-review` status itself.
2. **Verifier**, if it's needed: launch a `general-purpose` agent that invokes the `verifier` skill with `PR <n>` and follows it to the end, including the comment, the status and the `gate` re-run. The verifier posts `pending` with "needs sign-off" when only ⚠️ rows remain, and the `pr-labels` workflow turns that into the `needs human` label.

Run them one at a time: the verifier resets the local database and uses the simulator. Never fix code, never approve the sign-off and never merge: `automerge.yml` merges when everything is green.

If an agent fails without posting its status, set that context to `error` with a one-line description, so the PR isn't retried every tick:

```bash
gh api repos/{owner}/{repo}/statuses/<head sha> -f state=error -f context=<context> -f description="autopilot: <reason>"
```

## 4. Summary

One or two lines: the PR, the head SHA, each verdict, and whether the PR is labelled `high risk` (it won't auto-merge, Adam merges it).
