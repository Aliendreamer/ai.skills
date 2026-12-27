"""The four rules that can fail a run on their own, the masking of keys, and accepted exceptions.

Only clear-cut problems belong here. A rule that also hits clean code is a lead, not a failure.
"""
import io
import json
import re
import tokenize
from bisect import bisect_right
from collections import namedtuple
from functools import lru_cache

from files import in_tests


class Finding(namedtuple("Finding", "level rule kind path line text checks accepted", defaults=(None,))):
    __slots__ = ()

    @property
    def id(self):
        return f"{self.rule}:{self.path}:{self.line}"


CHECKS = {
    "provider-key": ("secret-exposure",),
    "env-tracked": ("secret-exposure",),
    "mcp-unpinned": ("tool-supply",),
    "sandbox-off": ("code-isolation", "safe-writes"),
}


@lru_cache(maxsize=4)
def line_starts(text):
    return [0, *(match.end() for match in re.finditer("\n", text))]


def line_of(text, offset):
    return bisect_right(line_starts(text), offset)


def line_text(text, line):
    starts = line_starts(text)
    return text[starts[line - 1]:starts[line] if line < len(starts) else len(text)].strip()


# --- Keys ------------------------------------------------------------------------------------------------------------

KEY = re.compile(
    r"(?:(?<![A-Za-z0-9])|(?<=\\[nrt]))(?:"  # `\n` in a string is a letter in the source
    r"sk-(?:ant|proj|svcacct|admin|or-v1|lf)-(?P<a>[\w-]{20,})"
    r"|sk-(?P<b>[A-Za-z0-9]{32,})"
    r"|AIza(?P<google>[\w-]{35})"
    r"|(?:gsk_|xai-|pplx-)(?P<c>[A-Za-z0-9]{40,})"
    r"|(?:hf_|r8_)(?P<d>[A-Za-z0-9]{30,})"
    r"|nvapi-(?P<e>[\w-]{40,})"
    r"|ABSK(?P<f>[A-Za-z0-9+/]{60,}=*)"
    r")"
)
PLACEHOLDER = re.compile(r"your|example|placeholder|dummy|fake|test|xxxx|1234567|abcdef", re.IGNORECASE)
OTHER_SECRETS = (  # not a failure, but not for the output either
    re.compile(r"(?P<keep>://)[^\s/@\"'<>]{1,300}(?=@)"),
    re.compile(r"(?P<keep>\bgh[opsur]_|\bgithub_pat_|\bglpat-|\bnpm_|\bxox[abeprs]-|\bAKIA|\beyJ)[\w.-]{12,}"),
    re.compile(r"""(?P<keep>(?:(?:api|access|account|secret)[-_]?key|secret|token|password|passwd|pwd|authorization)["']?\s{0,5}"""
               r"""(?:[:=]|=>)\s{0,5}["'])[^"'\n…]{6,}(?=["'])""", re.IGNORECASE),
    re.compile(r"(?P<keep>\b(?:Bearer|Basic)\s{1,5})[\w.~+/=-]{8,}"),
    re.compile(r"(?P<keep>\bbearer\s{1,5})(?=[\w.~+/=-]{0,200}\d)[\w.~+/=-]{8,}", re.IGNORECASE),
    re.compile(r"""(?P<keep>\bauthorization["']?\s{0,5}[:=]\s{0,5}["']?(?:[\w-]{1,20}\s{1,5})?)[\w.~+/=-]{8,}""", re.IGNORECASE),
    # Without quotes it may be a name such as `settings.key`, so it needs a digit.
    re.compile(r"(?P<keep>(?:api|access|account|secret)[-_]?key\s{0,5}:\s{0,5})(?![\w.]{1,80}[(\[]|[A-Za-z_]\w{0,80}\.[A-Za-z_])"
               r"(?=[\w.~+/=-]{0,200}\d)[\w.~+/=-]{8,}", re.IGNORECASE),
    re.compile(r"(?P<keep>(?:password|pwd|account_?key|access_?key)=)(?![\w.]{1,80}[.(\[])[^\s;\"'(),{}$]{4,}", re.IGNORECASE),
)
FIREBASE = re.compile(r"firebase|authDomain|mobilesdk", re.IGNORECASE)


