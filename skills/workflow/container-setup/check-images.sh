#!/usr/bin/env bash
# Checks that a repo's images carry no app config or secrets, that .dockerignore is right, and that the final stage
# has no build tools. Reads files only; needs no engine unless --image is used.
# Usage:
#   check-images.sh [ROOT]                     # check every Dockerfile under ROOT (default: current folder)
#   check-images.sh --image NAME... [ROOT]     # also look inside built images (ENGINE=docker|podman|buildah to choose)
#   check-images.sh --list-context DOCKERFILE  # list the files that Dockerfile's build would send
# Exit: 0 no failures (warnings allowed), 1 failures, 2 wrong usage.
#
# Comments a Dockerfile can carry:
#   # check: context=DIR           build context, relative to the Dockerfile (otherwise: compose files, then its folder)
#   # check: dev                   development image: build tools are fine (*.dev.Dockerfile is always one)
#   # check: allow=PATH reason     let this context path through (globs work); the reason is required
#   # check: allow=/PATH reason    the same for --image: the full path inside the image
#   # check: allow=toolchain reason
set -uo pipefail

case "${1:-}" in -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
command -v python3 >/dev/null 2>&1 || { echo "python3 is required." >&2; exit 2; }

exec python3 -I /dev/fd/3 "$@" 3<<'PY'
import bz2, fnmatch, gzip, io, json, lzma, os, re, shlex, shutil, subprocess, sys, tarfile, zlib

SKIP_DIRS = {".git", "node_modules", ".venv", "venv", ".nx", ".next", "bin", "obj", "dist", "vendor"}
FIX_ENV = "**/.env*  (then !**/.env.example)"
MOUNT = "mount it when the container starts"


def usage(msg):
    print(msg, file=sys.stderr)
    sys.exit(2)


# --- Ignore rules: a port of moby/patternmatcher, so the answer is the one Docker gives -------------------------

def clean(p):
    p = os.path.normpath(p)
    return p[1:] if p.startswith("//") else p


class Pattern:
    def __init__(self, text, line):
        self.line, self.negate = line, text.startswith("!")
        self.text = text[1:] if self.negate else text
        self.kind, self.regex = self.compile(self.text)

    @staticmethod
    def compile(p):
        kind, out, i, first = "exact", "", 0, True
        while i < len(p):
            ch = p[i]
            i += 1
            if ch == "*" and p[i:i + 1] == "*":
                i += 1
                if p[i:i + 1] == "/":
                    i += 1
                if i >= len(p):
                    if kind == "exact":
                        kind = "prefix"
                    else:
                        out, kind = out + ".*", "regex"
                else:
                    out, kind = out + "(.*/)?", "regex"
                if first:
                    kind = "suffix"
            elif ch == "*":
                out, kind = out + "[^/]*", "regex"
            elif ch == "?":
                out, kind = out + "[^/]", "regex"
            elif ch in ".+()|{}$":
                out += "\\" + ch
            elif ch == "\\":
                if i < len(p):
                    out, kind = out + "\\" + p[i], "regex"
                    i += 1
                else:
                    out += "\\\\"
            elif ch in "[]":
                out, kind = out + ch, "regex"
            else:
                out += ch
            first = False
        return kind, re.compile("^" + out + "$", re.S) if kind == "regex" else None

    def match(self, path):
        if self.kind == "exact":
            return path == self.text
        if self.kind == "prefix":
            return path.startswith(self.text[:-2])
        if self.kind == "suffix":
            tail = self.text[2:]
            return path.endswith(tail) or (tail.startswith("/") and path == tail[1:])
        return bool(self.regex.match(path))


