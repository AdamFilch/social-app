#!/bin/bash
. "${0%/*}/lib.sh"
need_jq post-edit-lint || exit 0
input=$(cat)
sid=$(jq -r '.session_id // "none"' <<<"$input")
: >"${TMPDIR:-/tmp}/claude-edited-$sid"
path=$(jq -r '.tool_input.file_path // empty' <<<"$input")
[[ -f $path ]] || exit 0
resolve_path "$path" "$(jq -r '.cwd // empty' <<<"$input")" || exit 0
need() { command -v "$1" >/dev/null || { echo "$1 not installed, skipping lint ($2)" >&2; exit 0; }; }
cd "$ROOT" || exit 0
case $REL in
  *.swift)
    need swiftformat "brew install swiftformat"
    need swiftlint "brew install swiftlint"
    swiftformat --quiet "$REL" >/dev/null 2>&1
    out=$(swiftlint lint --strict --quiet --baseline .swiftlint-baseline.json "$REL" 2>&1)
    ;;
  supabase/functions/*.ts)
    need deno "brew install deno"
    out=$(deno lint "$REL" 2>&1)
    ;;
  *) exit 0 ;;
esac
status=$?
[[ $status -eq 0 ]] && exit 0
echo "$out" >&2
exit 2
