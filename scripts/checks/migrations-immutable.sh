#!/bin/bash
set -euo pipefail
base=${1:-origin/main}
bad=$(git diff --name-status --no-renames "$base"...HEAD -- supabase/migrations | awk '$1 != "A" {print $2}')
[[ -z $bad ]] && exit 0
while read -r f; do
  echo "$f:1: migration already on $base was modified or deleted → leave it alone and add a new one: supabase migration new <name>"
done <<<"$bad"
exit 1
