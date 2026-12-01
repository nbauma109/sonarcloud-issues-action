from datetime import datetime
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts import history


class HistoryTest(unittest.TestCase):
    def setUp(self):
        self.issues = [
            {"key": str(index), "creationDate": date, "rule": rule}
            for index, (date, rule) in enumerate(
                [("2026-01-01T00:00:00+0000", "java:S1")] * 6000
                + [("2026-01-02T00:00:00+0000", "java:S2")] * 6000
            )
        ]

    def search(self, endpoint, parameters):
        self.assertEqual("issues/search", endpoint)
        issues = self.issues
        if "createdAfter" in parameters:
            start = datetime.fromisoformat(parameters["createdAfter"])
            issues = [issue for issue in issues
                      if datetime.fromisoformat(issue["creationDate"]) >= start]
        if "createdBefore" in parameters:
            end = datetime.fromisoformat(parameters["createdBefore"])
            issues = [issue for issue in issues
                      if datetime.fromisoformat(issue["creationDate"]) < end]
        if "rules" in parameters:
            issues = [issue for issue in issues if issue["rule"] == parameters["rules"]]
        if parameters.get("s") == "CREATION_DATE":
            issues = sorted(issues, key=lambda issue: issue["creationDate"],
                            reverse=parameters["asc"] == "false")
        size = parameters["ps"]
        offset = (parameters["p"] - 1) * size
        self.assertLess(offset, history.RESULT_LIMIT)
        result = {"paging": {"total": len(issues)}, "issues": issues[offset:offset + size]}
        if parameters.get("facets") == "rules":
            result["facets"] = [{"property": "rules", "values": [
                {"val": rule, "count": sum(issue["rule"] == rule for issue in issues)}
                for rule in sorted({issue["rule"] for issue in issues})
            ]}]
        return result

    def test_inventory_beyond_result_limit(self):
        with patch.object(history, "fetch", side_effect=self.search):
            self.assertEqual(self.issues, history.inventory("owner_project", "master"))

    def test_same_timestamp_partitioned_by_rule(self):
        for issue in self.issues:
            issue["creationDate"] = "2026-01-01T00:00:00+0000"
        with patch.object(history, "fetch", side_effect=self.search):
            self.assertEqual(self.issues, history.inventory("owner_project", "master"))

    def test_unsplittable_partition_fails_explicitly(self):
        for issue in self.issues:
            issue.update(creationDate="2026-01-01T00:00:00+0000", rule="java:S1")
        with patch.object(history, "fetch", side_effect=self.search):
            with self.assertRaisesRegex(ValueError, "one rule at one creation timestamp"):
                history.inventory("owner_project", "master")

    def test_duplicate_inventory_rejected(self):
        self.issues = [{"key": "duplicate"}, {"key": "duplicate"}]
        with patch.object(history, "fetch", side_effect=self.search):
            with self.assertRaisesRegex(ValueError, "missing or duplicate"):
                history.inventory("owner_project", "master")

    def test_repeated_invocations_keep_distinct_files(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "output"
            environment = {
                "SONAR_PROJECT": "owner_project", "GH_REPO": "owner/project",
                "SONAR_BRANCH": "master", "RUNNER_TEMP": directory,
                "GITHUB_OUTPUT": str(output)
            }
            with patch.dict(os.environ, environment), patch.object(
                    history, "latest_analysis", return_value={"key": "analysis"}), patch.object(
                    history, "inventory", side_effect=[[{"key": "first"}], [{"key": "second"}]]):
                history.main()
                history.main()
            paths = [Path(line.split("=", 1)[1]) for line in output.read_text().splitlines()
                     if line.startswith("historical-inventory=")]
            self.assertEqual(2, len(set(paths)))
            self.assertEqual(["first", "second"], [
                json.loads(path.read_text())["issues"][0]["key"] for path in paths
            ])


if __name__ == "__main__":
    unittest.main()
