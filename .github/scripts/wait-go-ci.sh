#!/usr/bin/env bash
set -euo pipefail

deadline=$(( SECONDS + 120 ))
while (( SECONDS < deadline )); do
  jobs=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/jobs?filter=latest&per_page=100")
  result=$(jq -r --arg sha "$GITHUB_SHA" '
    .jobs[] | select(.name == "test" and .head_sha == $sha and .status == "completed") | .conclusion
  ' <<< "$jobs")
  case "$result" in
    success) exit 0 ;;
    '') sleep 2 ;;
    *) printf 'Go CI ended with %s\n' "$result" >&2; exit 1 ;;
  esac
done

printf 'Go CI did not finish within 120 seconds for %s\n' "$GITHUB_SHA" >&2
exit 1
