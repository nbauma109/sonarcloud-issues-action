from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import tempfile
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


PAGE_SIZE = 500
RESULT_LIMIT = 10000


def search(parameters, page=1, size=PAGE_SIZE):
    return fetch("issues/search", {**parameters, "ps": size, "p": page})


def validate(issues, expected):
    if len(issues) != expected or len({issue["key"] for issue in issues}) != expected:
        raise ValueError("SonarCloud inventory contains missing or duplicate issues")


def paginate(parameters, expected):
    issues = []
    for page in range(1, (expected + PAGE_SIZE - 1) // PAGE_SIZE + 1):
        result = search(parameters, page)
        if result["paging"]["total"] != expected:
            raise ValueError("Issue count changed during pagination")
        issues.extend(result["issues"])
    validate(issues, expected)
    return issues


def creation_timestamp(issue):
    return int(datetime.fromisoformat(issue["creationDate"]).timestamp())


def date_parameter(timestamp):
    return datetime.fromtimestamp(timestamp, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S%z")


def rule_partitions(parameters, expected):
    result = search({**parameters, "facets": "rules"}, size=1)
    if result["paging"]["total"] != expected:
        raise ValueError("Issue count changed during rule partitioning")
    rules = next(facet["values"] for facet in result["facets"]
                 if facet["property"] == "rules")
    if sum(rule["count"] for rule in rules) != expected:
        raise ValueError("SonarCloud rule facets do not cover the oversized date window")
    issues = []
    for rule in rules:
        if rule["count"] > RESULT_LIMIT:
            raise ValueError("SonarCloud result limit exceeded for one rule at one creation timestamp")
        issues.extend(paginate({**parameters, "rules": rule["val"]}, rule["count"]))
    validate(issues, expected)
    return issues


def date_partitions(parameters, start, end, expected):
    window = {**parameters, "createdAfter": date_parameter(start),
              "createdBefore": date_parameter(end)}
    if expected <= RESULT_LIMIT:
        return paginate(window, expected)
    if end - start <= 1:
        return rule_partitions(window, expected)
    midpoint = (start + end) // 2
    left = {**window, "createdBefore": date_parameter(midpoint)}
    right = {**window, "createdAfter": date_parameter(midpoint)}
    left_count = search(left, size=1)["paging"]["total"]
    right_count = search(right, size=1)["paging"]["total"]
    if left_count + right_count != expected:
        raise ValueError("Issue count changed during date partitioning")
    issues = date_partitions(parameters, start, midpoint, left_count)
    issues.extend(date_partitions(parameters, midpoint, end, right_count))
    validate(issues, expected)
    return issues


def inventory(project, branch):
    parameters = {"componentKeys": project, "branch": branch}
    expected = search(parameters, size=1)["paging"]["total"]
    if expected <= RESULT_LIMIT:
        return paginate(parameters, expected)
    oldest = search({**parameters, "s": "CREATION_DATE", "asc": "true"}, size=1)
    newest = search({**parameters, "s": "CREATION_DATE", "asc": "false"}, size=1)
    if any(result["paging"]["total"] != expected for result in (oldest, newest)):
        raise ValueError("Issue count changed while identifying creation dates")
    start = creation_timestamp(oldest["issues"][0])
    end = creation_timestamp(newest["issues"][0]) + 1
    issues = date_partitions(parameters, start, end, expected)
    if search(parameters, size=1)["paging"]["total"] != expected:
        raise ValueError("Issue count changed during inventory retrieval")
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
    directory = Path(tempfile.mkdtemp(prefix="sonarcloud-history-", dir=os.environ["RUNNER_TEMP"]))
    destination = directory / "sonarcloud-history.json"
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
    except (ValueError, KeyError, IndexError, StopIteration, OSError, subprocess.CalledProcessError) as error:
        print("::warning::Historical SonarCloud inventory unavailable: "
              + str(error).replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A"))
        raise SystemExit(1)
