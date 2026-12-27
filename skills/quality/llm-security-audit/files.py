"""Which files of a repository are read, and as what.

Only files git tracks count, so build output and local secrets stay out. `.env` files are reported by name and never
opened. Whatever is skipped although it could matter is returned with the reason, and the rest is counted by type, so
nothing goes missing silently.
"""
import codecs
import os
import re
import subprocess
from collections import Counter, namedtuple
from fnmatch import fnmatch
from pathlib import Path, PurePosixPath

MAX_BYTES = 1_000_000

LANGUAGES = {
    "python": ".py",
    "typescript": ".ts .tsx .js .jsx .mjs .cjs .mts .cts .vue .svelte .astro",
    "csharp": ".cs .razor .cshtml",
}
SOURCE = {suffix: language for language, suffixes in LANGUAGES.items() for suffix in suffixes.split()}
UNSUPPORTED = set(
    ".go .java .kt .kts .groovy .gradle .scala .clj .cljs .rb .rs .php .swift .m .mm .ex .exs .erl .hs .ml .fs .fsx .vb "
    ".dart .lua .pl .pm .r .jl .nim .zig .c .cc .cpp .ipynb".split())
CONFIG = set(
    ".json .jsonc .yaml .yml .toml .ini .cfg .config .properties .tf .tfvars .hcl .csproj .html .htm "
    ".sh .bash .zsh .fish .ps1 .bat .cmd".split())
LOCK_FILES = {"package-lock.json", "npm-shrinkwrap.json", "pnpm-lock.yaml", "packages.lock.json"}
AGENT_FOLDERS = {".claude", ".cursor", ".codex", ".gemini", ".vscode", ".opencode", ".windsurf", ".kiro", ".roo", ".zed"}
AGENT_FILES = {".mcp.json", "opencode.json", "opencode.jsonc"}
ENV_TEMPLATES = {"example", "sample", "template", "dist", "schema", "defaults", "tpl", "vault"}
PROGRAMS = (  # what the first line of a program without a suffix says it is
    (re.compile(r"\bpython"), "source", "python"),
    (re.compile(r"\b(?:node|deno|bun|tsx|ts-node)\b"), "source", "typescript"),
    (re.compile(r"\b(?:sh|bash|zsh|dash|ksh|fish|pwsh)\b"), "config", None),
    (re.compile(r"^#!"), "unsupported", None),
)
THIRD_PARTY = {"node_modules", "vendor"}
TESTS = re.compile(
    r"(?:^|/)(?:tests?|__tests__|e2e|fixtures|cassettes|testdata|[\w.]+\.Tests?)/"
    r"|(?:^|/)(?:test_[^/]*|[^/]*_test|conftest)\.\w+$|\.(?:test|spec)\.\w+$|Tests?\.cs$")

File = namedtuple("File", "path kind language")
Collected = namedtuple("Collected", "files not_read untracked other")


class CannotAudit(Exception):
    """The repository can't be listed at all."""


class NotRead(Exception):
    """One file can't be read as text."""


def classify(path):
    """The File for a path, or None if files like it are not looked at."""
    pure = PurePosixPath(path)
    name, suffix = pure.name, pure.suffix.lower()
    if name == ".env" or name.startswith(".env.") or suffix == ".env":
        return None if ENV_TEMPLATES.intersection(name.split(".")) else File(path, "env", None)
    if name in LOCK_FILES:
        return None
    if suffix in SOURCE:
        return File(path, "source", SOURCE[suffix])
    if suffix in UNSUPPORTED:
        return File(path, "unsupported", None)
    if suffix in CONFIG or name.startswith("Dockerfile") or name == "Makefile":
        in_agent_folder = AGENT_FOLDERS.intersection(pure.parts[:-1])
        return File(path, "agent-config" if in_agent_folder or name in AGENT_FILES else "config", None)
    return None


def program(repo, path):
    """The File for a program without a suffix, judged by its first line."""
    target = Path(repo) / path
    try:
        if target.is_symlink() or not target.is_file():
            return None
        with open(target, "rb") as lines:
            first = lines.readline(200).decode("utf-8", "replace")
    except OSError:
        return None
    if not first.startswith("#!"):
        return None
    return next(File(path, kind, language) for pattern, kind, language in PROGRAMS if pattern.search(first))


