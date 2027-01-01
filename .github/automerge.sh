#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo="${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"
export GITHUB_REPOSITORY="$repo"

if [ $# = 0 ]; then
  failed=0
  again=true
  while [ "$again" = true ]; do
    again=false
    prs=$(gh pr list -R "$repo" --state open --limit 200 --json number --jq '.[].number')
    for pr in $prs; do
      out=$("$here/automerge.sh" "$pr") || failed=1
      echo "$out"
      if grep -q '^merged #' <<<"$out"; then again=true; fi
    done
  done
  exit $failed
fi

pr="$1"
say() {
  echo "$1"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "$1" >>"$GITHUB_STEP_SUMMARY"
}

result=$("$here/classify-pr.sh" "$pr")
get() { jq -r "$1" <<<"$result"; }

skipped=$(get '.skip // empty')
if [ -n "$skipped" ]; then
  say "not merging #$pr: $skipped"
  exit 0
fi

sha=$(get .sha)
managed='["high risk", "needs human", "needs developer", "needs verifier", "needs code-reviewer"]'
add=$(get '(.labels - .current) | join(",")')
remove=$(jq -r --argjson managed "$managed" '($managed - .labels) as $stale | [.current[] | select(IN($stale[]))] | join(",")' <<<"$result")

marker='<!-- pr-status -->'
body=$(jq -r --arg marker "$marker" '
  def who: {human: "you", developer: "developer agent", verifier: "verifier agent", "code-reviewer": "code-reviewer agent", waiting: "nobody, wait"}[.];
  def owned($o): [.blockers[] | select(.owner == $o)];
  def cell: gsub("\\|"; "\\|") | gsub("[\r\n]+"; " ");
  (if .mergeable then "nothing, it merges itself"
   elif owned("developer") != [] then "the developer agent fixes the rows below"
   elif owned("verifier") + owned("code-reviewer") != [] then
     "run the " + ([("verifier", "code-reviewer") as $o | select(owned($o) != []) | $o] | join(" and ")) + " on this commit"
   elif owned("waiting") != [] then "wait for GitHub"
   else "you" end) as $next
  | (owned("human") | if . == [] then "not so far" else "yes" end) as $human
  | [$marker, "## Merge status", "", "**Next:** \($next)  ", "**Needs a human:** \($human)", ""]
    + (if any(.blockers[]; .name == "Verifier" and .owner == "human") then
         ["- [ ] <!-- signoff sha=\(.sha) --> **Approve the verifier warnings.** Check the ⚠️ rows first, then tick this box.", ""]
       else [] end)
    + ["| | Check | Who acts | Detail |", "| --- | --- | --- | --- |"]
    + [.checks[] | "| \(if .met then "✅" elif .owner == "waiting" then "⏳" elif .owner == "human" then "👤" else "❌" end) | \(.name) | \(if .met then "" else .owner | who end) | \(.detail | cell) |"]
    + ["", "For commit `\(.sha[0:7])`. Updated by `.github/automerge.sh`."]
  | join("\n")' <<<"$result")

if [ -n "${DRY_RUN:-}" ]; then
  echo "labels: $(get '.labels | join(", ")') (add: ${add:-none}; remove: ${remove:-none})"
  echo "$body"
else
  edits=()
  [ -z "$add" ] || edits+=(--add-label "$add")
  [ -z "$remove" ] || edits+=(--remove-label "$remove")
  [ ${#edits[@]} = 0 ] || gh pr edit "$pr" -R "$repo" "${edits[@]}" >/dev/null

  comment=$(gh api --paginate "repos/$repo/issues/$pr/comments" --jq \
    ".[] | select(.user.login == \"github-actions[bot]\") | select(.body | startswith(\"$marker\")) | {id, body} | @json" | sed -n 1p)
  if [ -z "$comment" ]; then
    gh api -X POST "repos/$repo/issues/$pr/comments" -f body="$body" >/dev/null
  elif [ "$(jq -r .body <<<"$comment")" != "$body" ]; then
    gh api -X PATCH "repos/$repo/issues/comments/$(jq -r .id <<<"$comment")" -f body="$body" >/dev/null
  fi
fi

if [ "$(get .mergeable)" != true ]; then
  say "not merging #$pr: $(get '[.blockers[] | "\(.name): \(.detail)"] | join("; ")')"
  exit 0
fi
if [ -n "${DRY_RUN:-}" ]; then
  echo "would merge #$pr at $sha"
  exit 0
fi
gh pr merge "$pr" -R "$repo" --merge --match-head-commit "$sha"
say "merged #$pr at $sha"
