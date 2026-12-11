#!/bin/bash
set -euo pipefail
base=$1
shift
git diff -U0 --no-color "$base"...HEAD -- "$@" | awk '
  /^\+\+\+ /{f=substr($2,3)}
  /^@@/{split($3,a,","); n=substr(a[1],2)+0; next}
  /^\+/ && !/^\+\+\+ /{print f":"n":"substr($0,2); n++}'