class Ignore:
    def __init__(self, path):
        self.path, self.patterns = path, []
        if not path:
            return
        with open(path, encoding="utf-8-sig", errors="replace") as f:
            for n, raw in enumerate(f, 1):
                line = raw.rstrip("\n")
                if line.startswith("#") or not line.strip():
                    continue
                line = line.strip()
                neg = line.startswith("!")
                line = line[1:].strip() if neg else line
                if not line:
                    continue
                line = clean(line)
                if len(line) > 1 and line.startswith("/"):
                    line = line[1:]
                try:
                    self.patterns.append(Pattern(("!" if neg else "") + line, n))
                except re.error:
                    print(f"WARN {path}:{n}: not a valid pattern: {line}")

    def match(self, path):
        """The Pattern that excludes path (or one of its parent folders), or None when Docker would send it."""
        parts = path.split("/")
        prefixes = ["/".join(parts[:i]) for i in range(1, len(parts) + 1)]
        hit = None
        for p in self.patterns:
            if p.negate == (hit is not None) and any(p.match(x) for x in prefixes):
                hit = None if p.negate else p
        return hit


# --- What counts as config ---------------------------------------------------------------------------------------

def config_kind(rel, in_project):
    """(what it is, ignore line that stops it) for a path that must stay out of images, else None."""
    b = os.path.basename(rel)
    low = b.lower()
    if low.startswith(".env") and not low.endswith((".example", ".sample", ".template")):
        return "environment file", FIX_ENV
    if re.fullmatch(r"appsettings(\..+)?\.json", low):
        return "app config", "**/appsettings*.json"
    if low in ("local.settings.json", "secrets.json"):
        return "app config", "**/" + b
    if re.fullmatch(r"application(-.+)?\.(yml|yaml|properties)", low):
        return "app config", "**/application*" + os.path.splitext(b)[1]
    if in_project and re.fullmatch(r"config\.(json|yml|yaml|toml)", low):
        return "app config", "**/" + b
    ext = os.path.splitext(low)[1]
    if ext in (".pem", ".key", ".pfx", ".p12", ".crt", ".cer") and low != ext:
        return "key or certificate", "**/*" + ext
    if low in ("id_rsa", "id_dsa", "id_ecdsa", "id_ed25519"):
        return "SSH private key", "**/" + b
    return None


CREDENTIAL_FILES = (".npmrc", "nuget.config")


def file_holds_credentials(path):
    if os.path.basename(path).lower() not in CREDENTIAL_FILES:
        return False
    try:
        return holds_credentials(path, open(path, encoding="utf-8", errors="replace").read())
    except OSError:
        return False


def holds_credentials(path, text):
    low = os.path.basename(path).lower()
    if low == ".npmrc":
        found = re.findall(r"^[^#;\n]*(?:_authToken|_auth|_password)\s*=\s*(\S+)", text, re.M)
        return any(not v.strip("\"'").startswith("${") for v in found)
    found = re.findall(r'key="(?:ClearTextPassword|Password)"\s+value="([^"]+)"', text, re.I)
    return any(not re.fullmatch(r"%\w+%", v) for v in found)


SECRET_NAME = re.compile(r"(password|passwd|secret|token|api_?key|access_?key|private_?key|credential|connection_?string)", re.I)
NOT_SECRET = re.compile(r"_(file|path|dir|url|uri|count|ttl|expiry|expires|expiration|length|name|id)$", re.I)


def secret_name(name):
    return bool(SECRET_NAME.search(name)) and not NOT_SECRET.search(name)


# --- Dockerfile --------------------------------------------------------------------------------------------------

class Stage:
    def __init__(self, line, base, name):
        self.line, self.base, self.name, self.steps = line, base, name, []


