#!/bin/sh
# Publishes a new version. Run on a Mac after adding an entry to CHANGELOG.md and committing your changes.
# Builds the macOS file, commits it, sets the tag and pushes. GitHub does the rest.
set -e
cd "$(dirname "$0")/.."
V=$(sed -n 's/^## \([0-9][^ ]*\).*/\1/p' CHANGELOG.md | head -1)
[ -n "$V" ] || { echo "STOP: no version in CHANGELOG.md"; exit 1; }
[ "$(git branch --show-current)" = main ] || { echo "STOP: switch to main first"; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "STOP: commit your changes first"; git status --short; exit 1; }
git pull -q --rebase origin main
[ -z "$(git ls-remote --tags origin "refs/tags/v$V")" ] || { echo "STOP: v$V is already on GitHub. Add a new version to CHANGELOG.md"; exit 1; }
if ! python3 tools/index.py mac 2>/dev/null; then
  sh tools/build-mac.sh
  git add prebuilt/mac && git commit -q -m "macOS build for $V"
fi
git tag -f "v$V" >/dev/null
git push origin main "v$V"
echo "Version $V is on its way: https://github.com/crash2032/rea-plugin-picker/actions"
