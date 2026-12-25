#!/usr/bin/env python3
"""Run the owasp-test checks against a target and print each result as it finishes.

  run_checks.py TARGET.json --credentials FILE.json [--group web,api,chat] [--only names] [--allow-host HOST]
                [--max-requests N] [--plan] [--out report.json]

TARGET.json describes the app (addresses, login, routes, chat); the credentials file holds two test users and stays
outside any repo. Exit code: 1 if any check FAILed, 2 if the run could not start, else 0.
"""
import argparse
import json
import sys

import app_checks  # noqa: F401  (registers the web/API checks)
import chat_checks  # noqa: F401  (registers the chat checks)
import checks
import client as client_lib

GROUPS = {"web", "api", "chat"}


def parse(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("target", help="the target JSON file")
    parser.add_argument("--credentials", required=True, help="the two-user credentials file, outside the repo")
    parser.add_argument("--group", default="web,api,chat", help="comma-separated: web, api, chat")
    parser.add_argument("--only", help="comma-separated check names to run")
    parser.add_argument("--allow-host", action="append", default=[], metavar="HOST",
                        help="a non-local host you are allowed to test; repeat for several")
    parser.add_argument("--max-requests", type=int, default=1000)
    parser.add_argument("--plan", action="store_true", help="print the planned requests and send nothing")
    parser.add_argument("--out", help="write the results as JSON here")
    return parser.parse_args(argv)


def main(argv=None, stream=sys.stdout):
    args = parse(argv)
    groups = [g.strip() for g in args.group.split(",") if g.strip()]
    if unknown := set(groups) - GROUPS:
        print(f"unknown group(s): {', '.join(sorted(unknown))}", file=sys.stderr)
        return 2
    only = [name.strip() for name in args.only.split(",")] if args.only else None
    names = checks.select(groups, only)
    if not names:
        print("no checks match that group/only selection", file=sys.stderr)
        return 2
    if args.plan:
        total = 0
        for name, count in checks.plan(names):
            print(f"  up to {count:>4}  {name}", file=stream)
            total += count
        print(f"  up to {total} requests in all (cap {args.max_requests})", file=stream)
        return 0
    try:
        target = client_lib.load_target(args.target)
        credentials = client_lib.load_credentials(args.credentials)
        client = client_lib.Client(target, credentials, allow_hosts=args.allow_host, max_requests=args.max_requests)
    except client_lib.Refused as error:
        print(f"cannot start: {error}", file=sys.stderr)
        return 2
    ctx = checks.Context(client)
    results = []
    for result in checks.run_all(ctx, names):
        print(result, file=stream)
        stream.flush()
        results.append(result)
    tally = {word: sum(r.result == word for r in results) for word in checks.RESULTS}
    print("  ".join(f"{word}: {count}" for word, count in tally.items() if count), file=stream)
    if args.out:
        payload = [
            {"check": r.check, "result": r.result, "detail": r.detail, "evidence": r.evidence} for r in results
        ]
        with open(args.out, "w", encoding="utf-8") as handle:
            json.dump(payload, handle, indent=2)
    return 1 if tally["FAIL"] else 0


if __name__ == "__main__":
    sys.exit(main())