class Dockerfile:
    def __init__(self, path):
        self.path = path
        self.context, self.allow, self.bad_allow = None, {}, []
        self.dev = bool(re.search(r"\.dev\.(docker|container)file$|^(docker|container)file\.dev$", os.path.basename(path), re.I))
        self.steps, self.stages, self.args = [], [], {}
        self.parse(open(path, encoding="utf-8", errors="replace").read().split("\n"))

    def directive(self, text, n):
        m = re.match(r"#\s*check:\s*(.+)", text)
        if not m:
            return
        body = m.group(1).strip()
        if body == "dev" or body.startswith("dev "):
            self.dev = True
        elif body.startswith("context="):
            self.context = body[8:].split()[0]
        elif body.startswith("allow="):
            path, _, reason = body[6:].partition(" ")
            if reason.strip():
                self.allow[path] = reason.strip()
            else:
                self.bad_allow.append((n, path))

    def parse(self, lines):
        i = 0
        while i < len(lines):
            start, text = i + 1, lines[i].strip()
            i += 1
            if text.startswith("#"):
                self.directive(text, start)
                continue
            if not text:
                continue
            while text.endswith("\\") and i < len(lines):
                nxt = lines[i].strip()
                i += 1
                if nxt.startswith("#") or not nxt:
                    continue
                text = text[:-1].rstrip() + " " + nxt
            word, _, rest = text.partition(" ")
            word = word.upper()
            if word in ("RUN", "COPY", "ADD"):
                for end in re.findall(r"<<-?[\"']?(\w+)[\"']?", rest):
                    body = []
                    while i < len(lines) and lines[i].strip() != end:
                        body.append(lines[i])
                        i += 1
                    i += 1
                    if word == "RUN":
                        rest += "\n" + "\n".join(body)
            self.step(start, word, rest.strip())

    def step(self, n, word, rest):
        if word == "FROM":
            parts = [p for p in rest.split() if not p.startswith("--")]
            name = parts[2].lower() if len(parts) > 2 and parts[1].upper() == "AS" else None
            self.stages.append(Stage(n, self.expand(parts[0]) if parts else "", name))
            return
        if word == "ARG" and not self.stages:
            k, _, v = rest.partition("=")
            self.args[k.strip()] = v.strip().strip("\"'")
        self.steps.append((n, word, rest))
        if self.stages:
            self.stages[-1].steps.append((n, word, rest))

    def expand(self, s):
        return re.sub(r"\$\{(\w+)(?::?-([^}]*))?\}|\$(\w+)",
                      lambda m: self.args.get(m.group(1) or m.group(3)) or m.group(2) or "", s)

    def final_chain(self):
        """The final stage and the earlier stages it is based on."""
        chain, todo = [], self.stages[-1] if self.stages else None
        while todo and todo not in chain:
            chain.append(todo)
            before = self.stages[:self.stages.index(todo)]
            todo = next((s for s in reversed(before) if s.name and s.name == todo.base.lower()), None)
        return chain

    def allowed(self, rel):
        return any(a == rel or fnmatch.fnmatchcase(rel, a) for a in self.allow)


SDK_IMAGE = re.compile(r"(^|/)(dotnet/sdk|golang|rust|maven|gradle|gcc|openjdk|sbt)(:|@|$)|:[^/]*\bjdk\b")
BUILD_CMD = re.compile(
    r"^(dotnet\s+(publish|build)|go\s+(build|install)|cargo\s+(build|install)|(\./)?mvnw?|(\./)?gradlew?|make|cmake"
    r"|(npm|pnpm|yarn|bun)\s(?:.*\s)?build(?=[\s:]|$)|(npx\s+|pnpm\s+(exec\s+)?|yarn\s+)?(tsc|webpack|(vite|next|ng|nx)\s+build))\b")
COMPILERS = re.compile(r"\b(apk\s.*\badd|apt(-get)?\s.*\binstall|dnf\s.*\binstall|yum\s.*\binstall)\b.*[\s](build-base|build-essential|gcc|g\+\+|make|clang)(\s|$)")
REMOVES = re.compile(r"\bapk\s+del\b|\bapt(-get)?\s.*\b(purge|remove)\b|\b(dnf|yum)\s.*\bremove\b")


def toolchain(df):
    for stage in df.final_chain():
        if SDK_IMAGE.search(stage.base):
            return stage.line, f"base image {stage.base}"
        for n, word, rest in stage.steps:
            if word != "RUN":
                continue
            cmds = [re.sub(r"^((--\S+|\w+=\S*)\s+)+", "", c.strip()) for c in re.split(r"&&|\|\||[;|\n]", rest)]
            for c in cmds:
                if BUILD_CMD.match(c):
                    return n, "it runs '" + " ".join(c.split()[:3]) + "'"
            if any(COMPILERS.search(c) for c in cmds) and not any(REMOVES.search(c) for c in cmds):
                return n, "it installs compilers and does not remove them in the same RUN"
    return None


