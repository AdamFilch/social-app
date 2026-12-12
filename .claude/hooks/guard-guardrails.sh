#!/bin/bash
path=$(jq -r '.tool_input.file_path // empty')
root=$(git rev-parse --show-toplevel)
rel=${path#"$root"/}
case $rel in
  .github/*|.swiftlint*|.swiftformat|.gitleaks.toml|scripts/checks/*|.claude/hooks/*|.claude/settings.json) ;;
  *) exit 0 ;;
esac
jq -n --arg r "$rel is a guardrail file: approve only if this tightens a rule or is an approved rule PR" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
