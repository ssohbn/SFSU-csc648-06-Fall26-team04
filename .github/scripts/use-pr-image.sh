#!/usr/bin/env bash
set -euo pipefail

promote() {
  local base head extra runs run attempt jobs artifact source expected_tree ref image_id source_commit verification
  local scratch trusted_root trust_pid downloaded=false
  [[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || return 1
  read -r base head extra <<< "$(git show -s --format=%P HEAD)"
  [[ -n "$base" && -n "$head" && -z "$extra" ]] || return 1
  expected_tree=$(git rev-parse HEAD^{tree}) || return 1

  runs=$(gh api --method GET "repos/$GITHUB_REPOSITORY/actions/workflows/ci.yml/runs" \
    -f event=pull_request -f status=success -f head_sha="$head" -f per_page=20) || return 1
  run=$(jq -ce --arg repo "$GITHUB_REPOSITORY" --arg head "$head" '
    first(.workflow_runs[] | select(.event == "pull_request" and .conclusion == "success"
      and .head_repository.full_name == $repo and .head_sha == $head))' <<< "$runs") || return 1
  attempt=$(jq -er '.run_attempt' <<< "$run") || return 1
  run=$(jq -er '.id' <<< "$run") || return 1
  jobs=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run/attempts/$attempt/jobs?per_page=100") || return 1
  jq -e '[.jobs[] | select(.name == "test" or .name == "docker") | .conclusion]
    == ["success", "success"]' <<< "$jobs" >/dev/null || return 1

  scratch=$(mktemp -d "$RUNNER_TEMP/studysync-pr.XXXXXXXX") || return 1
  artifact="$scratch/artifact"
  trusted_root="$scratch/trusted-root.jsonl"
  mkdir "$artifact" || return 1
  gh attestation trusted-root > "$trusted_root" &
  trust_pid=$!
  if gh run download "$run" --repo "$GITHUB_REPOSITORY" --name "studysync-$attempt" --dir "$artifact"; then
    downloaded=true
  fi
  wait "$trust_pid" || return 1
  [[ "$downloaded" == true ]] || return 1
  source=$(jq -er '.commit | select(test("^[0-9a-f]{40}$"))' "$artifact/provenance.json") || return 1
  ref=$(jq -er '.ref | select(test("^refs/pull/[0-9]+/merge$"))' "$artifact/provenance.json") || return 1
  [[ "$(jq -er .tree "$artifact/provenance.json")" == "$expected_tree" ]] || return 1

  source_commit=$(gh api "repos/$GITHUB_REPOSITORY/git/commits/$source") || return 1
  jq -e --arg base "$base" --arg head "$head" --arg tree "$expected_tree" '
    .tree.sha == $tree and [.parents[].sha] == [$base, $head]
  ' <<< "$source_commit" >/dev/null || return 1

  verification=$(gh attestation verify "$artifact/image.tar" --bundle "$artifact/attestation.jsonl" \
    --custom-trusted-root "$trusted_root" --repo "$GITHUB_REPOSITORY" \
    --signer-workflow "$GITHUB_REPOSITORY/.github/workflows/ci.yml" --signer-digest "$source" \
    --source-digest "$source" --source-ref "$ref" --deny-self-hosted-runners --format json) || return 1
  jq -e --arg run "https://github.com/$GITHUB_REPOSITORY/actions/runs/$run/attempts/$attempt" '
    any(.[]; .verificationResult.statement.predicate.runDetails.metadata.invocationId == $run)
  ' <<< "$verification" >/dev/null || return 1
  docker load --input "$artifact/image.tar" || return 1
  image_id=$(docker image inspect --format '{{.Id}}' "studysync:$source") || return 1
  [[ "$image_id" =~ ^sha256:[0-9a-f]{64}$ ]] || return 1
  docker tag "studysync:$source" "studysync:$GITHUB_SHA" || return 1
  printf 'Promoting smoke-tested image from PR CI run %s, attempt %s\n' "$run" "$attempt"
  printf 'image_id=%s\n' "$image_id" >> "$GITHUB_OUTPUT"
}

if ! promote; then
  printf 'No verified PR image for this merge tree. Building the main SHA.\n'
fi
