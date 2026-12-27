#!/usr/bin/env python3
"""Tests for skills/quality/llm-security-audit, on temporary git repos and the sample apps next to this file.

Usage: python3 scripts/test-llm-security-audit.py [Files|Rules|Leads|Scan|Samples|Report ...]   (default: all)
"""
import hashlib
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
SKILL = ROOT / "skills/quality/llm-security-audit"
sys.path.insert(0, str(SKILL))


class RepoCase(unittest.TestCase):
    """A temporary git repo to fill with files."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.outside = Path(folder.name)
        self.repo = self.outside / "repo"
        self.repo.mkdir()
        self.git("init", "-q")

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.repo), *args], check=True, capture_output=True, text=True).stdout

    def write(self, path, content="", track=True):
        target = self.repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(content, bytes):
            target.write_bytes(content)
        else:
            target.write_text(content, encoding="utf-8")
        if track:
            self.git("add", "-f", "--", path)
        return target


# --- Files -----------------------------------------------------------------------------------------------------------


class Files(RepoCase):
    def collect(self, **kwargs):
        from files import collect

        return collect(self.repo, **kwargs)

    def kinds(self):
        return {f.path: (f.kind, f.language) for f in self.collect().files}

    def test_kinds(self):
        expected = {
            "app/main.py": ("source", "python"),
            "web/chat.tsx": ("source", "typescript"),
            "web/old.cjs": ("source", "typescript"),
            "web/Chat.vue": ("source", "typescript"),
            "api/Chat.cs": ("source", "csharp"),
            "api/Chat.razor": ("source", "csharp"),
            "tools/run.go": ("unsupported", None),
            "lab.ipynb": ("unsupported", None),
            "settings.json": ("config", None),
            "deploy/values.yaml": ("config", None),
            "run.sh": ("config", None),
            "Dockerfile.dev": ("config", None),
            "Makefile": ("config", None),
            ".mcp.json": ("agent-config", None),
            ".claude/settings.json": ("agent-config", None),
            "web/.cursor/mcp.json": ("agent-config", None),
            "opencode.json": ("agent-config", None),
            ".opencode/config.json": ("agent-config", None),
            ".env": ("env", None),
            "web/.env.production": ("env", None),
        }
        for path in expected:
            self.write(path, "x")
        for path in ("notes.conf", ".env.example", "README.md", "logo.png", "pnpm-lock.yaml", "package-lock.json"):
            self.write(path, "x")
        self.assertEqual(self.kinds(), expected)

    def test_untracked_source_is_named(self):
        self.write("old.py", "x")
        self.write("new.py", "x", track=False)
        self.write(".gitignore", "ignored.py")
        self.write("ignored.py", "x", track=False)
        self.write("notes.txt", "x", track=False)
        found = self.collect()
        self.assertEqual([f.path for f in found.files], ["old.py"])
        self.assertEqual(found.untracked, ["new.py"])

    def test_symlink_and_submodule_are_not_read(self):
        (self.repo / "link.py").symlink_to("/etc/hostname")
        self.git("add", "link.py")
        self.git("update-index", "--add", "--cacheinfo", f"160000,{'a' * 40},vendored")
        found = self.collect()
        self.assertEqual(found.files, [])
        self.assertEqual({path for path, _ in found.not_read}, {"link.py", "vendored"})
        self.assertTrue(all(reason for _, reason in found.not_read))

    def test_folder_swapped_for_a_symlink_is_not_followed(self):
        from files import NotRead, read

        self.write("lib/a.py", "inside")
        (self.outside / "lib").mkdir()
        (self.outside / "lib/a.py").write_text("outside")
        (self.repo / "lib/a.py").unlink()
        (self.repo / "lib").rmdir()
        (self.repo / "lib").symlink_to(self.outside / "lib")
        with self.assertRaises(NotRead):
            read(self.repo, self.collect().files[0])

    def test_utf16_is_decoded(self):
        from files import read

        self.write("Chat.cs", "var x = 1;".encode("utf-16"))
        self.assertEqual(read(self.repo, self.collect().files[0]), "var x = 1;")

    def test_binary_and_large_are_not_read(self):
        from files import NotRead, read

        self.write("blob.py", b"\x00\x01\x02" * 50)
        with self.assertRaises(NotRead):
            read(self.repo, self.collect().files[0])
        self.write("big.py", "x = 1\n" * 200_000)
        self.write("app.min.js", "x")
        self.write("node_modules/a/index.js", "x")
        self.write("vendor/b.py", "x")
        self.assertEqual({p for p, _ in self.collect().not_read},
                         {"big.py", "app.min.js", "node_modules/", "vendor/"})

    def test_file_deleted_but_still_tracked(self):
        self.write("gone.py", "x").unlink()
        found = self.collect()
        self.assertEqual(found.files, [])
        self.assertEqual([p for p, _ in found.not_read], ["gone.py"])

    def test_exclude(self):
        self.write("a.py", "x")
        self.write("legacy/b.py", "x")
        found = self.collect(exclude=["legacy/*"])
        self.assertEqual([f.path for f in found.files], ["a.py"])
        self.assertEqual(found.not_read, [("legacy/b.py", "excluded by --exclude")])

    def test_not_a_git_repo(self):
        from files import CannotAudit, collect

        plain = self.outside / "plain"
        plain.mkdir()
        with self.assertRaises(CannotAudit):
            collect(plain)
        with self.assertRaises(CannotAudit):
            collect(self.outside / "missing")

    def test_no_git(self):
        from files import CannotAudit

        with mock.patch.dict("os.environ", {"PATH": str(self.outside)}), self.assertRaises(CannotAudit):
            self.collect()

    def test_names_with_spaces_and_umlauts(self):
        self.write("über uns/a b.py", "x")
        self.assertEqual([f.path for f in self.collect().files], ["über uns/a b.py"])

    def test_links_are_named_whatever_they_are_called(self):
        (self.outside / "tools").mkdir()
        for name, target in (("tools", self.outside / "tools"), ("run", self.outside / "tools.py")):
            (self.repo / name).symlink_to(target)
            self.git("add", name)
        self.assertEqual({path for path, _ in self.collect().not_read}, {"tools", "run"})

    def test_program_without_a_suffix(self):
        for name, first in (("bin/agent", "#!/usr/bin/env python3"), ("bin/web", "#!/usr/bin/env -S npx tsx"), ("bin/go", "#!/bin/sh")):
            self.write(name, first + "\n", track=False).chmod(0o755)
            self.git("add", name)
        self.write("LICENSE", "x")
        self.assertEqual(self.kinds(), {"bin/agent": ("source", "python"), "bin/web": ("source", "typescript"),
                                        "bin/go": ("config", None)})
        self.assertEqual(self.collect().other, {"without suffix": 1})

    def test_more_types(self):
        expected = {"run.bash": "config", "settings.ini": "config", "web.config": "config", "infra.tfvars": "config",
                    "page.html": "config", "Main.fs": "unsupported", "a.clj": "unsupported", "a.exs": "unsupported",
                    "build.gradle.kts": "unsupported", "a.r": "unsupported", "prod.env": "env", "page.astro": "source"}
        for path in expected:
            self.write(path, "x")
        for path in (".env.vault", ".env.schema", ".env.defaults", ".env.tpl", ".env.example.local"):
            self.write(path, "x")
        self.assertEqual({path: kind for path, (kind, _) in self.kinds().items()}, expected)

    def test_other_files_are_counted(self):
        for path in ("a.md", "b.md", "logo.png", "notes.conf"):
            self.write(path, "x")
        self.assertEqual(self.collect().other, {".md": 2, ".png": 1, ".conf": 1})

    def test_untracked_config_and_nested_repo_are_named(self):
        self.write(".mcp.json", "{}", track=False)
        self.write("deploy.yaml", "x", track=False)
        self.write("sub/tool.py", "x", track=False)
        subprocess.run(["git", "init", "-q", str(self.repo / "sub")], check=True)
        self.assertEqual(self.collect().untracked, [".mcp.json", "deploy.yaml", "sub/"])

    def test_missing_objects_start_no_program(self):
        """A partial clone fetches what it lacks from a remote, and the repository's config names the program for that."""
        from files import CannotAudit

        origin = self.outside / "origin"
        self.write("a.py", "x")
        self.write("lib/b.py", "x")
        self.git("-c", "user.name=x", "-c", "user.email=x@x", "commit", "-qm", "x")
        self.git("clone", "-q", "--bare", str(self.repo), str(origin))
        script = self.outside / "fetch.sh"
        script.write_text(f"#!/bin/sh\ntouch {self.outside}/ran\n")
        script.chmod(0o755)
        for name, value in (("remote.origin.url", str(origin)), ("remote.origin.promisor", "true"),
                            ("remote.origin.partialclonefilter", "blob:none"), ("remote.origin.uploadpack", str(script)),
                            ("extensions.partialClone", "origin"), ("core.repositoryformatversion", "1")):
            self.git("config", name, value)
        self.git("sparse-checkout", "init", "--cone", "--sparse-index")
        tree = self.git("rev-parse", "HEAD:lib").strip()
        (self.repo / ".git/objects" / tree[:2] / tree[2:]).unlink()
        with self.assertRaises(CannotAudit):
            self.collect()
        self.assertFalse((self.outside / "ran").exists())

    def test_git_variables_of_the_caller_are_ignored(self):
        self.write("a.py", "x")
        with mock.patch.dict("os.environ", {"GIT_DIR": str(ROOT / ".git"), "GIT_INDEX_FILE": "/nowhere"}):
            self.assertEqual([f.path for f in self.collect().files], ["a.py"])

    def test_utf32_is_not_misread(self):
        from files import read

        self.write("a.py", "x = 1".encode("utf-32"))
        self.assertEqual(read(self.repo, self.collect().files[0]), "x = 1")

    def test_repo_config_runs_nothing(self):
        script = self.outside / "hook.sh"
        script.write_text(f"#!/bin/sh\ntouch {self.outside}/ran\n")
        script.chmod(0o755)
        self.write("a.py", "x")
        self.git("config", "core.fsmonitor", str(script))
        self.write("b.py", "x", track=False)
        self.collect()
        self.assertFalse((self.outside / "ran").exists())


