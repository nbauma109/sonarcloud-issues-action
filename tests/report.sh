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
export PATH="$RUNNER_TEMP:$PATH"
cat > "$RUNNER_TEMP/gh" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  *check-runs/123/annotations*)
    printf '%s\n' '[{"path":"src/main/example.py","start_line":3,"end_line":3,"annotation_level":"warning","title":"Example finding","message":"No issue link"}]'
    ;;
  *check-runs*)
    jq -n --arg sha "$HEAD_SHA" '{check_runs:[{id:123,app:{slug:"sonarqubecloud"},head_sha:$sha,status:"completed",output:{title:"Analysis",annotations_count:1},details_url:"https://sonarcloud.io"}]}'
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
