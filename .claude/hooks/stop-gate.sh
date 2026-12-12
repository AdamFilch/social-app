#!/bin/bash
sid=$(jq -r '.session_id // "none"')
root=$(git rev-parse --show-toplevel) || exit 0
cd "$root"
base=origin/main
changed=$( { git status --porcelain | awk '{print $NF}'; git diff --name-only "$base"...HEAD 2>/dev/null; } | sort -u)
[[ -z $changed ]] && exit 0

fails=""
have() { command -v "$1" >/dev/null || { echo "$1 not installed, skipping its checks" >&2; return 1; }; }
run() { local out; out=$("$@" 2>&1) || fails+=$'\n'"$ $*"$'\n'"$out"; }

swift=$(grep '\.swift$' <<<"$changed" | while read -r f; do [[ -f $f ]] && echo "$f"; done)
if [[ -n $swift ]]; then
  have swiftlint && run swiftlint lint --strict --quiet --baseline .swiftlint-baseline.json $swift
  have swiftformat && run swiftformat --lint --quiet $swift
fi

for c in scripts/checks/*.sh; do
  [[ $c == */added-lines.sh ]] && continue
  run "$c" "$base"
done

if grep -q '^supabase/' <<<"$changed" && supabase status >/dev/null 2>&1; then
  run supabase test db
fi

fn=$(grep '^supabase/functions/.*\.ts$' <<<"$changed" | while read -r f; do [[ -f $f ]] && echo "$f"; done)
if [[ -n $fn ]] && have deno; then
  run deno check $fn
  run deno lint $fn
fi

[[ -z $fails ]] && exit 0

counter="${TMPDIR:-/tmp}/claude-stop-gate-$sid"
n=$(cat "$counter" 2>/dev/null || echo 0)
if [[ $n -ge 3 ]]; then
  jq -n --arg m "Stop gate still red after 3 blocks. Report these unresolved failures to the user:$fails" '{systemMessage: $m}'
  exit 0
fi
echo $((n + 1)) >"$counter"
echo "Stop gate red (block $((n + 1)) of 3). Fix these before finishing:$fails" >&2
exit 2