# --- Compose: only the few keys that say how an image is built ------------------------------------------------------

def compose_contexts(root):
    found = {}
    for path in walk_files(root):
        if not re.fullmatch(r"(docker-)?compose[\w.-]*\.ya?ml", os.path.basename(path)):
            continue
        here = os.path.dirname(path)
        blocks, block, indent = [], None, 0
        for raw in open(path, encoding="utf-8", errors="replace"):
            line = re.sub(r"\s+#.*$", "", raw.rstrip())
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            depth = len(line) - len(line.lstrip())
            if block is not None and depth <= indent:
                block = None
            m = re.match(r"\s*build:\s*(.*)$", line)
            if m:
                value = m.group(1).strip()
                if value.startswith("{"):
                    blocks.append(dict(re.findall(r"(context|dockerfile):\s*[\"']?([^,\"'}]+)", value)))
                elif value:
                    blocks.append({"context": value.strip("\"'")})
                else:
                    block, indent = {}, depth
                    blocks.append(block)
            elif block is not None:
                m = re.match(r"\s*(context|dockerfile):\s*[\"']?([^\"']+)", line)
                if m:
                    block[m.group(1)] = m.group(2).strip()
        for b in blocks:
            ctx = re.sub(r"\$\{\w+:?-([^}]*)\}", r"\1", b.get("context", "."))
            if "$" in ctx or "://" in ctx:
                continue
            ctx = os.path.normpath(os.path.join(here, ctx))
            df = os.path.realpath(os.path.join(ctx, b.get("dockerfile", "Dockerfile")))
            pairs = found.setdefault(df, [])
            if ctx not in [c for c, _ in pairs]:
                pairs.append((ctx, path))
    return found


def walk_files(root, skip=SKIP_DIRS):
    for d, dirs, files in os.walk(root):
        dirs[:] = sorted(x for x in dirs if x not in skip)
        for f in sorted(files):
            yield os.path.join(d, f)


def ignore_file(dockerfile, ctx):
    for p in (dockerfile + ".dockerignore", os.path.join(ctx, ".dockerignore")):
        if os.path.isfile(p):
            return p
    return None


# --- The check ----------------------------------------------------------------------------------------------------

class Report:
    def __init__(self):
        self.fails = self.warns = self.repeats = 0
        self.seen = set()

    def add(self, level, where, msg):
        if (where, msg) in self.seen:
            self.repeats += 1
            return
        self.seen.add((where, msg))
        print(f"  {level} {where}: {msg}")
        if level == "FAIL":
            self.fails += 1
        else:
            self.warns += 1

    def fail(self, where, msg):
        self.add("FAIL", where, msg)

    def warn(self, where, msg):
        self.add("WARN", where, msg)


PROJECT = re.compile(r"package\.json|.*\.(cs|fs|vb)proj|pom\.xml|build\.gradle(\.kts)?|pyproject\.toml|requirements\.txt|go\.mod|Cargo\.toml")