def mask(text):
    """The text without secrets. Everything that is printed or saved goes through here, before it is shortened."""
    text = KEY.sub(lambda match: match[0][:6] + "…", text)
    for pattern in OTHER_SECRETS:
        text = pattern.sub(lambda match: match["keep"] + "…", text)
    return text


@lru_cache(maxsize=256)
def shown_line(text, line):
    """A line as it is printed. One long line can hold thousands of findings, so it is masked only once."""
    return mask(line_text(text, line))[:200]


def is_random(body):
    mixed = re.search(r"\d", body) or (re.search("[a-z]", body) and re.search("[A-Z]", body))
    return bool(len(set(body)) >= 10 and mixed and not PLACEHOLDER.search(body))


def provider_keys(text):
    for match in KEY.finditer(text):
        if not is_random(next(group for group in match.groups() if group)):
            continue
        around = text[max(0, match.start() - 400):match.end() + 400]
        # Google uses one key format. A Firebase web key is meant to be public, so somebody has to look.
        level = "LEAD" if match["google"] and FIREBASE.search(around) else "FAIL"
        yield level, line_of(text, match.start()), None


# --- MCP servers -----------------------------------------------------------------------------------------------------

NPX_VALUES = "--registry --cache --prefix --userconfig --loglevel -w --workspace"
UVX_VALUES = ("--python -p --with-requirements --with-editable --index-url -i --index --default-index --extra-index-url "
              "--find-links -f --env-file --constraints -c --overrides --cache-dir --directory --project --config-file "
              "--index-strategy --keyring-provider --link-mode --resolution --prerelease --exclude-newer --python-preference "
              "--color --refresh-package --upgrade-package -P")
DOCKER_VALUES = ("-e --env --env-file -v --volume --volumes-from --mount --tmpfs --name -p --publish --expose --network --net "
                 "--network-alias --link --ip --dns -w --workdir -u --user --group-add --entrypoint --platform -m --memory "
                 "--memory-swap --shm-size --cpus --cpu-shares -c --cpuset-cpus --gpus --device -l --label --add-host -h "
                 "--hostname --pull --cap-add --cap-drop --security-opt --runtime --pids-limit --pid --ipc --userns --uts "
                 "--cgroupns --isolation --restart --ulimit --sysctl --log-driver --log-opt --stop-signal --stop-timeout "
                 "--cidfile --health-cmd --health-interval --health-timeout --health-retries")
RUNNERS = (  # what starts a package, the options of it that take a value, and those that name the package
    (("npx",), "-c --call " + NPX_VALUES, "-p --package", "npm"),
    (("pnpx",), "", "--package", "npm"),
    (("bunx",), "", "-p --package", "npm"),
    (("bun", "x"), "", "-p --package", "npm"),
    (("pnpm", "dlx"), "", "--package", "npm"),
    (("yarn", "dlx"), "", "-p --package", "npm"),
    (("npm", "exec"), NPX_VALUES, "--package", "npm"),
    (("uvx",), UVX_VALUES, "--from", "python"),
    (("uv", "tool", "run"), UVX_VALUES, "--from", "python"),
    (("pipx", "run"), "--python --index-url -i --pip-args", "--spec", "python"),
    (("docker", "run"), DOCKER_VALUES, "", "image"),
    (("docker", "container", "run"), DOCKER_VALUES, "", "image"),
)
SWITCHES = set(  # options without a value
    "-y --yes -q --quiet -s --silent --verbose --offline --prefer-offline --prefer-online --ignore-existing --bun -- "
    "--isolated --no-cache --refresh -U --upgrade --native-tls --no-config --no-progress --managed-python "
    "--rm --init --privileged --read-only --interactive --tty --detach -P --publish-all --no-healthcheck "
    "--oom-kill-disable --sig-proxy".split())
