from collections import defaultdict, deque
from pathlib import Path
import re
import sys
from urllib.parse import parse_qs, urlsplit


HEADER = "| Location | Level | Finding |"
STATUS_HEADER = "| Status | Location | Level | Finding |"
NO_ANNOTATIONS = "No annotations reported."
REPORTED = "❌"
RESOLVED = "✅"


def table(lines):
    for index, line in enumerate(lines):
        if line in (HEADER, STATUS_HEADER):
            end = index + 2
            while end < len(lines) and lines[end].startswith("| "):
                end += 1
            return index, end
    return None


def rows(lines, bounds):
    if bounds is None:
        return []
    start, end = bounds
    has_status = lines[start] == STATUS_HEADER
    result = []
    for line in lines[start + 2:end]:
        cells = line[2:-2].split(" | ", 3 if has_status else 2)
        result.append(tuple(cells[1:] if has_status else cells))
    return result


def issue_key(finding):
    link = re.search(r"\[Issue\]\(<(https://sonarcloud\.io/[^>]+)>\)", finding)
    if link:
        query = parse_qs(urlsplit(link.group(1)).query)
        for parameter in ("open", "issues", "issue"):
            values = query.get(parameter, [])
            if len(values) == 1 and "," not in values[0]:
                return values[0]
    return None


def identity(row):
    location, _, finding = row
    key = issue_key(finding)
    if key:
        return ("issue", key)
    location = re.sub(r"/blob/[0-9a-fA-F]{40}/", "/blob/", location, count=1)
    return ("annotation", location, finding)


def merge(previous, current):
    positions = defaultdict(deque)
    remaining = dict(enumerate(current))
    for index, row in remaining.items():
        positions[identity(row)].append(index)
    for row in previous:
        matches = positions[identity(row)]
        if matches:
            yield REPORTED, remaining.pop(matches.popleft())
        else:
            yield RESOLVED, row
    for row in remaining.values():
        yield REPORTED, row


def update_report(report, previous_comment):
    lines = report.rstrip("\n").split("\n")
    previous_lines = previous_comment.split("\n")
    bounds = table(lines)
    current = rows(lines, bounds)
    previous = rows(previous_lines, table(previous_lines))
    if not current and not previous:
        return report
    if bounds is None:
        start = lines.index(NO_ANNOTATIONS)
        bounds = start, start + 1
    start, end = bounds
    updated = [STATUS_HEADER, "| --- | --- | --- | --- |"]
    updated.extend("| " + " | ".join((status, *row)) + " |"
                   for status, row in merge(previous, current))
    updated.extend(["", f"{REPORTED} Reported · {RESOLVED} No longer reported"])
    return "\n".join(lines[:start] + updated + lines[end:]) + "\n"


if __name__ == "__main__":
    report = Path(sys.argv[1]).read_text(encoding="utf-8")
    previous = Path(sys.argv[2]).read_text(encoding="utf-8")
    sys.stdout.write(update_report(report, previous))
