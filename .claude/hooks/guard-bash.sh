#!/bin/bash
. "${0%/*}/lib.sh"
need_jq guard-bash || exit 2
cmd=$(jq -r '.tool_input.command // empty')
paths='\.github/|\.swiftlint|\.swiftformat|\.gitleaks\.toml|scripts/checks/|\.claude/hooks/|\.claude/settings(\.local)?\.json|supabase/migrations/'
writes='sed +(-[a-zA-Z]*i|--in-place)|perl +-[a-zA-Z]*i|(^|[^0-9&>-])>>?[^&>]|(^|[ ;&|(])(tee|cp|mv|rm|install|truncate|ln|python3?|node)( |$)|git +(checkout|restore|apply|rm|mv) '
if [[ $cmd == *--write-baseline* ]]; then
  ask "this rewrites the lint baseline, a guardrail file: approve only if violations were fixed"
elif grep -qE "$paths" <<<"$cmd" && grep -qE "$writes" <<<"$cmd"; then
  ask "this command may write to a guardrail or migration path: approve only if it tightens a rule or is an approved rule PR"
fi
exit 0