DOCKER_LETTERS = re.compile(r"^-[itdPq]+$")
INSTALLED = {"--no-install", "--no"}  # only what the project itself has installed
SCRIPT_RUNNERS = {"tsx", "ts-node", "ts-node-esm", "vite-node", "nodemon", "node", "bun", "deno", "esno", "python", "mcp", "fastmcp"}
EXACT = {
    "npm": re.compile(r"^(@[^/@]+/)?[^@]+@v?\d+\.\d+\.\d+[\w.+-]*$|#[0-9a-f]{40}$"),
    "python": re.compile(r"^[^=@]+(\[[^\]]*\])?(==|@)\d+(\.\w+)+$|^git\+.*@[0-9a-f]{40}\b"),
    "image": re.compile(r"@sha256:[0-9a-f]{64}$|^(.*/)?[^/:]+:(?!latest$)[\w.-]+$"),
}
LOCAL = re.compile(r"^(?:\.{1,2}$|\.{0,2}/|~|[A-Za-z]:[\\/]|file:)")  # `chart.js` is a package, `./chart.js` is a file
SCRIPT = re.compile(r"^(?!.*://).*\.(?:[cm]?[jt]sx?|py)$")


def unpinned_package(words):
    """(level, package) if a command line starts a package without an exact version, else None."""
    words = [str(word) for word in words]
    if words[:1] and re.split(r"[\\/]", words[0])[-1].lower() in ("cmd", "cmd.exe") and words[1:2] in (["/c"], ["/C"]):
        words = words[2:]
    if not words:
        return None
    words[0] = re.sub(r"\.(cmd|exe)$", "", re.split(r"[\\/]", words[0])[-1])
    for start, with_value, names_package, family in RUNNERS:
        if tuple(words[:len(start)]) == start:
            return judge(words[len(start):], with_value.split(), names_package.split(), family)
    return None


def judge(words, with_value, names_package, family):
    """Every package a runner installs has to be pinned, not only the one it starts."""
    main, extra, doubt = [], [], None
    rest = iter(words)
    for word in rest:
        option, _, value = word.partition("=")
        if word in INSTALLED and family == "npm":
            return None
        if option in names_package:
            main.append(value or next(rest, ""))
        elif option == "--with" and family == "python":
            extra += (value or next(rest, "")).split(",")
        elif word.startswith("-"):
            if option == "--with-requirements":
                doubt = "can't tell, because the packages are in a requirements file"
            if word in with_value:
                next(rest, None)
            elif not value and word not in SWITCHES and not (family == "image" and DOCKER_LETTERS.search(word)):
                # Whether the next word belongs to this option decides which word is the package.
                doubt = f"can't tell, because of the option {word}"
                break
        else:
            own_script = word in SCRIPT_RUNNERS and any(LOCAL.search(w) or SCRIPT.search(w) for w in rest)
            if not main and not own_script:  # after `--package x` the first word is only the command to run
                main.append(word)
            break
    for package in main + extra:
        unknown = not package or "$" in package or "{" in package
        if not (unknown or LOCAL.search(package) or EXACT[family].search(package)):
            return "FAIL", package
    return ("LEAD", doubt) if doubt else None


def plain_json(text):
    """JSON with comments and trailing commas blanked out, so every offset stays the same."""
    token = re.compile(r'"(?:\\.|[^"\\\n])*(?:"|(?=\n)|\\?\Z)|//[^\n]*|/\*.*?(?:\*/|\Z)', re.DOTALL)
    text = token.sub(lambda m: m[0] if m[0][0] == '"' else re.sub(r"[^\n]", " ", m[0]), text)
    comma = re.compile(r'"(?:\\.|[^"\\\n])*(?:"|(?=\n)|\\?\Z)|,(?=\s*[}\]])')
    return comma.sub(lambda m: m[0] if m[0][0] == '"' else " ", text)


def servers_in_json(node):
    if isinstance(node, list):
        for item in node:
            yield from servers_in_json(item)
    elif isinstance(node, dict):
        for key, value in node.items():
            if key in ("mcpServers", "mcp_servers", "servers", "context_servers", "mcp") and isinstance(value, dict):
                for name, server in value.items():
                    if isinstance(server, dict) and server.get("command"):
                        yield name, server
            yield from servers_in_json(value)


COMMAND = re.compile(
    r"""(?<![\w-])["']?command["']?\s*(?:[:=]\s*|,\s*)["']?(?P<command>[\w./\\:-]+)["']?""", re.IGNORECASE)
