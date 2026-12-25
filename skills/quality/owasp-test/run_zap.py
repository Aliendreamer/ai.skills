#!/usr/bin/env python3
"""Run OWASP ZAP's active scan against the target, beside the bundled checks, and turn its alerts into results.

  run_zap.py TARGET.json --credentials FILE.json --minutes N --out DIR [--allow-host HOST]

ZAP runs in Docker, logged in as test user A, with its scope limited to the target and the logout route excluded. The
plan file holds the login, so it is deleted when the scan ends. Without Docker the scan is reported NOT COVERED, never
as a pass. The plan is written as JSON, which ZAP's YAML parser reads.
"""
import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import client as client_lib  # noqa: E402
from checks import Result  # noqa: E402

IMAGE = "ghcr.io/zaproxy/zaproxy:stable"  # the official stable image, so ZAP's rules stay current
RISK_RESULT = {3: "FAIL", 2: "FAIL", 1: "PARTIAL", 0: "READ"}
CUT_SHORT = re.compile(r"reached the maximum|maximum duration|time limit", re.I)


def build_plan(target, credentials, minutes, report_name="report.json"):
    """The ZAP automation plan as a dict (serialised to JSON, which ZAP reads as YAML)."""
    bases = []
    for key in ("web", "api"):
        if target.get(key) and target[key] not in bases:
            bases.append(target[key].rstrip("/"))
    base = bases[0]
    context = {
        "name": "target",
        "urls": bases,
        # The boundary keeps port 80 from matching 8080, and host.test from matching host.test.evil.
        "includePaths": [re.escape(b) + r"(?:[/?#].*)?" for b in bases],
        "excludePaths": [],
        "sessionManagement": {"method": "cookie"},
    }
    logout = target.get("logout")
    if logout:
        path = logout["path"] if isinstance(logout, dict) else logout
        context["excludePaths"].append(re.escape(base + path) + ".*")
    user = credentials.get("a", {})
    authenticated = "user" in user and "password" in user and target.get("login")
    if authenticated:
        login = target["login"]
        fields = login.get("body", {})
        form = login.get("format") == "form"
        if form:
            body = "&".join(f"{urllib.parse.quote_plus(str(k))}={urllib.parse.quote_plus(str(v), safe='{}')}"
                            for k, v in fields.items())
        else:
            body = json.dumps(fields)
        body = body.replace("{user}", "{%username%}").replace("{password}", "{%password%}")
        context["authentication"] = {
            "method": "form" if form else "json",
            "parameters": {"loginRequestUrl": base + login["path"], "loginRequestBody": body},
            "verification": {
                "method": "poll",
                "pollUrl": base + (target.get("me") or "/"),
                "pollFrequency": 60,
                "pollUnits": "requests",
                "loggedInRegex": re.escape(user["user"]),
            },
        }
        context["users"] = [{"name": "a", "credentials": {"username": user["user"], "password": user["password"]}}]
    scan_user = {"user": "a"} if authenticated else {}
    jobs = [{"type": "passiveScan-config", "parameters": {"scanOnlyInScope": True}}]
    if target.get("openapi"):
        api = target["openapi"]
        where = {"apiUrl": api} if re.match(r"https?://", str(api)) else {"apiFile": api}
        jobs.append({"type": "openapi", "parameters": {**where, "context": "target", "targetUrl": base, **scan_user}})
    jobs += [
        {"type": "spider", "parameters": {"context": "target", "maxDuration": max(1, minutes // 2), **scan_user}},
        {"type": "passiveScan-wait", "parameters": {"maxDuration": 3}},
        {"type": "activeScan", "parameters": {"context": "target", "maxScanDurationInMins": minutes, **scan_user}},
        {
            "type": "report",
            "parameters": {
                "template": "traditional-json",
                "reportDir": "/zap/wrk",
                "reportFile": report_name,
                "reportTitle": "owasp-test",
            },
        },
    ]
    return {"env": {"contexts": [context], "parameters": {"failOnError": False, "progressToStdout": True}}, "jobs": jobs}


def parse_report(report, stdout="", authenticated=True):
    """Turn a ZAP JSON report into a coverage Result followed by one Result per alert."""
    sites = report.get("site", []) if isinstance(report, dict) else []
    alerts = []
    for site in sites:
        for alert in site.get("alerts", []):
            risk = int(alert.get("riskcode", 0))
            instances = alert.get("instances", [])
            evidence = [
                " ".join(filter(None, (i.get("method", "GET"), i.get("uri", ""), i.get("param", ""), i.get("evidence", ""))))
                for i in instances[:3]
            ]
            name = alert.get("name") or alert.get("alert") or "alert"
            alerts.append(Result(f"zap:{name}", RISK_RESULT[risk], alert.get("riskdesc", ""), evidence))
    reached = {i.get("uri") for s in sites for a in s.get("alerts", []) for i in a.get("instances", [])}
    if not sites or (authenticated and not reached):
        coverage = Result("zap", "NOT COVERED", "ZAP reached nothing — login or connectivity likely failed")
    elif CUT_SHORT.search(stdout):
        coverage = Result("zap", "PARTIAL", "the active scan hit its time limit before finishing the site")
    else:
        high = sum(r.result == "FAIL" for r in alerts)
        coverage = Result("zap", "READ", f"ZAP finished: {len(alerts)} alerts ({high} high/medium) over {len(reached)} URLs")
    return [coverage, *alerts]


def default_runner(cmd):
    done = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=36000)
    return done.returncode, done.stdout


def free_port():
    """A port free on this host now. ZAP shares the host network, so its proxy must not clash with a running service."""
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def scan(target_path, credentials_path, minutes, out_dir, allow_hosts=(), docker="docker", runner=default_runner, stream=sys.stdout):
    target = client_lib.load_target(target_path)
    credentials = client_lib.load_credentials(credentials_path)
    for key in ("web", "api"):
        if target.get(key):
            host = urllib.parse.urlsplit(target[key]).hostname
            if not client_lib.is_loopback(host) and host not in allow_hosts:
                raise client_lib.Refused(f"{host} is not this machine; pass --allow-host {host} if you may test it")
    authenticated = "password" in credentials.get("a", {}) and target.get("login")
    masker = client_lib.Client(target, credentials, allow_hosts=list(allow_hosts), max_requests=1).mask
    out = Path(out_dir).resolve()
    out.mkdir(parents=True, exist_ok=True)
    # The plan carries the login and the raw report can capture it, so both live only in an owner-only temp directory
    # (mkdtemp is 0700), never in the user's out dir — only a masked findings file is left there. To keep that 0700
    # directory private AND usable by the container (whose default zap user has a fixed uid that rarely matches the
    # host), the container is run as the invoking user, with ZAP's home pointed at the mounted dir so an arbitrary uid
    # still has somewhere writable. Where there is no POSIX uid (e.g. Windows), fall back to a traversable-not-listable
    # parent so the container's own user can still reach the work dir.
    private = Path(tempfile.mkdtemp(prefix="owasp-zap-"))
    work = private / "wrk"
    work.mkdir()
    plan_file = work / "plan.json"
    report_file = work / "report.json"
    user_args, run_as_us = [], hasattr(os, "getuid")
    if run_as_us:
        user_args = ["--user", f"{os.getuid()}:{os.getgid()}"]
        work.chmod(0o700)
    else:
        private.chmod(0o711)  # others may traverse to the unguessable work dir but not list the parent
        work.chmod(0o777)
    plan_file.write_text(json.dumps(build_plan(target, credentials, minutes), indent=2), encoding="utf-8")
    plan_file.chmod(0o600 if run_as_us else 0o644)
    cmd = [docker, "run", "--rm", "--network", "host", *user_args, "-v", f"{work}:/zap/wrk:rw", IMAGE,
           "zap.sh", "-cmd", "-dir", "/zap/wrk", "-host", "127.0.0.1", "-port", str(free_port()),
           "-autorun", "/zap/wrk/plan.json"]
    hosts = ", ".join(dict.fromkeys(target[k] for k in ("web", "api") if target.get(k)))
    who = "logged in as user A" if authenticated else "without a login"
    print(f"ZAP plan: scan {hosts} {who}, up to {minutes} min of active scanning. The number of requests is not "
          "limited, and it can change or delete data.", file=stream, flush=True)
    try:
        code, stdout = runner(cmd)
        if not report_file.exists():
            tail = "\n      ".join(stdout.strip().splitlines()[-5:])
            return [Result("zap", "NOT COVERED", f"ZAP wrote no report (exit {code})", [masker(tail)] if tail else [])]
        report = json.loads(report_file.read_text(encoding="utf-8"))
        results = parse_report(report, stdout, authenticated=bool(authenticated))
        for result in results:
            result.detail = masker(result.detail)
            result.evidence = [masker(line) for line in result.evidence]
        findings = [{"check": r.check, "result": r.result, "detail": r.detail, "evidence": r.evidence} for r in results]
        (out / "zap-findings.json").write_text(json.dumps(findings, indent=2), encoding="utf-8")
        return results
    except FileNotFoundError:
        return [Result("zap", "NOT COVERED", f"Docker not found ({docker}); install Docker to run the ZAP scan")]
    except (subprocess.TimeoutExpired, OSError) as error:
        return [Result("zap", "NOT COVERED", f"ZAP did not run: {masker(str(error))}")]
    finally:
        shutil.rmtree(private, ignore_errors=True)  # removes the plan and the raw report, which hold the login


def main(argv=None, stream=sys.stdout):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("target")
    parser.add_argument("--credentials", required=True)
    parser.add_argument("--minutes", type=int, default=10)
    parser.add_argument("--out", required=True)
    parser.add_argument("--allow-host", action="append", default=[], metavar="HOST")
    args = parser.parse_args(argv)
    try:
        results = scan(args.target, args.credentials, args.minutes, args.out, allow_hosts=args.allow_host, stream=stream)
    except client_lib.Refused as error:
        print(f"cannot start: {error}", file=sys.stderr)
        return 2
    for result in results:
        print(result, file=stream)
    return 1 if any(r.result == "FAIL" for r in results) else 0


if __name__ == "__main__":
    sys.exit(main())
