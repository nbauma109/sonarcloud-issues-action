import json
import os
from pathlib import Path
import subprocess
from urllib.parse import urlencode


def fetch(endpoint, parameters):
    url = "https://sonarcloud.io/api/" + endpoint + "?" + urlencode(parameters)
    command = ["curl", "--fail", "--silent", "--show-error", "--location",
               "--retry", "2", "--max-time", "60", url]
    return json.loads(subprocess.check_output(command, text=True))


def latest_analysis(project, branch):
    result = fetch("project_analyses/search", {
        "project": project, "branch": branch, "ps": 1
    })
    analyses = result["analyses"]
    if not analyses:
        raise ValueError("No analysis found for the historical branch")
    return analyses[0]


def inventory(project, branch):
    issues = []
    page = 1
    expected = None
    while True:
        result = fetch("issues/search", {
            "componentKeys": project, "branch": branch, "ps": 500, "p": page
        })
        total = result["paging"]["total"]
        if expected is None:
            expected = total
        if total != expected:
            raise ValueError("Issue count changed during pagination")
        batch = result["issues"]
        issues.extend(batch)
        if len(issues) >= expected:
            break
        if not batch:
            raise ValueError("SonarCloud returned an incomplete inventory")
        page += 1
    if len(issues) != expected or len({issue["key"] for issue in issues}) != expected:
        raise ValueError("SonarCloud inventory contains missing or duplicate issues")
    return issues


def main():
    project = os.environ["SONAR_PROJECT"] or os.environ["GH_REPO"].replace("/", "_")
    branch = os.environ["SONAR_BRANCH"]
    before = latest_analysis(project, branch)
    issues = inventory(project, branch)
    after = latest_analysis(project, branch)
    if before["key"] != after["key"]:
        raise ValueError("SonarCloud analysis changed during inventory retrieval")
    revision = before.get("revision")
    report = {
        "project": project, "branch": branch, "revision": revision,
        "analysis": before, "total": len(issues), "issues": issues
    }
    destination = Path(os.environ["RUNNER_TEMP"]) / "sonarcloud-history.json"
    destination.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print("Historical inventory: " + json.dumps({
        "project": project, "branch": branch, "revision": revision,
        "analysis": before["key"], "total": len(issues)
    }))
    for issue in issues:
        print("Historical issue: " + json.dumps(issue, ensure_ascii=True))
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        print("historical-inventory=" + str(destination), file=output)
        print("history-ready=true", file=output)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        print("::warning::Historical SonarCloud inventory unavailable: "
              + str(error).replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A"))
        raise SystemExit(1)
