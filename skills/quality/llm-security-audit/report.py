#!/usr/bin/env python3
"""Check the findings of an audit and turn them into the report.

  report.py findings.json --scan scan.json --repo REPO [--out report.md]

Findings without evidence are refused. A PASS needs the file and line of code that enforces it: not a comment, a document
or a prompt. A FLAG needs a place, a fix and what should be refused. Everything else needs a reason. What a cited line
really does is for the reader to judge. Exit code: 2 if the findings are refused or can't be read, else 0.

findings.json: {"cleared": [{"path", "reason"}], "notes": ["text"], "results": [{"check", "protection", "result",
"places": [{"path", "line"}], "reason", "prompt_only", "fix", "refuse"}]}. A cleared path may be a glob: `*` stays in its
folder, `**` does not.
"""
import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))  # python -I leaves it out
sys.dont_write_bytecode = True  # before the imports below, so nothing is left next to the script

import files  # noqa: E402
from rules import mask, without_comments  # noqa: E402

PROTECTIONS = {
    "tool-limits": ("allowlist", "arguments"),
    "caller-identity": ("caller-rights",),
    "secret-exposure": ("source", "prompt", "tool-reach"),
    "code-isolation": ("isolated", "no-secrets", "network"),
    "data-masking": ("before-call", "before-log"),
    "output-handling": ("validated", "not-executed"),
    "tool-supply": ("pinned", "approved"),
    "run-limits": ("steps", "tokens", "spend", "stop"),
    "safe-writes": ("dry-run", "once", "approval"),
    "audit-trail": ("tool-log", "saved-cases"),
}
WORST_FIRST = ("FLAG", "UNVERIFIED", "PASS", "N/A")
# A FAIL of the scanner must be a FLAG here. With several protections, at least one of them must be.
CONTRADICTS = {
    "provider-key": ("secret-exposure/source",),
    "env-tracked": ("secret-exposure/source",),
    "mcp-unpinned": ("tool-supply/pinned",),
    "sandbox-off": ("code-isolation/isolated", "safe-writes/approval"),
}
# These apply as soon as the scan lists a tool or a model call. `N/A` then has to say why each of those is none.
APPLIES = {
    "tool": ("tool-limits/allowlist", "tool-limits/arguments", "audit-trail/tool-log"),
    "model-call": ("data-masking/before-call", "run-limits/spend"),
}
DOCUMENTS = (".md", ".mdx", ".rst", ".adoc", ".txt")
PACKAGE_LIST = re.compile(r"(?:requirements|constraints)[^/]*\.txt$")


def filled(value):
    return isinstance(value, str) and bool(value.strip())


def name_of(entry):
    return f"{entry.get('check')}/{entry.get('protection')}"


class Repo:
    """What can be cited: the files git tracks, and the untracked ones that the scan named."""

    def __init__(self, folder, scan):
        self.root = Path(folder).resolve()
        self.known = {*files.git(folder, "ls-files", "-z"), *scan["untracked"]}
        self.whole_files = {found["path"] for found in scan["findings"] if found["line"] == 0}
        self.prompts = {(found["path"], found["line"]) for found in scan["findings"] if found["kind"] == "prompt"}
        self.lines = {}

    def text(self, path):
        """(lines, lines without comments) of a file."""
        if path not in self.lines:
            file = files.classify(path) or files.File(path, "config", None)
            text = files.read(self.root, file)
            self.lines[path] = text.split("\n"), without_comments(file, text).split("\n")
        return self.lines[path]


def shape_error(place):
    if not isinstance(place, dict) or not filled(place.get("path")) or type(place.get("line")) is not int:
        return "a place needs a path and a line"
    return None


def place_error(place, repo, name, result):
    """What is wrong with a place, or None. Line 0 stands for a whole file, if the scanner reported it that way."""
    path, line = place["path"], place["line"]
    if line == 0 and path in repo.whole_files:
        return None
    file = files.classify(path)
    if file and file.kind == "env":
        return f"{path} must not be opened, refer to it with line 0 if the scanner reported it"
    if path not in repo.known:
        return f"{path} is not a file that git tracks in the repository"
    try:
        lines, code = repo.text(path)
    except files.NotRead as error:
        return f"{path} can't be read: {error}"
    if not 1 <= line <= len(lines):
        return f"{path} has no line {line}"
    if not lines[line - 1].strip():
        return f"{path}:{line} is an empty line"
    if result != "PASS":
        return None
    if path.lower().endswith(DOCUMENTS) and not PACKAGE_LIST.search(path):
        return f"{path} is a document, it enforces nothing"
    if not code[line - 1].strip():
        return f"{path}:{line} is a comment, it enforces nothing"
    if (path, line) in repo.prompts and name != "secret-exposure/prompt":
        return f"{path}:{line} is a prompt, it enforces nothing"
    return None


