#!/usr/bin/env bash
set -euo pipefail

pr="$1"
repo="${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"
paths_file="${HIGH_RISK_PATHS:-$(dirname "$0")/high-risk-paths.txt}"

patterns=$(grep -vE '^\s*(#|$)' "$paths_file" | sed -e 's/[.+^()|{}[\]/\\&/g' -e 's/\*/.*/g' -e 's/.*/^&$/')
files=$(gh api --paginate "repos/$repo/pulls/$pr/files" --jq '.[] | .filename, (.previous_filename // empty)')
while IFS= read -r file; do
  while IFS= read -r re; do
    if [[ "$file" =~ $re ]]; then
      echo "$file"
      break
    fi
  done <<<"$patterns"
done <<<"$files"
