#!/bin/bash
. "${0%/*}/lib.sh"
need_jq guard-guardrails || exit 2
input=$(cat)
path=$(jq -r '.tool_input.file_path // empty' <<<"$input")
[[ -n $path ]] || exit 0
resolve_path "$path" "$(jq -r '.cwd // empty' <<<"$input")" || exit 0
is_guardrail "$REL" || exit 0
ask "$REL is a guardrail file: approve only if this tightens a rule or is an approved rule PR"
