#!/bin/bash
set -euo pipefail
fail=0
if ! grep -q '127\.0\.0\.1' Config/Debug.xcconfig; then
  echo "Config/Debug.xcconfig:1: Debug no longer points at the local stack → Debug is local (127.0.0.1:54321) and Release is hosted (CLAUDE.md, Running the app)"
  fail=1
fi
if [[ -f Config/Release.xcconfig ]] && grep -q '127\.0\.0\.1' Config/Release.xcconfig; then
  echo "Config/Release.xcconfig:$(grep -n '127\.0\.0\.1' Config/Release.xcconfig | head -1 | cut -d: -f1): Release points at the local stack → Debug is local and Release is hosted (CLAUDE.md, Running the app)"
  fail=1
fi
release=$(awk '/\/\* Release \*\/ = \{/{r=1} /^\t\t\};/{r=0} r && /127\.0\.0\.1|localhost/{print FILENAME":"FNR": "$0}' Buttercup.xcodeproj/project.pbxproj)
if [[ -n $release ]]; then
  while IFS= read -r l; do
    echo "${l%%: *}: Release build configuration points at the local stack → Debug is local and Release is hosted (CLAUDE.md, Running the app)"
  done <<<"$release"
  fail=1
fi
exit $fail