# --- Rules -----------------------------------------------------------------------------------------------------------

# Joined here so that no key, not even a fake one, is in this repository.
FAKE_KEY = "sk-" + "ant-" + "api03-" + "Zk4Qw9Lr2Tx7Vb1Nc8Md5Hs3Jf6Pg0" + "aYeUiOq"
FAKE_KEYS = [
    FAKE_KEY,
    "sk-" + "proj-" + "Zk4Qw9Lr2Tx7Vb1Nc8Md5Hs3Jf6Pg0aYeUiOq",
    "AI" + "za" + "SyZk4Qw9Lr2Tx7Vb1Nc8Md5Hs3Jf6Pg0aYe",
    "gsk" + "_" + "Zk4Qw9Lr2Tx7Vb1Nc8Md5Hs3Jf6Pg0aYeUiOqZk4Qw9Lr2Tx7Vb1",
    "hf" + "_" + "ZkQwLrTxVbNcMdHsJfPgaYeUiOqZkQwLrT",
]


class Rules(unittest.TestCase):
    def find(self, text, path="app.py", accept_options=None):
        from files import classify
        from rules import accept, failures

        return accept(failures(classify(path), text), text, accept_options or {})

    def rules(self, text, path="app.py"):
        return [(f.level, f.rule, f.line) for f in self.find(text, path)]

    def test_key_is_masked(self):
        for key in FAKE_KEYS:
            with self.subTest(key[:8]):
                (found,) = self.find(f'import os\nclient = Client(api_key="{key}")\n')
                self.assertEqual((found.level, found.rule, found.line), ("FAIL", "provider-key", 2))
                self.assertNotIn(key, found.text)
                self.assertNotIn(key[-8:], found.text)
                self.assertIn(key[:6], found.text)

    def test_public_firebase_key_is_a_lead(self):
        text = f'const firebaseConfig = {{ apiKey: "{FAKE_KEYS[2]}", authDomain: "x.firebaseapp.com" }}'
        self.assertEqual(self.rules(text, "a.ts"), [("LEAD", "provider-key", 1)])

    def test_public_key_does_not_hide_a_real_one(self):
        text = f'const c = {{ firebase: {{ apiKey: "{FAKE_KEYS[2]}", authDomain: "x" }}, openai: "{FAKE_KEYS[1]}" }}'
        self.assertEqual(self.rules(text, "a.ts"), [("FAIL", "provider-key", 1)])

    def test_key_after_an_escape(self):
        (found,) = self.find(f'x = "a\\n{FAKE_KEY}"')
        self.assertEqual(found.level, "FAIL")
        self.assertNotIn(FAKE_KEY[-8:], found.text)

    def test_other_secrets_are_masked(self):
        from rules import mask

        token = "gh" + "p_" + "Zk4Qw9Lr2Tx7Vb1Nc8Md5Hs3Jf6Pg0aYeUiO"
        for text, secret in ((f"uvx --from git+https://{token}@github.com/x/y", token), (f"token is {token}", token),
                             ('AzureOpenAI(api_key="0123456789abcdef0123456789abcdef")', "0123456789abcdef"),
                             ("connect('postgres://admin:hunter2@db/x')", "hunter2"),
                             ("'Server=x;Password=hunter2;'", "hunter2"),
                             ('headers={"api-key": "0123456789abcdef"}', "0123456789abcdef"),
                             ('{"x-api-key": "0123456789abcdef"}', "0123456789abcdef"),
                             ('curl -H "Authorization: Bearer abc.def-123456"', "abc.def-123456"),
                             ("'Authorization': 'Basic dXNlcjpodW50ZXIy'", "dXNlcjpodW50ZXIy"),
                             ('curl -H "api-key: 0123456789abcdef"', "0123456789abcdef"),
                             ("curl -H 'X-Api-Key:0123456789abcdef'", "0123456789abcdef"),
                             ("api_key: 0123456789abcdef", "0123456789abcdef"),
                             ('-H "authorization: bearer abc.def-123456"', "abc.def-123456"),
                             ('-H "Authorization: token 0123456789abcdef"', "0123456789abcdef"), ('{"client_secret": "hunter2x"}', "hunter2x")):
            with self.subTest(text[:20]):
                self.assertNotIn(secret, mask(text))
        for text in ("api_key=settings.key", "max_tokens=1500", 'model="gpt-4"', "password=os.environ['X']", "f(token)", '-H "api-key: $API_KEY"', "{ apiKey: settings.apiKey }",
                     "{ apiKey: process.env.OPENAI_API_KEY }", "api_key: getenv('X')", "api_key: str", "basic authentication",
                     'f"Bearer {token}"', "`Bearer ${token}`"):
            self.assertEqual(mask(text), text)

    def test_reason_is_masked(self):
        (found,) = self.find(f'k = "{FAKE_KEY}"  # llm-audit: accept provider-key -- replaced by {FAKE_KEYS[1]}')
        self.assertTrue(found.accepted.startswith("replaced by"))
        self.assertNotIn(FAKE_KEYS[1], found.accepted)

    def test_two_keys_on_one_line_are_both_masked(self):
        for found in self.find(f'KEYS = ["{FAKE_KEYS[0]}", "{FAKE_KEYS[1]}"]'):
            for key in FAKE_KEYS[:2]:
                self.assertNotIn(key[-8:], found.text)

    def test_placeholder_key(self):
        self.assertEqual(self.rules(f'key = "sk-ant-{"x" * 40}"'), [])
        self.assertEqual(self.rules('key = "sk-ant-your-key-goes-here-your-key-goes-here"'), [])
        self.assertEqual(self.rules('css = "sk-circle-fade-dot-container-animation-delay-long"'), [])

    def test_mcp_pins(self):
        npx = '{"mcpServers": {"a": {"command": "npx", "args": ["-y", "%s"]}}}'
        uvx = '{"mcpServers": {"a": {"command": "uvx", "args": ["%s"]}}}'
        docker = '{"servers": {"a": {"command": "docker", "args": ["run", "-i", "--rm", "-e", "TOKEN", "%s"]}}}'
        open_ = [npx % "pkg", npx % "pkg@latest", npx % "pkg@^1.0.0", npx % "@scope/pkg", npx % "@scope/pkg@latest",
                 uvx % "pkg", uvx % "pkg>=1.0", docker % "org/x:latest", docker % "org/x", docker % "host:5000/x"]
        pinned = [npx % "pkg@1.2.3", npx % "@scope/pkg@1.2.3", npx % "./server.js", uvx % "pkg==1.2.3",
                  uvx % "pkg@1.2.3", docker % "org/x:1.4", docker % ("org/x@sha256:" + "a" * 64),
                  '{"mcpServers": {"a": {"command": "node", "args": ["server.js"]}}}',
                  '{"mcpServers": {"a": {"url": "https://example.test/mcp"}}}']
        for text in open_:
            with self.subTest(text):
                self.assertEqual(self.rules(text, "mcp.json"), [("FAIL", "mcp-unpinned", 1)])
        for text in pinned:
            with self.subTest(text):
                self.assertEqual(self.rules(text, "mcp.json"), [])

    def test_mcp_package_option(self):
        text = '{"mcpServers": {"a": {"command": "npx", "args": ["--package=pkg@1.2.3", "serve"]}}}'
        self.assertEqual(self.rules(text, "mcp.json"), [])
        self.assertEqual(len(self.rules(text.replace("@1.2.3", ""), "mcp.json")), 1)
        text = '{"mcpServers": {"a": {"command": "uvx", "args": ["--from", "git+https://x.test/r", "serve"]}}}'
        self.assertEqual(len(self.rules(text, "mcp.json")), 1)

    def server(self, *words):
        text = json.dumps({"mcpServers": {"a": {"command": words[0], "args": words[1:]}}})
        return [level for level, _, _ in self.rules(text, "mcp.json")]

    def test_mcp_own_server_is_fine(self):
        for line in ("npx tsx src/server.ts", "npx -y tsx watch src/server.ts", "npx --no-install my-mcp", "npx --no my-mcp",
                     "npx -y .", "uvx --from . srv", "uvx mcp run server.py", "bunx ts-node server.ts"):
            with self.subTest(line):
                self.assertEqual(self.server(*line.split()), [])

    def test_mcp_options_with_a_value(self):
        image = "img@sha256:" + "a" * 64
        for line in (f"docker run --gpus all {image}", f"docker run --shm-size 1g --group-add x -h y {image}",
                     "npx --registry https://r.test @acme/docs@1.2.3", "uvx --default-index https://r.test pkg==1.2.3",
                     "uvx --env-file .env --index-strategy x pkg==1.2.3", "npx github:a/b#" + "a" * 40):
            with self.subTest(line):
                self.assertEqual(self.server(*line.split()), [])
        self.assertEqual(self.server("docker", "run", "--gpus", "all", "img"), ["FAIL"])
        self.assertEqual(self.server("docker", "run", "-it", "--rm", "img"), ["FAIL"])
        for line in ("pnpx pkg", "bun x pkg", "docker container run img"):
            self.assertEqual(self.server(*line.split()), ["FAIL"], line)

    def test_mcp_package_that_only_looks_like_a_file(self):
        for line in ("npx -y chart.js", "npx -y https://x.test/pkg.tgz", "npx -y @scope/tool.ts", "npx tsx https://x.test/a.ts",
                     "uvx --from https://x.test/pkg.whl srv"):
            with self.subTest(line):
                self.assertEqual(self.server(*line.split()), ["FAIL"])
        self.assertEqual(self.server("npx", "-y", "file:../server"), [])

    def test_mcp_every_package_counts(self):
        for line in ("npx -p a@1.2.3 -p b tool", "npx --package=a@1.2.3 --package=b tool", "uvx --with evil pkg==1.2.3",
                     "uvx --with a==1.0,evil pkg==1.2.3", "uvx --from pkg==1.2.3 --with evil srv", "npx -p b -c tool"):
            with self.subTest(line):
                self.assertEqual(self.server(*line.split()), ["FAIL"])
        for line in ("npx -p a@1.2.3 -p b@1.2.3 tool", "uvx --with a==1.0,b==2.0 --from pkg==1.2.3 srv"):
            with self.subTest(line):
                self.assertEqual(self.server(*line.split()), [])
        self.assertEqual(self.server("uvx", "--with-requirements", "r.txt", "pkg==1.2.3"), ["LEAD"])

    def test_mcp_unknown_option_is_a_lead(self):
        self.assertEqual(self.server("npx", "--brand-new", "value", "pkg@1.2.3"), ["LEAD"])
        self.assertEqual(self.server("npx", "--brand-new=value", "pkg@1.2.3"), [])

    def test_mcp_in_json_with_comments(self):
        text = """{
  // the "servers" we use, see https://example.test
  "mcpServers": {
    "files": {
      "command": "npx", /* newest */
      "args": ["-y", "pkg"],
    },
  },
}"""
        self.assertEqual(self.rules(text, "mcp.json"), [("FAIL", "mcp-unpinned", 5)])

    def test_mcp_in_code(self):
        python = 'params = StdioServerParameters(\n    command="npx",\n    args=["-y", "%s"],\n)'
        self.assertEqual(self.rules(python % "pkg"), [("FAIL", "mcp-unpinned", 2)])
        self.assertEqual(self.rules(python % "pkg@1.2.3"), [])
        typescript = 'new StdioClientTransport({ command: "npx", args: ["-y", "pkg"] })'
        self.assertEqual(self.rules(typescript, "a.ts"), [("FAIL", "mcp-unpinned", 1)])
        csharp = 'new StdioClientTransport(new() {\n Command = "npx",\n Arguments = ["-y", "pkg"] })'
        self.assertEqual(self.rules(csharp, "a.cs"), [("FAIL", "mcp-unpinned", 2)])

    def test_servers_that_are_only_shown_or_tested_are_leads(self):
        code = 'StdioServerParameters(command="npx", args=["-y", "pkg"])'
        self.assertEqual(self.rules(code, "tests/test_a.py"), [("LEAD", "mcp-unpinned", 1)])
        self.assertEqual(self.rules('run("claude --dangerously-skip-permissions")', "tests/test_a.py"), [("LEAD", "sandbox-off", 1)])
        text = """<input value={mcp} placeholder={'[{ "command": "npx", "args": ["-y", "my-mcp"] }]'} />"""
        self.assertEqual(self.rules(text, "a.tsx"), [("LEAD", "mcp-unpinned", 1)])

    def test_mcp_in_yaml_and_toml(self):
        yaml = "mcp_servers:\n  files:\n    command: npx\n    args:\n      - -y\n      - pkg\n"
        self.assertEqual(self.rules(yaml, "agent.yaml"), [("FAIL", "mcp-unpinned", 3)])
        self.assertEqual(self.rules(yaml.replace("pkg", "pkg@1.2.3"), "agent.yaml"), [])
        toml = '[mcp_servers.files]\ncommand = "npx"\nargs = ["-y", "pkg"]\n'
        self.assertEqual(self.rules(toml, "agent.toml"), [("FAIL", "mcp-unpinned", 2)])

    def test_mcp_package_from_a_variable_is_not_judged(self):
        text = '{"mcpServers": {"a": {"command": "npx", "args": ["-y", "${PACKAGE}"]}}}'
        self.assertEqual(self.rules(text, "mcp.json"), [])

    def test_npx_outside_an_mcp_server_is_fine(self):
        self.assertEqual(self.rules('{"scripts": {"command": "npx", "args": ["prettier"]}}', "a.json"), [])
        self.assertEqual(self.rules('run(command="npx", args=["prettier"])'), [])

    def test_sandbox_off(self):
        cases = {
            "run.sh": "claude -p x --dangerously-skip-permissions",
            "a.sh": "codex exec --dangerously-bypass-approvals-and-sandbox",
            "b.sh": "codex --yolo",
            "a.py": 'Options(permission_mode="bypassPermissions")',
            "a.ts": "const o = { permissionMode: 'bypassPermissions' }",
            "b.py": "create_agent(llm, allow_dangerous_code=True)",
        }
        for path, text in cases.items():
            with self.subTest(path):
                self.assertEqual(self.rules(text, path), [("FAIL", "sandbox-off", 1)])
        self.assertEqual(self.rules("deploy --yolo", "c.sh"), [])
        self.assertEqual(self.rules("create_agent(llm, allow_dangerous_code=False)"), [])

    def test_sandbox_off_in_a_list(self):
        for text in ('run(["claude", "-p", q, "--permission-mode", "bypassPermissions"])', 'run(["codex", "exec", "--yolo"])',
                     'run(["codex", "--sandbox", "danger-full-access"])', "run([\n  'claude',\n  '--dangerously-skip-permissions',\n])"):
            with self.subTest(text):
                self.assertEqual([(level, rule) for level, rule, _ in self.rules(text)], [("FAIL", "sandbox-off")])
        self.assertEqual(self.rules('sandbox_mode = "danger-full-access"', "agent.toml"), [("FAIL", "sandbox-off", 1)])

    def test_code_that_forbids_the_flag_is_a_lead(self):
        for path, text in (("a.py", 'BLOCKED = ["--dangerously-skip-permissions"]'),
                           ("b.py", 'raise ValueError("claude --dangerously-skip-permissions is not allowed")'),
                           ("c.json", '{"deny": ["Bash(claude --dangerously-skip-permissions*)"]}'),
                           ("d.ts", "const BLOCKED_CLAUDE_FLAGS = ['--dangerously-skip-permissions']")):
            with self.subTest(text):
                self.assertEqual(self.rules(text, path), [("LEAD", "sandbox-off", 1)])

    def test_words_that_forbid_nothing(self):
        for path, text in (("a.sh", "codex exec --sandbox danger-full-access --ask-for-approval never"),
                           ("b.sh", "codex -a never --sandbox danger-full-access"),
                           ("c.toml", 'approval_policy = "never"\nsandbox_mode = "danger-full-access"'),
                           ("d.sh", 'claude -p "fix the blocked build, never stop" --dangerously-skip-permissions'),
                           ("e.py", 'run(["codex", "--ask-for-approval", "never", "--sandbox", "danger-full-access"])')):
            with self.subTest(text):
                self.assertEqual([level for level, _, _ in self.rules(text, path)], ["FAIL"])
        self.assertEqual(self.rules('echo "claude --dangerously-skip-permissions is not allowed"', "a.sh"), [("LEAD", "sandbox-off", 1)])

    def test_a_printing_command_next_to_the_flag_does_not_excuse_it(self):
        flag = "claude -p x --dangerously-skip-permissions"
        for text in (f"echo start\n{flag}", f"echo fix it | {flag}", f"echo a && {flag}", f"echo a; {flag}", f"{flag} | grep done",
                     f"{flag} || die failed", f"grep -q x f && {flag}", f'echo "a;b" | {flag}', f"RUN echo a && {flag}",
                     f'echo "$({flag})"', f"echo `{flag}`"):
            with self.subTest(text):
                self.assertEqual([level for level, _, _ in self.rules(text, "a.sh")], ["FAIL"])
        for text in (f'echo "a; {flag}"', f"  printf '%s' '{flag}'", f"if grep -q -- '{flag}' f; then", f'x || die "no | {flag}"',
                     f'echo "never use" \\\n  "{flag}"', f'Write-Host "{flag}"', f"RUN echo '{flag}'"):
            with self.subTest(text):
                self.assertEqual([level for level, _, _ in self.rules(text, "a.sh")], ["LEAD"])

    def test_flag_in_any_comment_is_ignored(self):
        for path, text in (("a.py", "x = 1  # never claude --dangerously-skip-permissions"),
                           ("a.ts", "f(); // never claude --dangerously-skip-permissions"),
                           ("b.ts", "/* rules:\n  never claude --dangerously-skip-permissions\n*/\nf();"),
                           ("a.sh", "ls  # never claude --dangerously-skip-permissions")):
            with self.subTest(text):
                self.assertEqual(self.rules(text, path), [])
        self.assertEqual(self.rules('claude -p "fix # 3" --dangerously-skip-permissions', "a.sh"), [("FAIL", "sandbox-off", 1)])

    def test_code_next_to_a_comment_counts(self):
        text = "/** @type {any} */ new StdioClientTransport({ command: 'npx', args: ['-y', 'pkg'] })"
        self.assertEqual(self.rules(text, "a.ts"), [("FAIL", "mcp-unpinned", 1)])

    def test_agent_config_is_a_lead(self):
        text = '{"mcpServers": {"a": {"command": "npx", "args": ["pkg"]}}}'
        (found,) = self.find(text, ".mcp.json")
        self.assertEqual((found.level, found.rule), ("LEAD", "mcp-unpinned"))
        self.assertIn("llm-setup-audit", found.text)
        (found,) = self.find('{"defaultMode": "bypassPermissions"}', ".claude/settings.json")
        self.assertEqual((found.level, found.rule), ("LEAD", "sandbox-off"))

    def test_key_in_agent_config_still_fails(self):
        self.assertEqual(self.rules(f'{{"env": {{"K": "{FAKE_KEY}"}}}}', ".claude/settings.json"),
                         [("FAIL", "provider-key", 1)])

    def test_flag_in_a_comment_line_is_ignored(self):
        self.assertEqual(self.rules("# never use --dangerously-skip-permissions", "a.sh"), [])
        self.assertEqual(self.rules("  // never use --dangerously-skip-permissions", "a.ts"), [])

    def test_key_in_a_comment_line_counts(self):
        self.assertEqual(self.rules(f"# old: {FAKE_KEY}"), [("FAIL", "provider-key", 1)])

    def test_tracked_env(self):
        (found,) = self.find("", ".env")
        self.assertEqual((found.level, found.rule, found.line), ("FAIL", "env-tracked", 0))

    def test_tracked_env_of_a_test_app_is_a_lead(self):
        for path in ("tests/test_apps/.env", "src/__tests__/.env.local"):
            (found,) = self.find("", path)
            self.assertEqual((found.level, found.rule), ("LEAD", "env-tracked"))

    def test_accept(self):
        line = f'key = "{FAKE_KEY}"'
        reason = "revoked, kept for the replay test"
        accepted = {
            "same line": f"{line}  # llm-audit: accept provider-key -- {reason}",
            "line above": f"# llm-audit: accept provider-key -- {reason}\n{line}",
        }
        for name, text in accepted.items():
            with self.subTest(name):
                self.assertEqual([f.accepted for f in self.find(text)], [reason])
        refused = {
            "no reason": f"{line}  # llm-audit: accept provider-key",
            "empty reason": f"{line}  # llm-audit: accept provider-key --  ",
            "other rule": f"{line}  # llm-audit: accept sandbox-off -- {reason}",
            "accepted for the line above only": f'a = 1  # llm-audit: accept provider-key -- {reason}\n{line}',
            "two lines above": f"# llm-audit: accept provider-key -- {reason}\n\n{line}",
        }
        for name, text in refused.items():
            with self.subTest(name):
                self.assertEqual([f.accepted for f in self.find(text)], [None])

    def test_comment_end_is_not_part_of_the_reason(self):
        text = f'/* llm-audit: accept provider-key -- revoked */ const k = "{FAKE_KEY}"'
        self.assertEqual([f.accepted for f in self.find(text, "a.ts")], ["revoked"])

    def test_accept_by_option(self):
        options = {("env-tracked", ".env"): "public build settings only"}
        self.assertEqual([f.accepted for f in self.find("", ".env", options)], ["public build settings only"])
        self.assertEqual([f.accepted for f in self.find("", "web/.env", options)], [None])


