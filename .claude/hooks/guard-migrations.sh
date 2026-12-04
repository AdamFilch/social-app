#!/bin/bash
path=$(jq -r '.tool_input.file_path // empty')
root=$(git rev-parse --show-toplevel)
rel=${path#"$root"/}
[[ $rel == supabase/migrations/* ]] || exit 0
if git cat-file -e "origin/main:$rel" 2>/dev/null; then
  echo "$rel is already on origin/main. Schema changes go in a new migration: supabase migration new <name>" >&2
  exit 2
fi