POSITIONAL = re.compile(r"""MCPServerStdio\s*\(\s*["'](?P<command>[\w./\\:-]+)["']""")
ARGS_LIST = re.compile(r"""["']?arg(?:ument)?s["']?\s*[:=]\s*(?:new\s*(?:\w*\[\])?\s*)?[\[{(]([^\]})]*)""", re.IGNORECASE)
ARGS_YAML = re.compile(r"""args\s*:\s*\n((?:\s*-\s+.*(?:\n|$))+)""")


def servers_in_text(text):
    """MCP servers in code, YAML and TOML: a command with arguments soon after the word MCP or a stdio transport."""
    for pattern in (COMMAND, POSITIONAL):
        for match in pattern.finditer(text):
            before = text[max(0, match.start() - 500):match.end()]
            if not re.search(r"mcp|StdioServer|StdioClient", before, re.IGNORECASE):
                continue
            after = text[match.end():match.end() + 500]
            following = COMMAND.search(after)
            after = after[:following.start()] if following else after
            if listed := ARGS_LIST.search(after):
                args = re.findall(r"""["']([^"']*)["']""", listed[1])
            elif listed := ARGS_YAML.search(after):
                args = [line.split("-", 1)[1].strip().strip("\"'") for line in listed[1].strip().split("\n")]
            else:
                continue
            yield match.start("command"), [match["command"], *args]


def unpinned_servers(text, path):
    if path.endswith((".json", ".jsonc")):
        plain = plain_json(text)
        try:
            servers = list(servers_in_json(json.loads(plain)))
        except (ValueError, RecursionError):
            servers = None
        if servers is not None:
            for name, server in servers:
                command, args = server["command"], server.get("args")
                words = command if isinstance(command, list) else str(command).split()
                if found := unpinned_package([*words, *(args if isinstance(args, list) else [])]):
                    at = re.search(re.escape(json.dumps(name)) + r'\s*:\s*\{[^}]*?"command"', plain)
                    yield line_of(plain, at.end() if at else 0), *found
            return
    for offset, words in servers_in_text(text):
        if found := unpinned_package(words):
            level, package = found
            shown = re.search(r"placeholder|example", text[max(0, offset - 300):offset], re.IGNORECASE)
            yield line_of(text, offset), "LEAD" if shown else level, package


# --- Sandbox and approvals switched off ------------------------------------------------------------------------------

SANDBOX_OFF = re.compile(
    r"--dangerously-skip-permissions\b|--dangerously-bypass-approvals-and-sandbox\b"
    r"""|--permission-mode["',\s=]{1,9}bypassPermissions\b|--sandbox["',\s=]{1,9}danger-full-access\b"""
    r"""|\b(?:codex|gemini|copilot|cursor-agent|qwen)\b[^\n]{0,300}?[\s"',]--yolo\b"""
    r"""|(?P<setting>\b(?:permission_?mode|default_?mode)["']?\s{0,9}[:=]\s{0,9}["']bypassPermissions["']"""
    r"""|\bsandbox_?mode["']?\s{0,9}[:=]\s{0,9}["']danger-full-access["']"""
    r"""|\ballow_dangerous_code\s{0,9}[:=]\s{0,9}true\b"""
    r"""|\ballow_?dangerously_?skip_?permissions["']?\s{0,9}[:=]\s{0,9}true\b)""",
    re.IGNORECASE,
)
CODING_AGENT = re.compile(r"(?<![a-z])(?:claude|codex|gemini|copilot|cursor-agent|qwen)(?![a-z])", re.IGNORECASE)
FORBIDS = re.compile(r"\braise\b|\bthrow\b|\bassert|not allowed|never|den(?:y|ied)|block|forbid|disallow|reject|refus|\bban",
                     re.IGNORECASE)


SHELL = re.compile(r"\.(?:sh|bash|zsh|fish|ps1|bat|cmd)$|(?:^|/)(?:Dockerfile[^/]*|Makefile)$")
SHELL_TOKEN = re.compile(r"""\\[\s\S]|\$\(|[<>]&|&>|["'`;|&\n()]""")
ONLY_PRINTS = re.compile(r"(?:[ \t]|\\\n)*(?:(?:RUN|if|elif|then|else|do|while|until|[!@{]|>&2)(?:[ \t]|\\\n)*)*"
                         r"(?:echo|printf|e?grep|die|Write-\w+)\b")
