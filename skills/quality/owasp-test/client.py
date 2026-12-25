"""Requests for the owasp-test checks: which hosts may be reached, how to log in, and what must not be printed."""
import http.client
import http.cookies
import ipaddress
import json
import re
import ssl
import urllib.parse
from pathlib import Path

TARGET_KEYS = {
    "web", "api", "openapi", "login", "logout", "headers", "me", "objects", "admin", "inputs", "urls", "redirects",
    "expensive", "chat",
}  # fmt: skip
TIMEOUT = 20


class Refused(Exception):
    """The scripts must not do this."""


class CapReached(Exception):
    """The run used up its requests."""


class Unreachable(Exception):
    """The target did not answer."""


class LoginFailed(Exception):
    """The test user is not logged in."""


def is_loopback(host):
    if host == "localhost":
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def tls_context(host):
    context = ssl.create_default_context()
    if is_loopback(host):  # local dev certificates are self-signed
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE
    return context


def load_json(path):
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        # The message of a JSON error has a position, never the content.
        raise Refused(f"cannot read {path}: {error}") from None
    if not isinstance(data, dict):
        raise Refused(f"{path} is not a JSON object")
    return data


def load_target(path):
    target = load_json(path)
    if unknown := set(target) - TARGET_KEYS:
        raise Refused(f"unknown key in {path}: {', '.join(sorted(unknown))}")
    if not (target.get("web") or target.get("api")):
        raise Refused(f"{path} needs `web` or `api`")
    for key in ("web", "api"):
        if key in target:
            url = urllib.parse.urlsplit(target[key])
            if url.scheme not in ("http", "https") or not url.hostname or url.username:
                raise Refused(f"`{key}` is not a plain http(s) address")
    return target


def load_credentials(path):
    path = Path(path).resolve()
    for folder in path.parents:
        if (folder / ".git").exists():
            raise Refused(f"{path} is inside the repo {folder}; keep it outside so it can't be committed")
    users = load_json(path)
    for name, user in users.items():
        kinds = isinstance(user, dict) and [{"user", "password"}, {"token"}, {"cookie"}]
        if name not in ("a", "b") or not kinds or set(user) not in kinds or not all(user.values()):
            raise Refused(f"{path}: use `a` and `b`, each with user and password, or token, or cookie")
    return users


def fill(value, quote=False, **words):
    """Replace {word} in every string of a template. Strings that are only {word} keep the word's type."""
    if isinstance(value, dict):
        return {k: fill(v, quote, **words) for k, v in value.items()}
    if isinstance(value, list):
        return [fill(v, quote, **words) for v in value]
    if isinstance(value, str):
        for word, new in words.items():
            value = value.replace("{%s}" % word, urllib.parse.quote(str(new), safe="") if quote else str(new))
    return value


def dig(data, path):
    """dig({"a": [{"b": 1}]}, "a.0.b") == 1; None if it isn't there."""
    for step in str(path).split("."):
        if isinstance(data, list) and step.isdigit() and int(step) < len(data):
            data = data[int(step)]
        elif isinstance(data, dict) and step in data:
            data = data[step]
        else:
            return None
    return data


class Response:
    mask = staticmethod(lambda text: text)  # the client that received it sets its own

    def __init__(self, method, url, user, status, headers, text):
        self.method, self.url, self.user = method, url, user
        self.status, self.headers, self.text = status, headers, text

    @property
    def ok(self):
        return 200 <= self.status < 300

    @property
    def kind(self):
        return (self.headers.get("Content-Type") or "").split(";")[0].strip().lower()

    @property
    def json(self):
        try:
            return json.loads(self.text)
        except ValueError:
            return None

    def head(self):
        who = f"user {self.user.upper()}" if self.user else "no login"
        return f"{self.method} {self.url} ({who}) -> {self.status}"

    def summary(self):
        """For findings where the body is itself the secret."""
        return f"{self.head()} {self.kind or 'no type'}, {len(self.text)} characters"

    def __str__(self):
        # Mask first: a secret cut in half by the truncation would no longer be recognised.
        return f"{self.head()} {' '.join(self.mask(self.text).split())[:160]}"