def check_context(r, root, df, ctx):
    show = lambda p: os.path.relpath(p, root)
    ig_path = ignore_file(df.path, ctx)
    ig = Ignore(ig_path)
    ig_name = show(ig_path) if ig_path else show(os.path.join(ctx, ".dockerignore"))
    if not ig_path:
        r.fail(ig_name, "no .dockerignore for this build context, so everything in it is sent")
    if os.path.isfile(os.path.join(ctx, ".containerignore")):
        r.warn(show(os.path.join(ctx, ".containerignore")),
               "Podman and Buildah read this file, Docker reads .dockerignore: they would build from different files. Keep only .dockerignore")

    files = [os.path.relpath(p, ctx) for p in walk_files(ctx, {".git", "node_modules"})]
    projects = {}
    for f in files:
        d, b = os.path.split(f)
        if PROJECT.fullmatch(b) and not ig.match(f):
            projects.setdefault(d, set()).add("dotnet" if b.endswith("proj") else "node" if b == "package.json" else "other")

    # Pass 1: files that are here now.
    leaked = set()
    for f in files:
        if ig.match(f) or df.allowed(f):
            continue
        kind = config_kind(f, os.path.dirname(f) in projects)
        if kind:
            leaked.add(kind[1])
            r.fail(ig_name, f"{f} ({kind[0]}) can get into the image. Add {kind[1]} and {MOUNT}")
        elif file_holds_credentials(os.path.join(ctx, f)):
            r.fail(ig_name, f"{f} holds a credential. Move it to a variable or a build secret (--secret)")

    # Pass 2: files that may exist on another machine but not in this checkout.
    join = lambda d, n: f"{d}/{n}" if d else n
    dotnet = any("dotnet" in k for k in projects.values())
    maybe = {FIX_ENV: [], "**/appsettings*.json": []}
    for d in sorted({"", *projects}):
        maybe[FIX_ENV] += [join(d, n) for n in (".env", ".env.production")]
        if dotnet and (not d or "dotnet" in projects.get(d, ())):
            maybe["**/appsettings*.json"] += [join(d, n) for n in ("appsettings.json", "appsettings.Production.json")]
    for fix, names in maybe.items():
        open_names = [n for n in names if not ig.match(n) and not df.allowed(n)]
        if open_names and fix not in leaked:
            r.fail(ig_name, f"would let {', '.join(open_names[:3])} into the image if present. Add {fix}")

    if ig_path:
        want = []
        if os.path.exists(os.path.join(ctx, ".git")):
            want.append((".git/HEAD", ".git"))
        for d, kinds in projects.items():
            if "node" in kinds:
                want.append((join(d, "node_modules/x"), "**/node_modules"))
            if "dotnet" in kinds:
                want += [(join(d, "bin/x"), "**/bin"), (join(d, "obj/x"), "**/obj")]
        for line in dict.fromkeys(line for path, line in want if not ig.match(path)):
            r.warn(ig_name, f"{line} is not excluded: it slows the build and can end up in the image")
    check_copies(r, root, df, ctx, ig, ig_name, files, projects)


def check_copies(r, root, df, ctx, ig, ig_name, files, projects):
    here = os.path.relpath(df.path, root)
    for n, word, rest in df.steps:
        if word not in ("COPY", "ADD") or "--from=" in rest or "<<" in rest:
            continue
        rest = re.sub(r"^(--\S+\s+)+", "", rest)
        try:
            parts = json.loads(rest) if rest.startswith("[") else rest.split()
        except ValueError:
            continue
        for src in parts[:-1]:
            if "$" in src or "://" in src or src.startswith("git@"):
                continue
            rel = clean(src).lstrip("/")
            if rel in (".", ""):
                continue
            kind = config_kind(rel, os.path.dirname(rel) in projects)
            if kind and not df.allowed(rel):
                r.fail(f"{here}:{n}", f"copies {rel} ({kind[0]}). Remove it here and {MOUNT}")
                continue
            hits = [f for f in files if f == rel or f.startswith(rel + "/") or fnmatch.fnmatchcase(f, rel)
                    or any(fnmatch.fnmatchcase(p, rel) for p in parents(f))]
            blocked = [ig.match(f) for f in hits]
            if hits and all(blocked):
                p = blocked[0]
                r.fail(f"{here}:{n}", f"copies {rel}, but {ig_name}:{p.line} excludes it ({p.text}), so the build fails")


def parents(path):
    while "/" in path:
        path = path.rsplit("/", 1)[0]
        yield path


def may_have_value(value, declared):
    """False only when value is sure to be empty: nothing, or references to names this Dockerfile never declares."""
    def known(m):
        return "x" if (m.group(1) or m.group(3)) in declared else m.group(2) or ""
    return bool(re.sub(r"\$\{(\w+)(?::?[-+]([^}]*))?\}|\$(\w+)", known, value))


