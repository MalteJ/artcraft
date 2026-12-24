#!/usr/bin/env bash
# Print the newest version of each app released in this repository, as JSON: {"photocraft": "v0.24.6", ...}
# Needs GITHUB_REPOSITORY (owner/name).
set -euo pipefail
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$BASE/scripts/apps.sh"
TAGS="$(gh release list -R "$GITHUB_REPOSITORY" --limit 200 --json tagName --jq '.[].tagName')"
OUT='{}'
for app in "${APPS[@]}"; do
  v="$(sed -n "s/^$app-v//p" <<<"$TAGS" | sort -V | tail -n 1)"
  if [[ -n "$v" ]]; then OUT="$(jq --arg a "$app" --arg v "v$v" '. + {($a): $v}' <<<"$OUT")"; fi
done
echo "$OUT"
