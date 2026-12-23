#!/bin/bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

base=${1:-main}
changed=$( { git diff --name-only "$base"...HEAD; git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u)

step() { printf '\n== %s\n' "$1"; }

step "supabase status"
supabase status >/dev/null || { echo "Stack is down: run supabase start"; exit 1; }

step "db reset + seed uploads"
supabase db reset
supabase/seed-notes.sh
supabase/seed-sounds.sh

step "pgTAP"
supabase test db

step "lint"
supabase db lint

if grep -q '^supabase/functions/' <<<"$changed"; then
  step "function tests"
  supabase status -o env > supabase/functions/tests/.env
  deno test --allow-net --allow-env --allow-read --env-file=supabase/functions/tests/.env supabase/functions/tests/
else
  step "function tests: skipped, no changes under supabase/functions/"
fi

if grep -qE '\.swift$|\.xcodeproj/|\.xcconfig$|Info\.plist$' <<<"$changed"; then
  step "app build"
  xcodebuild -project Buttercup.xcodeproj -scheme Buttercup -configuration Debug \
    -destination 'platform=iOS Simulator,name=iPhone 17' build -quiet
  step "ButtercupKit tests"
  (cd ButtercupKit && BUTTERCUP_WERROR=1 xcodebuild -scheme ButtercupKit -destination 'platform=iOS Simulator,name=iPhone 17' test -quiet)
else
  step "app build and Kit tests: skipped, no app changes"
fi

printf '\nAll checks passed.\n'