def check_dockerfile(r, root, df):
    here = os.path.relpath(df.path, root)
    for n, path in df.bad_allow:
        r.fail(f"{here}:{n}", f"allow={path} needs a reason after the path")
    declared = {t.split("=", 1)[0] for _, word, rest in df.steps if word in ("ARG", "ENV") for t in rest.split()}
    for n, word, rest in df.steps:
        if word not in ("ENV", "ARG"):
            continue
        try:
            tokens = shlex.split(rest)
        except ValueError:
            tokens = rest.split()
        if word == "ENV" and tokens and "=" not in tokens[0]:
            tokens = [tokens[0] + "=" + " ".join(tokens[1:])]
        for t in tokens:
            name, eq, value = t.partition("=")
            if not secret_name(name):
                continue
            if may_have_value(value, declared) and not re.fullmatch(r"true|false|\d+", value, re.I):
                r.fail(f"{here}:{n}", f"{word} {name} puts a secret in the image. Use RUN --mount=type=secret with --secret, or set it when the container starts")
            elif word == "ARG" and not value:
                r.warn(f"{here}:{n}", f"ARG {name}: build arguments stay readable in the image history. Use --secret")
    if not df.dev and "toolchain" not in df.allow:
        t = toolchain(df)
        if t:
            r.fail(f"{here}:{t[0]}", f"the final stage has a build toolchain: {t[1]}. Build in one stage and copy the result into a runtime image")


# --- Built images ----------------------------------------------------------------------------------------------------

def find_engine():
    chosen = os.environ.get("ENGINE")
    if chosen and chosen not in ("docker", "podman", "buildah"):
        usage(f"ENGINE must be docker, podman or buildah, not '{chosen}'")
    for e in [chosen] if chosen else ["docker", "podman", "buildah"]:
        try:
            if shutil.which(e) and subprocess.run([e, "info"], capture_output=True, timeout=20).returncode == 0:
                return e
        except subprocess.TimeoutExpired:
            pass
    print("  no container engine works here, so images cannot be checked", file=sys.stderr)
    sys.exit(1)


# Packages of a language or the system: their own sample config and test keys are not the app's.
PACKAGE_DIRS = {"node_modules", "site-packages", "dist-packages", "gems"}
# Where base images keep certificates and libraries. Only public certificates are excused here, never a private key.
CERT_DIRS = ("etc/ssl/", "etc/ssl1.1/", "etc/pki/", "etc/ca-certificates/", "usr/local/share/ca-certificates/",
             "lib/", "lib64/", "usr/lib/", "usr/lib64/", "usr/local/lib/", "usr/share/")
CERT_FILES = (".pem", ".crt", ".cer")
# Python's own test suite ships test keys.
TEST_KEYS = re.compile(r"usr/(local/)?lib(64)?/python[\d.]+/test/")
MAX_READ = 1_000_000


def layer_problem(path, text, workdirs):
    """What is wrong with this file of a layer, as (what it is, how to fix it), else None. text is None unless needed."""
    parts = path.split("/")
    if PACKAGE_DIRS & set(parts) or parts[-1].startswith(".wh."):
        return None
    if parts[-1].lower() in CREDENTIAL_FILES:
        return ("holds a credential", "Use a build secret (--secret)") if holds_credentials(path, text or "") else None
    kind = config_kind(path, os.path.dirname(path) in workdirs)
    if not kind:
        return None
    if kind[0] == "key or certificate" and not any(w and path.startswith(w + "/") for w in workdirs):
        public = path.lower().endswith(CERT_FILES) and "PRIVATE KEY" not in (text or "")
        if TEST_KEYS.match(path) or (public and path.startswith(CERT_DIRS)):
            return None
    return kind[0], f"Exclude it with {kind[1]} and {MOUNT}"


class BadLayer(Exception):
    pass


class StrictHeader(tarfile.TarInfo):
    """tarfile ends quietly at a damaged header, as if the archive were over. This makes it an error."""
    @classmethod
    def fromtarfile(cls, tar):
        try:
            return super().fromtarfile(tar)
        except (tarfile.EOFHeaderError, tarfile.EmptyHeaderError):
            raise   # the end marker, or the end of the data: Docker accepts both
        except tarfile.HeaderError as e:
            raise BadLayer(str(e))