# `never` here means that nobody is asked, which makes it worse.
NEVER_ASK = re.compile(r"""(?:--ask-for-approval|(?<![\w-])-a|\bapproval_?policy)["',\s=:]{1,9}never\b""", re.IGNORECASE)


def shell_commands(code):
    """(starts, prints): where each command of a shell script starts, and whether it only prints its arguments."""
    starts, prints, quote, outer = [0], [bool(ONLY_PRINTS.match(code))], None, []

    def begin(offset, value=None):
        starts.append(offset)
        prints.append(bool(ONLY_PRINTS.match(code, offset)) if value is None else value)

    for match in SHELL_TOKEN.finditer(code):
        token = match[0]
        if token == "\n":  # a string over several lines counts as code, which is the safe side
            quote, outer = None, []
            begin(match.end())
        elif quote == "'":
            if token in ("'", "\\'"):
                quote = None
        elif token == '"':
            quote = None if quote else '"'
        elif token == "'" and not quote:
            quote = "'"
        elif (token == ")" and not quote or token == "`") and outer and outer[-1][0] == token:
            _, quote, value = outer.pop()
            begin(match.end(), value)
        elif token in ("$(", "`") or token == "(" and not quote:  # runs, even inside the text of an echo
            outer.append(("`" if token == "`" else ")", quote, prints[-1]))
            quote = None
            begin(match.end())
        elif token in (";", "|", "&", ")") and not quote:
            begin(match.end())
    return starts, prints


def switched_off(code, path):
    """(level, line). A flag in a command or a setting fails. One that is only mentioned, such as in a deny list, is a lead."""
    # In a shell script the words around a flag are often the task for the agent, so only a command that prints it counts.
    starts, prints = shell_commands(code) if SHELL.search(path) else (None, None)
    for match in SANDBOX_OFF.finditer(code):
        line = line_of(code, match.start())
        if starts:
            mentioned = prints[bisect_right(starts, match.start()) - 1]
        else:
            before = max(line_starts(code)[max(0, line - 2)], match.start() - 500)  # this line and the one before
            nearby = code[before:match.end()] + code[match.end():match.end() + 200].split("\n")[0]
            mentioned = FORBIDS.search(NEVER_ASK.sub("", nearby))
        used = match["setting"] or CODING_AGENT.search(code[max(0, match.start() - 300):match.end()])
        yield "FAIL" if used and not mentioned else "LEAD", line


# --- Comments --------------------------------------------------------------------------------------------------------

COMMENT_LINE = re.compile(r"^[ \t]*(?:#|//|/\*|\*[ /]|<!--)[^\n]*", re.MULTILINE)
HASH_COMMENT = re.compile(r"""^[ \t]*#[^\n]*|(?<=[ \t])#[^\n"'`]{0,300}$""", re.MULTILINE)
# Strings and regular expressions are matched too, so that a `//` or a quote inside them starts nothing. What is never
# closed runs to the end, of its line for a simple string, and is kept. Otherwise each quote in it would start a new
# search, which takes hours on a long line.
STRINGS = r""""(?:\\.|[^"\\\n])*(?:"|(?=\n)|\\?\Z)|'(?:\\.|[^'\\\n])*(?:'|(?=\n)|\\?\Z)"""
COMMENT = r"(?P<comment>//[^\n]*|/\*.*?(?:\*/|\Z)|<!--.*?(?:-->|\Z)|@\*.*?(?:\*@|\Z))"
TOKENS = {
    "typescript": re.compile(COMMENT + "|" + STRINGS + r"|`(?:\\.|[^`\\])*(?:`|\Z)"
                             r"|[(,=:\[!&|?{;][ \t]*/(?![*/])(?:\\.|\[(?:\\.|[^\]\\\n]){0,100}\]|[^/\\\n\[]){1,300}/", re.DOTALL),
    "csharp": re.compile(COMMENT + r'|"{3}.*?(?:"{3}|\Z)|\$?@\$?"(?:""|[^"])*(?:"|\Z)|' + STRINGS, re.DOTALL),
}
CLOSED = ("*/", "-->", "*@")


def blank(text):
    return re.sub(r"[^\n]", " ", text)


