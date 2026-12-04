---
name: verify
description: Run buttercup's full check loop (stack status, db reset with seed uploads, pgTAP, lint, function tests when supabase/functions changed, Xcode build when app files changed), stopping at the first failure. Use before opening a PR, after finishing a PRD, or when asked to verify, test or check the branch.
---

Run `.claude/skills/verify/verify.sh` from the repo root. Pass a base branch as the first argument to compare against something other than `main`.

The function tests need `livekit-server --dev --bind 0.0.0.0` and `supabase functions serve --env-file supabase/functions/.env` running first. If the script reaches that step and they aren't up, start both in the background, wait for the 502/503 responses to stop, then rerun.

Report the first failing step with its output. The script doesn't cover the manual simulator walkthrough for app changes; say so when the app build step ran.
