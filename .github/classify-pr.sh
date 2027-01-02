#!/usr/bin/env bash
set -euo pipefail

pr="$1"
here=$(cd "$(dirname "$0")" && pwd)
repo="${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"
export GITHUB_REPOSITORY="$repo"

skip() {
  jq -n --arg reason "$1" '{skip: $reason, mergeable: false}'
  exit 0
}

for attempt in 1 2 3 4 5 6; do
  pr_json=$(gh pr view "$pr" -R "$repo" --json state,isDraft,isCrossRepository,labels,headRefOid,baseRefName,mergeable)
  field() { jq -r "$1" <<<"$pr_json"; }
  [ "$(field .state)" = OPEN ] || skip "not open"
  [ "$(field .isCrossRepository)" = false ] || skip "from a fork"
  [ "$(field .mergeable)" = UNKNOWN ] || break
  [ "$attempt" = 6 ] || sleep "${RETRY_DELAY:-3}"
done

sha=$(field .headRefOid)
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "bad head SHA" >&2; exit 1; }

checks='[]'
add() {
  checks=$(jq --arg name "$1" --arg owner "$2" --arg detail "$3" \
    '. + [{name: $name, met: ($owner == ""), owner: $owner, detail: $detail}]' <<<"$checks")
}

files=$(gh api --paginate "repos/$repo/pulls/$pr/files" --jq '.[] | .filename, (.previous_filename // empty)')
exempt=true
if grep -qvE '^(\.claude|assets)/' <<<"$files"; then exempt=false; fi

statuses=$(gh api "repos/$repo/commits/$sha/status")
status() { jq -r --arg c "$1" --arg f "$2" '[.statuses[] | select(.context == $c)][0][$f] // ""' <<<"$statuses"; }
verifier=$(status verifier state)
verifier_text=$(status verifier description)
review=$(status code-review state)
review_text=$(status code-review description)

runs=$(gh api --paginate "repos/$repo/commits/$sha/check-runs?per_page=100" --jq '.check_runs[]' | jq -s .)
gate=$(jq -r '[.[] | select(.name == "gate")] | sort_by(.started_at) | last | .conclusion // "none"' <<<"$runs")
failed=$(jq -r '([.[] | select(.name == "gate")] | sort_by(.started_at) | last | .check_suite.id) as $suite
  | [.[] | select(.check_suite.id == $suite and .name != "gate")
    | select(.conclusion == "failure" or .conclusion == "cancelled" or .conclusion == "timed_out") | .name]
  | unique | join(", ")' <<<"$runs")
if [ "$gate" = success ]; then
  add CI "" "gate is green"
elif [ "$gate" = none ]; then
  add CI waiting "gate has not finished on this commit"
elif [ -n "$failed" ]; then
  add CI developer "failed: $failed"
elif [ "$verifier" = failure ] || [ "$verifier" = error ]; then
  add CI developer "every job passed; gate is red because the verifier failed"
else
  add CI developer "gate is $gate; re-run it"
fi

case "$verifier" in
  "")
    if [ "$exempt" = true ]; then
      add Verifier "" "not needed: only .claude/ or assets/ changed"
    else
      add Verifier verifier "no result on this commit; results from older commits don't count"
    fi
    ;;
  success) add Verifier "" "${verifier_text:-passed}" ;;
  pending)
    if [[ "$verifier_text" == *"needs sign-off"* ]]; then
      add Verifier human "$verifier_text"
    else
      add Verifier waiting "${verifier_text:-running}"
    fi
    ;;
  *) add Verifier developer "${verifier_text:-failed}" ;;
esac

