#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export RUNNER_TEMP
RUNNER_TEMP=$(mktemp -d)
trap 'rm -rf "$RUNNER_TEMP"' EXIT
export GITHUB_OUTPUT="$RUNNER_TEMP/output"
export GITHUB_STEP_SUMMARY="$RUNNER_TEMP/summary"
export GH_REPO=example/project
export HEAD_SHA=0123456789012345678901234567890123456789
export GITHUB_SERVER_URL=https://github.com
export CHECK_NAME='SonarCloud Code Analysis'
export POLL_ATTEMPTS=1 POLL_INTERVAL_SECONDS=0
export PR_NUMBER=42 GITHUB_RUN_ID=123
export PATH="$RUNNER_TEMP:$PATH"
export MOCK_ANNOTATIONS="$RUNNER_TEMP/annotations.json"
export MOCK_COMMENT="$RUNNER_TEMP/comment.md"
cat > "$MOCK_ANNOTATIONS" <<'ANNOTATIONS'
[{"path":"src/main/example.py","start_line":3,"end_line":3,"annotation_level":"warning","title":"Example finding","message":"No issue link"},{"path":"src/main/other.py","start_line":5,"end_line":5,"annotation_level":"warning","title":"Linked finding","message":"See more on https://sonarcloud.io/project/issues?id=example_project&issues=issue-one&open=issue-one"}]
ANNOTATIONS
cat > "$RUNNER_TEMP/gh" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$RUNNER_TEMP/gh.log"
case "$*" in
  *check-runs/123/annotations*)
    cat "$MOCK_ANNOTATIONS"
    ;;
  *check-runs*)
    jq -n --arg sha "$HEAD_SHA" --argjson count "$(jq length "$MOCK_ANNOTATIONS")" '{check_runs:[{id:123,app:{slug:"sonarqubecloud"},head_sha:$sha,status:"completed",output:{title:"Analysis",annotations_count:$count},details_url:"https://sonarcloud.io"}]}'
    ;;
  *pulls/42*)
    printf '%s\n' "${MOCK_HEAD:-$HEAD_SHA}"
    ;;
  *'--method PATCH'*|*'--method POST'*)
    for argument in "$@"; do
      if [[ "$argument" == body=@* ]]; then
        cp "${argument#body=@}" "$MOCK_COMMENT"
      fi
    done
    echo "https://github.com/example/project/pull/42#issuecomment-1"
    ;;
  *issues/42/comments*)
    if [[ -f "$MOCK_COMMENT" ]]; then
      jq -n --rawfile body "$MOCK_COMMENT" '[{id:1,user:{login:"github-actions[bot]"},body:$body}]'
    else
      echo '[]'
    fi
    ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$RUNNER_TEMP/gh"
bash -n "$root/scripts/report.sh" "$root/scripts/publish.sh"
bash "$root/scripts/report.sh"
grep -Fx 'ready=true' "$GITHUB_OUTPUT"
grep -F 'Example finding' "$GITHUB_STEP_SUMMARY"
grep -F '/src/main/example.py#L3' "$GITHUB_STEP_SUMMARY"
bash "$root/scripts/publish.sh"
grep -F '| Status | Location | Level | Finding |' "$MOCK_COMMENT"
grep -F '| ❌ |' "$MOCK_COMMENT" | grep -F 'Example finding'
grep -F '| ❌ |' "$MOCK_COMMENT" | grep -F 'Linked finding'

# The linked finding moves and changes its message while the other is resolved.
export HEAD_SHA=1123456789012345678901234567890123456789
jq '[.[1] | .start_line = 9 | .end_line = 9 | .title = "Updated linked finding"]' "$MOCK_ANNOTATIONS" > "$RUNNER_TEMP/next.json"
mv "$RUNNER_TEMP/next.json" "$MOCK_ANNOTATIONS"
bash "$root/scripts/report.sh"
bash "$root/scripts/publish.sh"
grep -F '| ✅ |' "$MOCK_COMMENT" | grep -F 'Example finding'
grep -F '| ❌ |' "$MOCK_COMMENT" | grep -F '/src/main/other.py#L9' | grep -F 'Updated linked finding'
[[ $(grep -Fc '| ❌ |' "$MOCK_COMMENT") == 1 ]]
[[ $(grep -Fc '| ✅ |' "$MOCK_COMMENT") == 1 ]]

