#!/bin/bash
set -euo pipefail
base=${1:-origin/main}
changed=$(git diff --name-only "$base"...HEAD)
if grep -q '^ButtercupKit/Sources/' <<<"$changed" && ! grep -q '^ButtercupKit/Tests/' <<<"$changed"; then
  echo "ButtercupKit/Sources changed without a test change under ButtercupKit/Tests"
  exit 1
fi
