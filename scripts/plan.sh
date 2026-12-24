#!/usr/bin/env bash
# Print the builds to run as JSON: [{"app":"photocraft","tag":"v0.24.6"}, ...]
# Usage: scripts/plan.sh <app|all> [tag] [force]    Skips versions that are already released here, unless force=true.
set -euo pipefail
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$BASE/scripts/apps.sh"
WANT="${1:-all}"; TAG="${2:-}"; FORCE="${3:-false}"
if [[ "$WANT" = all && -n "$TAG" ]]; then echo "error: a tag needs a single app" >&2; exit 2; fi
DONE=""
if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then DONE="$(gh release list -R "$GITHUB_REPOSITORY" --limit 200 --json tagName --jq '.[].tagName')"; fi
OUT='[]'
for app in "${APPS[@]}"; do
  [[ "$WANT" = all || "$WANT" = "$app" ]] || continue
  t="${TAG:-$(gh release view -R "$UPSTREAM/$app" --json tagName --jq .tagName)}"
  if [[ "$FORCE" != true ]] && grep -qxF "$app-$t" <<<"$DONE"; then echo "$app $t: already released" >&2; continue; fi
  OUT="$(jq -c --arg a "$app" --arg t "$t" '. + [{app: $a, tag: $t}]' <<<"$OUT")"
done
echo "$OUT"