def blank_token(match):
    comment = match["comment"]
    return blank(comment) if comment and (comment.startswith("//") or comment.endswith(CLOSED)) else match[0]


def python_comments(text):
    """(start, end) of each comment and docstring. A docstring is a string that is a statement of its own."""
    starts = line_starts(text)
    before = string = None
    for token in tokenize.generate_tokens(io.StringIO(text).readline):
        span = None
        if token.type in (tokenize.COMMENT, tokenize.STRING):
            span = starts[token.start[0] - 1] + token.start[1], starts[token.end[0] - 1] + token.end[1]
        if token.type == tokenize.COMMENT:
            yield span
        elif token.type != tokenize.NL:
            if string and token.type in (tokenize.NEWLINE, tokenize.ENDMARKER):
                yield string
            own = before in (None, tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT)
            string = span if own else None
            before = token.type


@lru_cache(maxsize=4)
def without_comments(file, text):
    """The text with comments blanked out, so that every offset stays the same."""
    if file.language in TOKENS:
        return TOKENS[file.language].sub(blank_token, text)
    if file.language == "python":
        try:
            spans = list(python_comments(text))
        except (tokenize.TokenError, SyntaxError, ValueError):  # not valid Python 3, so only take what is certain
            return HASH_COMMENT.sub(lambda match: blank(match[0]), text)
        parts, end = [], 0
        for start, stop in spans:
            parts += [text[end:start], blank(text[start:stop])]
            end = stop
        return "".join([*parts, text[end:]])
    if file.path.endswith((".json", ".jsonc")):
        return plain_json(text)
    hashes = file.path.endswith((".sh", ".bash", ".zsh", ".fish", ".yaml", ".yml", ".toml", ".ps1", ".rb", ".ex", ".exs", ".tf"))
    return (HASH_COMMENT if hashes else COMMENT_LINE).sub(lambda match: blank(match[0]), text)


# --- Together --------------------------------------------------------------------------------------------------------


def failures(file, text):
    """What the four rules find in one file. A `.env` file is reported by name; its text is never passed in."""
    if file.kind == "env":
        note = "an environment file is tracked by git"
        level = "LEAD" if in_tests(file.path) else "FAIL"
        return [Finding(level, "env-tracked", "rule", file.path, 0, note, CHECKS["env-tracked"])]
    found = [(level, "provider-key", line, note) for level, line, note in provider_keys(text)]
    code = without_comments(file, text)
    for line, level, package in unpinned_servers(code, file.path):
        found.append((level, "mcp-unpinned", line, f"MCP server package without an exact version: {package}"))
    for level, line in switched_off(code, file.path):
        found.append((level, "sandbox-off", line, None))
    findings = {}
    for level, rule, line, note in found:
        if rule != "provider-key" and (file.kind == "agent-config" or in_tests(file.path)):
            level = "LEAD"
        note = mask(note)[:200] if note else shown_line(text, line)
        if file.kind == "agent-config" and level == "LEAD":
            note += " (config of a coding agent, see llm-setup-audit)"
        finding = Finding(level, rule, "rule", file.path, line, note, CHECKS[rule])
        if finding.id not in findings or level == "FAIL":  # a lead must not hide a failure on the same line
            findings[finding.id] = finding
    return list(findings.values())


ACCEPT = re.compile(r"llm-audit:\s*accept\s+([\w-]+)\s+--[ \t]*(.*)")


def accept(findings, text, options):
    """Mark the findings somebody accepted with a reason, in a comment or by `--accept RULE:PATH=REASON`."""
    lines = text.split("\n")

    def reason(finding):
        if given := options.get((finding.rule, finding.path)):
            return given
        for number in (finding.line, finding.line - 1):
            if not 1 <= number <= len(lines):
                continue
            line = lines[number - 1]
            if number != finding.line and not COMMENT_LINE.match(line):
                continue
            match = ACCEPT.search(line)
            if match and match[1] == finding.rule:
                if written := re.split(r"\*/|-->", match[2])[0].strip():
                    return written
        return None

    def accepted(finding):
        why = reason(finding) if finding.level == "FAIL" else None
        return finding._replace(accepted=why and mask(why))

    return [accepted(finding) for finding in findings]