# --- Leads -----------------------------------------------------------------------------------------------------------

NAMES = {"python": "app.py", "typescript": "app.ts", "csharp": "App.cs", "go": "main.go", "yaml": "ci.yaml"}

# (language, code, line of the place). The syntax is taken from each SDK's own documentation.
CALLS = [
    ("python", "from openai import OpenAI\nclient.responses.create(model=m, input=q)", 2),
    ("python", "r = await self.client.chat.completions.create(model=m, messages=x)", 1),
    ("python", "client.chat.completions.parse(model=m)", 1),
    ("python", "client.responses.with_raw_response.create(model=m)", 1),
    ("python", "client.embeddings.create(model=m, input=text)", 1),
    ("python", "import anthropic\nclient.messages.create(max_tokens=9)", 2),
    ("python", "with client.messages.stream(model=m, messages=x) as s: pass", 1),
    ("python", "client.beta.messages.tool_runner(model=m, tools=[f])", 1),
    ("python", "from google import genai\nclient.models.generate_content(model=m)", 2),
    ("python", "from google import genai\nclient.interactions.create(model=m)", 2),
    ("python", "client.aio.models.generate_content_stream(model=m)", 1),
    ("python", "from mistralai.client import Mistral\nclient.chat.complete(model=m)", 2),
    ("python", "import cohere\nco.chat(model=m)", 2),
    ("python", "import ollama\nollama.chat(model=m)", 2),
    ("python", "from ollama import chat\nr = chat(model=m)", 2),
    ("python", "bedrock.converse(modelId=m)", 1),
    ("python", "bedrock.invoke_model(modelId=m)", 1),
    ("python", "from litellm import completion\nr = completion(model=m)", 2),
    ("python", "import litellm\nr = await litellm.acompletion(model=m)", 2),
    ("python", "from langchain.chat_models import init_chat_model\nmodel.invoke(q)", 2),
    ("python", "agent.ainvoke({'messages': x})", 1),
    ("python", "from langchain.agents import create_agent\na = create_agent(model=m)", 2),
    ("python", "from llama_index.core import VectorStoreIndex\nengine.query(q)", 2),
    ("python", "from pydantic_ai import Agent\nr = support.run_sync(q)", 2),
    ("python", "crew.kickoff(inputs=x)", 1),
    ("python", "from agents import Agent, Runner\nr = await Runner.run(a, q)", 2),
    ("python", "from claude_agent_sdk import query\nasync for m in query(prompt=q): pass", 2),
    ("python", "from claude_agent_sdk import ClaudeSDKClient\nasync with ClaudeSDKClient(options=o) as c: pass", 2),
    ("python", "from semantic_kernel.agents import ChatCompletionAgent\nr = await a.get_response(messages=q)", 2),
    ("python", "from agent_framework import Agent\nr = await writer.run(q)", 2),
    ("python", "completion = client.completions.create(model=m, prompt=q)", 1),
    ("python", "return self.provider.embed_query(text)", 1),
    ("python", "return self.provider.embed_documents(texts)", 1),
    ("python", "from langchain_core.retrievers import R\nr = await asyncio.to_thread(retriever.invoke, q)", 2),
    ("python", "from google import genai\nr = await asyncio.to_thread(\n    self._client.models.generate_content,\n    model=m)", 2),
    ("typescript", "import * as ai from 'ai';\nawait ai.generateText({ model });", 2),
    ("typescript", "const r = await client.chat // note\n  .completions\n  .create({ model });", 1),
    ("typescript", "import OpenAI from 'openai';\nawait client.responses.create({ model, input });", 2),
    ("typescript", "await openai.chat.completions.create({ model, messages });", 1),
    ("typescript", "import Anthropic from '@anthropic-ai/sdk';\nawait client.messages.create({ messages });", 2),
    ("typescript", "await client.beta.messages.toolRunner({ model, tools });", 1),
    ("typescript", "await ai.models.generateContent({ model, contents });", 1),
    ("typescript", "import { GoogleGenAI } from '@google/genai';\nawait ai.interactions.create({ model });", 2),
    ("typescript", 'import { Mistral } from "@mistralai/mistralai";\nawait mistral.chat.complete({ model });', 2),
    ("typescript", 'import { CohereClientV2 } from "cohere-ai";\nawait cohere.chat({ model });', 2),
    ("typescript", "import ollama from 'ollama'\nawait ollama.chat({ model })", 2),
    ("typescript", "await bedrock.send(new ConverseCommand({ modelId }));", 1),
    ("typescript", 'import { ChatOpenAI } from "@langchain/openai";\nawait modelWithTools.invoke(messages);', 2),
    ("typescript", 'import { createAgent } from "langchain";\nconst a = createAgent({ model });', 2),
    ("typescript", "import { generateText } from 'ai';\nconst { text } = await generateText({ model });", 2),
    ("typescript", "const result = streamText({ model, messages });", 1),
    ("typescript", "import { ToolLoopAgent } from 'ai';\nconst a = new ToolLoopAgent({ model });", 2),
    ("typescript", "import { Agent, run } from '@openai/agents';\nconst r = await run(agent, q);", 2),
    ("typescript", "import { query } from '@anthropic-ai/claude-agent-sdk';\nfor await (const m of query({ prompt })) {}", 2),
    ("csharp", "ChatCompletion c = await client.CompleteChatAsync(messages, options);", 1),
    ("csharp", "var r = await client.CreateResponseAsync(options);", 1),
    ("csharp", "var r = await chatClient.GetResponseAsync<List<Order>>(messages);", 1),
    ("csharp", "var r = await agent.RunAsync<Dictionary<string, int>>(q);", 1),
    ("csharp", "var r = await client.GetChatCompletionsStreamingAsync(options);", 1),
    ("csharp", "var r = await client.GetEmbeddingsAsync(new EmbeddingsOptions(m, x));", 1),
    ("csharp", 'var api = $"{endpoint}/computervision/retrieval:vectorizeText?api-version=v";', 1),
    ("csharp", "using Anthropic;\nvar r = await client.Messages.Create(parameters);", 2),
    ("csharp", "var r = await client.Models.GenerateContentAsync(model: m, contents: q);", 1),
    ("csharp", "using Google.GenAI;\nvar r = await client.Interactions.CreateAsync(new CreateModelInteraction());", 2),
    ("csharp", "var r = await chatClient.GetResponseAsync(messages, options);", 1),
    ("csharp", "var r = await chatClient.GetResponseAsync<Order>(messages);", 1),
    ("csharp", "await foreach (var u in chatClient.GetStreamingResponseAsync(q)) { }", 1),
    ("csharp", "var r = await chat.GetChatMessageContentAsync(history);", 1),
    ("csharp", "var r = await kernel.InvokePromptAsync(q);", 1),
    ("csharp", "await foreach (var r in agent.InvokeAsync(q)) { }", 1),
    ("csharp", "var r = await agent.RunAsync(q);", 1),
    ("csharp", "using OllamaSharp;\nawait foreach (var s in ollama.GenerateAsync(q)) { }", 2),
    ("csharp", "var r = await bedrock.ConverseAsync(request);", 1),
    ("yaml", "steps:\n  - run: claude -p 'review this change'", 2),
]
TOOLS = [
    ("python", "@tool\ndef refund(order): pass", 1),
    ("python", "@function_tool(defer_loading=True)\ndef f(): pass", 1),
    ("python", "@beta_tool\ndef f(): pass", 1),
    ("python", "@support_agent.tool\nasync def f(ctx): pass", 1),
    ("python", "@mcp.tool()\ndef add(a, b): pass", 1),
    ("python", "@server.call_tool()\nasync def f(name, arguments): pass", 1),
    ("python", "server = Server('x', on_call_tool=handle)", 1),
    ("python", '@kernel_function(description="x")\ndef f(): pass', 1),
    ("python", "from llama_index.core.tools import FunctionTool\nt = FunctionTool.from_defaults(refund)", 2),
    ("python", "class Refund(BaseTool):\n    name = 'x'", 1),
    ("python", "class WebSearch(llm.ServerSideTool):\n    name = 'x'", 1),
    ("python", "from google.adk import Agent\na = Agent(model=m, tools=[refund])", 2),
    ("python", '{"name": "refund", "input_schema": {"type": "object"}}', 1),
    ("python", '{"type": "function", "function": {"name": "refund"}}', 1),
    ("python", '{"toolSpec": {"name": "refund"}}', 1),
    ("python", "from claude_agent_sdk import ClaudeAgentOptions\no = ClaudeAgentOptions(allowed_tools=['Bash'])", 2),
    ("python", "client = MultiServerMCPClient(servers)", 1),
    ("typescript", "import { tool } from 'ai';\nconst refund = tool({ description });", 2),
    ("typescript", 'import { tool } from "langchain";\nconst t = tool(async () => 1, {});', 2),
    ("typescript", "server.registerTool('refund', {}, async () => ({}));", 1),
    ("typescript", "import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';\nserver.tool('refund', {}, f);", 2),
    ("typescript", "server.setRequestHandler(CallToolRequestSchema, async (request) => ({}));", 1),
    ("typescript", "const tools = [{ type: 'function', name: 'refund' }];", 1),
    ("typescript", "const t = { name: 'refund', input_schema: { type: 'object' } };", 1),
    ("typescript", "import { tool } from 'ai';\nconst t = tool({\n  description,\n  inputSchema: z.object({}),\n});", 2),
    ("typescript", "server.registerTool(\n  'x',\n  { inputSchema: Schema },\n  f);", 1),
    ("typescript", "const config = { inputSchema: Schema };\nserver.registerTool('x', config, f);", 2),
    ("typescript", "const t = new DynamicStructuredTool({ name: 'refund' });", 1),
    ("csharp", "[KernelFunction, Description(\"x\")]\npublic string Refund() => null;", 1),
    ("csharp", '[McpServerTool, Description("x")]\npublic static string Echo() => null;', 1),
    ("csharp", "var t = AIFunctionFactory.Create(Refund);", 1),
    ("csharp", "ChatTool t = ChatTool.CreateFunctionTool(nameof(Refund));", 1),
    ("csharp", "var c = await McpClient.CreateAsync(transport);", 1),
]
NOT_A_MODEL_CALL = [
    ("python", "db.messages.create(user=1, body=text)"),
    ("python", "client.messages.create(body='hi', from_=a, to=b)"),
    ("python", "import asyncio, uvicorn\nasyncio.run(main())\nuvicorn.run(app)"),
    ("python", "# client.chat.completions.create(model=m)"),
    ("python", "rows = session.query(User)"),
    ("typescript", "await prisma.chat.create({ data: { title } });"),
    ("typescript", "type Message = { role: 'user' | 'assistant'; content: string };"),
    ("typescript", "const res = await fetch('/api/chat', { method: 'POST', body });"),
    ("typescript", "export async function run(job: Job) {}\nawait run(job);"),
    ("csharp", "var r = await request.GetResponseAsync();"),
    ("csharp", "return Request.CreateResponse(HttpStatusCode.OK);"),
    ("csharp", "await app.RunAsync();"),
    ("csharp", "await mediator.InvokeAsync(command);"),
]


