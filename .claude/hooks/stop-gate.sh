#!/bin/bash
. "${0%/*}/lib.sh"
need_jq stop-gate || exit 0
input=$(cat)
sid=$(jq -r '.session_id // "none"' <<<"$input")
agent=$(jq -r '.agent_id // empty' <<<"$input")
cwd=$(jq -r '.cwd // empty' <<<"$input")
root=$(git -C "${cwd:-$PWD}" rev-parse --show-toplevel 2>/dev/null) || exit 0
cd "$root" || exit 0
tmp=${TMPDIR:-/tmp}
marker=$tmp/claude-edited-$sid
counter=$tmp/claude-stop-gate-$sid${agent:+-$agent}
base=origin/main

dirty=()
skip=0
while IFS= read -r -d '' rec; do
  if [[ $skip == 1 ]]; then skip=0; continue; fi
  [[ ${rec:0:1} == [RC] ]] && skip=1
  dirty+=("${rec:3}")
done < <(git status --porcelain -uall -z)

[[ ${#dirty[@]} -eq 0 && ! -e $marker ]] && exit 0

have_base=0
branch=()
if git rev-parse -q --verify "$base" >/dev/null; then
  have_base=1
  while IFS= read -r -d '' f; do branch+=("$f"); done < <(git diff --name-only -z "$base"...HEAD)
fi
all=("${dirty[@]}" "${branch[@]}")

existing() {
  local f
  for f in "${all[@]}"; do [[ $f == $1 && -f $f ]] && printf '%s\0' "$f"; done
}
swift=()
while IFS= read -r -d '' f; do swift+=("$f"); done < <(existing '*.swift')
fn=()
while IFS= read -r -d '' f; do fn+=("$f"); done < <(existing 'supabase/functions/*.ts')
backend=0
for f in "${all[@]}"; do [[ $f == supabase/* ]] && backend=1; done

fails=""
have() { command -v "$1" >/dev/null || { echo "$1 not installed, skipping its checks" >&2; return 1; }; }
run_in() {
  local dir=$1 out
  shift
  out=$(cd "$dir" && "$@" 2>&1) || fails+=$'\n'"$ $*"$'\n'"$out"
}

if [[ ${#swift[@]} -gt 0 ]]; then
  have swiftlint && run_in "$root" swiftlint lint --strict --quiet --baseline .swiftlint-baseline.json "${swift[@]}"
  have swiftformat && run_in "$root" swiftformat --lint --quiet "${swift[@]}"
fi

if [[ $have_base == 1 ]]; then
  checkroot=$root
  snap=""
  if [[ ${#dirty[@]} -gt 0 ]]; then
    idx=$(mktemp)
    cp "$(git rev-parse --git-path index)" "$idx" 2>/dev/null
    tree=$(export GIT_INDEX_FILE=$idx; git add -A >/dev/null 2>&1 && git write-tree)
    rm -f "$idx"
    commit=$(GIT_AUTHOR_NAME=gate GIT_AUTHOR_EMAIL=gate@localhost GIT_COMMITTER_NAME=gate GIT_COMMITTER_EMAIL=gate@localhost \
      git commit-tree "$tree" -p HEAD -m snapshot 2>/dev/null)
    snap=$(mktemp -d)
    if [[ -n $commit ]] && git worktree add --detach -q "$snap/wt" "$commit" 2>/dev/null; then
      checkroot=$snap/wt
    fi
  fi
  for c in "$checkroot"/scripts/checks/*.sh; do
    [[ $c == */added-lines.sh || $c == */hooks-selftest.sh ]] && continue
    run_in "$checkroot" "$c" "$base"
  done
  if [[ -n $snap ]]; then
    git worktree remove --force "$snap/wt" 2>/dev/null
    rm -rf "$snap"
  fi
fi

if [[ $backend == 1 ]] && supabase status >/dev/null 2>&1; then
  run_in "$root" supabase test db
fi

if [[ ${#fn[@]} -gt 0 ]] && have deno; then
  run_in "$root" deno check "${fn[@]}"
  run_in "$root" deno lint "${fn[@]}"
fi

if [[ -z $fails ]]; then
  rm -f "$counter" "$marker"
  exit 0
fi

n=$(cat "$counter" 2>/dev/null || echo 0)
if [[ $n -ge 3 ]]; then
  jq -n --arg m "Stop gate still red after 3 blocks. Report these unresolved failures to the user:$fails" '{systemMessage: $m}'
  exit 0
fi
echo $((n + 1)) >"$counter"
echo "Stop gate red (block $((n + 1)) of 3). Fix these before finishing:$fails" >&2
exit 2
