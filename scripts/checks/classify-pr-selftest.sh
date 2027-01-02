#!/usr/bin/env bash
set -uo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
export FX="$work/fx" GITHUB_REPOSITORY=o/r RETRY_DELAY=0 PATH="$work/bin:$PATH"
unset GITHUB_STEP_SUMMARY DRY_RUN HIGH_RISK_PATHS

cat >"$work/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FX/log"
case "$*" in
  */contents/*) path="${*##*/contents/}"; cat "$FX/$(basename "${path%%\?*}")"; exit ;;
  "pr edit"* | "pr merge"*) exit 0 ;;
  *"-X POST"* | *"-X PATCH"*) exit 0 ;;
  "pr list"*) [ -e "$FX/listed" ] && exit 0; touch "$FX/listed"; f=list ;;
  "pr view"*) f=pr ;;
  *check-runs*) f=runs ;;
  */compare/*) f=compare ;;
  */pulls/*/files*) f=files ;;
  */issues/*/comments*) f=comments ;;
  */commits/*/status*) f=status ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
[ -e "$FX/$f" ] || exit 1
filter=.
while [ $# -gt 0 ]; do
  [ "$1" != --jq ] || filter=$2
  shift
done
jq -r "$filter" "$FX/$f"
STUB
chmod +x "$work/bin/gh"

fails=0
check() {
  if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1 (want '$3', got '$2')"; fails=1; fi
}
edit() { jq "$2" "$FX/$1" >"$FX/tmp" && mv "$FX/tmp" "$FX/$1"; }
sha=$(printf 'a%.0s' {1..40})

green() {
  rm -rf "$FX"
  mkdir "$FX"
  echo '[{"number":1}]' >"$FX/list"
  jq -n --arg sha "$sha" '{state: "OPEN", isDraft: false, isCrossRepository: false, labels: [], headRefOid: $sha, baseRefName: "main", mergeable: "MERGEABLE"}' >"$FX/pr"
  echo '{"check_runs":[{"name":"gate","conclusion":"success","started_at":"2","check_suite":{"id":1}},{"name":"backend","conclusion":"success","started_at":"1","check_suite":{"id":1}}]}' >"$FX/runs"
  echo '{"behind_by":0}' >"$FX/compare"
  echo '[{"filename":"Buttercup/ContentView.swift"}]' >"$FX/files"
  echo '{"statuses":[{"context":"verifier","state":"success","description":"ok"},{"context":"code-review","state":"success","description":"ready"}]}' >"$FX/status"
  jq -n --arg sha "$sha" '[{id: 5, user: {login: "adam"}, author_association: "OWNER", body: "<!-- verifier-report sha=\($sha) -->\n| 1 | AC-1 | x | y | z | ✅ | e |"}]' >"$FX/comments"
}
merged() { if grep -q '^pr merge' "$FX/log" 2>/dev/null; then echo merged; else echo open; fi; }
labels() { "$root/.github/classify-pr.sh" 1 | jq -r '.labels | join(",")'; }
expect() {
  check "$1: labels" "$(labels)" "$2"
  "$root/.github/automerge.sh" 1 >/dev/null
  check "$1: not merged" "$(merged)" open
}

green
check "all green: no labels" "$(labels)" ""
"$root/.github/automerge.sh" 1 >/dev/null
check "all green: merged" "$(merged)" merged
check "all green: merges the classified commit" "$(grep -c "match-head-commit $sha" "$FX/log")" 1

green; edit status '.statuses = []'
expect "no agent results" "needs verifier,needs code-reviewer"
green; edit status 'del(.statuses[0])'
expect "no verifier" "needs verifier"
green; edit status 'del(.statuses[1])'
expect "no code review" "needs code-reviewer"
green; edit comments '[]'
expect "no verifier report" "needs verifier"
green; edit comments '.[0].author_association = "NONE"'
expect "report from an outsider" "needs verifier"
green; edit comments '.[0].body |= sub("aaaa"; "bbbb")'
expect "report for another commit" "needs verifier"
green; edit comments '.[0].body |= sub("✅"; "❌")'
expect "report with a failed row" "needs developer"
green; edit comments '.[0].body |= sub("✅"; "⚠️")'
expect "signed-off warning row" "needs human"
green; edit status '.statuses[0] += {state: "failure", description: "1 failed"}'
expect "verifier failed" "needs developer"
green; edit status '.statuses[0] += {state: "pending", description: "1 · needs sign-off"}'
expect "sign-off pending with a green gate" "needs human"
green; edit status '.statuses[0] += {state: "pending", description: "1 · needs sign-off"}'; edit runs '.check_runs[0].conclusion = "failure"'
expect "sign-off pending with a red gate" "needs human,needs developer"
green; edit status '.statuses[1] += {state: "failure", description: "needs fixes: x"}'
expect "review needs fixes" "needs developer"
green; edit status '.statuses[1] += {state: "failure", description: "blocked"}'
expect "review blocked" "needs human"
green; edit runs '.check_runs[].conclusion = "failure"'
expect "CI failed" "needs developer"
check "CI failed: names the job" "$("$root/.github/classify-pr.sh" 1 | jq -r '.blockers[0].detail')" "failed: backend"
green; edit runs '.check_runs[0].conclusion = null'
expect "CI running" ""
green; edit runs '.check_runs = []'
expect "CI not started" ""
green; edit pr '.mergeable = "CONFLICTING"'
expect "conflicts" "needs developer"
green; edit pr '.mergeable = "UNKNOWN"'
expect "mergeability unknown" ""
green; edit compare '.behind_by = 2'
expect "behind main" "needs developer"
green; edit pr '.isDraft = true'
expect "draft" "needs human"
green; edit pr '.labels = [{name: "hold"}]'
expect "hold" "needs human"
green; edit files '. + [{filename: "supabase/migrations/1.sql", status: "modified", deletions: 1}]'
expect "high-risk file" "high risk,needs human"
green; edit files '[{filename: "docs/a.sql", previous_filename: "supabase/migrations/1.sql", status: "renamed", deletions: 0}]'
expect "renamed high-risk file" "high risk,needs human"

table='create table public.moods (id uuid primary key, owner_id uuid not null);
alter table public.moods enable row level security;
create policy "moods select own" on public.moods for select to authenticated using (owner_id = (select auth.uid()));'
func='create function public.tidy(p_id uuid) returns void language sql security definer set search_path = '"''"' as $$ delete from public.moods where id = p_id; $$;
grant execute on function public.tidy(uuid) to authenticated;'
closed='revoke execute on function public.tidy(uuid) from public, anon;'
asserts="select throws_ok('select public.tidy(null)', '42501', null, 'public.moods is refused');"
migration() {
  green
  printf '%s\n' "$2" >"$FX/1.sql"
  printf '%s\n' "${3-$asserts}" >"$FX/a.test.sql"
  echo '[{"filename":"supabase/migrations/1.sql","status":"added","deletions":0},{"filename":"supabase/tests/database/a.test.sql","status":"added","deletions":0}]' >"$FX/files"
}
migration table "$table"
check "safe table: no labels" "$(labels)" ""
"$root/.github/automerge.sh" 1 >/dev/null
check "safe table: merged" "$(merged)" merged
migration func "$table $func $closed"
check "safe function: no labels" "$(labels)" ""
migration func "$table $func"
expect "function open to signed-out users" "high risk,needs human"
migration func "$table $func $closed" "select ok(true, 'public.moods');"
expect "function without a refusal test" "high risk,needs human"
migration drop "drop table public.notes;"
expect "dropping a table" "high risk,needs human"
migration protected "$table create index d on public.devices (user_id);"
expect "protected table" "high risk,needs human"
migration mixed "$table"; edit files '. + [{filename: "supabase/functions/end-call/index.ts", status: "modified", deletions: 0}]'
expect "safe migration beside an Edge Function" "high risk,needs human"
migration unreadable "$table"; rm "$FX/1.sql"
if "$root/.github/automerge.sh" 1 >/dev/null 2>&1; then code=0; else code=1; fi
check "unreadable migration: fails without merging" "$code $(merged)" "1 open"

green; edit pr '.isCrossRepository = true'
"$root/.github/automerge.sh" 1 >/dev/null
check "fork: only read" "$(grep -vc '^pr view' "$FX/log")" 0

green; edit files '[{filename: ".claude/open-items.md"}]'; edit status '.statuses = []'; edit comments '[]'
"$root/.github/automerge.sh" 1 >/dev/null
check "only .claude: merged without agents" "$(merged)" merged
green; edit files '[{filename: ".claude/open-items.md"}]'; edit status '.statuses[0].state = "failure"'
expect "only .claude with a failed verifier" "needs developer"

for f in pr runs compare files status comments; do
  green; rm "$FX/$f"
  if "$root/.github/automerge.sh" 1 >/dev/null 2>&1; then code=0; else code=1; fi
  check "API error on $f: fails without merging" "$code $(merged)" "1 open"
done

green; edit pr '.labels = [{name: "needs human"}, {name: "bug"}]'; edit status '.statuses = []'
"$root/.github/automerge.sh" 1 >/dev/null
check "labels: only managed ones change" "$(grep '^pr edit' "$FX/log")" "pr edit 1 -R o/r --add-label needs verifier,needs code-reviewer --remove-label needs human"
check "comment: created once" "$(grep -c -- '-X POST' "$FX/log")" 1
posted=$(sed -n '/-X POST/,$p' "$FX/log" | sed '1s/.*-f body=//')
jq --arg b "$posted" '. + [{id: 9, user: {login: "github-actions[bot]"}, author_association: "NONE", body: $b}]' "$FX/comments" >"$FX/tmp" && mv "$FX/tmp" "$FX/comments"
: >"$FX/log"
"$root/.github/automerge.sh" 1 >/dev/null
check "comment: unchanged is left alone" "$(grep -cE -- '-X (POST|PATCH)' "$FX/log")" 0
edit comments '.[1].body += "old"'
"$root/.github/automerge.sh" 1 >/dev/null
check "comment: updated in place" "$(grep -oE -- '-X (POST|PATCH) [^ ]+' "$FX/log")" "-X PATCH repos/o/r/issues/comments/9"

green
DRY_RUN=1 "$root/.github/automerge.sh" 1 >/dev/null
check "dry run: writes nothing" "$(grep -cE '^pr (edit|merge)|-X (POST|PATCH)' "$FX/log")" 0

signoff_box() { DRY_RUN=1 "$root/.github/automerge.sh" 1 | grep -cF -- "- [ ] <!-- signoff sha=$sha -->"; }
green
check "sign-off box: absent when the verifier passed" "$(signoff_box)" 0
green; edit status '.statuses[0] += {state: "failure", description: "1 failed"}'
check "sign-off box: absent when the verifier failed" "$(signoff_box)" 0
green; edit status '.statuses[0] += {state: "pending", description: "1 · needs sign-off"}'
check "sign-off box: shown for the pending commit" "$(signoff_box)" 1

green
"$root/.github/automerge.sh" >/dev/null
check "all PRs: merged, then listed again" "$(merged) $(grep -c '^pr list' "$FX/log")" "merged 2"

exit $fails
