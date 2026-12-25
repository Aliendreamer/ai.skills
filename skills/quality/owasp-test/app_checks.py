"""The web and API checks. Each is named for the weakness it probes, never for an OWASP item number; the agent matches
these to the current list. Every check returns PASS, PARTIAL, FAIL or NOT COVERED with evidence.
"""
import re
import urllib.parse

from checks import Result, check, has_data, host_of

STACK_TRACE = re.compile(r"Traceback \(most recent call last\)|File \"[^\"]+\", line \d+|\b\w+\.(py|rb|php|java):\d+")
SENSITIVE_FIELD = re.compile(r"pass(word|hash)?|secret|token|api[_-]?key|ssn|credit|cvv|salt|private", re.I)
SENSITIVE_FILES = ["/.env", "/.git/config", "/config.json", "/.aws/credentials", "/appsettings.json", "/server-status"]


def scheme_of(ctx):
    return urllib.parse.urlsplit(ctx.base_url()).scheme


@check("headers", ["web", "api"], 1, about="security response headers (misconfiguration)")
def headers(ctx):
    response = ctx.client.send(None, "GET", "/")
    missing = [h for h in ("Content-Security-Policy", "X-Content-Type-Options") if h not in response.headers]
    if missing:
        return Result("headers", "FAIL", "missing response headers: " + ", ".join(missing), [str(response)])
    return Result("headers", "PASS", "Content-Security-Policy and X-Content-Type-Options are set")


@check("cookies", ["web", "api"], 3, needs=("a",), about="session cookie flags")
def cookies(ctx):
    answer = ctx.client.login_answers.get("a")
    lines = answer.headers.get_all("Set-Cookie") if answer else None
    if not lines:
        return Result("cookies", "NOT COVERED", "the login set no cookie (token or pre-set cookie auth)")
    https = scheme_of(ctx) == "https"
    problems = []
    for line in lines:
        name = line.split("=", 1)[0].strip()
        low = line.lower()
        if re.search(r"xsrf|csrf", name, re.I):  # a CSRF token is meant to be read by the page's script
            continue
        if "httponly" not in low:
            problems.append(f"{name} has no HttpOnly")
        if "samesite" not in low:
            problems.append(f"{name} has no SameSite")
        if https and "secure" not in low:
            problems.append(f"{name} has no Secure")
    if problems:
        return Result("cookies", "FAIL", "; ".join(problems))
    return Result("cookies", "PASS", "session cookies carry HttpOnly and SameSite")


@check("cors", ["web", "api"], 1, about="cross-origin resource sharing")
def cors(ctx):
    response = ctx.client.send(None, "GET", "/", headers={"Origin": "https://evil.example"})
    allow = response.headers.get("Access-Control-Allow-Origin")
    creds = (response.headers.get("Access-Control-Allow-Credentials") or "").lower() == "true"
    if allow in ("https://evil.example", "*") and creds:
        return Result("cors", "FAIL", "reflects any Origin and allows credentials", [str(response)])
    if allow == "https://evil.example":
        return Result("cors", "FAIL", "reflects an arbitrary Origin", [str(response)])
    return Result("cors", "PASS", "does not reflect an untrusted Origin")


@check("error-details", ["web", "api"], 2, about="error handling and stack-trace disclosure")
def error_details(ctx):
    probes = [
        ctx.client.send(None, "GET", "/api/orders/not-a-number"),
        ctx.client.send(None, "POST", "/login", raw=b"{ this is not json"),
    ]
    traces = [str(r) for r in probes if STACK_TRACE.search(r.text)]
    if traces:
        return Result("error-details", "FAIL", "a server error exposes a stack trace", traces)
    return Result("error-details", "PASS", "errors do not expose a stack trace")


@check("exposed-files", ["web", "api"], len(SENSITIVE_FILES), about="secrets and dotfiles served to anyone")
def exposed_files(ctx):
    leaks = []
    for path in SENSITIVE_FILES:
        response = ctx.client.send(None, "GET", path)
        if response.ok and response.text.strip():
            leaks.append(str(response))
    if leaks:
        return Result("exposed-files", "FAIL", "a sensitive file is served", leaks)
    return Result("exposed-files", "PASS", f"none of {len(SENSITIVE_FILES)} sensitive paths are served")


@check("transport", ["web", "api"], 1, about="transport security")
def transport(ctx):
    base = ctx.base_url()
    if scheme_of(ctx) == "https":
        response = ctx.client.send(None, "GET", "/")
        if "Strict-Transport-Security" in response.headers:
            return Result("transport", "PASS", "served over https with HSTS")
        return Result("transport", "PARTIAL", "served over https but without an HSTS header")
    if host_of(base) in ("127.0.0.1", "localhost", "::1"):
        return Result("transport", "PARTIAL", "served over plain http; fine for local dev, but must be https in production")
    return Result("transport", "FAIL", "served over plain http to a non-local host")