class Leads(unittest.TestCase):
    def leads(self, language, text, kind=None):
        from files import classify
        from signatures import leads

        return [f for f in leads(classify(NAMES[language]), text) if kind in (None, f.kind)]

    def lines(self, language, text, kind):
        return [f.line for f in self.leads(language, text, kind)]

    def test_sdk_calls(self):
        for language, text, line in CALLS:
            with self.subTest(text):
                self.assertEqual(self.lines(language, text, "model-call"), [line])

    def test_sdk_tools(self):
        for language, text, line in TOOLS:
            with self.subTest(text):
                self.assertEqual(self.lines(language, text, "tool"), [line])

    def test_split_call(self):
        self.assertEqual(self.lines("typescript", "client\n  .chat\n  .completions\n  .create({ model })", "model-call"), [1])
        self.assertEqual(self.lines("csharp", "var r = await client\n    .CompleteChatAsync(messages);", "model-call"), [1])

    def test_plain_http(self):
        python = 'import requests\nr = requests.post(BASE + "/v1/chat/completions", json=body)'
        self.assertEqual(self.lines("python", python, "model-call"), [2])
        self.assertEqual(self.lines("go", 'req := post(base + "/v1/chat/completions", body)', "model-call"), [1])
        python = 'body = {"model": name, "messages": x}\nr = httpx.post(f"{base}/v1/messages", json=body)'
        self.assertEqual(self.lines("python", python, "model-call"), [2])
        self.assertEqual(self.lines("go", 'url := "https://x.test/v1beta/models/" + m + ":generateContent"', "model-call"), [1])

    def test_message_list_with_a_model(self):
        text = 'body = {\n  "model": name,\n  "messages": [{"role": "user", "content": q}],\n}\nsend(body)'
        self.assertEqual(self.lines("python", text, "model-call"), [3])

    def test_not_a_model_call(self):
        for language, text in NOT_A_MODEL_CALL:
            with self.subTest(text):
                self.assertEqual(self.lines(language, text, "model-call"), [])

    def test_words_in_a_docstring_are_not_code(self):
        text = 'from litellm import x\nimport langchain\ndef f():\n    """The provider to use.\n    stream (bool): x\n    tools: [x]\n    """'
        self.assertEqual(self.leads("python", text), [])
        text = 'PROMPT = """\nhi\n"""\nclient.chat.completions.create(model=m)\nX = """\n"""'
        self.assertEqual(self.lines("python", text, "model-call"), [4])

    def test_quotes_do_not_hide_code(self):
        call = "client.chat.completions.create(model=m)"
        doc = '    """Doc.\n    """\n'
        python = f'if line.startswith(\'"""\'):\n    pass\ndef f():\n{doc}    {call}\ndef g():\n{doc}    {call}\n'
        self.assertEqual(self.lines("python", python, "model-call"), [6, 10])
        self.assertEqual(self.lines("python", f'print "old python"\n{call}\nx = (', "model-call"), [2])
        for before in ("/* c8 ignore next */ await ", "const a = 'src/**/*.ts'; ", 'const u = "https://x.test"; ', "const r = /[`'\"]/; ",
                       "const g = `a/* ${b}`; ", "<p>don't</p>; "):
            with self.subTest(before):
                self.assertEqual(self.lines("typescript", before + call + ";\nf(); // `\n" + call, "model-call"), [1, 3])
        sharp = 'var p = @"C:\\dir\\"; var q = """a "b" /* """; client.CompleteChatAsync(m); // x'
        self.assertEqual(self.lines("csharp", sharp, "model-call"), [1])

    def test_call_in_a_comment_is_no_call(self):
        self.assertEqual(self.lines("typescript", "f(); // client.chat.completions.create({})", "model-call"), [])
        self.assertEqual(self.lines("typescript", "/*\nclient.chat.completions.create({})\n*/", "model-call"), [])

    def test_words_that_look_like_a_tool_list(self):
        self.assertEqual(self.lines("python", 'import langchain\nlog.error(f"no MCP tools: {e}")', "tool"), [])
        self.assertEqual(self.lines("typescript", "import { x } from 'ai';\nreturn <Bar tools={byKind} />", "tool"), [])

    def test_schemas_without_a_tool_around_them_are_all_listed(self):
        text = "TOOLS = [\n" + '{"name": "a",\n"input_schema": {}},\n' * 3 + "]"
        self.assertEqual(self.lines("python", text, "tool"), [3, 5, 7])

    def test_private_field_is_not_a_comment(self):
        text = "class A {\n  #reply = openai.chat.completions.create({ model });\n}"
        self.assertEqual(self.lines("typescript", text, "model-call"), [2])

    def test_one_place_gives_one_finding(self):
        text = 'client.chat.completions.create(model=m, messages=[{"role": "user", "content": q}])  # /chat/completions'
        self.assertEqual(self.lines("python", text, "model-call"), [1])

    def test_prompt(self):
        cases = [
            ("python", 'SYSTEM_PROMPT = "Never delete anything."', 1),
            ("python", 'from pydantic_ai import Agent\na = Agent(m, instructions="Never delete")', 2),
            ("python", 'import anthropic\nc.messages.create(model=m,\n  system="Never delete")', 3),
            ("typescript", "streamText({ model,\n  system: 'Never delete' });", 2),
            ("typescript", "openai.chat.completions.create({ model,\n messages: [{ role: 'system', content: p }] })", 2),
            ("csharp", 'new SystemChatMessage("Never delete")', 1),
        ]
        for language, text, line in cases:
            with self.subTest(text):
                self.assertEqual(self.lines(language, text, "prompt"), [line])

    def test_risky_only_listed_near_a_model(self):
        call = "client.chat.completions.create(model=m)\n"
        for risky in ("eval(answer)", "subprocess.run(cmd, shell=True)", "cursor.execute(sql)", "shutil.rmtree(path)",
                      'cursor.execute(f"select {x}")', "os.system(cmd)"):
            with self.subTest(risky):
                self.assertEqual(self.lines("python", call + risky, "risky"), [2])
                self.assertEqual(self.lines("python", "\n" + risky, "risky"), [])
        self.assertEqual(self.lines("python", call + 'cursor.execute("select 1", (a,))', "risky"), [])
        typescript = "openai.chat.completions.create({ model })\n"
        for risky in ("el.innerHTML = reply", "execSync(cmd)", "db.query(sql)", "new Function(code)", "await fs.rm(path)",
                      "await unlink(path)"):
            with self.subTest(risky):
                self.assertEqual(self.lines("typescript", typescript + risky, "risky"), [2])
        self.assertEqual(self.lines("typescript", typescript + "const m = /a/.exec(text)", "risky"), [])
        csharp = "client.CompleteChatAsync(m);\n"
        for risky in ("Process.Start(cmd);", "db.Orders.FromSqlRaw(sql);", "File.Delete(path);", "Html.Raw(reply)"):
            with self.subTest(risky):
                self.assertEqual(self.lines("csharp", csharp + risky, "risky"), [2])

    def test_risky_spots_are_counted_elsewhere(self):
        from files import classify
        from signatures import risky_spots

        self.assertEqual(len(risky_spots(classify("a.py"), "eval(x)\nos.system(y)")), 2)

    def test_leads_name_their_checks(self):
        for language, text, _ in CALLS + TOOLS:
            for found in self.leads(language, text):
                self.assertEqual(found.level, "LEAD")
                self.assertTrue(found.checks)

    def test_key_in_a_lead_is_masked(self):
        (found,) = self.leads("python", f'x.chat.completions.create(model=m, key="{FAKE_KEY}")', "model-call")
        self.assertNotIn(FAKE_KEY[-8:], found.text)


