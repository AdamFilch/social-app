#!/bin/bash
path=$(jq -r '.tool_input.file_path // empty')
[[ -f $path ]] || exit 0
root=$(git rev-parse --show-toplevel)
rel=${path#"$root"/}
need() { command -v "$1" >/dev/null || { echo "$1 not installed, skipping lint ($2)" >&2; exit 0; }; }
cd "$root"
case $rel in
  *.swift)
    need swiftformat "brew install swiftformat"
    need swiftlint "brew install swiftlint"
    swiftformat --quiet "$rel" >/dev/null 2>&1
    out=$(swiftlint lint --strict --quiet --baseline .swiftlint-baseline.json "$rel" 2>&1)
    ;;
  supabase/functions/*.ts)
    need deno "brew install deno"
    deno fmt --quiet "$rel" >/dev/null 2>&1
    out=$(deno lint "$rel" 2>&1)
    ;;
  *) exit 0 ;;
esac
status=$?
[[ $status -eq 0 ]] && exit 0
echo "$out" >&2
exit 2