if [ "$exempt" = false ] && [ -n "$verifier" ]; then
  report=$(gh api --paginate "repos/$repo/issues/$pr/comments" --jq \
    ".[] | select(.author_association == \"OWNER\" or .author_association == \"MEMBER\" or .author_association == \"COLLABORATOR\") | select(.body | contains(\"<!-- verifier-report sha=$sha -->\")) | .body | @json" | tail -n 1)
  if [ -z "$report" ]; then
    add "Verifier report" verifier "no report comment for this commit"
  else
    grid=$(jq -r . <<<"$report" | tr -d '\r')
    rows() { { grep -E "^\| *[0-9]+ *\|.*\| *$1" <<<"$grid" || true; } | sed -E 's/^\| *([0-9]+).*/#\1/' | paste -sd ' ' -; }
    bad=$(rows '❌')
    manual=$(rows '⚠')
    if [ -n "$bad" ]; then add "Verifier report" developer "❌ rows: $bad"; fi
    if [ -n "$manual" ]; then add "Verifier report" human "⚠️ rows need a person: $manual"; fi
    if [ -z "$bad$manual" ]; then add "Verifier report" "" "no ❌ or ⚠️ rows"; fi
  fi
fi

case "$review" in
  "")
    if [ "$exempt" = true ]; then
      add "Code review" "" "not needed: only .claude/ or assets/ changed"
    else
      add "Code review" code-reviewer "no result on this commit; results from older commits don't count"
    fi
    ;;
  success) add "Code review" "" "${review_text:-ready}" ;;
  pending) add "Code review" waiting "${review_text:-running}" ;;
  *)
    if [[ "$review_text" == blocked* ]]; then
      add "Code review" human "$review_text"
    else
      add "Code review" developer "${review_text:-needs fixes}"
    fi
    ;;
esac

risky=$("$here/high-risk-files.sh" "$pr")
if grep -q '^supabase/migrations/' <<<"$risky"; then
  unsafe=$(gh api --paginate "repos/$repo/pulls/$pr/files" | jq -s add |
    "$here/safe-migration.py" "$repo" "$sha" devices,widget_push_tokens,pair_invites,pair_code_attempts)
  if [ -z "$unsafe" ]; then
    risky=$(grep -v '^supabase/migrations/' <<<"$risky" || true)
    add "Database changes" "" "only additions, with tests"
  else
    more=$(($(wc -l <<<"$unsafe") - 1))
    [ "$more" = 0 ] && more="" || more=" (and $more more)"
    add "Database changes" human "merge by hand: $(head -n 1 <<<"$unsafe")$more"
  fi
fi
if [ -n "$risky" ]; then
  shown=$(sort -u <<<"$risky" | head -n 5 | sed 's/.*/`&`/' | paste -sd ' ' -)
  count=$(sort -u <<<"$risky" | wc -l | tr -d ' ')
  [ "$count" -le 5 ] || shown="$shown and $((count - 5)) more"
  add "Low-risk paths" human "merge by hand; high-risk: $shown"
else
  add "Low-risk paths" "" "no high-risk file changed"
fi

base=$(field .baseRefName)
behind=$(gh api "repos/$repo/compare/$base...$sha" --jq .behind_by)
[[ "$behind" =~ ^[0-9]+$ ]] || { echo "bad compare result" >&2; exit 1; }
case "$(field .mergeable)" in
  CONFLICTING) add "Up to date" developer "conflicts with $base" ;;
  MERGEABLE)
    if [ "$behind" = 0 ]; then
      add "Up to date" "" "has the latest $base"
    else
      add "Up to date" developer "$behind commits behind $base; update the branch, then re-run the agents"
    fi
    ;;
  *) add "Up to date" waiting "GitHub is still checking for conflicts" ;;
esac

if [ "$(field .isDraft)" = true ]; then add "Ready for review" human "still a draft"; fi
if [ "$(field 'any(.labels[]; .name == "hold")')" = true ]; then add "Not on hold" human "remove the hold label"; fi

jq -n --arg sha "$sha" --argjson checks "$checks" --argjson pr "$pr_json" --arg risky "$risky" '
  [$checks[] | select(.met | not)] as $blockers
  | ($blockers | map(.owner)) as $owners
  | {
      sha: $sha,
      current: [$pr.labels[].name],
      labels: ([
        (if $risky != "" then "high risk" else empty end),
        ("human", "developer", "verifier", "code-reviewer" | select(. as $o | $owners | index($o)) | "needs " + .)
      ]),
      checks: $checks,
      blockers: $blockers,
      mergeable: ($blockers | length == 0)
    }'
