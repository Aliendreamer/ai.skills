#!/usr/bin/env python3
"""Look up the current OWASP lists in OWASP's own repositories.

Usage: owasp_lists.py {web,api,ai}... --out DIR

Prints edition, source and items, and saves each item's text as DIR/<list>/<id>.md. Exits with 1 and saves nothing for
a list whose current edition can't be established.
"""
import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

LISTS = {
    "web": "OWASP/Top10",
    "api": "OWASP/API-Security",
    "ai": "GenAI-Security-Project/GenAI-LLM-Top10",
}
RELEASED = re.compile(r"\breleased\b|\bcurrent (release|version|edition)\b|\blatest (release|version|edition)\b", re.I)
NOT_RELEASED = re.compile(r"draft|candidate|\brc\d*\b|preview|supersede|historic|previous|archive", re.I)
SKIPPED_FOLDER = re.compile(r"^((?!en$)[a-z]{2}([-_][A-Za-z]{2,4})?|working|drafts?|archives?)$")
ITEM_FILE = re.compile(r"^(0x)?(a|api|llm)[0-9a-f]{1,2}[-_].*\.md$", re.I)
ITEM_HEADING = re.compile(r"^#+\s*((?:API|LLM|A)(\d{1,2})):(\d{4})\s*[-–—:]?\s*([^\n!{]+)", re.M)


class LookupFailed(Exception):
    """The current edition could not be established."""


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "owasp-list-lookup"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read().decode("utf-8")


def choose_edition(years, readme):
    """Return (year, why). The README decides, because a folder can exist while its edition is still a draft."""
    released = {
        year
        for line in readme.splitlines()
        if RELEASED.search(line) and not NOT_RELEASED.search(line)
        for year in years
        if re.search(rf"\b{year}\b", line)
    }
    newest = max(years)
    if not released:
        for line in readme.splitlines():
            if newest in line and NOT_RELEASED.search(line):
                raise LookupFailed(f"the README names no current release, and {newest} may not be one: {line.strip()}")
        return newest, "newest edition folder; the README does not name a current release"
    year = max(released)
    why = "the README names it as released"
    return year, why if year == newest else f"{why}; the newer folder {newest} is not a release yet"


def find_list(key, fetch=fetch):
    repo = LISTS[key]
    raw = f"https://raw.githubusercontent.com/{repo}/HEAD"
    try:
        tree = json.loads(fetch(f"https://api.github.com/repos/{repo}/git/trees/HEAD?recursive=1"))
        readme = fetch(f"{raw}/README.md")
        paths = [entry["path"] for entry in tree["tree"] if entry["type"] == "blob"]
        editions = {}
        for path in paths:
            match = re.match(r"(?:editions/)?(20\d\d)/", path)
            *folders, name = path.split("/")
            if match and ITEM_FILE.match(name) and not any(SKIPPED_FOLDER.match(f) for f in folders):
                editions.setdefault(match[1], []).append(path)
        if not editions:
            raise LookupFailed(f"no list items found in {repo}; its layout may have changed")
        # Every edition folder counts here, so that a release without readable items is noticed.
        years = {m[1] for p in paths if (m := re.match(r"(?:editions/)?(20\d\d)/", p))}
        year, basis = choose_edition(years, readme)
        items = {}
        for path in sorted(editions.get(year, [])):
            text = fetch(f"{raw}/{path}")
            heading = ITEM_HEADING.search(text)
            if heading and heading[3] == year:
                items.setdefault(int(heading[2]), {"id": heading[1], "title": heading[4].strip(), "text": text})
    except LookupFailed:
        raise
    except urllib.error.HTTPError as error:
        limited = error.code in (403, 429)
        raise LookupFailed(f"GitHub answered {error.code}" + (", probably its hourly limit" if limited else "")) from error
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise LookupFailed(f"could not read {repo}: {error!r}") from error
    if len(items) < 10 or sorted(items) != list(range(1, len(items) + 1)):
        raise LookupFailed(f"edition {year} in {repo} has items {sorted(items)}, not a complete list")
    folder = os.path.commonpath([os.path.dirname(p) for p in editions[year]])
    return {
        "key": key,
        "edition": year,
        "basis": basis,
        "source": f"https://github.com/{repo}/tree/HEAD/{folder}",
        "items": [items[n] for n in sorted(items)],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("lists", nargs="+", choices=LISTS, metavar="{web,api,ai}")
    parser.add_argument("--out", required=True, type=Path, help="folder for the item texts")
    args = parser.parse_args()
    failed = False
    for key in dict.fromkeys(args.lists):
        try:
            found = find_list(key)
        except LookupFailed as error:
            print(f"{key}: LOOKUP FAILED: {error}", file=sys.stderr)
            failed = True
            continue
        folder = args.out / key
        folder.mkdir(parents=True, exist_ok=True)
        for old in folder.glob("*.md"):
            old.unlink()
        print(f"{key}: edition {found['edition']} ({found['basis']})\n  {found['source']}")
        for item in found["items"]:
            (folder / f"{item['id']}.md").write_text(item["text"], encoding="utf-8")
            print(f"  {item['id']}  {item['title']}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