def in_tests(path):
    return bool(TESTS.search(path))


def git(repo, *args):
    # The repository's own git config is not trusted. It can name a program for fsmonitor, and one for fetching objects
    # that a partial clone lacks. The caller's GIT_DIR and the like would point git at another repository.
    command = ["git", "-c", "core.fsmonitor=false", "-C", str(repo), *args]
    kept = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
    environment = {**kept, "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": "none", "GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C"}
    try:
        done = subprocess.run(command, capture_output=True, env=environment)
    except OSError as error:
        raise CannotAudit(f"git can't be started: {error}") from error
    said = done.stderr.decode(errors="replace").strip()
    if done.returncode or re.search(r"^(?:error|fatal):", said, re.MULTILINE):  # it can fail and still return 0
        raise CannotAudit(said or "git failed")
    return [entry for entry in done.stdout.decode("utf-8", "surrogateescape").split("\0") if entry]


def third_party(path):
    """The third-party folder a path is in, such as `web/node_modules/`, or None."""
    parts = PurePosixPath(path).parts[:-1]
    first = next((n for n, part in enumerate(parts) if part in THIRD_PARTY), None)
    return None if first is None else "/".join(parts[:first + 1]) + "/"


def type_of(path):
    name = PurePosixPath(path).name
    return "lock files" if name in LOCK_FILES else PurePosixPath(path).suffix.lower() or "without suffix"


def skip_reason(repo, path, mode, file, exclude):
    if any(fnmatch(path, pattern) for pattern in exclude):
        return "excluded by --exclude"
    if mode == "160000":
        return "a git submodule, audit it on its own"
    if mode == "120000":
        return "a symbolic link"
    if file is None:
        return None
    if third_party(path):
        return "third-party code"
    if path.endswith(".min.js"):
        return "minified"
    try:
        size = (Path(repo) / path).stat().st_size
    except OSError:
        return "tracked, but not in the working tree"
    return f"larger than {MAX_BYTES // 1_000_000} MB" if size > MAX_BYTES else None


def collect(repo, exclude=()):
    files, not_read, other = [], {}, Counter()
    entries = dict.fromkeys(git(repo, "ls-files", "-z", "--stage"))
    seen = set()
    for entry in entries:
        meta, path = entry.split("\t", 1)
        if path in seen:  # a merge conflict lists a path once per side
            continue
        seen.add(path)
        mode = meta.split(" ", 1)[0]
        file = classify(path)
        if file is None and mode == "100755" and not PurePosixPath(path).suffix:
            file = program(repo, path)
        reason = skip_reason(repo, path, mode, file, exclude)
        if reason:
            not_read[third_party(path) if reason == "third-party code" else path] = reason
        elif file:
            files.append(file)
        else:
            other[type_of(path)] += 1
    untracked = []
    for path in git(repo, "ls-files", "-z", "--others", "--exclude-standard"):
        file = classify(path)
        if path.endswith("/") or (file and file.kind != "env"):  # a path with a slash at the end is another repository
            untracked.append(path)
        elif file is None and not PurePosixPath(path).suffix and os.access(Path(repo) / path, os.X_OK) and program(repo, path):
            untracked.append(path)
    return Collected(files, list(not_read.items()), untracked, dict(other))


def read(repo, file):
    """The text of a file. Never follows a link out of the repository."""
    root = Path(repo).resolve()
    target = root / file.path
    try:
        if not target.resolve().is_relative_to(root):
            raise NotRead("reached through a symbolic link out of the repository")
        data = target.read_bytes()
    except OSError as error:
        raise NotRead(error.strerror or "can't be opened") from error
    if data.startswith((codecs.BOM_UTF32_LE, codecs.BOM_UTF32_BE)):
        return data.decode("utf-32", "replace")
    if data.startswith((codecs.BOM_UTF16_LE, codecs.BOM_UTF16_BE)):
        return data.decode("utf-16", "replace")
    if b"\0" in data:
        raise NotRead("not a text file")
    return data.decode("utf-8-sig", "replace")