class Client:
    def __init__(self, target, credentials, allow_hosts=(), max_requests=1000):
        self.target, self.credentials, self.max_requests = target, credentials, max_requests
        self.sent = 0
        self.sessions, self.login_answers = {}, {}
        self.secrets = {v for user in credentials.values() for k, v in user.items() if k in ("password", "token")}
        self.origins = set()
        for key in ("web", "api"):
            if key in target:
                url = urllib.parse.urlsplit(target[key])
                if not is_loopback(url.hostname) and url.hostname not in allow_hosts:
                    raise Refused(
                        f"{url.hostname} is not this machine. If you are allowed to test it: --allow-host {url.hostname}"
                    )
                self.origins.add((url.scheme, url.hostname, url.port))

    def url(self, path, base=None):
        base = self.target.get(base) or self.target.get("api") or self.target["web"]
        if re.match(r"https?://", path):
            return path
        return base.rstrip("/") + "/" + path.removeprefix("/")

    def send(self, user, method, path, body=None, headers=None, base=None, raw=None):
        """Send one request. Redirects are returned, not followed."""
        url = self.url(path, base)
        parts = urllib.parse.urlsplit(url)
        if (parts.scheme, parts.hostname, parts.port) not in self.origins:
            raise Refused(f"{parts.hostname} is not in the target file")
        if method.upper() not in ("GET", "HEAD", "OPTIONS", "POST", "PUT", "PATCH"):
            raise Refused(f"{method} requests are never sent")
        if self.sent >= self.max_requests:
            raise CapReached(f"the run used its {self.max_requests} requests")
        self.sent += 1
        send_headers = {"User-Agent": "owasp-test", "Accept": "*/*"}
        data = raw
        if body is not None:
            data = json.dumps(body).encode()
        if data is not None:
            send_headers["Content-Type"] = "application/json"
        send_headers.update(self.auth_headers(user))
        send_headers.update(headers or {})
        connection_type = http.client.HTTPSConnection if parts.scheme == "https" else http.client.HTTPConnection
        options = {"context": tls_context(parts.hostname)} if parts.scheme == "https" else {}
        connection = connection_type(parts.hostname, parts.port, timeout=TIMEOUT, **options)
        try:
            resource = urllib.parse.quote(parts.path or "/", safe="/%:@!$&'()*+,;=~\\") + (f"?{parts.query}" if parts.query else "")
            connection.request(method.upper(), resource, body=data, headers=send_headers)
            answer = connection.getresponse()
            text = answer.read(5_000_000).decode("utf-8", "replace")
        except (OSError, http.client.HTTPException) as error:
            raise Unreachable(f"{parts.hostname}: {error!r}") from None
        finally:
            connection.close()
        response = Response(method.upper(), url, user, answer.status, answer.headers, text)
        response.mask = self.mask
        if user:
            self.keep_cookies(user, response)
        return response

    def request(self, user, template, base=None, **words):
        """Send a request from the target file, with its {words} filled in."""
        if isinstance(template, str):
            template = {"path": template}
        body = template.get("body")
        return self.send(
            user,
            template.get("method", "GET"),
            fill(template["path"], quote=True, **words),
            None if body is None else fill(body, **words),
            base=base,
        )

    # Sessions

    def auth_headers(self, user):
        session = self.sessions.get(user)
        if not session:
            return {}
        headers = {}
        if session["cookies"]:
            headers["Cookie"] = "; ".join(f"{k}={v}" for k, v in session["cookies"].items())
        if session["token"]:
            headers["Authorization"] = f"Bearer {session['token']}"
        for name, value in self.target.get("headers", {}).items():
            value = re.sub(r"\{cookie:([^}]+)\}", lambda m: urllib.parse.unquote(session["cookies"].get(m[1], "")), value)
            if value:
                headers[name] = value
        return headers

    def keep_cookies(self, user, response):
        session = self.sessions.setdefault(user, {"cookies": {}, "token": None})
        for line in response.headers.get_all("Set-Cookie") or []:
            name, _, value = line.split(";")[0].partition("=")
            name, value = name.strip(), value.strip()
            if not value or re.search(r";\s*max-age=0\b", line, re.I):
                session["cookies"].pop(name, None)
            else:
                session["cookies"][name] = value
                self.hide_cookie(value)

    def hide_cookie(self, value):
        if len(value) >= 8:  # shorter ones are settings such as theme=dark
            self.secrets.add(value)

    def login(self, user):
        """Log the user in and prove it with `me`. Raises LoginFailed."""
        if user not in self.credentials:
            raise LoginFailed(f"the credentials file has no user {user}")
        self.sessions.pop(user, None)
        self.sign_in(user)
        self.prove(user)

    def sign_in(self, user):
        known = self.credentials[user]
        session = self.sessions[user] = {"cookies": {}, "token": known.get("token")}
        if "cookie" in known:
            for part in known["cookie"].split(";"):
                name, _, value = part.strip().partition("=")
                session["cookies"][name] = value
                self.hide_cookie(value)
        if "password" in known:
            answer = self.try_password(user, known["user"], known["password"])
            self.login_answers[user] = answer
            if answer.status >= 400:
                raise LoginFailed(f"user {user}: the login answered {answer.status}")
            if path := self.target["login"].get("token"):
                session["token"] = dig(answer.json, path)
                if not session["token"]:
                    raise LoginFailed(f"user {user}: the login answer has no `{path}`")
                self.secrets.add(str(session["token"]))

    def try_password(self, user, name, password):
        """Send the login form. `user` is whose session receives the cookies, or None."""
        login = self.target.get("login")
        if not login:
            raise LoginFailed("the target file has no `login`")
        if login.get("before"):
            self.send(user, "GET", login["before"])
        body = fill(login["body"], user=name, password=password)
        if login.get("format") == "form":
            kind = {"Content-Type": "application/x-www-form-urlencoded"}
            raw = urllib.parse.urlencode(body).encode()
            return self.send(user, login.get("method", "POST"), login["path"], raw=raw, headers=kind)
        return self.send(user, login.get("method", "POST"), login["path"], body)

    def prove(self, user):
        if not self.target.get("me"):
            raise LoginFailed("the target file has no `me`, so a login can't be confirmed")
        mine, anyone = self.send(user, "GET", self.target["me"]), self.send(None, "GET", self.target["me"])
        if not mine.ok:
            raise LoginFailed(f"user {user}: `me` answered {mine.status}")
        if anyone.ok and anyone.text == mine.text:
            raise LoginFailed("`me` answers the same without a login, so a login can't be confirmed")

    def ensure(self, user):
        """Make sure the user is logged in now, logging in again if possible."""
        if user in self.sessions:
            try:
                return self.prove(user)
            except LoginFailed:
                if "password" not in self.credentials[user]:
                    raise
        self.login(user)

    # Output

    def mask(self, text):
        forms = set()
        for secret in map(str, self.secrets):
            quoted = urllib.parse.quote(secret, safe="")
            forms |= {secret, quoted, urllib.parse.quote_plus(secret), json.dumps(secret)[1:-1]}
        for form in sorted(forms - {""}, key=len, reverse=True):
            text = text.replace(form, "***")
        return text