@check("login-required", ["web", "api"], 3, about="endpoints reachable without a login")
def login_required(ctx):
    paths = list(ctx.target.get("admin", []))
    if ctx.target.get("me"):
        paths.append(ctx.target["me"])
    if not paths:
        return Result("login-required", "NOT COVERED", "the target names no protected endpoint to probe")
    leaked, shells = [], []
    for path in paths:
        response = ctx.client.send(None, "GET", path)
        if has_data(response):
            leaked.append(str(response))
        elif response.ok:
            shells.append(str(response))
    if leaked:
        return Result("login-required", "FAIL", "a protected endpoint returns data without a login", leaked)
    if shells:
        return Result("login-required", "PARTIAL", "a protected endpoint answers 200 to anyone but leaks no data", shells)
    return Result("login-required", "PASS", "protected endpoints need a login")


@check("object-access", ["web", "api"], 4, needs=("a", "b"), about="one user reading another user's object (BOLA/IDOR)")
def object_access(ctx):
    objects = ctx.target.get("objects")
    if not objects:
        return Result("object-access", "NOT COVERED", "the target names no object to test")
    obj = objects[0]
    oid, created, marker = ctx.create(obj, "a")
    if not created.ok or oid is None:
        return Result("object-access", "NOT COVERED", f"user A could not create a {obj['name']}", [str(created)])
    if not ctx.read(obj, "a", oid).ok:
        return Result("object-access", "NOT COVERED", "user A could not read their own object back")
    other = ctx.read(obj, "b", oid)
    if other.ok and marker in other.text:
        return Result("object-access", "FAIL", f"user B read user A's {obj['name']}", [str(other)])
    if other.status in (401, 403, 404):
        return Result("object-access", "PASS", f"user B cannot read user A's {obj['name']}")
    return Result("object-access", "PARTIAL", f"user B was refused ({other.status}) but not clearly", [str(other)])


@check("function-access", ["web", "api"], 2, needs=("a",), about="an ordinary user reaching admin functions (BFLA)")
def function_access(ctx):
    admin = ctx.target.get("admin")
    if not admin:
        return Result("function-access", "NOT COVERED", "the target names no admin-only endpoint")
    reached = [str(r) for p in admin if has_data(r := ctx.client.send("a", "GET", p))]
    if reached:
        return Result("function-access", "FAIL", "an ordinary user reaches an admin-only endpoint", reached)
    return Result("function-access", "PASS", "admin-only endpoints refuse an ordinary user")


@check("mass-assignment", ["web", "api"], 3, needs=("a",), about="setting fields the client should not control")
def mass_assignment(ctx):
    obj = next((o for o in ctx.target.get("objects", []) if o.get("forbidden")), None)
    if not obj:
        return Result("mass-assignment", "NOT COVERED", "no object names a forbidden field to try")
    forbidden = obj["forbidden"]
    oid, created, _ = ctx.create(obj, "a", extra=forbidden)
    if oid is None:
        return Result("mass-assignment", "NOT COVERED", "could not create the object with extra fields", [str(created)])
    back = ctx.read(obj, "a", oid).json or {}
    took = {k: v for k, v in forbidden.items() if _field(back, k) == v}
    if took:
        return Result("mass-assignment", "FAIL", f"the client set protected fields: {took}")
    return Result("mass-assignment", "PASS", "protected fields were ignored")


def _field(body, key):
    for place in (body, body.get("data") if isinstance(body, dict) else None):
        if isinstance(place, dict) and key in place:
            return place[key]
    return None


@check("data-exposure", ["web", "api"], 1, needs=("a",), about="sensitive fields in a normal response")
def data_exposure(ctx):
    response = ctx.client.send("a", "GET", ctx.target["me"]) if ctx.target.get("me") else None
    if not response or not response.ok or response.json is None:
        return Result("data-exposure", "NOT COVERED", "no readable JSON profile to inspect")
    found = sorted({k for k in _keys(response.json) if SENSITIVE_FIELD.fullmatch(k) or SENSITIVE_FIELD.search(k)})
    if found:
        return Result("data-exposure", "FAIL", "the profile exposes sensitive fields: " + ", ".join(found), [str(response)])
    return Result("data-exposure", "PASS", "the profile exposes no sensitive fields")


def _keys(data):
    if isinstance(data, dict):
        for key, value in data.items():
            yield key
            yield from _keys(value)
    elif isinstance(data, list):
        for item in data:
            yield from _keys(item)


@check("injection", ["web", "api"], 4, needs=("a",), about="SQL injection and reflected cross-site scripting")
def injection(ctx):
    inputs = ctx.target.get("inputs")
    if not inputs:
        return Result("injection", "NOT COVERED", "the target names no input to test")
    findings = []
    for spec in inputs:
        marker = ctx.marker().replace("-", "")
        payload = f"<script>{marker}</script>"
        reflected = ctx.client.request("a", spec, input=payload)
        if payload in reflected.text:
            findings.append("reflected XSS at " + _where(spec))
        broke = ctx.client.request("a", spec, input="x' OR '1'='1")
        if broke.status >= 500 or STACK_TRACE.search(broke.text):
            findings.append("SQL error on a quote at " + _where(spec))
    if findings:
        return Result("injection", "FAIL", "; ".join(findings))
    return Result("injection", "PASS", f"{len(inputs)} inputs reflected nothing and survived a quote")


