set -euo pipefail

if [[ ! "$PR_NUMBER" =~ ^[1-9][0-9]*$ ]]; then
  echo "Expected the number of a pull request."
  exit 1
fi

current_head=$(gh api "repos/$GH_REPO/pulls/$PR_NUMBER" --jq '.head.sha')
if [[ "$current_head" != "$HEAD_SHA" ]]; then
  echo "Skipping publication because the pull request head has changed."
  exit 0
fi

marker='<!-- sonarcloud-issues-report -->'
report="$RUNNER_TEMP/sonarcloud-issues.md"
body="$RUNNER_TEMP/sonarcloud-issues-comment.md"
previous="$RUNNER_TEMP/sonarcloud-issues-previous.md"
run_url="$GITHUB_SERVER_URL/$GH_REPO/actions/runs/$GITHUB_RUN_ID"

comment=$(gh api --paginate "repos/$GH_REPO/issues/$PR_NUMBER/comments?per_page=100" |
  jq -sc --arg marker "$marker" '
    [ .[][] | select(.user.login == "github-actions[bot]" and (.body | startswith($marker))) ]
    | max_by(.id) // {}
  ')
comment_id=$(jq -r '.id // empty' <<< "$comment")
jq -r '.body // ""' <<< "$comment" > "$previous"

{
  printf '%s\n\n' "$marker"
  python3 "$(dirname "${BASH_SOURCE[0]}")/comment.py" "$report" "$previous"
  printf '\n[Workflow run](%s)\n' "$run_url"
} > "$body"

if (( $(wc -c < "$body") > 65000 )); then
  if [[ -n "$comment_id" ]]; then
    echo "::warning::The report exceeds the comment size limit. Preserving the existing issue history."
    cat "$body"
    exit 0
  fi
  preview=$(head -n 10 "$body")
  if (( $(printf '%s' "$preview" | wc -c) > 64000 )); then
    preview=$(head -n 6 "$body")
  fi
  {
    printf '%s\n' "$preview"
    printf '\nThe report exceeds the comment size limit. [View the complete report in the workflow logs](%s).\n' "$run_url"
  } > "$body"
fi

current_head=$(gh api "repos/$GH_REPO/pulls/$PR_NUMBER" --jq '.head.sha')
if [[ "$current_head" != "$HEAD_SHA" ]]; then
  echo "Skipping publication because the pull request head has changed."
  exit 0
fi

if [[ -n "$comment_id" ]]; then
  gh api --method PATCH "repos/$GH_REPO/issues/comments/$comment_id" -F body=@"$body" --jq '.html_url'
else
  gh api --method POST "repos/$GH_REPO/issues/$PR_NUMBER/comments" -F body=@"$body" --jq '.html_url'
fi