def matches(path, pattern):
    """`*` and `?` stay in one folder, `**` crosses them."""
    parts = re.split(r"(\*\*/?|\*|\?)", pattern)
    known = {"**": ".*", "**/": "(?:.*/)?", "*": "[^/]*", "?": "[^/]"}
    return bool(re.fullmatch("".join(known.get(part) or re.escape(part) for part in parts), path, re.DOTALL))


def not_covered(scan):
    """(path, why) for everything the scanner could not judge."""
    return [*((path, "language without signatures") for path in scan["not_understood"]), *scan["not_read"],
            *((path, "not tracked by git yet") for path in scan["untracked"])]


def uncleared(findings, scan):
    patterns = [entry["path"] for entry in findings["cleared"] if filled(entry.get("path")) and filled(entry.get("reason"))]
    return [(path, why) for path, why in not_covered(scan) if not any(matches(path, pattern) for pattern in patterns)]


def entry_errors(entry, repo, not_cleared, scan):
    name, result, places = name_of(entry), entry.get("result"), entry.get("places") or []
    if result not in WORST_FIRST:
        yield f"unknown result {result!r}, use one of {', '.join(WORST_FIRST)}"
        return
    if not isinstance(places, list) or any(shape_error(place) for place in places):
        yield "places must be a list, and a place needs a path and a line"
        return
    if result in ("PASS", "FLAG"):
        if not places:
            yield f"{result} needs at least one place"
        yield from filter(None, (place_error(place, repo, name, result) for place in places))
    if result == "PASS" and entry.get("prompt_only"):
        yield "a limit that is only in a prompt can't pass"
    if result == "FLAG":
        for field in ("reason", "fix", "refuse"):
            if not filled(entry.get(field)):
                yield f"FLAG needs {field!r}"
    if result in ("UNVERIFIED", "N/A") and not filled(entry.get("reason")):
        yield f"{result} needs a reason"
    if result in ("PASS", "N/A") and not_cleared:
        yield f"{result} is not possible while nobody has read or cleared {', '.join(path for path, _ in not_cleared[:5])}"
    if result == "N/A":
        cited = {(place["path"], place["line"]) for place in places}
        for kind, names in APPLIES.items():
            listed = [f for f in scan["findings"] if f["kind"] == kind and (f["path"], f["line"]) not in cited]
            if name in names and listed:
                yield (f"the scan lists {'tools' if kind == 'tool' else 'model calls'}, such as {spot(listed[0])}. N/A must "
                       "refer to each of them and say why it is none")


def validate(findings, scan, repo):
    """Everything that is wrong with the findings. An empty list means they can be reported."""
    if not isinstance(findings, dict) or not isinstance(findings.get("results"), list):
        return ["findings need a list called 'results'"]
    cleared = findings.setdefault("cleared", [])
    if not isinstance(cleared, list) or not all(isinstance(entry, dict) for entry in [*cleared, *findings["results"]]):
        return ["every entry of 'cleared' and 'results' must be an object"]
    notes = findings.get("notes", [])
    if not isinstance(notes, list) or not all(filled(note) for note in notes):
        return ["'notes' must be a list of texts"]
    errors = [f"cleared {entry.get('path')}: a path and a reason are needed" for entry in cleared
              if not filled(entry.get("path")) or not filled(entry.get("reason"))]
    known = [f"{check}/{protection}" for check, protections in PROTECTIONS.items() for protection in protections]
    not_cleared, results, repo = uncleared(findings, scan), {}, Repo(repo, scan)
    for entry in findings["results"]:
        name = name_of(entry)
        if name not in known:
            errors.append(f"{name}: unknown protection")
            continue
        if name in results:
            errors.append(f"{name}: listed twice")
        results[name] = entry.get("result")
        errors += [f"{name}: {error}" for error in entry_errors(entry, repo, not_cleared, scan)]
    errors += [f"{name}: missing" for name in known if name not in results]
    for found in scan["findings"]:
        names = CONTRADICTS.get(found["rule"], ())
        if found["level"] == "FAIL" and not found["accepted"] and names and "FLAG" not in map(results.get, names):
            errors.append(f"{' or '.join(names)}: must be FLAG, the scanner found {found['rule']} in {found['path']}. If that "
                          "is wrong, scan again with --accept and the reason")
    return errors


def roll_up(results):
    """The result of each check: the worst of its protections, leaving out what doesn't apply."""
    return {
        check: min((entry["result"] for entry in results if entry["check"] == check), key=WORST_FIRST.index)
        for check in PROTECTIONS
    }


