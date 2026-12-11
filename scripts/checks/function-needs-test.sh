#!/bin/bash
set -euo pipefail
base=${1:-origin/main}
changed=$(git diff --name-only "$base"...HEAD -- supabase/functions)
code=$(grep -v '^supabase/functions/tests/' <<<"$changed" || true)
[[ -z $code ]] && exit 0
grep -q '^supabase/functions/tests/' <<<"$changed" && exit 0
while read -r f; do
  echo "$f:1: Edge Function changed without a test change → add a case in supabase/functions/tests/ using signIn, call and reset (calls.test.ts)"
done <<<"$code"
exit 1