# A clean scan preserves all rows and the current annotation counter.
cp "$MOCK_ANNOTATIONS" "$RUNNER_TEMP/reopened.json"
echo '[]' > "$MOCK_ANNOTATIONS"
export HEAD_SHA=2123456789012345678901234567890123456789
bash "$root/scripts/report.sh"
bash "$root/scripts/publish.sh"
grep -F '0/0 annotations' "$MOCK_COMMENT"
[[ $(grep -Fc '| ✅ |' "$MOCK_COMMENT") == 2 ]]
[[ $(grep -Fc '| ❌ |' "$MOCK_COMMENT" || true) == 0 ]]
cp "$MOCK_COMMENT" "$RUNNER_TEMP/clean.md"
bash "$root/scripts/publish.sh"
cmp "$MOCK_COMMENT" "$RUNNER_TEMP/clean.md"

# A recurring finding reopens the same row rather than adding a duplicate.
cp "$RUNNER_TEMP/reopened.json" "$MOCK_ANNOTATIONS"
export HEAD_SHA=3123456789012345678901234567890123456789
bash "$root/scripts/report.sh"
bash "$root/scripts/publish.sh"
[[ $(grep -Fc '| ✅ |' "$MOCK_COMMENT") == 1 ]]
[[ $(grep -Fc '| ❌ |' "$MOCK_COMMENT") == 1 ]]
grep -F '| ❌ |' "$MOCK_COMMENT" | grep -F "$HEAD_SHA"

# Anything but a number is refused before the API is asked.
for number in '' 0 '42/../1' 'abc'; do
  : > "$RUNNER_TEMP/gh.log"
  if PR_NUMBER="$number" bash "$root/scripts/publish.sh" > /dev/null; then
    echo "Accepted the pull request number '$number'" >&2
    exit 1
  fi
  if [[ -s "$RUNNER_TEMP/gh.log" ]]; then
    echo "Asked the API for the pull request number '$number'" >&2
    exit 1
  fi
done

# A stale run must preserve the existing comment.
cp "$MOCK_COMMENT" "$RUNNER_TEMP/latest.md"
MOCK_HEAD=changed bash "$root/scripts/publish.sh"
cmp "$MOCK_COMMENT" "$RUNNER_TEMP/latest.md"

# Existing reports without a status column are migrated on the next scan.
cat > "$MOCK_COMMENT" <<'LEGACY'
<!-- sonarcloud-issues-report -->

### SonarCloud issues

| Location | Level | Finding |
| --- | --- | --- |
| [src/example.py:3](https://github.com/example/project/blob/0123456789012345678901234567890123456789/src/main/example.py#L3) | warning | Example finding<br>No issue link |

LEGACY
cp "$MOCK_ANNOTATIONS" "$RUNNER_TEMP/next.json"
jq '. + [{path:"src/main/example.py",start_line:3,end_line:3,annotation_level:"warning",title:"Example finding",message:"No issue link"}]' "$RUNNER_TEMP/next.json" > "$MOCK_ANNOTATIONS"
bash "$root/scripts/report.sh"
bash "$root/scripts/publish.sh"
[[ $(grep -Fc '| ❌ |' "$MOCK_COMMENT") == 2 ]]
[[ $(grep -Fc '| ✅ |' "$MOCK_COMMENT" || true) == 0 ]]
grep -F '| ❌ |' "$MOCK_COMMENT" | grep -F 'Example finding' | grep -F "$HEAD_SHA"

# A report that cannot fit in a comment must not erase existing rows.
cp "$MOCK_COMMENT" "$RUNNER_TEMP/before-overflow.md"
jq '.[0].message = ("x" * 66000)' "$MOCK_ANNOTATIONS" > "$RUNNER_TEMP/next.json"
mv "$RUNNER_TEMP/next.json" "$MOCK_ANNOTATIONS"
bash "$root/scripts/report.sh" > /dev/null
bash "$root/scripts/publish.sh" > "$RUNNER_TEMP/overflow.log"
grep -F 'Preserving the existing issue history.' "$RUNNER_TEMP/overflow.log"
cmp "$MOCK_COMMENT" "$RUNNER_TEMP/before-overflow.md"

# A clean pull request with no issue history retains the original empty report.
rm "$MOCK_COMMENT"
echo '[]' > "$MOCK_ANNOTATIONS"
bash "$root/scripts/report.sh"
bash "$root/scripts/publish.sh"
grep -Fx 'No annotations reported.' "$MOCK_COMMENT"
[[ $(grep -Fc '| Status |' "$MOCK_COMMENT" || true) == 0 ]]