def unpacked(blob):
    """The layer without its compression. tarfile would stop after the first part of a gzip file made of several."""
    head = blob.read(6)
    blob = Rejoin(head, blob)
    if head.startswith(b"\x1f\x8b"):
        return gzip.GzipFile(fileobj=blob)
    if head.startswith(b"BZh"):
        return bz2.BZ2File(blob)
    if head.startswith(b"\xfd7zXZ"):
        return lzma.LZMAFile(blob)
    if head.startswith(b"\x28\xb5\x2f\xfd"):
        try:
            from compression import zstd   # Python 3.14
        except ImportError:
            raise BadLayer("zstd needs Python 3.14")
        UNPACK_ERRORS.add(zstd.ZstdError)
        return zstd.ZstdFile(blob)
    return blob


UNPACK_ERRORS = {BadLayer, tarfile.TarError, EOFError, OSError, zlib.error, lzma.LZMAError}


def read_layer(blob, files):
    """Add the layer's files to files (path -> text, for the few that are read). False when it cannot be read to the end."""
    try:
        with tarfile.open(fileobj=unpacked(blob), mode="r|", tarinfo=StrictHeader) as layer:
            for x in layer:
                if not (x.isfile() or x.issym() or x.islnk()):
                    continue
                path, text = os.path.normpath(x.name).lstrip("/"), None
                if x.isfile() and (os.path.basename(path).lower() in CREDENTIAL_FILES or path.lower().endswith(CERT_FILES)):
                    text = layer.extractfile(x).read(MAX_READ).decode(errors="replace")
                files.setdefault(path, set()).add(text)
            # Only padding may follow. Reading it also makes gzip verify its checksum.
            while rest := layer.fileobj.read(1 << 20):
                if rest.count(0) != len(rest):
                    return False
        return True
    except Exception as e:
        if isinstance(e, tuple(UNPACK_ERRORS)):
            return False
        raise


def check_image(r, engine, name, allow):
    """Read every layer of the saved image, so a file deleted by a later layer is still found."""
    cmd = {"docker": ["docker", "save", name], "podman": ["podman", "save", "--format", "docker-archive", name],
           "buildah": ["buildah", "push", name, "docker-archive:/dev/stdout"]}[engine]
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    files, configs, layers, blobs = {}, [], set(), 0
    try:
        with tarfile.open(fileobj=p.stdout, mode="r|") as outer:
            for m in outer:
                if not m.isfile() or m.size == 0:
                    continue
                f = outer.extractfile(m)
                head = f.read(1)
                blob = Rejoin(head, f)
                if head in b"{[" and m.size < 8_000_000:
                    data = head + f.read()
                    try:
                        doc = json.loads(data)
                    except ValueError:
                        blob = io.BytesIO(data)   # a layer whose first file name starts with a bracket
                    else:
                        # os "unknown" is what buildx attaches about the build, not an image.
                        if isinstance(doc, dict) and "rootfs" in doc and doc.get("os") != "unknown":
                            configs.append(doc.get("config") or {})
                            layers.update(doc["rootfs"].get("diff_ids") or [])
                        continue
                blobs += read_layer(blob, files)
    except tarfile.TarError:
        pass
    p.stdout.close()
    err = p.stderr.read().decode(errors="replace").strip()
    if p.wait() != 0 or not configs:
        r.fail(name, f"could not read the image with {engine}: {err or 'unexpected format'}")
        return
    if blobs < len(layers):
        r.fail(name, f"{len(layers) - blobs} of {len(layers)} layers could not be read, so the image is not fully checked")
    workdirs = {(c.get("WorkingDir") or "/").strip("/") for c in configs}
    for path in sorted(files):
        problem = next(filter(None, (layer_problem(path, text, workdirs) for text in files[path])), None)
        if problem and not any(fnmatch.fnmatchcase("/" + path, a) for a in allow):
            r.fail(name, f"/{path} ({problem[0]}) is in a layer. {problem[1]}, or accept it with # check: allow=/{path} reason")
    for key in sorted({e.split("=", 1)[0] for c in configs for e in c.get("Env") or [] if e.split("=", 1)[-1]}):
        if secret_name(key):
            r.fail(name, f"environment variable {key} is stored in the image. Set it when the container starts")
    size_cmd = [engine, "image", "inspect", "--format", "{{.Size}}", name]
    if engine == "buildah":
        size_cmd = ["buildah", "images", "--format", "{{.Size}}", name]
    size = subprocess.run(size_cmd, capture_output=True, text=True).stdout.strip().split("\n")[0]
    print(f"  size: {int(size) / 1e6:.1f} MB" if size.isdigit() else f"  size: {size or 'unknown'}")


