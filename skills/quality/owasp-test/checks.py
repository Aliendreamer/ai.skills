"""The core the checks are built on: a context, a result, a registry, and a runner that streams results.

A check is a function `(ctx) -> Result`. It is registered with `@check(name, groups, requests, needs, about)`. The
runner logs in the users a check needs, and turns a login, a reach or a cap failure into `NOT COVERED` so one broken
check never stops the rest.
"""
import secrets
import urllib.parse

from client import CapReached, LoginFailed, Refused, Unreachable, dig

RESULTS = ("PASS", "PARTIAL", "FAIL", "READ", "NOT COVERED")
REGISTRY = {}


class Result:
    def __init__(self, check, result, detail="", evidence=()):
        assert result in RESULTS, result
        self.check, self.result, self.detail, self.evidence = check, result, detail, list(evidence)

    def __str__(self):
        head = f"{self.result:<12}{self.check:<20}{self.detail}"
        return "\n".join([head, *(f"      {line}" for line in self.evidence)])


class Check:
    def __init__(self, func, name, groups, requests, needs, about):
        self.func, self.name, self.groups = func, name, set(groups)
        self.requests, self.needs, self.about = requests, tuple(needs), about


def check(name, groups, requests, needs=(), about=""):
    def register(func):
        REGISTRY[name] = Check(func, name, groups, requests, needs, about)
        return func

    return register


def select(groups, only=None):
    """The registered checks whose groups overlap `groups`, in registration order."""
    groups, only = set(groups), set(only) if only else None
    return [name for name, c in REGISTRY.items() if c.groups & groups and (only is None or name in only)]


# The most a runner can send to make sure one user is logged in: a failed proof, the login page, the login, a proof.
LOGIN_COST = 6


def plan(names):
    """Upper bounds per check, including the logins the runner does for it."""
    return [(name, REGISTRY[name].requests + LOGIN_COST * len(REGISTRY[name].needs)) for name in names]


def host_of(url):
    if url and "//" not in url:
        url = "//" + url
    return urllib.parse.urlsplit(url).hostname


def has_data(response):
    """A real resource came back, not an empty answer or a login page."""
    return response.ok and response.json not in (None, {}, [], "")


class Context:
    def __init__(self, client):
        self.client = client
        self.target = client.target
        self._landing = None

    def marker(self):
        return "owasp-test-" + secrets.token_hex(4)

    @property
    def landing(self):
        if self._landing is None:
            try:
                self._landing = self.client.send(None, "GET", "/").text
            except Unreachable:
                self._landing = ""
        return self._landing

    def base_url(self):
        return self.target.get("web") or self.target["api"]

    def create(self, obj, user, extra=None):
        """Create one object as `user`. Returns (id, response, marker)."""
        template = dict(obj["create"])
        body = dict(template.get("body") or {})
        if extra:
            body.update(extra)
        template["body"] = body
        marker = self.marker()
        response = self.client.request(user, template, marker=marker)
        return dig(response.json or {}, obj.get("id", "id")), response, marker

    def read(self, obj, user, oid):
        spec = obj["read"] if isinstance(obj["read"], dict) else {"path": obj["read"]}
        return self.client.request(user, spec, id=oid)


def run_all(ctx, names):
    """Run the named checks in order, yielding each masked Result as it finishes."""
    for name in names:
        c = REGISTRY[name]
        try:
            for user in c.needs:
                ctx.client.ensure(user)
            result = c.func(ctx)
        except LoginFailed as error:
            result = Result(name, "NOT COVERED", f"a login this check needs failed: {error}")
        except Unreachable as error:
            result = Result(name, "NOT COVERED", f"the target stopped answering: {error}")
        except CapReached as error:
            result = Result(name, "NOT COVERED", f"the request cap was reached: {error}")
        except Refused as error:
            result = Result(name, "NOT COVERED", f"a request was refused: {error}")
        result.detail = ctx.client.mask(result.detail)
        result.evidence = [ctx.client.mask(line) for line in result.evidence]
        yield result
