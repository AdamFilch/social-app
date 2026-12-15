#!/bin/bash
set -uo pipefail
root=$(git rev-parse --show-toplevel)
hooks=$root/.claude/hooks
work=$(mktemp -d)
sid=selftest-$$
trap 'rm -rf "$work" "${TMPDIR:-/tmp}"/claude-*"$sid"*' EXIT
fails=0
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=1; }
check() { if [[ $2 == "$3" ]]; then pass "$1"; else fail "$1 (want $3, got $2)"; fi; }

hook() {
  out=$(printf '%s' "$2" | "$hooks/$1" 2>/dev/null)
  code=$?
}
decision() {
  local d
  d=$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$out" 2>/dev/null)
  echo "${d:-none}"
}
edit_json() { jq -n --arg p "$1" --arg c "$2" '{tool_input: {file_path: $p}, cwd: $c, session_id: "'"$sid"'"}'; }
bash_json() { jq -n --arg c "$1" --arg d "${2:-}" '{tool_input: ({command: $c} + if $d == "" then {} else {description: $d} end)}'; }
reason() { jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$out" 2>/dev/null; }

git_ident=(-c user.name=t -c user.email=t@t)
new_repo() {
  git init -q "$1"
  git -C "$1" "${git_ident[@]}" commit -q --allow-empty -m init
}

hook guard-guardrails.sh "$(edit_json "$root/.github/workflows/ci.yml" "$root")"
check "guard: main-repo ci.yml asks" "$(decision)" ask

other=$work/other
new_repo "$other"
hook guard-guardrails.sh "$(edit_json "$other/.github/workflows/ci.yml" "$root")"
check "guard: path in another worktree asks" "$(decision)" ask

hook guard-guardrails.sh "$(edit_json "$other/README.md" "$root")"
check "guard: README is silent" "$(decision)$code$out" none0

hook guard-guardrails.sh "$(edit_json ".github/workflows/ci.yml" "$root")"
check "guard: relative path asks" "$(decision)" ask

hook guard-guardrails.sh "$(edit_json "$root/.claude/settings.local.json" "$root")"
check "guard: settings.local.json asks" "$(decision)" ask

nojq=$work/nojq
mkdir "$nojq"
for h in guard-guardrails guard-migrations guard-bash; do
  printf '{}' | /usr/bin/env PATH="$nojq" /bin/bash "$hooks/$h.sh" >/dev/null 2>&1
  check "$h: no jq exits 2" "$?" 2
done

sandbox=$work/sandbox
bare=$work/origin.git
git init -q --bare "$bare"
new_repo "$sandbox"
git -C "$sandbox" branch -qM main
mkdir -p "$sandbox/supabase/migrations" "$sandbox/Buttercup"
mkdir -p "$sandbox/Buttercup.xcodeproj" "$sandbox/scripts"
cp -R "$root/scripts/checks" "$sandbox/scripts/"
rm "$sandbox/scripts/checks/hooks-selftest.sh"
cp -R "$root/Config" "$sandbox/"
cp "$root/Buttercup.xcodeproj/project.pbxproj" "$sandbox/Buttercup.xcodeproj/"
cp "$root/.swiftlint.yml" "$root/.swiftformat" "$root/.swiftlint-baseline.json" "$sandbox/"
echo "select 1;" >"$sandbox/supabase/migrations/20200101000000_pushed.sql"
git -C "$sandbox" add -A
git -C "$sandbox" "${git_ident[@]}" commit -q -m base
git -C "$sandbox" remote add origin "$bare"
git -C "$sandbox" push -q origin main
git -C "$sandbox" fetch -q origin
git -C "$sandbox" checkout -q -b feature

hook guard-migrations.sh "$(edit_json "$sandbox/supabase/migrations/20200101000000_pushed.sql" "$root")"
check "migrations: pushed migration exits 2" "$code" 2
hook guard-migrations.sh "$(edit_json "$sandbox/supabase/migrations/20300101000000_new.sql" "$root")"
check "migrations: new migration exits 0" "$code" 0

for c in "sed -i '' s/a/b/ .github/workflows/ci.yml" "echo x >> .swiftlint.yml" "printf x | tee scripts/checks/a.sh" \
  "git checkout -- .swiftformat" "swiftlint lint --write-baseline .swiftlint-baseline.json" "mv x .claude/settings.local.json" \
  "cp a supabase/migrations/20200101000000_pushed.sql"; do
  hook guard-bash.sh "$(bash_json "$c")"
  check "bash guard asks: $c" "$(decision)" ask
done
for c in "cat .github/workflows/ci.yml" "git status" "swiftlint lint 2>&1 | head" "ls supabase/migrations"; do
  hook guard-bash.sh "$(bash_json "$c")"
  check "bash guard silent: $c" "$(decision)$code" none0
done
hook guard-bash.sh "$(bash_json "echo x >> .swiftlint.yml" "Append x to the lint config")"
check "bash guard reason has description and path" "$(reason)" \
  "What it does: Append x to the lint config. Touches: .swiftlint.yml. It may write to a guardrail or migration path: approve only if it tightens a rule or is an approved rule PR."
hook guard-bash.sh "$(bash_json "git checkout -- .swiftformat")"
check "bash guard reason without description" "$(reason | cut -d. -f1)" "What it does: no description given, read the command"

stop_json() { jq -n --arg c "$sandbox" --arg s "$1" '{cwd: $c, session_id: $s}'; }
stop() { hook stop-gate.sh "$(stop_json "$1")"; }
S=$sid-a

stop "$S"
check "stop: clean tree with no edit marker skips" "$code" 0

echo 'let x = 1 // @ts-ignore' >"$sandbox/bad.txt"
stop "$S"
check "stop: uncommitted convention violation blocks" "$code" 2
stop "$S"; stop "$S"
check "stop: third block still exits 2" "$code" 2
stop "$S"
check "stop: fourth red stop is allowed" "$code" 0
[[ $out == *"unresolved failures"* ]] && pass "stop: fourth stop carries the report message" || fail "stop: fourth stop carries the report message"
stop "$sid-b"
check "stop: counter is per session" "$code" 2

rm "$sandbox/bad.txt"
: >"${TMPDIR:-/tmp}/claude-edited-$S"
stop "$S"
check "stop: green stop exits 0" "$code" 0
[[ ! -e ${TMPDIR:-/tmp}/claude-stop-gate-$S ]] && pass "stop: green stop resets the counter" || fail "stop: green stop resets the counter"

echo 'let x = 1 // @ts-ignore' >"$sandbox/bad.txt"
stop "$S"
[[ $(cat "${TMPDIR:-/tmp}/claude-stop-gate-$S") == 1 ]] && pass "stop: red after a green starts at block 1" || fail "stop: red after a green starts at block 1"
rm "$sandbox/bad.txt"

if command -v swiftlint >/dev/null; then
  mkdir -p "$sandbox/Buttercup/NewDir"
  printf 'import Foundation\n\nlet value = [1].first!\n' >"$sandbox/Buttercup/NewDir/Violation.swift"
  stop "$sid-c"
  check "stop: violation in a new untracked folder blocks" "$code" 2
  printf '{"tool_input":{"file_path":"%s"},"cwd":"%s","session_id":"%s"}' "$sandbox/Buttercup/NewDir/Violation.swift" "$sandbox" "$sid" | "$hooks/post-edit-lint.sh" >/dev/null 2>&1
  check "post-edit: Swift violation exits 2" "$?" 2
  rm -r "$sandbox/Buttercup/NewDir"
else
  echo "skip  swiftlint not installed: untracked-folder and post-edit Swift cases"
fi

printf '{"tool_input":{"file_path":"%s"},"cwd":"%s","session_id":"%s-m"}' "$other/README.md" "$other" "$sid" | "$hooks/post-edit-lint.sh" >/dev/null 2>&1
[[ -e ${TMPDIR:-/tmp}/claude-edited-$sid-m ]] && pass "post-edit: marks the session as edited" || fail "post-edit: marks the session as edited"

check "settings: SubagentStop runs the stop gate" \
  "$(jq -r '.hooks.SubagentStop[0].hooks[0].command | contains("stop-gate.sh")' "$root/.claude/settings.json")" true

patterns=()
while IFS= read -r p; do patterns+=("$p"); done < <(jq -r '.permissions.deny[] | select(startswith("Bash(")) | .[5:-1]' "$root/.claude/settings.json")
denied() {
  local p
  for p in "${patterns[@]}"; do [[ $1 == $p ]] && return 0; done
  return 1
}
for c in "gh pr merge 1" "gh pr merge 1 --squash" "gh -R o/r pr merge 1" "gh api repos/o/r/pulls/1/merge -X PUT" \
  "gh api graphql -f query=mutation{mergePullRequest}" "gh api graphql -f query=mutation{enablePullRequestAutoMerge}" \
  "git push origin main" "git push -u origin main" "git push origin HEAD:main" "git push origin HEAD:refs/heads/main" \
  "git push origin feature --force" "git push --force origin feature" "git push origin feature -f" \
  "git push --force-with-lease origin feature" "git push origin +feature" "git push -f origin main"; do
  denied "$c" && pass "deny: $c" || fail "deny matches: $c"
done
for c in "git push -u origin prd-49-agent-guardrail-hooks" "git push" "gh pr create --title x" "gh pr view 1" "git status"; do
  denied "$c" && fail "deny leaves alone: $c" || pass "allow: $c"
done

exit $fails