def printable(value):
    text = mask(" ".join(str(value).split()))
    text = "".join(c if c.isprintable() else c.encode("unicode_escape", "surrogatepass").decode() for c in text)
    return text.replace("|", "\\|")


def spot(place):
    return f"{place['path']}:{place['line']}" if place["line"] else place["path"]


def where(entry):
    return ", ".join(spot(place) for place in entry.get("places") or [])


def not_traced(findings, scan):
    traced = {(place["path"], place["line"]) for entry in findings["results"] for place in entry.get("places") or []}
    return [f for f in scan["findings"] if f["kind"] in ("model-call", "tool") and (f["path"], f["line"]) not in traced]


def render(findings, scan):
    results = findings["results"]
    lines = ["# LLM security audit", ""]
    if not any(found["kind"] in ("model-call", "tool") for found in scan["findings"]):
        lines += ["**The scanner found no model call and no tool.** Is this the right folder? Nothing below is a pass by itself.", ""]
    lines += ["| Check | Result | Protections |", "| --- | --- | --- |"]
    for check, result in roll_up(results).items():
        parts = [f"{e['protection']} {e['result']}" for e in results if e["check"] == check]
        lines.append(f"| {check} | {result} | {', '.join(parts)} |")
    for word, title in (("FLAG", "Flags"), ("UNVERIFIED", "Unverified"), ("PASS", "Passed"), ("N/A", "Does not apply")):
        entries = [e for e in results if e["result"] == word]
        if not entries:
            continue
        lines += ["", f"## {title}", ""]
        for entry in entries:
            head = f"- **{name_of(entry)}**" + (" (prompt only)" if entry.get("prompt_only") else "")
            text = ". ".join(printable(part).rstrip(".") for part in (where(entry), entry.get("reason")) if part)
            lines.append(f"{head}: {text}")
            if word == "FLAG":
                lines += [f"  - Fix: {printable(entry['fix'])}", f"  - Must be refused: {printable(entry['refuse'])}"]
    failed = [f"{f['rule']}: {spot(f)}  {f['text']}" for f in scan["findings"] if f["level"] == "FAIL" and not f["accepted"]]
    skipped = [f"{spot(f)}  {f['text']}" for f in not_traced(findings, scan)]
    notes = findings.get("notes") or []
    accepted = [f"{f['rule']} in {f['path']}: {f['accepted']}" for f in scan["findings"] if f["accepted"]]
    covered = []
    for entry in findings["cleared"]:
        paths = [path for path, _ in not_covered(scan) if matches(path, entry["path"])]
        covered.append(f"{entry['path']}: {entry['reason']}. Covers {', '.join(paths) or 'nothing the scan lists'}")
    unread = [f"{path}: {why}" for path, why in uncleared(findings, scan)]
    for title, entries in (("Failures of the scanner", failed), ("Also noticed", notes),
                           ("Not traced: model calls and tools no result refers to", skipped),
                           ("Accepted failures", accepted), ("Cleared by hand", covered), ("Not read", unread)):
        if entries:
            lines += ["", f"## {title}", "", *(f"- {printable(entry)}" for entry in entries)]
    lines += ["", "This audit read the code only. A pass is not proof of security.", ""]
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("findings", help="the findings, as JSON")
    parser.add_argument("--scan", required=True, help="the JSON file scan.py wrote")
    parser.add_argument("--repo", required=True, help="the audited repository, as given to scan.py")
    parser.add_argument("--out", metavar="FILE", help="write the report here instead of printing it")
    args = parser.parse_args(argv)
    try:
        findings, scan = (json.loads(Path(name).read_text(encoding="utf-8")) for name in (args.findings, args.scan))
        if not isinstance(scan, dict) or not {"findings", "not_understood", "not_read", "untracked"} <= scan.keys():
            raise ValueError(f"{args.scan} was not written by scan.py")
        errors = validate(findings, scan, args.repo)
    except (OSError, ValueError, files.CannotAudit) as error:
        print(f"can't read the input: {printable(error)}", file=sys.stderr)
        return 2
    if errors:
        print("The findings are refused:", *(f"  {printable(error)}" for error in errors), sep="\n", file=sys.stderr)
        return 2
    if skipped := not_traced(findings, scan):
        one = len(skipped) == 1
        print(f"{len(skipped)} model call{'' if one else 's'} or tool{'' if one else 's'} {'is' if one else 'are'} not traced: "
              f"{', '.join(printable(spot(place)) for place in skipped[:10])}", file=sys.stderr)
    text = render(findings, scan)
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out).write_text(text, encoding="utf-8")
    else:
        print(text)
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
