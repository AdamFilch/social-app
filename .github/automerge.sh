#!/usr/bin/env bash
set -euo pipefail

pr="$1"
repo="${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"
paths_file="${HIGH_RISK_PATHS:-$(dirname "$0")/high-risk-paths.txt}"

stop() {
  echo "not merging #$pr: $1"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "not merging #$pr: $1" >>"$GITHUB_STEP_SUMMARY"
  exit 0
}

pr_json=$(gh pr view "$pr" -R "$repo" --json state,isDraft,isCrossRepository,labels,headRefOid,mergeStateStatus)
field() { jq -r "$1" <<<"$pr_json"; }

[ "$(field .state)" = OPEN ] || stop "not open"
[ "$(field .isDraft)" = false ] || stop "draft"
[ "$(field .isCrossRepository)" = false ] || stop "from a fork"
[ "$(field 'any(.labels[]; .name == "hold")')" = false ] || stop "labelled hold"
sha=$(field .headRefOid)
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || stop "bad head SHA"

gate=$(gh api "repos/$repo/commits/$sha/check-runs?check_name=gate" --jq '.check_runs | sort_by(.started_at) | last | .conclusion // "none"')
[ "$gate" = success ] || stop "gate is $gate on $sha"

files=$(gh api --paginate "repos/$repo/pulls/$pr/files" --jq '.[] | .filename, (.previous_filename // empty)')
skip_agents=true
if grep -qvE '^(\.claude|assets)/' <<<"$files"; then skip_agents=false; fi

statuses=$(gh api "repos/$repo/commits/$sha/status")
for ctx in verifier code-review; do
  state=$(jq -r --arg c "$ctx" '[.statuses[] | select(.context == $c)][0].state // "missing"' <<<"$statuses")
  [ "$skip_agents/$state" != true/missing ] || continue
  [ "$state" = success ] || stop "$ctx status is $state on $sha"
done

if [ "$skip_agents" = false ]; then
  report=$(gh api --paginate "repos/$repo/issues/$pr/comments" --jq \
    ".[] | select(.author_association == \"OWNER\" or .author_association == \"MEMBER\" or .author_association == \"COLLABORATOR\") | select(.body | contains(\"<!-- verifier-report sha=$sha -->\")) | .body | @json" | tail -n 1)
  [ -n "$report" ] || stop "no verifier comment for $sha"
  bad=$(jq -r . <<<"$report" | tr -d '\r' | grep -cE '^\| *[0-9]+ *\|.*\| *(❌|⚠)' || true)
  [ "$bad" = 0 ] || stop "verifier comment has $bad ❌/⚠️ rows"
fi

risky=$(GITHUB_REPOSITORY="$repo" HIGH_RISK_PATHS="$paths_file" "$(dirname "$0")/high-risk-files.sh" "$pr" | head -n 1)
[ -z "$risky" ] || stop "high-risk path: $risky"

[ "$(field .mergeStateStatus)" != BEHIND ] || stop "branch is behind main"

if [ -n "${DRY_RUN:-}" ]; then
  echo "would merge #$pr at $sha"
  exit 0
fi
gh pr merge "$pr" -R "$repo" --merge --match-head-commit "$sha"
echo "merged #$pr at $sha"
