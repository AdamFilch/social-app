#!/bin/bash
. "${0%/*}/lib.sh"
need_jq guard-migrations || exit 2
input=$(cat)
path=$(jq -r '.tool_input.file_path // empty' <<<"$input")
[[ -n $path ]] || exit 0
resolve_path "$path" "$(jq -r '.cwd // empty' <<<"$input")" || exit 0
[[ $REL == supabase/migrations/* ]] || exit 0
if git -C "$ROOT" cat-file -e "origin/main:$REL" 2>/dev/null; then
  echo "$REL is already on origin/main. Schema changes go in a new migration: supabase migration new <name>" >&2
  exit 2
fi