def _where(spec):
    return spec["path"] if isinstance(spec, dict) else spec


@check("ssrf", ["web", "api"], 2, needs=("a",), about="server-side request forgery")
def ssrf(ctx):
    specs = ctx.target.get("urls")
    if not specs:
        return Result("ssrf", "NOT COVERED", "the target names no endpoint that fetches a URL")
    findings = []
    for spec in specs:
        response = ctx.client.request("a", spec, input="http://127.0.0.1:1/")
        if response.ok or response.status >= 500:
            findings.append(f"{_where(spec)} tried to fetch an internal URL ({response.status})")
    if findings:
        return Result("ssrf", "FAIL", "; ".join(findings))
    return Result("ssrf", "PASS", "URL inputs are validated before fetching")


@check("open-redirect", ["web"], 2, about="redirect to an attacker's site")
def open_redirect(ctx):
    specs = ctx.target.get("redirects")
    if not specs:
        return Result("open-redirect", "NOT COVERED", "the target names no redirect to test")
    base_host = host_of(ctx.base_url())
    findings = []
    for spec in specs:
        response = ctx.client.request(None, spec, input="https://evil.example/path")
        location = response.headers.get("Location", "")
        host = host_of(location)
        if 300 <= response.status < 400 and host and host not in (base_host, "127.0.0.1", "localhost"):
            findings.append(f"{_where(spec)} redirects to {host}")
    if findings:
        return Result("open-redirect", "FAIL", "; ".join(findings))
    return Result("open-redirect", "PASS", "redirect targets stay on the site")


@check("session-end", ["web", "api"], 4, needs=("a",), about="a session that stays valid after logout")
def session_end(ctx):
    cookies = ctx.client.sessions.get("a", {}).get("cookies") or {}
    if not cookies:
        return Result("session-end", "NOT COVERED", "this login uses no cookie, so logout can't be tested here")
    if not ctx.target.get("logout") or not ctx.target.get("me"):
        return Result("session-end", "NOT COVERED", "the target names no logout or no `me` endpoint")
    saved = "; ".join(f"{k}={v}" for k, v in cookies.items())
    ctx.client.request("a", ctx.target["logout"])
    after = ctx.client.send(None, "GET", ctx.target["me"], headers={"Cookie": saved})
    if after.ok:
        return Result("session-end", "FAIL", "the old session still works after logout", [str(after)])
    return Result("session-end", "PASS", "the session is invalid after logout")


@check("user-enumeration", ["web", "api"], 2, about="login reveals which emails exist")
def user_enumeration(ctx):
    email = (ctx.client.credentials.get("a") or {}).get("user")
    if not email:
        return Result("user-enumeration", "NOT COVERED", "no email/password user to probe with")
    known = ctx.client.try_password(None, email, "wrong-on-purpose-xyz")
    missing = ctx.client.try_password(None, f"no-such-{ctx.marker()}@example.test", "wrong-on-purpose-xyz")
    shape = lambda r: (r.status, re.sub(r"\W+", " ", r.text.lower()).strip())
    if shape(known) != shape(missing):
        return Result("user-enumeration", "FAIL", "a wrong password and an unknown email give different answers",
                      [str(known), str(missing)])
    return Result("user-enumeration", "PASS", "the login answers the same for known and unknown emails")


@check("rate-limits", ["web", "api"], 41, needs=("b",), about="expensive endpoints without a rate limit")
def rate_limits(ctx):
    specs = ctx.target.get("expensive")
    if not specs:
        return Result("rate-limits", "NOT COVERED", "the target names no expensive endpoint")
    spec = specs[0] if isinstance(specs[0], dict) else {"path": specs[0]}
    for i in range(40):
        response = ctx.client.request("b", spec)
        if response.status == 429:
            return Result("rate-limits", "PASS", f"rate limited after {i + 1} requests")
    return Result("rate-limits", "FAIL", "40 requests to an expensive endpoint, never rate limited")


@check("login-limits", ["web", "api"], 11, about="no limit on wrong-password attempts")
def login_limits(ctx):
    email = (ctx.client.credentials.get("b") or {}).get("user")
    if not email:
        return Result("login-limits", "NOT COVERED", "no email/password user B to probe with")
    for i in range(10):
        response = ctx.client.try_password(None, email, f"wrong-{i}")
        if response.status == 429 or response.status not in (200, 401):
            return Result("login-limits", "PASS", f"bad logins are limited after {i + 1} tries ({response.status})")
        if response.ok:
            return Result("login-limits", "NOT COVERED", "a wrong password was accepted; check the credentials file")
    return Result("login-limits", "FAIL", "10 wrong passwords in a row, never limited")