class Rejoin(io.RawIOBase):
    """A stream with its first bytes put back."""
    def __init__(self, head, rest):
        self.head, self.rest = head, rest

    def read(self, n=-1):
        if n is None or n < 0:
            head, self.head = self.head, b""
            return head + self.rest.read()
        head, self.head = self.head[:n], self.head[n:]
        return head + self.rest.read(n - len(head)) if n > len(head) else head


# --- Main -------------------------------------------------------------------------------------------------------------

def contexts_for(df, compose):
    if df.context:
        return [(os.path.normpath(os.path.join(os.path.dirname(df.path), df.context)), "comment")]
    return compose.get(os.path.realpath(df.path)) or [(os.path.dirname(df.path), None)]


def is_dockerfile(b):
    return not b.endswith("ignore") and bool(re.fullmatch(r"(docker|container)file(\.[\w.-]+)?|.+\.(docker|container)file", b, re.I))


def main(argv):
    images, root, listing = [], None, None
    while argv:
        a = argv.pop(0)
        if a in ("--image", "--list-context"):
            if not argv:
                usage(f"Option {a} needs a value")
            if a == "--image":
                images.append(argv.pop(0))
            else:
                listing = argv.pop(0)
        elif a.startswith("-"):
            usage(f"Unknown option: {a}")
        elif root is None:
            root = a
        else:
            usage(f"More than one folder: {root} and {a}")
    if listing:
        if not os.path.isfile(listing):
            usage(f"Not a file: {listing}")
        df = Dockerfile(os.path.abspath(listing))
        top = root or os.getcwd()
        ctx = contexts_for(df, {} if df.context else compose_contexts(os.path.abspath(top)))[0][0]
        ig = Ignore(ignore_file(df.path, ctx))
        for p in walk_files(ctx, ()):
            rel = os.path.relpath(p, ctx)
            if not ig.match(rel):
                print(rel)
        return 0
    root = os.path.abspath(root or ".")
    if not os.path.isdir(root):
        usage(f"Not a folder: {root}")
    dockerfiles = [Dockerfile(p) for p in walk_files(root) if is_dockerfile(os.path.basename(p))]
    if not dockerfiles and not images:
        usage(f"No Dockerfile found under {root}")
    r = Report()
    compose = compose_contexts(root)
    for df in dockerfiles:
        print(f"==> {os.path.relpath(df.path, root)}" + (" (development image)" if df.dev else ""))
        for ctx, source in contexts_for(df, compose):
            source = {None: "", "comment": " (from comment)"}.get(source) if source in (None, "comment") else f" (from {os.path.relpath(source, root)})"
            print(f"  context: {os.path.relpath(ctx, root)}{source}")
            if os.path.isdir(ctx):
                before = r.repeats
                check_context(r, root, df, ctx)
                if r.repeats > before:
                    print(f"  {r.repeats - before} more listed above: another Dockerfile uses the same context")
            else:
                r.fail(os.path.relpath(df.path, root), f"build context does not exist: {ctx}")
        check_dockerfile(r, root, df)
    if images:
        engine = find_engine()
        allow = [a for df in dockerfiles for a in df.allow if a.startswith("/")]
        for name in images:
            print(f"==> image {name} ({engine})")
            check_image(r, engine, name, allow)
    print(f"\n{r.fails} failed, {r.warns} warnings.")
    return 1 if r.fails else 0


sys.exit(main(sys.argv[1:]))
PY
