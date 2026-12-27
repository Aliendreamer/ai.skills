#!/usr/bin/env python3
"""List every place where a repository calls a model or offers it tools, and fail on a few clear-cut problems.

  scan.py REPO [--json scan.json] [--exclude GLOB]... [--accept RULE:PATH=REASON]...

FAIL   a provider key in source, a tracked .env file, an MCP server without an exact version, a sandbox switched off
LEAD   a place to read: a model call, a tool, a prompt, or a risky use of what the model wrote

Accept a FAIL in a comment on its line or the line above, `llm-audit: accept RULE -- REASON`, or with --accept.
It reads tracked files only, changes nothing, sends nothing, and never opens a .env file.
Exit code: 1 if there is a FAIL; else 2 if there was nothing to audit or the repository can't be read; else 0.
"""
import argparse
import json
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))  # python -I leaves it out
sys.dont_write_bytecode = True  # before the imports below, so nothing is left next to the script

import files  # noqa: E402
from rules import CHECKS, accept, failures  # noqa: E402
from signatures import leads, risky_spots  # noqa: E402

SHOWN_PER_FILE = 20  # places of one kind in the printed list; the JSON has them all
KINDS = (("model-call", "Model calls"), ("tool", "Tools"), ("prompt", "Prompts"), ("risky", "Risky spots"),
         ("rule", "To look at"))


def printable(text):
    """Audited code must not be able to steer the terminal, so anything that doesn't print is escaped."""
    return "".join(c if c.isprintable() else c.encode("unicode_escape", "surrogatepass").decode() for c in str(text))


def parse_accept(values):
    options = {}
    for value in values:
        rule, _, rest = value.partition(":")
        path, _, reason = rest.partition("=")
        if rule not in CHECKS or not path or not reason.strip():
            raise files.CannotAudit(f"--accept needs RULE:PATH=REASON with a rule out of {', '.join(CHECKS)}: {value}")
        options[(rule, path)] = reason.strip()
    return options


def scan(repo, exclude=(), accepted=()):
    options = parse_accept(accepted)
    collected = files.collect(repo, exclude)
    not_read, findings, languages = list(collected.not_read), [], Counter()
    elsewhere, tests = {}, {}
    for file in collected.files:
        text = ""
        if file.kind != "env":
            try:
                text = files.read(repo, file)
            except files.NotRead as error:
                not_read.append((file.path, str(error)))
                continue
        if file.language:
            languages[file.language] += 1
        found = accept(failures(file, text), text, options)
        if file.kind not in ("env", "agent-config"):
            places = leads(file, text)
            if files.in_tests(file.path):
                if count := sum(place.kind in ("model-call", "tool") for place in places):
                    tests[file.path] = count
            else:
                found += places
            if not places and (spots := risky_spots(file, text)):
                elsewhere[file.path] = len(spots)
        findings += found
    return {
        "version": 1,
        "repo": str(repo),
        "read": dict(languages),
        "not_understood": [f.path for f in collected.files if f.kind == "unsupported"],
        "not_read": [list(entry) for entry in not_read],
        "untracked": collected.untracked,
        "risky_elsewhere": elsewhere,
        "in_tests": tests,
        "other": collected.other,
        "findings": [{"id": f.id, **f._asdict()} for f in findings],
    }


def exit_code(result):
    if any(f["level"] == "FAIL" and not f["accepted"] for f in result["findings"]):
        return 1
    return 0 if any(f["kind"] in ("model-call", "tool") for f in result["findings"]) else 2


def show(result, out):
    def line(text=""):
        print(text, file=out)

    def listing(title, entries):
        if entries:
            line(f"\n{title}")
            for entry in entries:
                line(f"  {printable(entry)}")

    def place(finding):
        where = f"{finding['path']}:{finding['line']}" if finding["line"] else finding["path"]
        return f"{where}  {finding['text']}"

    findings = result["findings"]
    fails = [f for f in findings if f["level"] == "FAIL"]
    listing("FAIL", [f"{f['rule']}  {place(f)}" for f in fails if not f["accepted"]])
    listing("ACCEPTED", [f"{f['rule']}  {place(f)}  -- {f['accepted']}" for f in fails if f["accepted"]])
    for kind, title in KINDS:
        shown, seen = [], Counter()
        for f in (f for f in findings if f["level"] == "LEAD" and f["kind"] == kind):
            seen[f["path"]] += 1
            if seen[f["path"]] <= SHOWN_PER_FILE:
                shown.append(place(f))
        shown += [f"{path}  {count - SHOWN_PER_FILE} more" for path, count in seen.items() if count > SHOWN_PER_FILE]
        listing(f"LEAD  {title}", shown)
    listing("Not covered: no signatures for this language, read these files yourself", result["not_understood"])
    listing("Not covered: not read", [f"{path}  ({reason})" for path, reason in result["not_read"]])
    listing("Not covered: not tracked by git yet", result["untracked"])
    listing("Model calls and tools in tests, only counted",
            [f"{path}  ({count})" for path, count in result["in_tests"].items()])
    listing("Risky spots in files without a model call or tool",
            [f"{path}  ({count})" for path, count in result["risky_elsewhere"].items()])
    if result["other"]:
        line("\nNot looked at: " + ", ".join(f"{count} {printable(kind)}" for kind, count in sorted(result["other"].items())))
    read = ", ".join(f"{count} {language}" for language, count in result["read"].items()) or "no source"
    counts = Counter(f["level"] for f in findings if not f["accepted"])
    line(f"\nRead {read} files: {counts['FAIL']} FAIL, {counts['LEAD']} LEAD")
    if not any(f["kind"] in ("model-call", "tool") for f in findings):
        line("Nothing to audit: no model call and no tool was found. That is not a pass. Is this the right folder?")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("repo", help="the repository, or a folder in it")
    parser.add_argument("--json", metavar="FILE", help="also write the result here")
    parser.add_argument("--exclude", action="append", default=[], metavar="GLOB", help="skip these files; repeatable")
    parser.add_argument("--accept", action="append", default=[], metavar="RULE:PATH=REASON", help="accept a FAIL; repeatable")
    args = parser.parse_args(argv)
    try:
        result = scan(args.repo, args.exclude, args.accept)
        if args.json:
            Path(args.json).parent.mkdir(parents=True, exist_ok=True)
            with open(args.json, "w", encoding="utf-8") as out:
                json.dump(result, out, indent=2)
    except (files.CannotAudit, OSError) as error:
        print(f"cannot audit: {printable(error)}", file=sys.stderr)
        return 2
    show(result, sys.stdout)
    return exit_code(result)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())
