set -euo pipefail

current_head=$(gh api "repos/$GH_REPO/pulls/$PR_NUMBER" --jq '.head.sha')
if [[ "$current_head" != "$HEAD_SHA" ]]; then
  echo "Skipping publication because the pull request head has changed."
  exit 0
fi

marker='<!-- sonarcloud-issues-report -->'
report="$RUNNER_TEMP/sonarcloud-issues.md"
body="$RUNNER_TEMP/sonarcloud-issues-comment.md"
run_url="$GITHUB_SERVER_URL/$GH_REPO/actions/runs/$GITHUB_RUN_ID"

{
  printf '%s\n\n' "$marker"
  cat "$report"
  printf '\n[Workflow run](%s)\n' "$run_url"
} > "$body"

if (( $(wc -c < "$body") > 65000 )); then
  {
    printf '%s\n\n' "$marker"
    head -n 8 "$report"
    printf '\nThe report exceeds the comment size limit. [View the complete report in the workflow logs](%s).\n' "$run_url"
  } > "$body"
fi

comment_id=$(gh api --paginate "repos/$GH_REPO/issues/$PR_NUMBER/comments?per_page=100" |
  jq -sr --arg marker "$marker" '
    [ .[][] | select(.user.login == "github-actions[bot]" and (.body | startswith($marker))) ]
    | max_by(.id) | .id // empty
  ')

if [[ -n "$comment_id" ]]; then
  gh api --method PATCH "repos/$GH_REPO/issues/comments/$comment_id" -F body=@"$body" --jq '.html_url'
else
  gh api --method POST "repos/$GH_REPO/issues/$PR_NUMBER/comments" -F body=@"$body" --jq '.html_url'
fi
