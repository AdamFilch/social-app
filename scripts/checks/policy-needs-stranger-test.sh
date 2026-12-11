#!/bin/bash
set -euo pipefail
here=$(dirname "$0")
base=${1:-origin/main}
hits=$("$here/added-lines.sh" "$base" 'supabase/migrations/*.sql' | grep -iE '^[^:]+:[0-9]+:[[:space:]]*create[[:space:]]+(policy|table|(or[[:space:]]+replace[[:space:]]+)?function)\b' || true)
[[ -z $hits ]] && exit 0
tests=$(git diff --name-only --diff-filter=AM "$base"...HEAD -- supabase/tests/database)
if [[ -n $tests ]] && echo "$tests" | xargs grep -qE '33333333-3333-3333-3333-333333333333|stranger@example\.com'; then
  exit 0
fi
while IFS=: read -r f n _; do
  echo "$f:$n: new policy, table or function without a stranger-denied pgTAP case → add one to supabase/tests/database/ that signs in as stranger@example.com (33333333-3333-3333-3333-333333333333) and expects denial"
done <<<"$hits"
exit 1
