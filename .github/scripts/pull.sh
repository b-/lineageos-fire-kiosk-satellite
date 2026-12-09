#!/usr/bin/env bash
# Applies wei/pull-style rules (.github/pull.yml) with the workflow's GITHUB_TOKEN.
#   upstream: owner:branch | owner/repo:branch | owner/repo | branch-in-this-repo
#   mergeMethod: hardreset (force-push base to upstream) | merge | squash | rebase | none (PR only)
set -euo pipefail
CFG="${1:-.github/pull.yml}"
REPO="$GITHUB_REPOSITORY"
PARENT_NAME="$(gh api "repos/$REPO" --jq '.parent.name // .name')"
LABEL="$(yq -r '.label // ":arrow_heading_down: pull"' "$CFG")"
CLABEL="$(yq -r '.conflictLabel // "merge-conflict"' "$CFG")"
gh label create "$LABEL" --repo "$REPO" --color 0e8a16 --force >/dev/null || echo "::warning::could not create label $LABEL"
gh label create "$CLABEL" --repo "$REPO" --color b60205 --force >/dev/null || echo "::warning::could not create label $CLABEL"
list() { yq -r ".rules[$1].$2 // [] | join(\",\")" "$CFG"; }

n="$(yq '.rules | length' "$CFG")"
for ((i = 0; i < n; i++)); do
  base="$(yq -r ".rules[$i].base" "$CFG")"
  up="$(yq -r ".rules[$i].upstream" "$CFG")"
  method="$(yq -r ".rules[$i].mergeMethod // \"none\"" "$CFG")"
  echo "::group::rule $i: $base <- $up ($method)"

  # Resolve the upstream to a fetchable repo + branch, and a PR head spec.
  if [[ "$up" == *:* ]]; then
    left="${up%%:*}"; ubranch="${up#*:}"
    [[ "$left" == */* ]] && urepo="$left" || urepo="$left/$PARENT_NAME"
    head="${urepo%%/*}:$ubranch"
  elif [[ "$up" == */* ]]; then
    urepo="$up"; ubranch="$(gh api "repos/$urepo" --jq .default_branch)"
    head="${urepo%%/*}:$ubranch"
  else
    urepo="$REPO"; ubranch="$up"; head="$ubranch"
  fi
  upref="refs/remotes/pull-up/$i"
  git fetch --no-tags -q "https://github.com/$urepo.git" "+refs/heads/$ubranch:$upref"
  git fetch --no-tags -q origin "+refs/heads/$base:refs/remotes/origin/$base"
  upsha="$(git rev-parse "$upref")"; basesha="$(git rev-parse "origin/$base")"

  if [[ "$method" == hardreset ]]; then
    if [[ "$upsha" == "$basesha" ]]; then
      echo "$base is already $urepo:$ubranch ($upsha)"
    else
      echo "Resetting $base ${basesha:0:7} -> ${upsha:0:7}"
      # GITHUB_TOKEN cannot push commits that change .github/workflows.
      git push --force origin "$upsha:refs/heads/$base" || {
        echo "::error::push to $base failed (if upstream changed .github/workflows, GITHUB_TOKEN cannot push it; sync $base by hand)"; exit 1; }
    fi
    echo "::endgroup::"; continue
  fi

  if git merge-base --is-ancestor "$upsha" "$basesha"; then
    echo "$base already contains $urepo:$ubranch (${upsha:0:7})"; echo "::endgroup::"; continue
  fi
  pr="$(gh pr list --repo "$REPO" --base "$base" --head "$ubranch" --state open --json number,headRepositoryOwner \
        --jq "[.[] | select(.headRepositoryOwner.login == \"${head%%:*}\" or \"$head\" == \"$ubranch\")][0].number // empty")"
  if [[ -z "$pr" ]]; then
    url="$(gh pr create --repo "$REPO" --base "$base" --head "$head" \
      --title "[pull] $base from $up" \
      --body "Upstream \`$up\` has commits that \`$base\` does not. Opened by the Pull upstream workflow (.github/pull.yml).")"
    pr="${url##*/}"; echo "Opened PR #$pr"
  else
    echo "PR #$pr is already open"
  fi
  a="$(list "$i" assignees)"; r="$(list "$i" reviewers)"
  gh pr edit "$pr" --repo "$REPO" --add-label "$LABEL" ${a:+--add-assignee "$a"} >/dev/null || echo "::warning::could not label/assign #$pr"
  [[ -n "$r" ]] && { gh pr edit "$pr" --repo "$REPO" --add-reviewer "$r" >/dev/null || echo "::warning::could not request review on #$pr"; }

  state=UNKNOWN
  for _ in $(seq 1 12); do
    state="$(gh pr view "$pr" --repo "$REPO" --json mergeable --jq .mergeable)"
    [[ "$state" != UNKNOWN ]] && break; sleep 5
  done
  echo "PR #$pr mergeable: $state"
  if [[ "$state" == CONFLICTING ]]; then
    cr="$(list "$i" conflictReviewers)"
    gh pr edit "$pr" --repo "$REPO" --add-label "$CLABEL" ${cr:+--add-reviewer "$cr"} >/dev/null || true
  elif [[ "$state" == MERGEABLE && "$method" =~ ^(merge|squash|rebase)$ ]]; then
    gh pr edit "$pr" --repo "$REPO" --remove-label "$CLABEL" >/dev/null 2>&1 || true
    gh pr merge "$pr" --repo "$REPO" "--$method" || echo "::warning::could not $method-merge #$pr; left open for review"
  fi
  echo "::endgroup::"
done
