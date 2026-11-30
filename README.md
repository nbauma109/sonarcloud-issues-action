# SonarCloud Issues Reporter

Retrieve existing SonarCloud check annotations directly from GitHub and publish a Markdown report to the workflow summary and, optionally, a pull request comment. No checkout, build tools or SonarCloud token required.

## Usage

Add the following workflow to any repository with a SonarCloud integration that publishes check annotations.

```yaml
name: SonarCloud issues
on:
  pull_request:
  workflow_dispatch:
permissions:
  checks: read
  contents: read
  pull-requests: write
concurrency:
  group: sonarcloud-issues-${{ github.event.pull_request.number || github.run_id }}
  cancel-in-progress: true
jobs:
  report:
    runs-on: ubuntu-latest
    timeout-minutes: 12
    steps:
      - uses: nbauma109/sonarcloud-issues-action@v1
```

The version reference above is available after the first versioned release. For stronger supply-chain protection, pin to the full commit SHA of a reviewed release.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| github-token | GitHub workflow token | Token with permission to read checks and optionally write pull request comments. |
| commit-sha | Pull request head or workflow commit | Full commit SHA to inspect. |
| check-name | SonarCloud Code Analysis | Name of the SonarCloud check run. |
| poll-attempts | 40 | Maximum attempts (1–999). |
| poll-interval-seconds | 15 | Delay between attempts (0–999). |
| publish-comment | true | Set to false for summary-only reporting. |

The runner must provide Bash, GitHub CLI and jq. GitHub-hosted Ubuntu runners include these dependencies. Increase the job timeout if increasing the polling window.

## Behavior

- Waits for the newest matching SonarCloud check on the selected commit.
- Retrieves every annotation exposed by GitHub and validates the annotation count.
- Generates source links and SonarCloud issue links when available.
- Updates a single bot comment on same-repository pull requests, provided the head has not changed.
- Skips commenting on fork pull requests and manual runs.
- Reports a warning if the check does not complete within the polling window.
- Exposes a `ready` output indicating whether a complete report was retrieved.

This action does not execute SonarCloud analysis, enforce a quality gate, or retrieve findings that SonarCloud has not published as GitHub annotations.

## License

MIT.
