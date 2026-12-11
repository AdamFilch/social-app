#!/bin/bash
set -euo pipefail
here=$(dirname "$0")
base=${1:-origin/main}
hits=$("$here/added-lines.sh" "$base" . ':!scripts/checks' ':!*.md' | grep -F -e 'swiftlint:disable' -e 'swiftformat:disable' -e 'gitleaks:allow' -e 'deno-lint-ignore' -e '@ts-ignore' || true)
[[ -z $hits ]] && exit 0
while IFS=: read -r f n _; do
  echo "$f:$n: new lint or scan suppression → fix the code instead; suppressions need a guardrail PR (a high-risk path)"
done <<<"$hits"
exit 1
