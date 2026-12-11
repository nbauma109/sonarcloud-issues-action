# SonarCloud Issues Reporter

Retrieve commit-specific SonarCloud check annotations from GitHub and publish them to the workflow summary and, optionally, a pull request comment. Separately retrieve the historical issue inventory from the public SonarCloud API and log it in full. No checkout or build tools required. Public projects do not require a SonarCloud token.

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
| pull-request | The pull request of the event | Pull request to comment on from another event; see below. |
| sonar-project | Repository owner and name joined by an underscore | Override the SonarCloud project key. |
| historical-branch | Pull request base or repository default branch | Branch whose current full issue inventory is logged. |

The runner must provide Bash, GitHub CLI, jq, curl and Python 3. GitHub-hosted Ubuntu runners include these dependencies. Increase the job timeout if increasing the polling window.

## Pull requests from forks

The `pull_request` run of a fork has a read-only token, so its report is not published. A `workflow_run` workflow, which runs from the default branch, can publish it after the analysis:

```yaml
      - uses: nbauma109/sonarcloud-issues-action@v1
        with:
          pull-request: ${{ needs.find.outputs.number }}
          commit-sha: ${{ github.event.workflow_run.head_sha }}
          historical-branch: ${{ needs.find.outputs.base }}
```

Give the publishing job a `concurrency` group of the pull request, as two runs would write the same comment. Give it a number which the workflow has checked against the commit: what a fork's build recorded is not to be trusted. Nothing is published once the head has moved.

## Behavior

- Waits for the newest matching SonarCloud check on the selected commit.
- Retrieves every annotation exposed by GitHub and validates the annotation count.
- Generates source links and SonarCloud issue links when available.
- Updates a single bot comment on same-repository pull requests, provided the head has not changed.
- Retains previously reported pull request findings, marking current annotations with ❌ and findings no longer reported with ✅. A finding reported again returns to ❌; the annotation counter always reflects the current scan. Resolved rows retain their last reported source location.
- Matches findings by SonarCloud issue key when available, otherwise by source location and finding text. Findings already removed from older comments cannot be recovered from the comment. If the combined report exceeds the comment size limit, the existing comment is preserved and the complete report is logged.
- Skips commenting on fork pull requests and manual runs, unless `pull-request` is given.
- Reports a warning if the check does not complete within the polling window.
- Exposes a `ready` output indicating whether a complete report was retrieved.

Historical findings are logged separately as JSON records, never included in the pull request comment. The action records the historical analysis key and revision, validates pagination and checks that the analysis has not changed during retrieval. The historical inventory is the current issue inventory of the selected branch, not an archive of every past analysis. API access or pagination failures produce a warning and do not invalidate the pull request annotation report.

The `history-ready` output indicates whether a complete historical inventory was retrieved, and `historical-inventory` provides the JSON file path for downstream parity analysis. The existing `ready` output remains specific to GitHub check annotations.

This action does not execute SonarCloud analysis or enforce a quality gate. Pull request annotations are limited to findings exposed by GitHub; the historical inventory uses the public SonarCloud API.

## License

MIT.