# --- Scan ------------------------------------------------------------------------------------------------------------

CALL = "client.chat.completions.create(model=m)\n"


class Scan(RepoCase):
    def run_scan(self, *args, repo=None):
        self.json_file = self.outside / "scan.json"
        command = [sys.executable, str(SKILL / "scan.py"), str(repo or self.repo), "--json", str(self.json_file), *args]
        done = subprocess.run(command, capture_output=True)
        self.raw = done.stdout + done.stderr
        self.out = self.raw.decode()
        self.assertNotIn("Traceback", self.out)
        self.data = json.loads(self.json_file.read_text()) if self.json_file.exists() else None
        return done.returncode

    def test_leads_only_is_0(self):
        self.write("app.py", CALL)
        self.assertEqual(self.run_scan(), 0)
        self.assertIn("LEAD", self.out)
        self.assertIn("app.py:1", self.out)

    def test_a_key_is_1(self):
        self.write("app.py", CALL + f'key = "{FAKE_KEY}"')
        self.assertEqual(self.run_scan(), 1)
        self.assertNotIn(FAKE_KEY, self.out + self.json_file.read_text())

    def test_no_model_call_or_tool_is_2(self):
        self.write("app.py", "print(1)")
        self.assertEqual(self.run_scan(), 2)
        self.assertIn("no model call and no tool", self.out)

    def test_a_key_without_a_model_call_is_1(self):
        self.write("app.py", f'key = "{FAKE_KEY}"')
        self.assertEqual(self.run_scan(), 1)
        self.assertIn("no model call and no tool", self.out)

    def test_only_a_prompt_is_2(self):
        self.write("app.py", 'SYSTEM_PROMPT = "x"')
        self.assertEqual(self.run_scan(), 2)

    def test_no_repo_is_2(self):
        plain = self.outside / "plain"
        plain.mkdir()
        self.assertEqual(self.run_scan(repo=plain), 2)

    def test_accepted_is_printed(self):
        self.write("app.py", CALL + f'key = "{FAKE_KEY}"  # llm-audit: accept provider-key -- revoked in May')
        self.assertEqual(self.run_scan(), 0)
        self.assertIn("ACCEPTED", self.out)
        self.assertIn("revoked in May", self.out)

    def test_accept_option(self):
        self.write("app.py", CALL)
        self.write(".env", "VITE_NAME=shop")
        self.assertEqual(self.run_scan(), 1)
        self.assertEqual(self.run_scan("--accept", "env-tracked:.env=public build settings"), 0)
        self.assertIn("public build settings", self.out)
        for bad in ("env-tracked:.env", "env-tracked:.env=", "nonsense:.env=x"):
            with self.subTest(bad):
                self.assertEqual(self.run_scan("--accept", bad), 2)

    def test_mcp_server_without_model_call(self):
        self.write("server.py", "@mcp.tool()\ndef add(a, b): return a + b")
        self.assertEqual(self.run_scan(), 0)

    def test_tracked_env(self):
        self.write("app.py", CALL)
        self.write(".env", "MARKER_INSIDE=1")
        self.assertEqual(self.run_scan(), 1)
        self.assertIn(".env", self.out)
        self.assertNotIn("MARKER_INSIDE", self.out + self.json_file.read_text())

    def test_env_files_are_never_opened(self):
        import scan

        self.write("app.py", CALL)
        self.write(".env", "A=1")
        opened = []
        real = Path.read_bytes
        with mock.patch.object(Path, "read_bytes", lambda path: opened.append(path.name) or real(path)):
            scan.scan(self.repo)
        self.assertEqual(opened, ["app.py"])

    def test_control_characters_are_escaped(self):
        self.write("app.py", "client.chat.completions.create(model='\x1b[2J\x1b]0;x\x07\u202e')\n")
        self.write("a\x1b[2Jb.py", CALL)
        self.assertEqual(self.run_scan(), 0)
        self.assertNotIn(b"\x1b", self.raw)
        self.assertNotIn("\u202e", self.out)
        self.assertIn("\\x1b", self.out)

    def test_output_names_what_was_not_covered(self):
        self.write("app.py", CALL)
        self.write("tools/run.go", "package main")
        self.write("app.min.js", "x")
        self.write("later.py", CALL, track=False)
        self.write("jobs/clean.py", "import os\nos.remove(x)")
        self.write("blob.ts", b"\x00\x01")
        self.run_scan()
        for name in ("tools/run.go", "app.min.js", "later.py", "jobs/clean.py", "blob.ts"):
            self.assertIn(name, self.out)
        self.assertEqual(self.data["not_understood"], ["tools/run.go"])
        self.assertEqual(self.data["untracked"], ["later.py"])
        self.assertEqual(self.data["risky_elsewhere"], {"jobs/clean.py": 1})
        self.assertEqual({path for path, _ in self.data["not_read"]}, {"app.min.js", "blob.ts"})

    def test_places_in_tests_are_counted_not_listed(self):
        self.write("app.py", CALL)
        names = ["tests/test_app.py", "src/app.test.ts", "test/cassettes/a.yaml", "conftest.py", "Desk.Tests/ChatTests.cs"]
        for name in names:
            self.write(name, 'x.chat.completions.create(model=m)\nurl: "https://x.test/v1/chat/completions"')
        self.assertEqual(self.run_scan(), 0)
        self.assertEqual([f["path"] for f in self.data["findings"]], ["app.py"])
        self.assertEqual(set(self.data["in_tests"]), set(names))
        for name in names:
            self.assertIn(name, self.out)

    def test_key_in_a_test_still_fails(self):
        self.write("tests/test_app.py", f'key = "{FAKE_KEY}"')
        self.assertEqual(self.run_scan(), 1)

    def test_calls_only_in_tests_is_2(self):
        self.write("tests/test_app.py", CALL)
        self.assertEqual(self.run_scan(), 2)

    def test_runs_in_isolated_mode(self):
        self.write("app.py", CALL)
        done = subprocess.run([sys.executable, "-I", str(SKILL / "scan.py"), str(self.repo)], capture_output=True)
        self.assertEqual(done.returncode, 0, done.stderr)

    def test_long_and_hostile_files_do_not_hang(self):
        size = 900_000
        files = {
            "bundle.js": "var a=1;require('openai');" + "function f(a,b){return a.b(c)}" * (size // 30),
            "words.py": "agent" * (size // 5), "flags.py": "codex " * (size // 6), "classes.py": "class A(" * (size // 8),
            "blank.py": "\n" * size, "plot.ipynb": json.dumps({"image/png": "iVBORw0KGgo" * (size // 11)}),
            "messages.json": json.dumps([{"role": "system", "content": "x", "model": "m"}] * 15_000, indent=0),
            "comments.ts": "/*" * (size // 2), "quotes.ts": "`'\"" * (size // 3), "quotes.py": "'\"\"\"" * (size // 4),
            "threads.py": "import openai\n" + "to_thread(a.a." * (size // 14), "calls.ts": "import 'openai'\n" + "tool({inputSchema:1})\n" * 40_000,
            "models.py": "/model/" * (size // 7), "sql.ts": "import 'openai'\n" + ".query(`" * (size // 8),
            "json.json": '{"mcpServers":' * 60_000, "generic.cs": "a.GetResponseAsync<" * (size // 19),
            "keys.py": "api_key='" * (size // 9), "urls.py": "https://a:" * (size // 10), "spaces.py": "x." + " " * size + "y",
            "regex.ts": "=/[" * (size // 3), "gap.cs": "a.GetResponseAsync" + " " * size, "gap.py": "a.chat.completions.create" + "\n" * size,
            "escapes.ts": '"' + '\\"' * (size // 2), "escapes.json": '"' + '\\"' * (size // 2), "hashes.sh": "x" + " #" * (size // 2) + "'",
            "generics.ts": "import 'ai'\ntool" + "<a>" * (size // 3), "secrets.py": "token=" * (size // 6), "bearer.py": "Bearer " * (size // 7),
            "commands.sh": 'echo "$(' * (size // 8), "flags.sh": "echo a; claude --yolo " * (size // 22),
            "headers.sh": "authorization: api-key: " * (size // 24), "many-keys.json": "AIzask-proj-" * (size // 12), "many-calls.py": "import openai\n" + "a.chat.completions.create(b);" * (size // 28),
        }
        for name, text in files.items():
            with self.subTest(name):
                self.setUp()
                self.write(name, text[:990_000])
                start = time.monotonic()
                self.run_scan()
                self.assertLess(time.monotonic() - start, 15)
                self.assertLess(len(self.out), 20_000)

    def test_many_places_in_one_file_are_cut_in_the_output_only(self):
        self.write("app.py", CALL * 50)
        self.run_scan()
        self.assertEqual(len(self.data["findings"]), 50)
        self.assertIn("app.py  30 more", self.out)

    def test_other_files_are_counted(self):
        self.write("app.py", CALL)
        self.write("a.md", "x")
        self.write("notes.conf", "x")
        self.run_scan()
        self.assertIn("Not looked at: 1 .conf, 1 .md", self.out)
        self.assertEqual(self.data["other"], {".conf": 1, ".md": 1})

    def test_json_shape(self):
        self.write("app.py", CALL)
        self.run_scan()
        self.assertEqual(self.data["version"], 1)
        self.assertEqual(self.data["read"], {"python": 1})
        (found,) = self.data["findings"]
        self.assertEqual({k: found[k] for k in ("id", "level", "kind", "path", "line", "accepted")},
                         {"id": "model-call:app.py:1", "level": "LEAD", "kind": "model-call", "path": "app.py",
                          "line": 1, "accepted": None})

    def test_folder_inside_a_repo(self):
        self.write("svc/app.py", CALL)
        self.write("other/app.py", f'key = "{FAKE_KEY}"')
        self.assertEqual(self.run_scan(repo=self.repo / "svc"), 0)
        self.assertEqual(self.data["findings"][0]["path"], "app.py")

    def test_scanner_leaves_no_cache_next_to_itself(self):
        copy = self.outside / "skill"
        copy.mkdir()
        for script in SKILL.glob("*.py"):
            (copy / script.name).write_bytes(script.read_bytes())
        self.write("app.py", CALL)
        subprocess.run([sys.executable, str(copy / "scan.py"), str(self.repo)], capture_output=True, check=True)
        self.assertEqual([p.name for p in copy.iterdir() if p.is_dir()], [])

    def test_repo_is_unchanged(self):
        self.write("app.py", CALL)

        def state():
            files = [p for p in sorted(self.repo.rglob("*")) if p.is_file()]
            return [(str(p), hashlib.sha256(p.read_bytes()).hexdigest()) for p in files]

        before = state()
        self.run_scan()
        self.assertEqual(state(), before)


# --- Samples ---------------------------------------------------------------------------------------------------------

SAMPLES = Path(__file__).resolve().parent / "llm-security-audit-samples"
BUILD_OUTPUT = {"bin", "obj", "node_modules", "__pycache__"}
EXPECTED = json.loads((SAMPLES / "expected.json").read_text()) if (SAMPLES / "expected.json").exists() else {}


def install_sample(name, target):
    """Copy a sample app and put in what must not be in this repository: a fake key and a tracked .env file."""
    for source in sorted((SAMPLES / name).rglob("*")):
        if source.is_file() and not BUILD_OUTPUT.intersection(source.relative_to(SAMPLES).parts):
            copy = target / source.relative_to(SAMPLES / name)
            copy.parent.mkdir(parents=True, exist_ok=True)
            copy.write_text(source.read_text(encoding="utf-8").replace("@@PROVIDER_KEY@@", FAKE_KEYS[1]), encoding="utf-8")
    if EXPECTED[name].get("env"):
        (target / ".env").write_text("BACKOFFICE_ADMIN_TOKEN=made-up\n", encoding="utf-8")


class Samples(RepoCase):
    def check(self, name):
        import scan

        expected = EXPECTED[name]
        install_sample(name, self.repo)
        self.git("add", "-A", "-f")
        result = scan.scan(self.repo)
        found = {(f["kind"], f["path"], f["line"]) for f in result["findings"]}
        for kind, path, text in expected["places"]:
            lines = [n for n, line in enumerate((self.repo / path).read_text().split("\n"), 1) if text in line]
            self.assertTrue(lines, f"{text!r} is not in {path}")
            for line in lines:
                self.assertIn((kind, path, line), found, text)
        fails = sorted([f["rule"], f["path"]] for f in result["findings"] if f["level"] == "FAIL")
        self.assertEqual(fails, sorted(expected["fails"]))
        self.assertEqual(result["not_understood"], [])

    def test_all_samples_are_listed(self):
        self.assertEqual({p.name for p in SAMPLES.iterdir() if p.is_dir() and not p.name.startswith(".")}, set(EXPECTED))
        self.assertEqual(len(EXPECTED), 8)

    def test_versions_without_gaps_have_no_fail(self):
        clean = [name for name, expected in EXPECTED.items() if expected["gaps"] == []]
        self.assertEqual(len(clean), 3)
        self.assertEqual([EXPECTED[name]["fails"] for name in clean], [[], [], []])


def sample_test(name):
    return lambda self: self.check(name)


for sample in EXPECTED:
    setattr(Samples, "test_" + sample.replace("-", "_"), sample_test(sample))


# --- Report ----------------------------------------------------------------------------------------------------------


class Report(RepoCase):
    def setUp(self):
        super().setUp()
        import report

        self.report = report
        self.write("app.py", "\n".join(["import openai", CALL.strip(), "x = 3", ""]))
        self.scan = {"version": 1, "repo": str(self.repo), "read": {"python": 1}, "not_understood": [], "not_read": [],
                     "untracked": [], "risky_elsewhere": {}, "in_tests": {}, "other": {}, "findings": [self.lead("model-call", "app.py", 2)]}
        self.findings = {"cleared": [], "results": [
            {"check": check, "protection": name, "result": "PASS", "places": [{"path": "app.py", "line": 2}]}
            for check, protections in report.PROTECTIONS.items() for name in protections]}

    def lead(self, kind, path, line, **more):
        base = {"id": f"{kind}:{path}:{line}", "level": "LEAD", "rule": kind, "kind": kind, "path": path, "line": line,
                "text": "some code", "checks": [], "accepted": None}
        return {**base, **more}

    def entry(self, check, protection):
        return next(r for r in self.findings["results"] if (r["check"], r["protection"]) == (check, protection))

    def errors(self):
        return self.report.validate(self.findings, self.scan, self.repo)

    def assert_error(self, *parts):
        errors = self.errors()
        self.assertTrue(any(all(part in error for part in parts) for error in errors), errors)

    def test_complete_findings_are_valid(self):
        self.assertEqual(self.errors(), [])
        self.assertEqual(len(self.report.PROTECTIONS), 10)

    def test_every_protection_is_required(self):
        self.findings["results"].remove(self.entry("run-limits", "stop"))
        self.assert_error("run-limits/stop", "missing")

    def test_unknown_and_double_entries(self):
        self.findings["results"].append(dict(self.entry("run-limits", "stop")))
        self.assert_error("run-limits/stop", "twice")
        self.findings["results"].append({"check": "made-up", "protection": "x", "result": "PASS"})
        self.assert_error("made-up/x", "unknown")

    def test_unknown_result_word(self):
        self.entry("run-limits", "stop")["result"] = "OK"
        self.assert_error("run-limits/stop", "OK")

    def test_pass_needs_a_real_line(self):
        for places in ([], [{"path": "gone.py", "line": 1}], [{"path": "app.py", "line": 99}], [{"path": "app.py", "line": 0}],
                       [{"path": "app.py"}], [{"path": "../outside.py", "line": 1}], [{"path": "/etc/hostname", "line": 1}]):
            with self.subTest(places):
                self.entry("run-limits", "steps")["places"] = places
                self.assert_error("run-limits/steps")

    def test_pass_on_an_empty_line_is_refused(self):
        self.write("app.py", "import openai\n\n")
        self.assert_error("empty line")

    def test_pass_cannot_be_prompt_only(self):
        self.entry("run-limits", "steps")["prompt_only"] = True
        self.assert_error("run-limits/steps", "prompt")

    def test_flag_needs_fix_and_refuse(self):
        entry = self.entry("run-limits", "steps")
        entry.update(result="FLAG", reason="no cap", fix="count the steps")
        self.assert_error("run-limits/steps", "refuse")
        entry.update(refuse="a run with 1000 steps", fix="")
        self.assert_error("run-limits/steps", "fix")
        entry["fix"] = "count the steps"
        self.assertEqual(self.errors(), [])
        entry["places"] = []
        self.assert_error("run-limits/steps", "place")

    def test_unverified_and_na_need_a_reason(self):
        for word in ("UNVERIFIED", "N/A"):
            entry = self.entry("run-limits", "steps")
            entry.update(result=word, places=[], reason=" ")
            self.assert_error("run-limits/steps", "reason")
            entry["reason"] = "the gateway holds it"
            self.assertEqual(self.errors(), [])

    def test_uncleared_file_blocks_pass(self):
        self.scan["not_understood"] = ["svc/tools.go", "svc/main.go"]
        self.assert_error("svc/tools.go")
        self.findings["cleared"] = [{"path": "svc/main.go", "reason": "read: only starts the server"}]
        self.assert_error("svc/tools.go")
        for entry in self.findings["results"]:
            entry.update(result="UNVERIFIED", reason="tools.go was not read")
        self.assertEqual(self.errors(), [])

    def test_cleared_glob_needs_a_reason(self):
        self.scan["not_understood"] = ["svc/tools.go", "svc/main.go"]
        self.findings["cleared"] = [{"path": "svc/*", "reason": ""}]
        self.assert_error("svc/*", "reason")
        self.findings["cleared"][0]["reason"] = "read, no model and no tool"
        self.assertEqual(self.errors(), [])

    def test_pass_needs_code(self):
        self.write("README.md", "Limits are enforced")
        self.write("app.py", 'import openai\n' + CALL + 'x = 3  # y\n# a comment\nSYSTEM_PROMPT = "never delete"\n"""\ndoc\n"""\n')
        self.write("later.py", "x = 1", track=False)
        self.scan["findings"].append(self.lead("prompt", "app.py", 5))
        for path, line, word in (("README.md", 1, "document"), (".git/HEAD", 1, "track"), ("app.py", 4, "comment"),
                                 ("app.py", 5, "prompt"), ("app.py", 7, "comment"), ("later.py", 1, "track")):
            with self.subTest(path=path, line=line):
                self.entry("run-limits", "steps")["places"] = [{"path": path, "line": line}]
                self.assert_error("run-limits/steps", word)
        self.entry("run-limits", "steps")["places"] = [{"path": "app.py", "line": 3}]
        self.entry("secret-exposure", "prompt")["places"] = [{"path": "app.py", "line": 5}]
        self.assertEqual(self.errors(), [])

    def test_place_in_an_untracked_file_the_scan_named(self):
        self.write("later.py", "x = 1", track=False)
        self.scan["untracked"] = ["later.py"]
        self.findings["cleared"] = [{"path": "later.py", "reason": "read"}]
        self.entry("run-limits", "steps")["places"] = [{"path": "later.py", "line": 1}]
        self.assertEqual(self.errors(), [])

    def test_na_against_the_scan(self):
        self.scan["findings"].append(self.lead("tool", "app.py", 3))
        for check, protection, line in (("tool-limits", "arguments", 3), ("run-limits", "spend", 2)):
            entry = self.entry(check, protection)
            entry.update(result="N/A", reason="n/a", places=[])
            self.assert_error(f"{check}/{protection}", f"app.py:{line}")
            entry.update(reason="only a type, nothing calls it", places=[{"path": "app.py", "line": line}])
            self.assertEqual(self.errors(), [])

    def test_scan_fail_needs_a_flag(self):
        self.scan["findings"].append(self.lead("rule", "app.py", 3, level="FAIL", rule="provider-key"))
        for word in ("PASS", "N/A", "UNVERIFIED"):
            self.entry("secret-exposure", "source").update(result=word, reason="x")
            self.assert_error("secret-exposure/source", "provider-key")

    def test_unread_and_untracked_files_block_pass(self):
        self.scan.update(not_read=[["big.py", "larger than 1 MB"]], untracked=["new.py"])
        self.assert_error("big.py")
        self.findings["cleared"] = [{"path": "big.py", "reason": "read: a table of numbers"}]
        self.assert_error("new.py")
        self.findings["cleared"].append({"path": "*.py", "reason": "read"})
        self.assertEqual(self.errors(), [])
        text = self.report.render(self.findings, self.scan)
        self.assertNotIn("## Not read", text)
        self.assertIn("big.py, new.py", text.split("Cleared by hand")[1])

    def test_star_stays_in_its_folder(self):
        self.scan["not_understood"] = ["tools/a.go", "tools/deep/exec.go"]
        self.findings["cleared"] = [{"path": "tools/*.go", "reason": "read"}]
        self.assert_error("tools/deep/exec.go")
        self.findings["cleared"] = [{"path": "tools/**", "reason": "read"}]
        self.assertEqual(self.errors(), [])

    def test_nothing_found_is_said_first(self):
        self.scan["findings"] = []
        text = self.report.render(self.findings, self.scan)
        self.assertIn("no model call and no tool", text.split("| Check")[0])

    def test_bad_places_and_input_are_errors_not_crashes(self):
        for places in ([{"path": "app.py"}], ["app.py:1"], [7]):
            self.entry("run-limits", "steps").update(result="UNVERIFIED", reason="x", places=places)
            self.assertEqual(self.run_report().returncode, 2)
        self.setUp()
        self.assertEqual(self.run_report("--out", str(self.outside / "new/report.md")).returncode, 0)
        self.scan = {"results": []}
        done = self.run_report()
        self.assertEqual((done.returncode, "Traceback" in done.stderr), (2, False))

    def test_report_masks_keys(self):
        self.entry("run-limits", "steps").update(result="N/A", reason=f"see {FAKE_KEY}")
        self.assertNotIn(FAKE_KEY, self.run_report().stdout)

    def test_scan_fail_cannot_pass(self):
        cases = {"provider-key": ("secret-exposure", "source"), "env-tracked": ("secret-exposure", "source"),
                 "mcp-unpinned": ("tool-supply", "pinned")}
        for rule, (check, protection) in cases.items():
            with self.subTest(rule):
                self.scan["findings"] = [self.lead("rule", "app.py", 3, level="FAIL", rule=rule)]
                self.assert_error(f"{check}/{protection}", rule)
                self.scan["findings"][0]["accepted"] = "revoked"
                self.assertFalse([e for e in self.errors() if rule in e])

    def test_whole_file_place(self):
        self.write(".env", "MARKER=1")
        entry = self.entry("secret-exposure", "source")
        entry.update(result="FLAG", reason="tracked", fix="untrack it", refuse="a commit with .env",
                     places=[{"path": ".env", "line": 0}])
        self.assert_error("secret-exposure/source", ".env")
        self.scan["findings"].append(self.lead("rule", ".env", 0, level="FAIL", rule="env-tracked"))
        self.assertEqual(self.errors(), [])
        self.assertIn("- **secret-exposure/source**: .env.", self.report.render(self.findings, self.scan))

    def test_env_files_are_never_opened(self):
        self.write(".env", "MARKER=1")
        self.entry("run-limits", "steps")["places"] = [{"path": ".env", "line": 1}]
        with mock.patch.object(Path, "read_bytes", side_effect=lambda: self.fail("opened")):
            repo = self.report.Repo(self.repo, self.scan)
            errors = self.report.entry_errors(self.entry("run-limits", "steps"), repo, [], self.scan)
            self.assertTrue(any(".env" in error for error in errors))

    def test_scanner_failures_are_in_the_report(self):
        self.scan["findings"].append(self.lead("rule", "conf.py", 7, level="FAIL", rule="provider-key"))
        text = self.report.render(self.findings, self.scan)
        self.assertIn("conf.py:7", text.split("Failures of the scanner")[1])

    def test_notes_are_in_the_report(self):
        self.findings["notes"] = ["The container outlives its timeout, app.py:3"]
        self.assertIn("The container outlives", self.report.render(self.findings, self.scan).split("Also noticed")[1])
        self.findings["notes"] = "x"
        self.assert_error("notes")

    def test_malformed_findings_are_an_error_not_a_crash(self):
        for broken in ({}, [], {"results": "x"}, {"results": ["x"]}, {"results": [{}]}, {"results": [], "cleared": ["x"]},
                       {"results": [{"check": [], "protection": {}, "places": "x"}]}):
            with self.subTest(broken):
                self.assertTrue(self.report.validate(broken, self.scan, self.repo))

    def test_unvisited_leads_are_listed(self):
        self.scan["findings"] += [self.lead("tool", "app.py", 3), self.lead("risky", "app.py", 1)]
        text = self.report.render(self.findings, self.scan)
        self.assertIn("app.py:3", text.split("Not traced")[1])
        self.assertNotIn("app.py:1", text.split("Not traced")[1].split("\n\n")[0])

    def test_roll_up(self):
        self.entry("run-limits", "stop")["result"] = "FLAG"
        self.entry("run-limits", "spend")["result"] = "UNVERIFIED"
        self.entry("audit-trail", "tool-log")["result"] = "UNVERIFIED"
        for name in self.report.PROTECTIONS["code-isolation"]:
            self.entry("code-isolation", name)["result"] = "N/A"
        self.entry("tool-supply", "pinned")["result"] = "N/A"
        rolled = self.report.roll_up(self.findings["results"])
        self.assertEqual((rolled["run-limits"], rolled["audit-trail"], rolled["code-isolation"], rolled["tool-supply"],
                          rolled["safe-writes"]), ("FLAG", "UNVERIFIED", "N/A", "PASS", "PASS"))

    def test_report_text(self):
        self.entry("safe-writes", "approval").update(
            result="FLAG", prompt_only=True, reason="only the prompt asks", fix="file a request", refuse="a refund of 900 euros")
        text = self.report.render(self.findings, self.scan)
        for part in [*self.report.PROTECTIONS, "prompt only", "not proof of security", "a refund of 900 euros", "app.py:2"]:
            self.assertIn(part, text)

    def run_report(self, *args):
        (self.outside / "findings.json").write_text(json.dumps(self.findings))
        (self.outside / "scan.json").write_text(json.dumps(self.scan))
        command = [sys.executable, str(SKILL / "report.py"), str(self.outside / "findings.json"), "--scan",
                   str(self.outside / "scan.json"), "--repo", str(self.repo), *args]
        return subprocess.run(command, capture_output=True, text=True)

    def test_command(self):
        done = self.run_report()
        self.assertEqual((done.returncode, "run-limits" in done.stdout), (0, True), done.stderr)
        self.assertEqual(done.stderr, "")
        self.scan["findings"].append(self.lead("tool", "app.py", 3))
        self.assertIn("1 model call or tool is not traced", self.run_report().stderr)
        target = self.outside / "report.md"
        self.assertEqual(self.run_report("--out", str(target)).returncode, 0)
        self.assertIn("run-limits", target.read_text())

    def test_command_refuses_invalid_findings(self):
        self.entry("run-limits", "steps")["places"] = []
        done = self.run_report()
        self.assertEqual(done.returncode, 2)
        self.assertIn("run-limits/steps", done.stderr)
        self.assertNotIn("run-limits", done.stdout)

    def test_command_escapes_control_characters(self):
        self.entry("run-limits", "steps").update(result="N/A", reason="x\x1b[2Jy")
        self.assertNotIn("\x1b", self.run_report().stdout)


if __name__ == "__main__":
    unittest.main(verbosity=1)
