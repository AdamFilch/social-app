need_jq() {
  command -v jq >/dev/null && return 0
  echo "jq not installed, $1 cannot run: brew install jq" >&2
  return 1
}

resolve_path() {
  local path=$1 cwd=$2 dir rest
  [[ $path == /* ]] || path=$cwd/$path
  dir=${path%/*}
  while [[ ! -d $dir ]]; do dir=${dir%/*}; done
  ROOT=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || return 1
  rest=${path#"$dir"}
  REL=$(cd "$dir" && pwd -P)$rest
  REL=${REL#"$ROOT"/}
}

is_guardrail() {
  case $1 in
    .github/*|.swiftlint*|.swiftformat|.gitleaks.toml|scripts/checks/*|.claude/hooks/*|.claude/settings.json|.claude/settings.local.json) return 0 ;;
  esac
  return 1
}

ask() {
  jq -n --arg r "$1" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
}
