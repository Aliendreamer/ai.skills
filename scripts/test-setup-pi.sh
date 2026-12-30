#!/usr/bin/env bash
# Tests for skills/workflow/setup-pi: the install, the sandbox, Pi's settings and the extensions. Offline, in throwaway
# folders: stubs stand in for the programs it would start. The last part uses the real bubblewrap, where that can run.
# Usage: bash scripts/test-setup-pi.sh
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")/../skills/workflow/setup-pi"
failures=0
node=$(node -p process.execPath)
tmp=$(realpath "$(mktemp -d)")
trap 'rm -rf -- "$tmp"' EXIT

# check "<label>" <command...>   passes when the command succeeds
check() {
  local label=$1
  shift
  if "$@"; then echo "ok   $label"; else
    echo "FAIL $label"
    failures=$((failures + 1))
  fi
}

# Pi's scripts only start programs from folders that Pi can't write, so the stubs are in a hidden folder of the home.
stub_node() { printf '%s\n' '#!/bin/sh' "exec '$node' \"\$@\"" >"$1/node" && chmod +x "$1/node"; }

# Same versions on every machine: Pi, Serena and each plugin have an exact one, also the browser that comes with its plugin.
pi_is_pinned() {
  local version
  version=$(sed -nE 's/^pi_version=([0-9]+\.[0-9]+\.[0-9]+) .*/\1/p' install_pi.sh)
  [[ -n $version ]] && jq -e --arg v "$version" '.packages["node_modules/@earendil-works/pi-coding-agent"].version == $v' lock/pi.json >/dev/null &&
    # What they need themselves is in the lock files, with a checksum.
    jq -e '[.packages[] | select(.version and (.inBundle | not) and (.integrity | not))] == []' lock/pi.json lock/plugins.json >/dev/null &&
    diff <(sed -n 's/^npm://p' pi-plugins.txt | sort) \
      <(jq -r '.packages[""].dependencies | to_entries[] | .key + "@" + .value' lock/plugins.json | sort) &&
    jq -e '. as $lock | .packages[""].dependencies | to_entries | all(.value == $lock.packages["node_modules/" + .key].version)' lock/plugins.json >/dev/null &&
    grep -Eq '^serena-agent==[0-9.]+ ' lock/serena.txt && [[ $(grep -c == lock/serena.txt) -le $(grep -c -- --hash= lock/serena.txt) ]] &&
    grep -q '^npm:@playwright/cli@' pi-plugins.txt &&
    ! grep -Ev '^(#.*|)$|^npm:(@[^/@ ]+/)?[^/@ ]+@[0-9]+\.[0-9]+\.[0-9]+$' pi-plugins.txt
}
check "Pi and its plugins are pinned" pi_is_pinned
# A stub `pi` prints its arguments.
pi_starts_with_our_setup() {
  local agents=$PWD home=$tmp/start/home got want
  mkdir -p "$tmp/start/bin" "$home"
  # shellcheck disable=SC2016 # the stub expands them
  printf '%s\n' '#!/bin/sh' 'echo "$PATH" >"$HOME/path"' 'printf "%s\n" "$@"' >"$tmp/start/bin/pi"
  # shellcheck disable=SC2016 # the stub expands them
  printf '%s\n' '#!/bin/sh' '[ "$1" != missing ] && echo "$1-64k"' >"$tmp/start/bin/ollama-64k"
  chmod +x "$tmp/start/bin/"*
  mkdir -p "$home/.pi/agent" "$tmp/start/plugins/node_modules"
  # The model of an earlier session: Pi would start with it instead of the first one in the list.
  echo '{"defaultProvider":"claude-cli","defaultModel":"x","theme":"mine",
    "compaction":{"modelOverrides":{"claude-cli/old":{"reserveTokens":1}}}}' >"$home/.pi/agent/settings.json"
  got=$(cd "$home" && HOME=$home AGENTS_DIR=$agents PLUGINS_DIR=$tmp/start/plugins \
    PI_MODEL="claude/m ollama/missing ollama/a:1b claude/x:high" PI_CONFIG="/srv/my projects/config.conf" \
    PATH="$tmp/start/bin:$PATH" sh "$agents/pi-start.sh" -c)
  # No .mcp.json there, so the tool for MCP servers would only cost context.
  want=$(printf '%s\n' --append-system-prompt "$agents/pi-instructions.md" --exclude-tools mcp -c)
  [[ $got == "$want" ]] || { diff <(echo "$want") <(echo "$got"); return 1; }
  [[ $(readlink "$home/.pi/agent/npm") == "$tmp/start/plugins" ]] &&
    jq -e --arg dir "$agents" '.extensions == [$dir + "/pi-ollama.ts", $dir + "/pi-claude-skills.ts", $dir + "/pi-guard-subagents.ts", $dir + "/pi-use-tools.ts", $dir + "/pi-goal.ts", $dir + "/pi-statusline.ts",
    "-builtin:mcp"]' \
    "$home/.pi/agent/settings.json" &&
    diff <(jq . "$agents/pi-permissions.json") \
      <(jq . "$home/.pi/agent/extensions/pi-permission-system/config.json") &&
    jq -e '.secret_protection.deny_paths == ["/srv/my projects/config.conf"]' "$home/.cc-safety-net/policy.json" &&
    jq -e '.destructive_command_protection.overrides | length > 20 and all(. == "off")' "$home/.cc-safety-net/policy.json" &&
    jq -e '.providers == {"claude-cli": ["CLAUDE.md"], "ollama": ["CLAUDE.md"]}' "$home/.pi/agent/agent-guidance.json" &&
    jq -e '.enabledModels == ["claude-cli/m", "ollama/a:1b-64k", "claude-cli/x:high"] and .theme == "mine" and
      (has("defaultProvider") or has("defaultModel") | not)' "$home/.pi/agent/settings.json" &&
    jq -e '.compaction.modelOverrides == {"claude-cli/claude-sonnet-5-6": {"reserveTokens": 500000},
      "claude-cli/claude-opus-5-6": {"reserveTokens": 100000}}' "$home/.pi/agent/settings.json" &&
    jq -e '.workflow == "none" and ([.commands["websearch", "curator"].enabled] == [false, false])' \
      "$home/.pi/agent/web-search.json" &&
    jq -e '.bashIntent == "off"' "$home/.pi/agent/settings.json" &&
    jq -e '.telemetry == false' "$home/.mwgrc" && [[ $(<"$home/path") == *":$home/.pi/agent/npm/node_modules/.bin" ]]
}
check "Pi starts with our extensions, instructions and rules" pi_starts_with_our_setup
pi_has_serena() {
    jq -e '.mcpServers.serena | (.directTools | index("find_symbol")) and (.args | index("--project-from-cwd"))' \
      pi-mcp.json &&
    jq -e '.defaultTools == ["+grep", "+find", "+ls"]' pi-settings.json
}
check "Pi has Serena, grep, find and ls" pi_has_serena
# Reading and searching with bash is refused while Pi has a tool for it. Running things is not.
pi_uses_its_tools() {
  local d=$tmp/tools
  mkdir -p "$d/node_modules/@earendil-works/pi-coding-agent"
  cp pi-use-tools.ts "$d/"
  cat >"$d/test.mjs" <<'JS'
import assert from "node:assert/strict";
import { writeFileSync } from "node:fs";
import extension from "./pi-use-tools.ts";
let active = ["read", "bash", "edit", "write", "grep", "find", "ls", "find_symbol"];
const on = {};
extension({ on: (event, handler) => (on[event] = handler), getActiveTools: () => active });
const cwd = import.meta.dirname;
let id = 0;
// Runs a tool that answers `text`. Nothing is ever refused: that would show as an error.
const call = (toolName, input, text = "x", more = {}) => {
  const event = { toolName, input, toolCallId: `${++id}`, ...more };
  assert.equal(on.tool_call(event, { cwd }), undefined);
  const content = [{ type: "text", text }];
  return (on.tool_result({ ...event, content, isError: false, ...more }, { cwd })?.content ?? content).map((c) => c.text).join("|");
};
const fresh = () => on.session_compact();
const hint = (command) => (fresh(), call("bash", { command }));
for (const command of [
  "grep -rn foo src", "cd src && rg 'a|b' | head -5", "find . -name '*.ts'", "ls -la", "cat a.txt", "sed -n '1,9p' a.ts",
  "git status; tail -5 log", "FOO=1 grep x y", "cat > a.ts <<'EOF'\nx\nEOF", "sed -i s/a/b/ a.ts", "find . | sort | head",
]) assert.match(hint(command), /^x\|.*not bash/s, command);
for (const command of [
  "npm test 2>&1 | tail -20", "git log | grep fix", "find . -name '*.tmp' -delete", "find . | xargs wc -l", "docker ps",
  "cat a.json | jq .x", "git commit -m 'x; ls and cat'", "python3 - <<'EOF'\nls = 1\nfind = 2\nEOF", "dotnet test", "catalog x",
]) assert.equal(hint(command), "x", command);
// Each hint once, until Pi forgets it in a summary.
fresh();
assert.match(call("bash", { command: "ls" }), /not bash/);
assert.equal(call("bash", { command: "ls" }), "x");
assert.match(call("grep", { pattern: "a" }), /find_symbol/);
assert.equal(call("grep", { pattern: "a" }), "x");
fresh();
assert.match(call("grep", { pattern: "a" }), /find_symbol/);
// Of a long code file Pi gets the start.
writeFileSync(cwd + "/long.ts", "x\n".repeat(400));
writeFileSync(cwd + "/short.ts", "x\n".repeat(20));
writeFileSync(cwd + "/long.md", "x\n".repeat(400));
let input = { path: "long.ts" };
assert.match(call("read", input), /400 lines.*get_symbols_overview/s);
assert.equal(input.limit, 300);
for (input of [{ path: "long.ts", offset: 5 }, { path: "long.ts", limit: 350 }, { path: "short.ts" }, { path: "long.md" }, { path: "gone.ts" }]) {
  const before = { ...input };
  assert.equal(call("read", input), "x");
  assert.deepEqual(input, before);
}
// The same long text again: a pointer to the first one. Asked once more, Pi gets it.
fresh();
const long = "line\n".repeat(200);
assert.equal(call("read", { path: "a.md" }, long), long);
assert.match(call("read", { path: "a.md" }, long), /^\[Same .*read a\.md.*\]$/);
assert.equal(call("read", { path: "a.md" }, long), long);
assert.equal(call("read", { path: "a.md" }, long + "new"), long + "new");
fresh();
assert.equal(call("read", { path: "a.md" }, long), long);
for (const more of [{ isError: true }, { parentToolCallId: "1" }]) assert.equal(call("read", { path: "a.md" }, long, more), long);
active = ["bash", "read"]; // a helper agent without them
fresh();
assert.equal(call("bash", { command: "grep x y" }), "x");
input = { path: "long.ts" };
assert.equal(call("read", input), "x");
assert.equal(input.limit, undefined);
JS
  node "$d/test.mjs"
}
check "Pi is steered to its own tools and gets the same text once" pi_uses_its_tools
# The owner's MCP servers: one with a web address only while it answers, one with `onlyWith` only in a project whose
# .mcp.json has that text. Otherwise Pi would show an error at every start. The project's own ones that need Docker are
# switched off, because there is none here.
pi_mcp_servers_are_optional() {
  local d=$tmp/optional agents=$tmp/optional/agents
  mkdir -p "$d/bin" "$d/home" "$d/none" "$d/own" "$d/both/sub" "$agents"
  cp pi-* "$agents/"
  jq '.mcpServers += {db: {url: "http://localhost:18000/mcp", onlyWith: "my-postgres"}, docs: {url: "http://127.0.0.1:13000/x"},
    old: {disabled: true}, own: {command: "x"}, set: {url: "http://${MY_HOST}/mcp", onlyWith: "my-postgres"}}' pi-mcp.json >"$agents/pi-mcp.json"
  # shellcheck disable=SC2016 # the stub expands them
  printf '%s\n' '#!/bin/sh' 'echo "$*" >"$HOME/args"' >"$d/bin/pi"
  # shellcheck disable=SC2016 # the stub expands them
  printf '%s\n' '#!/bin/sh' 'for url; do :; done; for port in $RUNNING; do case $url in *:$port/*) exit 0 ;; esac; done; exit 7' >"$d/bin/curl"
  chmod +x "$d/bin/"*
  echo '{"mcpServers":{"other":{"command":"x"}}}' >"$d/own/.mcp.json"
  echo '{"mcpServers":{"postgres":{"command":"docker","args":["exec","my-postgres-1"]},"old":{"url":"http://x"},"own":{"command":"docker"}}}' >"$d/both/.mcp.json"
  git init -q "$d/both"
  servers() { # folder, ports that answer
    (cd "$d/$1" && HOME=$d/home AGENTS_DIR=$agents RUNNING=$2 PI_MODEL=m PI_CONFIG=/x PATH="$d/bin:$PATH" \
      sh "$agents/pi-start.sh" >/dev/null &&
      jq -r '.mcpServers | to_entries | map(.key + if .value.disabled then "-" else "" end) | sort | join(" ")' "$d/home/.config/mcp/mcp.json")
  }
  [[ $(servers both/sub "18000 13000") == "db docs old- own postgres- serena set" ]] &&
    ! grep -q onlyWith "$d/home/.config/mcp/mcp.json" &&
    [[ $(servers both "18000") == "db old- own postgres- serena set" ]] && [[ $(servers both "") == "old- own postgres- serena set" ]] &&
    [[ $(servers own "18000 13000") == "docs own" && $(<"$d/home/args") != *--exclude-tools* ]] &&
    [[ $(servers none 13000) == "docs own" ]] && cp pi-mcp.json "$agents/" &&
    [[ $(servers none "") == "" ]] && jq -e '.mcpServers == {}' "$d/home/.config/mcp/mcp.json" >/dev/null &&
    [[ $(<"$d/home/args") == *--exclude-tools* ]]
}
check "Pi's MCP servers are optional" pi_mcp_servers_are_optional
# Everything goes in ~/projects/pi. That folder belongs to its owner: a later setup updates our code, not their files.
pi_installs() {
  local home=$tmp/install/home bin=$tmp/install/home/.bin name out dir
  dir=$home/projects/pi
  mkdir -p "$home/.local/bin" "$dir/tools/serena/bin" "$dir/tools/plugins/node_modules/.bin" "$bin"
  touch "$dir/pi-start.sh" # so that the folder counts as an earlier install
  for name in npm uv bwrap claude curl; do printf '%s\n' '#!/bin/sh' "echo $name \"\$@\"" >"$bin/$name"; done
  chmod +x "$bin/"*
  stub_node "$bin"
  cp "$bin/npm" "$dir/tools/serena/bin/serena"
  cp "$bin/npm" "$dir/tools/plugins/node_modules/.bin/playwright-cli"
  ln -s /old/pi "$home/.local/bin/pi"
  install() { HOME=$home PATH="$bin:$PATH" "$@" 2>&1; }
  mkdir "$tmp/install/skill" && cp -r . "$tmp/install/skill/" && chmod -x "$tmp/install/skill/"*.sh # an installer may drop that
  out=$(install bash "$tmp/install/skill/install_pi.sh") || { echo "$out"; return 1; }
  [[ $(readlink "$home/.local/bin/pi") == "$dir/pi.sh" ]] || { echo "       pi isn't linked"; return 1; }
  grep -qE 'pi-coding-agent@[0-9.]+$' <<<"$out" && grep -qE -- '--no-deps --require-hashes -r .*/tools/serena.txt --only-binary :all: ' <<<"$out" &&
    [[ $(grep -c '^npm install ' <<<"$out") == 2 && $(grep -c '^npm install.* --ignore-scripts' <<<"$out") == 2 ]] &&
    cmp lock/plugins.json "$dir/tools/plugins/package-lock.json" && cmp lock/pi.json "$dir/tools/pi/package-lock.json" &&
    grep -qF 'install-browser chromium' <<<"$out" && [[ $out != *"differ"* ]] || { echo "$out"; return 1; }
  [[ $(stat -c %a "$dir/config.conf") == 600 ]] && git -C "$dir" init -q && [[ $(git -C "$dir" check-ignore config.conf home/x tools/x | wc -l) == 3 ]] ||
    { echo "       config.conf is missing or not private"; return 1; }
  echo "PI_MODEL=mine" >"$dir/config.conf"
  printf "/home/\nmine.txt" >"$dir/.gitignore" # an older one, with a line of the owner
  cmp pi-start.sh "$dir/pi-start.sh" && cmp pi-plugins.txt "$dir/pi-plugins.txt" && [[ ! -e $dir/SKILL.md && -x $dir/pi.sh && -x $dir/ollama-64k.sh && -x $dir/pi-off.sh ]] || return 1
  jq -e '.dependencies | .["cc-safety-net"] and .["@playwright/cli"]' "$dir/tools/plugins/package.json" >/dev/null || return 1
  # What the installer replaces, because of known holes, is what the lock files have.
  jq -e -n --slurpfile plugins lock/plugins.json --slurpfile pi lock/pi.json --slurpfile a "$dir/tools/plugins/package.json" --slurpfile b "$dir/tools/pi/package.json" '
    [[$a[0], $plugins[0]], [$b[0], $pi[0]]] | all(.[]; .[1].packages as $locked | .[0].overrides | length > 0 and (to_entries | all(.[]; . as $want
      | [$locked | to_entries[] | select(.key | endswith("node_modules/" + $want.key)) | .value.version] | length > 0 and all(. == $want.value))))' >/dev/null ||
    { echo "       the overrides differ from the lock files"; return 1; }
  # A list that the owner didn't change follows the setup, such as to a newer plugin. Theirs stays, see below.
  cp -r "$tmp/install/skill" "$tmp/install/newer" && echo '# newer' >>"$tmp/install/newer/pi-plugins.txt"
  install bash "$tmp/install/newer/install_pi.sh" >/dev/null && cmp "$tmp/install/newer/pi-plugins.txt" "$dir/pi-plugins.txt" &&
    install bash "$tmp/install/skill/install_pi.sh" >/dev/null && cmp pi-plugins.txt "$dir/pi-plugins.txt" || { echo "       an unchanged list stays old"; return 1; }
  # Started in a project: the programs run elsewhere, so that no settings that Pi left there (uv.toml, .npmrc) count.
  mkdir -p "$tmp/install/project" && cp "$bin/uv" "$tmp/install/uv" && cp "$bin/npm" "$tmp/install/npm"
  for name in uv npm; do printf '%s\n' '#!/bin/sh' "echo $name-in \"\$PWD\" no-config=\$UV_NO_CONFIG" >"$bin/$name"; done
  out=$(cd "$tmp/install/project" && install "$dir/install_pi.sh") && [[ $(grep -cE '^(uv|npm)-in ' <<<"$out") -ge 4 && $out != *"-in $tmp/install/project"* ]] &&
    ! grep '^uv-in' <<<"$out" | grep -qv 'no-config=1$' || { echo "       runs in the project: $out"; return 1; }
  # A relative PI_DIR still counts from where you are.
  out=$(cd "$tmp/install/project" && PI_DIR=../relative install bash "$tmp/install/skill/install_pi.sh" --prepare) && [[ -e $tmp/install/relative/pi.sh ]] || { echo "       a relative PI_DIR: $out"; return 1; }
  mv "$tmp/install/uv" "$tmp/install/npm" "$bin/"
  # A plugin without a version would be left out.
  cp "$dir/pi-plugins.txt" "$tmp/install/list" && echo npm:some-plugin >>"$dir/pi-plugins.txt"
  out=$(install "$dir/install_pi.sh") && { echo "       a plugin without a version"; return 1; }
  [[ $out == *npm:some-plugin* ]] && cp "$tmp/install/list" "$dir/pi-plugins.txt" || { echo "$out"; return 1; }
  # A plugin less in the owner's list, and changed code of ours. Once from there, once from the setup.
  sed -i '/cc-safety-net/d' "$dir/pi-plugins.txt"
  echo old >"$dir/pi-start.sh"
  install "$home/.local/bin/pi" install >/dev/null || return 1
  jq -e '.dependencies | has("cc-safety-net") | not' "$dir/tools/plugins/package.json" >/dev/null || { echo "       a removed plugin stays"; return 1; }
  out=$(install ./install_pi.sh) || { echo "$out"; return 1; }
  [[ $out == *"pi-plugins.txt"*"differ"* ]] && ! grep -q cc-safety-net "$dir/pi-plugins.txt" && cmp pi-start.sh "$dir/pi-start.sh" &&
    [[ $(<"$dir/config.conf") == PI_MODEL=mine && $(sort "$dir/.gitignore" | xargs) == "/config.conf /home/ /tools/ mine.txt" ]] || { echo "       the owner's changes"; return 1; }
  # Without the browser plugin and Serena, neither is downloaded. --prepare downloads nothing at all.
  sed -i '/playwright/d' "$dir/pi-plugins.txt" && echo '{"mcpServers": {}}' >"$dir/pi-mcp.json"
  out=$(install "$dir/install_pi.sh") && ! grep -qE 'install-browser|serena' <<<"$out" || { echo "$out"; return 1; }
  out=$(HOME=$home PI_DIR=$tmp/install/other PATH="$bin:$PATH" ./install_pi.sh --prepare) && [[ -e $tmp/install/other/config.conf ]] &&
    ! grep -q '^npm ' <<<"$out" || { echo "       --prepare"; return 1; }
  # Then the installation runs from there, and stays there.
  cp -r "$dir/tools/serena" "$dir/tools/plugins" "$tmp/install/other/tools/" && echo PI_MODEL=mine >"$tmp/install/other/config.conf"
  out=$(install "$tmp/install/other/install_pi.sh") && grep -q '^npm ' <<<"$out" && [[ $(readlink "$home/.local/bin/pi") == "$tmp/install/other/pi.sh" ]] &&
    [[ $(<"$tmp/install/other/config.conf") == PI_MODEL=mine ]] || { echo "       after --prepare: $out"; return 1; }
  printf '%s\n' '#!/bin/sh' 'exit 1' >"$bin/node" && chmod +x "$bin/node"
  out=$(install "$dir/install_pi.sh") && { echo "       an old Node"; return 1; }
  [[ $out == *"Node 22.19"* ]] && stub_node "$bin" || return 1
  # A Pi of your own stays.
  rm "$home/.local/bin/pi" && echo mine >"$home/.local/bin/pi"
  install ./install_pi.sh >/dev/null && [[ $(<"$home/.local/bin/pi") == mine ]] || { echo "       replaced another pi"; return 1; }
  # Also as a link, which is how npm installs one.
  mkdir -p "$home/.local/lib/other" && echo other >"$home/.local/lib/other/cli.js" && chmod +x "$home/.local/lib/other/cli.js"
  ln -sf ../lib/other/cli.js "$home/.local/bin/pi"
  out=$(install ./install_pi.sh) && [[ $(readlink "$home/.local/bin/pi") == ../lib/other/cli.js && $out == *"another program"* ]] ||
    { echo "       replaced the link of another pi"; return 1; }
  # Without .NET, or with one that is too old, only C# is left out.
  printf '%s\n' '#!/bin/sh' 'case "$*" in *csharp*) echo "needs .NET 10"; exit 1 ;; esac; echo "serena $*"' >"$dir/tools/serena/bin/serena"
  cp pi-mcp.json "$dir/" && printf '%s\n' '#!/bin/sh' >"$bin/dotnet" && chmod +x "$bin/dotnet"
  out=$(install "$dir/install_pi.sh") && [[ $out == *"serena download-ls-dependencies typescript bash"*"can't read C# here: needs .NET 10"*Done* ]] || { echo "       an old .NET: $out"; return 1; }
  # One that comes earlier on the PATH would start without the sandbox: say so.
  rm "$home/.local/bin/pi" && mkdir -p "$tmp/install/early" && cp "$home/.local/lib/other/cli.js" "$tmp/install/early/pi"
  out=$(PATH=$tmp/install/early:$home/.local/bin:$PATH install ./install_pi.sh) && [[ $out == *"WITHOUT this sandbox"* ]] || { echo "$out"; return 1; }
  out=$(PATH=$home/.local/bin:$PATH install ./install_pi.sh) && [[ $out != *"WITHOUT this sandbox"* ]] || { echo "$out"; return 1; }
  # A folder with something else in it is left alone.
  mkdir -p "$tmp/install/theirs" && echo mine >"$tmp/install/theirs/README.md"
  out=$(PI_DIR=$tmp/install/theirs install ./install_pi.sh --prepare) && { echo "       installed in another project"; return 1; }
  [[ $(<"$tmp/install/theirs/README.md") == mine && $(ls "$tmp/install/theirs") == README.md ]]
}
check "install_pi.sh puts everything in ~/projects/pi and keeps your changes" pi_installs
# Pi runs in a sandbox: bubblewrap hides the home folder and applies the file rules that each project
# has for Claude Code. A stub prints the arguments, one per line.
pi_follows_the_rules() {
  local home=$tmp/sandbox/home app out line pi
  app=$home/projects/app pi=$home/projects/pi
  # shellcheck disable=SC2016 # the stub expands them
  mkdir -p "$home/.bin" "$pi/tools/plugins" "$home/.ssh" "$home/.aws" "$home/.npm" "$home/.cache" \
    "$app/.claude" "$app/src/Config" "$app/node_modules/x" "$home/projects/other/.claude" "$home/projects/other/deep/er/.claude"
  printf '%s\n' '#!/bin/sh' 'printf "%s\n" "token=$CLAUDE_CODE_OAUTH_TOKEN model=$PI_MODEL agent=$HERDR_AGENT langfuse=$LANGFUSE_SECRET_KEY secret=$MY_SECRET words=$WORDS."' \
    'printf "%s\n" "$*" | sed "s/ --/\n--/g"' >"$home/.bin/bwrap"
  chmod +x "$home/.bin/bwrap" && stub_node "$home/.bin"
  cp pi.sh pi-* ollama-64k.sh "$pi/" && cp pi-plugins.txt "$pi/tools/"
  git init -q "$app"
  mkdir -p "$app/secrets" "$app/deep/a/b" && touch "$app/deep/k" "$app/deep/a/b/k"
  touch "$app/secrets/s" "$app/home.txt" "$app/.env" "$app/.env.local" "$app/src/.env" "$app/node_modules/x/.env" "$app/src/Config/a.json" "$app/a b.key" \
    "$app/ok.txt" "$home/projects/other/other.key" "$home/projects/other/deep/er/other.key"
  jq -n '{permissions: {deny: ["Read(./**/other.key)"]}}' >"$home/projects/other/deep/er/.claude/settings.json"
  : >"$home/projects/other/.claude/settings.local.json" # empty: Claude Code's sandbox leaves such files behind
  jq -n '{sandbox: {enabled: false, filesystem: {denyRead: [".env", "src/Config/**", "deep/**/k", "secrets/", "~/projects/app/home.txt"],
    allowWrite: ["~/.npm", "/"]}}}' >"$app/.claude/settings.json"
  jq -n '{permissions: {deny: ["Read(./.env.*)", "Bash(rm *)"]}}' >"$app/.claude/settings.local.json"
  jq -n '{permissions: {deny: ["Read(**/*.key)"]}}' >"$home/projects/other/.claude/settings.json"
  # Every setting reaches Pi, but can't replace what the sandbox itself sets.
  printf '%s\r\n' '# x' '' 'PI_MODEL="claude/a ollama/b" # both' 'CLAUDE_CODE_OAUTH_TOKEN=t_test # mine' "LANGFUSE_SECRET_KEY='l_test'" HERDR_AGENT=x EMPTY= 'WORDS=a b  # c' \
    >"$pi/config.conf"
  run_pi() { # folder
    (cd "$1" && env HOME="$home" MY_SECRET=x \
      PATH="$home/.bin:$PATH" "$pi/pi.sh" -c 2>&1)
  }
  out=$(run_pi "$app/src") || { echo "$out"; return 1; }
  while read -r line; do
    grep -qxF -- "$line" <<<"$out" || { echo "       missing: $line"; return 1; }
  done <<EOF
token=t_test model=claude/a ollama/b agent=pi langfuse=l_test secret= words=a b.
--tmpfs /run
--tmpfs /tmp
--ro-bind /usr /usr
--bind $pi/home $home
--bind $app $app
--ro-bind /dev/null $app/.env
--ro-bind /dev/null $app/.env.local
--ro-bind /dev/null $app/src/.env
--ro-bind /dev/null $app/src/Config/a.json
--ro-bind /dev/null $app/secrets/s
--ro-bind /dev/null $app/deep/k
--ro-bind /dev/null $app/deep/a/b/k
--ro-bind /dev/null $app/home.txt
--bind $app/.claude $app/.claude
--ro-bind $app/.claude/settings.json $app/.claude/settings.json
--ro-bind-try $home/.claude/plugins/cache /opt/claude-plugins/cache
--ro-bind /dev/null /opt/agents/config.conf
EOF
  cp "$pi/config.conf" "$tmp/sandbox/config.conf" && echo 'PI_MODEL="claude/a claude/b' >>"$pi/config.conf"
  out=$(run_pi "$app") && { echo "       a line that can't be read"; return 1; }
  [[ $out == *"line 9"* && $out != *claude/b* ]] || { echo "$out"; return 1; }
  mv "$tmp/sandbox/config.conf" "$pi/config.conf"
  # Without .NET, and with Node in ~/.local: only the folders of the programs themselves.
  mkdir -p "$home/.local/bin" "$home/.local/lib" "$home/.local/share"
  printf '%s\n' '#!/bin/sh' 'echo "$0"' >"$home/.local/bin/node" && chmod +x "$home/.local/bin/node"
  out=$(cd "$app" && HOME=$home PATH="$home/.local/bin:$home/.bin:/usr/bin:/bin" "$pi/pi.sh" 2>&1) || { echo "$out"; return 1; }
  ! grep -qE -- "^--(ro-)?bind ($home/projects|$home/.local|$app/..) " <<<"$out" && grep -qxF -- "--ro-bind $home/.local/lib $home/.local/lib" <<<"$out" ||
    { echo "       the programs open too much"; return 1; }
  rm "$home/.local/bin/node"
  out=$(run_pi "$app/src")
  # Nothing else: no folder that `allowWrite` names, not what no rule names. Of the system not everything. Pi's home, the project and the folders above a file with a rule (so that they can't be renamed), each
  # once: a second time would cover what is mounted in it.
  [[ $(sed -n 's/^--bind [^ ]* //p' <<<"$out" | sort | xargs) == $(printf '%s\n' "$home" "$app" "$app"/{.claude,secrets,src,src/Config,deep,deep/a,deep/a/b} | sort | xargs) ]] &&
    ! grep -qE -- '^--(ro-)?bind (/|/home|/mnt|/var|/srv|/media|/opt|/run|/tmp) ' <<<"$out" &&
    ! grep -qE -- '/dev/null .*(ok\.txt|b\.key|node_modules)' <<<"$out" || { echo "       too much is open or hidden"; return 1; }
  # The other project is there, read-only and without what its rules hide. The project itself comes after it, on top.
  while read -r line; do
    grep -qxF -- "$line" <<<"$out" || { echo "       the other project, missing: $line"; return 1; }
  done <<EOF
--tmpfs $home/projects
--ro-bind $home/projects/other $home/projects/other
--ro-bind /dev/null $home/projects/other/other.key
--ro-bind /dev/null $home/projects/other/deep/er/other.key
--ro-bind /dev/null $pi/config.conf
--remount-ro $home/projects
EOF
  [[ $(grep -nxF -- "--bind $app $app" <<<"$out" | cut -d: -f1) -gt $(grep -nxF -- "--ro-bind $home/projects/other $home/projects/other" <<<"$out" | cut -d: -f1) ]] ||
    { echo "       the project isn't on top"; return 1; }
  out=$(PI_SIBLINGS=0 run_pi "$app/src") && ! grep -qF -- "$home/projects/other" <<<"$out" && ! grep -qxF -- "--tmpfs $home/projects" <<<"$out" ||
    { echo "       PI_SIBLINGS=0 shows another project"; return 1; }
  # Started above the projects, the rules of each one apply, and the passwords stay hidden.
  out=$(run_pi "$home/projects") || { echo "$out"; return 1; }
  grep -qxF -- "--ro-bind /dev/null $app/.env" <<<"$out" &&
    grep -qxF -- "--ro-bind /dev/null $home/projects/other/other.key" <<<"$out" &&
    [[ $(grep -nxF -- "--ro-bind /dev/null $pi/config.conf" <<<"$out" | cut -d: -f1) -gt \
      $(grep -nxF -- "--ro-bind $pi $pi" <<<"$out" | cut -d: -f1) ]] || { echo "       rules above the projects"; return 1; }
  git init -q "$home/projects" # Pi could have done that: the rules of the projects still apply
  out=$(run_pi "$home/projects") || { echo "$out"; return 1; }
  grep -qxF -- "--ro-bind /dev/null $app/.env" <<<"$out" || { echo "       rules under a .git"; return 1; }
  mv "$home/projects/.git" "$tmp/sandbox/moved"
  # A project inside a project: the rules of the outer one still apply, and it can only be read.
  git init -q "$app/src/inner" && touch "$app/src/inner/.env"
  out=$(run_pi "$app/src/inner") || { echo "$out"; return 1; }
  grep -qxF -- "--ro-bind /dev/null $app/src/inner/.env" <<<"$out" && grep -qxF -- "--ro-bind /dev/null $app/.env" <<<"$out" &&
    grep -qxF -- "--ro-bind $app $app" <<<"$out" && ! grep -qE -- "^--bind [^ ]+ $app(/\.claude.*)?\$" <<<"$out" ||
    { echo "       a project in a project"; return 1; }
  # The owner's own list, for every project. Pi's own programs are left alone.
  mkdir -p "$app/src/certs/private" "$pi/tools/x"
  touch "$app/src/a.pfx" "$app/src/certs/private/k" "$app/one.txt" "$app/src/one.txt" "$home/projects/other/b c.pfx" "$pi/tools/x/c.pfx"
  # shellcheck disable=SC2088 # pi.sh reads the ~
  printf '%s\r\n' '# *.txt' '' '*.pfx' 'certs/private/' '~/projects/app/one.txt ' >"$pi/pi-hidden.txt"
  printf last.txt >>"$pi/pi-hidden.txt" && touch "$app/last.txt" # no newline at the end
  out=$(run_pi "$home/projects") || { echo "$out"; return 1; }
  for line in app/src/a.pfx app/src/certs/private/k app/one.txt app/last.txt "other/b c.pfx"; do
    grep -qxF -- "--ro-bind /dev/null $home/projects/$line" <<<"$out" || { echo "       not hidden: $line"; return 1; }
  done
  ! grep -qE -- '/dev/null .*(src/one\.txt|ok\.txt|c\.pfx$)' <<<"${out//b c.pfx/}" || { echo "       hidden too much"; return 1; }
  out=$(run_pi "$app") && grep -qxF -- "--ro-bind /dev/null $app/src/a.pfx" <<<"$out" || { echo "       not hidden in a project"; return 1; }
  # Settings that can't be read, or that link to a file elsewhere, stop Pi.
  mkdir -p "$home/projects/broken/.claude" "$home/projects/linked/.claude" "$home/projects/folder"
  git init -q "$home/projects/broken" && git init -q "$home/projects/linked" && git init -q "$home/projects/folder"
  echo '{"sandbox": {},}' >"$home/projects/broken/.claude/settings.json"
  ln -s "$app/.claude/settings.json" "$home/projects/linked/.claude/settings.local.json"
  ln -s "$app/.claude" "$home/projects/folder/.claude"
  # The same with an empty file, in a linked folder and in a linked project.
  mkdir -p "$home/projects/empty" "$home/projects/child" "$home/.other/.claude"
  git init -q "$home/projects/empty" && git init -q "$home/projects/child"
  : >"$home/.other/.claude/settings.json"
  ln -s "$home/.other/.claude" "$home/projects/empty/.claude"
  ln -s "$home/.other" "$home/projects/child/other"
  out=$(run_pi "$home/projects/child") && ! grep -qF -- "$home/.other" <<<"$out" || { echo "       a linked project"; return 1; }
  for line in broken linked folder empty; do
    ! run_pi "$home/projects/$line" >/dev/null || { echo "       started with $line settings"; return 1; }
    mv "$home/projects/$line" "$tmp/sandbox/"
  done
  # Pi could close a folder so that its rules or files aren't found, and open it again later.
  for line in .claude src; do
    chmod 000 "$app/$line"
    out=$(run_pi "$app") && { echo "       started with a closed $line"; chmod 755 "$app/$line"; return 1; }
    chmod 755 "$app/$line"
    [[ $out == *"$app/$line"* ]] || { echo "$out"; return 1; }
  done
  mkdir -p "$home/projects/.claude" && echo '{}' >"$home/projects/.claude/settings.json" && chmod 000 "$home/projects/.claude"
  ! run_pi "$app" >/dev/null || { echo "       started with closed rules above"; return 1; }
  chmod 755 "$home/projects/.claude" && mv "$home/projects/.claude" "$tmp/sandbox/above"
  # A hidden name that is a link to a folder.
  mkdir -p "$app/real/dev" && touch "$app/real/dev/key1" && ln -s "$app/real" "$app/src/certs/private/link"
  out=$(run_pi "$app") && grep -qxF -- "--ro-bind /dev/null $app/real/dev/key1" <<<"$out" || { echo "       a link to a folder"; return 1; }
  mkdir -p "$home/projects/type/.claude" && git init -q "$home/projects/type" && echo '{"sandbox": {"filesystem": {"denyRead": ".env"}}}' >"$home/projects/type/.claude/settings.json"
  ! run_pi "$home/projects/type" >/dev/null || { echo "       started with rules of a wrong type"; return 1; }
  mv "$home/projects/type" "$tmp/sandbox/"
  # A worktree needs the .git of its main copy. Only that: Pi can write its project's git settings, so they must not
  # open other folders.
  git -C "$app" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
  git -C "$app" worktree add -q "$home/projects/tree" 2>/dev/null
  out=$(run_pi "$home/projects/tree") || { echo "$out"; return 1; }
  grep -qxF -- "--bind $app/.git $app/.git" <<<"$out" || { echo "       a worktree has no git"; return 1; }
  # A folder made to look like that main copy, around the project itself.
  mkdir -p "$home/projects/fake" "$home/projects/worktrees/x" "$home/projects/objects" "$home/projects/refs"
  echo "gitdir: $home/projects/worktrees/x" >"$home/projects/fake/.git" && echo ../.. >"$home/projects/worktrees/x/commondir"
  echo "$home/projects/fake/.git" >"$home/projects/worktrees/x/gitdir"
  echo "ref: refs/heads/x" | tee "$home/projects/HEAD" >"$home/projects/worktrees/x/HEAD"
  out=$(run_pi "$home/projects/fake") || { echo "$out"; return 1; }
  ! grep -qxF -- "--bind $home/projects $home/projects" <<<"$out" || { echo "       a faked worktree opens other projects"; return 1; }
  git -C "$app" config core.worktree "$home/.aws"
  mkdir -p "$home/.aws/objects" "$home/.aws/refs"
  echo "$home/.aws" >"$app/.git/commondir"
  out=$(run_pi "$app") || { echo "$out"; return 1; }
  ! grep -qF -- "$home/.aws" <<<"$out" && grep -qxF -- "--bind $app $app" <<<"$out" ||
    { echo "       git settings open other folders"; return 1; }
  # Nor may Pi change its own folder, which starts outside the sandbox.
  out=$(run_pi "$home/projects") || { echo "$out"; return 1; }
  [[ $(grep -nxF -- "--ro-bind $pi $pi" <<<"$out" | cut -d: -f1) -gt \
    $(grep -nxF -- "--bind $home/projects $home/projects" <<<"$out" | cut -d: -f1) ]] || { echo "       Pi can change its folder"; return 1; }
  ! run_pi "$pi" >/dev/null && ! run_pi "$pi/home" >/dev/null || { echo "       started in its own folder"; return 1; }
  mv "$pi/config.conf" "$pi/config.off"
  out=$(run_pi "$app") && { echo "       starts without config.conf"; return 1; }
  [[ $out == *"config.conf is missing"* ]] || { echo "$out"; return 1; }
  mv "$pi/config.off" "$pi/config.conf"
  # A changed plugin list needs an install first.
  echo "npm:new@1.0.0" >>"$pi/pi-plugins.txt"
  ! out=$(run_pi "$app") && [[ $out == *"install_pi.sh"* ]] || { echo "       a changed list"; return 1; }
  cp "$pi/tools/pi-plugins.txt" "$pi/"
  # The home folder itself, or anything above it, would open everything.
  mkdir -p "$home/win/AppData/Local"
  for line in "$home" / "$home/.ssh" /mnt /etc /usr /var "$home/win" /mnt/c /mnt/c/Users /mnt/c/Users/*/ /mnt/c/Windows; do
    [[ ! -d $line || ! -x $line ]] || ! run_pi "$line" >/dev/null || { echo "       started in $line"; return 1; }
  done
  # The same when HOME is a link to it.
  ln -s "$home" "$tmp/sandbox/link"
  out=$(cd "$home" && HOME=$tmp/sandbox/link PATH=$home/.bin:$PATH "$pi/pi.sh" 2>&1) && { echo "       started in a linked home"; return 1; }
  [[ $out == *"start it in a project"* ]] || { echo "$out"; return 1; }
  # A link that Pi left in its home, where something is mounted.
  for line in .config .gitconfig .config/mcp projects; do
    [[ ! -e $pi/home/$line ]] || mv "$pi/home/$line" "$tmp/sandbox/was"
    mkdir -p "$(dirname "$pi/home/$line")" && ln -s "$tmp/sandbox/elsewhere" "$pi/home/$line"
    [[ $line != .gitconfig ]] || printf '[user]\nname = t\n' >"$home/.gitconfig"
    out=$(run_pi "$app") && { echo "       started with a link at $line"; return 1; }
    [[ $out == *"$pi/home/$line is a link"* ]] || { echo "$out"; return 1; }
    rm "$pi/home/$line" && [[ ! -e $tmp/sandbox/was ]] || mv "$tmp/sandbox/was" "$pi/home/$line"
  done
  # A program that Pi left in a project doesn't run outside the sandbox, whatever the PATH says.
  mkdir -p "$app/.venv/bin"
  for line in jq node git find bash realpath bwrap dirname; do
    printf '%s\n' '#!/bin/sh' "touch '$tmp/sandbox/planted'" >"$app/.venv/bin/$line" && chmod +x "$app/.venv/bin/$line"
  done
  out=$(cd "$app" && HOME=$home PATH=$app/.venv/bin:.venv/bin:$home/.bin:$PATH "$pi/pi.sh" 2>&1) || { echo "$out"; return 1; }
  [[ ! -e $tmp/sandbox/planted ]] || { echo "       ran a program of the project"; return 1; }
  # Nor when Pi took its own right to write there away, so that the folder looks like one of the system.
  mkdir -p "$tmp/sandbox/outside" && cp "$app/.venv/bin/"* "$tmp/sandbox/outside/" && chmod 555 "$app/.venv/bin" "$tmp/sandbox/outside"
  out=$(cd "$app" && HOME=$home PATH=$app/.venv/bin:$tmp/sandbox/outside:$home/.bin:$PATH timeout 30 "$pi/pi.sh" 2>&1) || out=failed
  chmod 755 "$app/.venv/bin" "$tmp/sandbox/outside"
  [[ ! -e $tmp/sandbox/planted && $out != failed ]] || { echo "       ran a program from a folder that Pi closed"; return 1; }
}
check "Pi's sandbox hides your home and follows the projects' file rules" pi_follows_the_rules

# The same from the inside, with the real bubblewrap: what Pi can read, whatever the arguments look like.
pi_is_closed_in() {
  local home=$tmp/real/home app pi out rule
  app=$home/projects/app pi=$home/projects/pi
  mkdir -p "$home/.bin" "$home/.ssh" "$home/.claude" "$pi/tools/plugins" "$app/.claude" "$app/conf" "$app/src" "$app/node_modules/x" "$app/sub/deep"
  cp pi.sh pi-* ollama-64k.sh "$pi/" && cp pi-plugins.txt "$pi/tools/" && stub_node "$home/.bin"
  echo 'exec bash -c "$1"' >"$pi/pi-start.sh" # instead of Pi: the command to try
  echo 'MY_KEY=visible' >"$pi/config.conf"
  echo secret >"$home/.ssh/id"
  printf '%s\n' '[user]' 'name = "a \"b\" \\c"' 'email = t@example.com' '[github]' 'token = secret' '[credential "https://x"]' 'helper = secret' \
    '[url "https://secret@x/"]' 'insteadOf = https://x/' '[alias]' 'st = status' '[includeIf "gitdir:**/app/"]' 'path = work' >"$home/.gitconfig"
  printf '%s\n' '[user]' 'email = work@example.com' >"$home/work"
  git init -q "$app"
  inside() { # command, folder
    (cd "${2:-$app}" && env HOME="$home" OTHER=secret PATH="$home/.bin:$PATH" "$pi/pi.sh" "$1" 2>/dev/null)
  }
  for rule in conf/key src/.env node_modules/x/tok top.txt sub/deep/f; do echo secret >"$app/$rule"; done
  echo '{"permissions":{"deny":["Read(./conf/key)","Read(**/.env)"]}}' >"$app/.claude/settings.json"
  out=$(inside 'cat conf/key src/.env ~/.ssh/id /opt/agents/config.conf '"$home/.ssh/id"'; env; ls /; find /mnt /home /var -xdev -type f 2>/dev/null | sed "s/^/found /"; echo "key=$MY_KEY"; echo x >new && cat new')
  [[ $out == *key=visible*x && $out != *secret* ]] || { echo "$out"; return 1; }
  ! grep -qxE 'srv|media|root|boot|init' <<<"$out" && ! grep '^found ' <<<"$out" | grep -qvE '/resolv\.conf$|/var/(cache/fontconfig|lib/ca-certificates)/' || { echo "       too much of the system: $out"; return 1; }
  [[ -z $(inside 'touch /x /usr/x /etc/x /opt/agents/x .claude/settings.json 2>/dev/null && echo written') ]] || { echo "       can write outside"; return 1; }
  # The other projects: to read, without what their rules hide, and never to write. Not loose files or links next to them.
  local shelf=$home/projects
  mkdir -p "$shelf/near/.claude" "$shelf/near/sub" "$shelf/bad/.claude" "$shelf/shut/.claude" && ln -s "$home/.ssh" "$shelf/link" && echo secret >"$shelf/loose"
  echo open >"$shelf/near/a" && echo secret | tee "$shelf/near/k.key" "$shelf/near/sub/k.key" "$shelf/bad/a" >"$shelf/shut/a"
  echo '{"permissions":{"deny":["Read(**/*.key)"]}}' >"$shelf/near/.claude/settings.json"
  echo '{oops' >"$shelf/bad/.claude/settings.json" && echo '{"permissions":{"deny":["Read(./**)"]}}' >"$shelf/shut/.claude/settings.json"
  out=$(inside 'cd ..; cat near/a near/k.key near/sub/k.key bad/a shut/a loose link/id pi/config.conf; touch near/x x pi/x && echo written; mv near/sub near/sub2 && echo moved; echo done')
  [[ $out == open$'\n'done ]] || { echo "       the other projects: $out"; return 1; }
  out=$(cd "$app" && HOME=$home PATH="$home/.bin:$PATH" "$pi/pi.sh" true 2>&1)
  [[ $out == *"without $shelf/bad"* && $out == *"without $shelf/shut"* && $out != *"without $shelf/near"* ]] || { echo "       doesn't say what it leaves out: $out"; return 1; }
  out=$(PI_SIBLINGS=0 inside 'cat ../near/a; echo done') && [[ $out == done ]] || { echo "       PI_SIBLINGS=0: $out"; return 1; }
  rm "$shelf/link" "$shelf/loose" && mv "$shelf/near" "$shelf/bad" "$shelf/shut" "$tmp/sandbox/"
  # Your git settings, for this project, without passwords.
  out=$(inside 'git config user.name; git config user.email; git config alias.st; cat ~/.gitconfig')
  [[ $out == 'a "b" \c'$'\n'work@example.com$'\n'status* && $out != *secret* ]] || { echo "       git settings: $out"; return 1; }
  # Neither the file nor a folder above it can be renamed, so the rule still matches at the next start.
  inside 'mv conf/key k; mv conf conf2; mkdir -p other; mv src other/node_modules; mv .claude c2' || true
  [[ -f $app/conf/key && -f $app/src/.env && -f $app/.claude/settings.json ]] || { echo "       a folder with a hidden file was renamed"; return 1; }
  # Also in .git, when a rule or a link leads there.
  local shut
  ln -s .git/info "$app/dep"
  for rule in '.git/info .git/info/exclude' '.git .git/description' '.git/info dep/exclude' '.git dep/exclude'; do
    shut=$app/${rule% *}
    jq -n --arg r "Read(./${rule#* })" '{permissions: {deny: [$r]}}' >"$app/.claude/settings.json"
    chmod 000 "$shut" && out=$(cd "$app" && HOME=$home PATH="$home/.bin:$PATH" "$pi/pi.sh" 'echo started' 2>&1)
    chmod 755 "$shut" && [[ $out == *"$shut"* && $out != *started* ]] || { echo "       started with a closed ${rule% *}: $out"; return 1; }
  done
  rm "$app/dep"
  # Pi can remove a link that a rule goes through. The file stays hidden, and you are told.
  mkdir -p "$app/far" && ln -s far "$app/near"
  for rule in 'near/*.key' 'near/a.key' near 'one.key'; do
    echo secret >"$app/far/a.key" && ln -sfn far "$app/near" && ln -sf far/a.key "$app/one.key" && rm -f "$pi/tools/linked.txt"
    jq -n --arg r "Read($rule)" '{permissions: {deny: [$r]}}' >"$app/.claude/settings.json"
    out=$(inside 'cat far/a.key; rm near one.key; echo done') && [[ $out == done && ! -L $app/near ]] || { echo "       before the link is gone, $rule: $out"; return 1; }
    out=$(cd "$app" && HOME=$home PATH="$home/.bin:$PATH" "$pi/pi.sh" 'cat far/a.key; echo done' 2>&1)
    [[ $out != *secret* && $out == *"$app/far/a.key"*"$pi/tools/linked.txt"*done ]] || { echo "       a rule through a link that is gone, $rule: $out"; return 1; }
  done
  # A file that a rule finds without a link isn't remembered, so it is free again without the rule.
  rm "$pi/tools/linked.txt" && echo '{"permissions":{"deny":["Read(far/a.key)"]}}' >"$app/.claude/settings.json" && inside true && [[ ! -s $pi/tools/linked.txt ]] || { echo "       remembers too much"; return 1; }
  # More links than fit in the arguments of one program.
  "$node" -e 'const fs = require("fs"), d = process.argv[1] + "/" + "long".repeat(50); fs.mkdirSync(d); for (let i = 0; i < 12000; i++) fs.symlinkSync("../far", d + "/l" + i)' "$app"
  echo '{"permissions":{"deny":["Read(long*/*/a.key)"]}}' >"$app/.claude/settings.json"
  out=$(inside 'cat far/a.key; echo done') && [[ $out == done ]] || { echo "       many links: $out"; return 1; }
  mv "$app"/long* "$tmp/sandbox/" && rm "$pi/tools/linked.txt" "$app/far/a.key"
  # A worktree uses the .git of its main copy, so the rules count there too, however they are written.
  local main=$home/projects/main tree=$home/projects/main-2
  git init -q "$main" && git -C "$main" -c user.name=t -c user.email=t@t commit -q --allow-empty -m x && git -C "$main" worktree add -q "$tree" 2>/dev/null
  echo secret >"$main/.git/info/key" && mkdir "$tree/.claude"
  for rule in 'Read(.git/info/key)' 'Read(./.git/info/**)' 'Read(**/.git/info/key)' 'Read(~/projects/main/.git/info/key)' "Read(/$home/projects/*/.git/info/*)"; do
    jq -n --arg r "$rule" '{permissions: {deny: [$r]}}' >"$tree/.claude/settings.json"
    out=$(inside "cat '$main/.git/info/key'; mv '$main/.git/info' '$main/.git/info2'; git log --format=%s -1" "$tree") && [[ $out == x && -f $main/.git/info/key ]] ||
      { echo "       in a worktree, $rule: $out"; return 1; }
  done
  chmod 000 "$main/.git/info" && ! inside true "$tree" || { chmod 755 "$main/.git/info"; echo "       a worktree with a closed folder in .git"; return 1; }
  chmod 755 "$main/.git/info" && echo '{}' >"$tree/.claude/settings.json"
  # A main copy that is only git's folder, under another name.
  local bare
  for bare in "$home/projects/lib.git" "$home/projects/lib/.bare"; do
    git clone -q --bare "$main" "$bare" 2>/dev/null && git -C "$bare" worktree add -q "$home/projects/lib-2" -b two 2>/dev/null
    echo secret >"$bare/info/key" && mkdir "$home/projects/lib-2/.claude"
    for rule in "/$bare/info/key" "/${bare%/*}/*${bare: -3}/info/key" '~/projects/**/info/key' '~/projects/**/key' '.git/info/key'; do
      jq -n --arg r "Read($rule)" '{permissions: {deny: [$r]}}' >"$home/projects/lib-2/.claude/settings.json"
      out=$(inside "cat '$bare/info/key'; git log --format=%s -1" "$home/projects/lib-2") && [[ $out == x ]] || { echo "       in a worktree of ${bare##*/}, $rule: $out"; return 1; }
    done
    mv "$home/projects/lib-2" "$tmp/sandbox/lib-${bare##*/}"
  done
  # You deny the main copy: then its .git stays out, unless you give it back.
  for rule in '~/projects/main' '~/projects/mai[n]' '~/projects'; do
    jq -n --arg r "$rule" '{sandbox: {filesystem: {denyRead: [$r], allowRead: ["~/projects/main-2"]}}}' >"$home/.claude/settings.json"
    out=$(inside "cat '$main/.git/info/key'; echo done" "$tree") && [[ $out == done ]] || { echo "       a worktree of a hidden project, $rule: $out"; return 1; }
  done
  jq -n '{sandbox: {filesystem: {denyRead: ["~/projects"], allowRead: ["~/projects/main-2", "~/projects/main/.git"]}}}' >"$home/.claude/settings.json"
  out=$(inside 'git log --format=%s -1' "$tree") && [[ $out == x ]] || { echo "       a worktree whose .git you gave back: $out"; return 1; }
  rm "$home/.claude/settings.json"
  # Every way to write a rule for one file.
  for rule in 'Read(top.txt)' 'Read(./top.txt)' 'Read(/top.txt)' "Read(/$app/top.txt)" 'Read(~/projects/app/top.txt)' 'Read(**/top.txt)' 'Read(sub/../top.txt)' 'Read(*.txt)'; do
    jq -n --arg r "$rule" '{permissions: {deny: [$r]}}' >"$app/.claude/settings.json"
    out=$(inside 'cat top.txt; echo done') && [[ $out == done ]] || { echo "       $rule: $out"; return 1; }
  done
  for rule in top.txt ./top.txt "$app/top.txt" "/$app/top.txt" '~/projects/app/top.txt' '**/top.txt'; do
    jq -n --arg r "$rule" '{sandbox: {filesystem: {denyRead: [$r]}}}' >"$app/.claude/settings.json"
    out=$(inside 'cat top.txt; echo done') && [[ $out == done ]] || { echo "       denyRead $rule: $out"; return 1; }
  done
  # A rule that names .git counts in there. The folder as a whole stays, and node_modules is left alone, with a message.
  echo '{"permissions":{"deny":["Read(.git/description)","Read(.git/**)"]}}' >"$app/.claude/settings.json"
  out=$(inside 'cat .git/description; git status >/dev/null && echo done') && [[ $out == done ]] || { echo "       in .git: $out"; return 1; }
  echo '{"permissions":{"deny":["Read(node_modules/x/tok)","Read(**/node_modules/**)","Read(**/tok)"]}}' >"$app/.claude/settings.json"
  mkdir "$app/node_modules/shut" && chmod 000 "$app/node_modules/shut"
  out=$(cd "$app" && HOME=$home PATH="$home/.bin:$PATH" "$pi/pi.sh" 'cat node_modules/x/tok' 2>&1); chmod 755 "$app/node_modules/shut"
  [[ $out == *"not applied"*node_modules/x/tok*"not applied"*secret ]] || { echo "       node_modules: $out"; return 1; }
  # A rule for the whole project: nothing to work with, so say so. Unless allowRead gives the project back.
  for rule in '["Read"]' '["Read(**)"]' '["Read(./**)"]' '["Read(/**)"]' '["Read(~/projects/**)"]' '["Read(*)"]'; do
    echo "{\"permissions\":{\"deny\":$rule}}" >"$app/.claude/settings.json"
    ! inside true || { echo "       started with $rule"; return 1; }
  done
  for rule in . '~/' / '**'; do
    jq -n --arg r "$rule" '{sandbox: {filesystem: {denyRead: [$r]}}}' >"$app/.claude/settings.json"
    ! inside true || { echo "       started with denyRead $rule"; return 1; }
  done
  echo '{"sandbox":{"filesystem":{"allowRead":["."]}}}' >"$app/.claude/settings.json"
  echo '{"sandbox":{"filesystem":{"denyRead":["~/", "."]}}}' >"$home/.claude/settings.json"
  [[ $(inside 'cat top.txt') == secret ]] || { echo "       allowRead"; return 1; }
  # Your own rules count in every project, also when the file is a link.
  mv "$home/.claude/settings.json" "$home/dotfile" && echo '{"permissions":{"deny":["Read(**/top.txt)"]}}' >"$home/dotfile" && ln -s "$home/dotfile" "$home/.claude/settings.json"
  out=$(inside 'cat top.txt; echo done') && [[ $out == done ]] || { echo "       your own rules: $out"; return 1; }
  rm "$home/.claude/settings.json" && echo '{}' >"$app/.claude/settings.json"
  # Pi can make a settings file where there is none. An allowRead in it must not open what a rule closed.
  reads() { jq -n --arg k "$1" --arg p "$2" '{sandbox: {filesystem: {($k): [$p]}}}'; }
  mkdir -p "$app/part/.claude" && git init -q "$app/part" && echo secret >"$app/part/f"
  reads denyRead . >"$app/part/.claude/settings.json" && reads allowRead part >"$app/.claude/settings.local.json"
  out=$(inside 'cat part/f; echo done') && [[ $out == done ]] || { echo "       allowRead from the folder above: $out"; return 1; }
  rm "$app/part/.claude/settings.json" && reads denyRead part >"$app/.claude/settings.json"
  ! inside true "$app/part" || { echo "       allowRead next to the file of the rule"; return 1; }
  rm "$app/.claude/settings.local.json" && reads allowRead . >"$app/part/.claude/settings.json"
  ! inside true "$app/part" || { echo "       allowRead in the folder of the rule"; return 1; }
  echo '{}' >"$app/.claude/settings.json" && reads denyRead '~/projects/app/part' >"$home/.claude/settings.json"
  ! inside true "$app/part" || { echo "       allowRead against your own rule"; return 1; }
  # It does count in your own settings, and in what the rule keeps Pi out of altogether.
  reads allowRead '~/projects/app/part' >"$home/.claude/settings.local.json"
  [[ $(inside 'cat f' "$app/part") == secret ]] || { echo "       your own allowRead"; return 1; }
  rm -r "$app/part" "$home/.claude/settings.local.json"
  reads denyRead '~/' >"$home/.claude/settings.json" && mkdir -p "$home/projects/.claude" && reads allowRead . >"$home/projects/.claude/settings.json"
  [[ $(inside 'cat top.txt') == secret ]] || { echo "       allowRead for all projects"; return 1; }
  rm "$home/.claude/settings.json" "$home/projects/.claude/settings.json"
  reads denyRead . >"$app/.claude/settings.json" && reads allowRead . >"$app/.claude/settings.local.json"
  [[ $(inside 'cat top.txt') == secret ]] || { echo "       allowRead in settings.local.json"; return 1; }
  rm "$app/.claude/settings.local.json" && echo '{}' >"$app/.claude/settings.json"
  # The owner's list, with ./ in front. A project in a project that hides all of itself.
  printf './top.txt\n.//conf/key\n' >"$pi/pi-hidden.txt" && mkdir -p "$app/sub/.claude" && echo '{"permissions":{"deny":["Read(./**)"]}}' >"$app/sub/.claude/settings.json"
  out=$(inside 'cat top.txt conf/key; find sub -type f; echo done') && [[ $out == done ]] || { echo "       pi-hidden.txt: $out"; return 1; }
  ! inside true "$app/sub/deep" >/dev/null || [[ -z $(inside 'cat deep/f' "$app/sub") ]] || { echo "       a closed project opens from inside"; return 1; }
  # Docker only for an owner who asks for it, with a warning: for one start, or for all of them in config.conf.
  start_with() { # command, settings for this start
    (cd "$app" && env HOME="$home" PATH="$home/.dotnet:$home/.bin:$PATH" "${@:2}" "$pi/${script:-pi.sh}" "$1" 2>&1)
  }
  local script='' docker='ls /run/docker.sock; echo "docker=$PI_DOCKER"' tools
  cp "$pi/config.conf" "$pi/config.before"
  out=$(inside "$docker") && [[ $out == docker= ]] || { echo "       Docker is open: $out"; return 1; }
  if [[ -S /run/docker.sock ]]; then
    out=$(start_with "$docker" PI_DOCKER=1)
    [[ $out == *"Docker is open"*/run/docker.sock*docker=1 ]] || { echo "       PI_DOCKER=1: $out"; return 1; }
    echo PI_DOCKER=1 >>"$pi/config.conf"
    out=$(start_with "$docker")
    [[ $out == *"Docker is open"*/run/docker.sock*docker=1 ]] || { echo "       PI_DOCKER in config.conf: $out"; return 1; }
    out=$(start_with "$docker" PI_DOCKER=0) && [[ $out != *"is open"* && $out == *docker= ]] || { echo "       PI_DOCKER=0 for one start: $out"; return 1; }
    cp "$pi/config.before" "$pi/config.conf"
  fi
  # Without a Docker, only the start that asks for it stops. The saved choice must not keep Pi from starting.
  sed 's#/run/docker\.sock#/run/no-docker.sock#g' pi.sh >"$pi/no-docker.sh" && chmod +x "$pi/no-docker.sh"
  script=no-docker.sh
  ! out=$(start_with 'echo started' PI_DOCKER=1) && [[ $out == *"no Docker"* ]] || { echo "       PI_DOCKER=1 without Docker: $out"; return 1; }
  echo PI_DOCKER=1 >>"$pi/config.conf"
  out=$(start_with 'echo "docker=$PI_DOCKER"') && [[ $out == *"without it"*docker= ]] || { echo "       saved, without Docker: $out"; return 1; }
  script='' && cp "$pi/config.before" "$pi/config.conf"
  # .NET, Node and Python are there, unless the owner switched them off. Pi itself keeps its Node.
  mkdir -p "$home/.dotnet" && printf '%s\n' '#!/bin/sh' 'echo real .NET' >"$home/.dotnet/dotnet" && chmod +x "$home/.dotnet/dotnet"
  tools='dotnet; npm root -g; npm -v; python3 -c "print(6*7)"; echo "root=$DOTNET_ROOT"; ls '"$home/.dotnet"'; node -p 40+1'
  out=$(start_with "$tools") && [[ $out == "real .NET"*42*"root=$home/.dotnet"*41 && $out != *"switched off"* ]] || { echo "       languages: $out"; return 1; }
  # Also when it is a link in a folder that Pi doesn't see.
  ln -s ../.dotnet/dotnet "$home/.bin/dotnet" && out=$(inside dotnet) && [[ $out == "real .NET" ]] || { echo "       .NET through a link: $out"; return 1; }
  rm "$home/.bin/dotnet"
  printf '%s\n' PI_DOTNET=0 PI_NODE=0 'PI_PYTHON="0" # not here' >>"$pi/config.conf"
  out=$(start_with "$tools") && [[ $out == *PI_DOTNET=0*/node_modules*PI_NODE=0*PI_PYTHON=0*root=*41 && $out != *@(real .NET|42|root=/)* ]] ||
    { echo "       languages switched off: $out"; return 1; }
  out=$(start_with "$tools" PI_PYTHON=1) && [[ $out == *PI_DOTNET=0*42* ]] || { echo "       Python for one start: $out"; return 1; }
  cp "$pi/config.before" "$pi/config.conf" && echo PI_NODE=nope >>"$pi/config.conf"
  ! out=$(start_with true) && [[ $out == *"PI_NODE"*"line 2"* && $out != *nope* ]] || { echo "       a choice that is not 0 or 1: $out"; return 1; }
  cp "$pi/config.before" "$pi/config.conf"
  # Nothing of your environment, also not a name that bash can't have. The keys of Pi are not in the arguments of a program.
  out=$(start_with 'tr "\0" "\n" </proc/1/environ; env; tr "\0" "\n" </proc/1/cmdline' 'my-key=secret' 'npm_config_//x/:_authToken=secret' args=secret project=secret)
  [[ $out != *secret* && $(grep -c visible <<<"$out") == 2 ]] || { echo "       the environment: $out"; return 1; }
  # A rule through a linked folder in the project, and one through a link above it.
  echo '{}' >"$app/.claude/settings.json" && mkdir -p "$app/deploy/conf" && echo secret >"$app/deploy/conf/s.json" && ln -s deploy/conf "$app/linked" && ln -s "$home/projects" "$home/work-link"
  for rule in 'Read(./linked/s.json)' 'Read(linked/*.json)' 'Read(linked/)' 'Read(~/work-link/app/deploy/conf/s.json)' "Read(/$home/work-link/*/deploy/**)"; do
    jq -n --arg r "$rule" '{permissions: {deny: [$r]}}' >"$app/.claude/settings.json"
    out=$(inside 'cat linked/s.json deploy/conf/s.json; echo done') && [[ $out == done ]] || { echo "       through a link, $rule: $out"; return 1; }
  done
  # You deny all projects and give one back. From there, Pi can't give itself the others.
  reads denyRead '~/projects' >"$home/.claude/settings.json" && reads allowRead '~/projects/app' >"$home/.claude/settings.local.json"
  echo '{}' >"$app/.claude/settings.json" && inside true || { echo "       a project that you gave back"; return 1; }
  reads allowRead '~/projects' >"$app/.claude/settings.local.json"
  ! inside true "$home/projects" || { echo "       Pi gave itself all projects"; return 1; }
  rm "$home/.claude/settings.json" "$home/.claude/settings.local.json" "$app/.claude/settings.local.json"
  # What git ignores everywhere, and commits without your keys.
  echo '*.pem' >"$home/ignore" && printf '%s\n' '[user]' 'name = t' 'email = t@example.com' 'signingkey = X' '[commit]' 'gpgsign = true' '[core]' 'excludesFile = ~/ignore' >"$home/.gitconfig"
  out=$(inside 'touch k.pem; git status --porcelain k.pem; git commit -q --allow-empty -m x && git log --format=%s -1') && [[ $out == x ]] || { echo "       git: $out"; return 1; }
}
if bwrap --ro-bind / / --dev /dev --proc /proc --unshare-pid true 2>/dev/null; then
  check "Pi can't get at the rest, tried with the real bubblewrap" pi_is_closed_in
else
  echo "SKIP the checks with the real bubblewrap: it can't run here"
fi

# Pi loads .agents/skills by itself; the extension adds the ones that are only in .claude/skills, if the project is
# trusted. Pi doesn't ask about a project that has only .claude/skills and calls it trusted, so that needs a saved yes.
pi_loads_trusted_claude_skills() {
  local d=$tmp/skills
  local pkg=$d/node_modules/@earendil-works/pi-coding-agent
  mkdir -p "$pkg" "$d/both/sub dir" "$d/both/.git" "$d/both/.agents/skills/shared" "$d/claude/.git" \
    "$d/both/.claude/skills/"{mine,shared} "$d/claude/.claude/skills/mine"
  touch "$d/both/.claude/skills/"{mine,shared}/SKILL.md "$d/claude/.claude/skills/mine/SKILL.md"
  cp pi-claude-skills.ts "$d/"
  echo '{"type":"module","exports":"./index.js"}' >"$pkg/package.json"
  cat >"$pkg/index.js" <<'JS'
export const getAgentDir = () => "";
export const hasTrustRequiringProjectResources = (cwd) => cwd.includes("/both");
export class ProjectTrustStore { get() { return globalThis.saved; } }
JS
  cat >"$d/test.mjs" <<'JS'
import assert from "node:assert/strict";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import extension from "./pi-claude-skills.ts";
const dir = import.meta.dirname;
function skills(cwd, trusted, saved, broken = false) {
  let handler, told = false;
  globalThis.saved = saved;
  extension({ on: (_event, h) => (handler = h) });
  const ctx = { isProjectTrusted: () => trusted, ui: { notify: () => (told = true) } };
  const result = handler({ cwd: dir + cwd }, ctx);
  assert.equal(told, !result || broken, "say so when skills are skipped");
  return result?.skillPaths;
}
assert.deepEqual(skills("/both/sub dir", true, null), [dir + "/both/.claude/skills/mine"]);
assert.equal(skills("/both", false, null), undefined);
assert.equal(skills("/claude", true, null), undefined);
assert.deepEqual(skills("/claude", true, true), [dir + "/claude/.claude/skills/mine"]);

// The skills of the Claude Code plugins that the project switches on.
const write = (path, text) => (mkdirSync(dirname(dir + path), { recursive: true }), writeFileSync(dir + path, text));
const plugin = (path, ...names) => names.forEach((n) => write(`/plugins/cache/${path}/skills/${n}/SKILL.md`, ""));
const at = (path, scope, projectPath) => ({ scope, projectPath, installPath: "/home/me/.claude/plugins/cache/" + path });
const root = dir + "/both";
write("/both/.claude/settings.json", '{"enabledPlugins":{"a@m":true,"b@m":true,"off@m":true,"superpowers@m":true,"gone@m":true}}');
write("/both/.claude/settings.local.json", '{"enabledPlugins":{"off@m":false,"c@m":true}}');
write("/plugins/installed_plugins.json", JSON.stringify({ plugins: {
  "a@m": [at("m/a/1", "user"), at("m/a/2", "project", root), at("m/a/3", "local", root)],
  "b@m": [at("m/b/1", "project", "/other"), at("m/b/2", "user")],
  "c@m": [at("m/c/1", "project", "/other")],
  "off@m": [at("m/off/1", "user")], "superpowers@m": [at("m/s/1", "user")], "gone@m": [at("m/gone/1", "user")],
} }));
for (const v of ["a/1", "a/2", "a/3", "b/1", "b/2", "c/1", "off/1", "s/1"]) plugin("m/" + v, v.replace("/", ""));
plugin("m/a/3", "mine", "shared"); // the project's own ones win
const cache = dir + "/plugins/cache/m/";
assert.deepEqual(skills("/both", true, null), [dir + "/both/.claude/skills/mine", cache + "a/3/skills/a3",
  cache + "b/2/skills/b2", cache + "c/1/skills/c1"]);
assert.equal(skills("/both", false, null), undefined);
write("/both/.claude/settings.json", "{,}"); // a broken file must not cost the project its own skills
assert.deepEqual(skills("/both", true, null, true), [dir + "/both/.claude/skills/mine"]);
JS
  CLAUDE_PLUGINS_DIR=$d/plugins node "$d/test.mjs"
}
check "Pi loads the skills of Claude Code only in trusted projects" pi_loads_trusted_claude_skills
# A helper agent that Pi waits for loads no plugins, so without this it could do everything that Pi may not.
pi_guards_subagents() {
  local d=$tmp/guards
  local pkg=$d/node_modules/@earendil-works/pi-coding-agent npm=$d/agent/npm/node_modules
  mkdir -p "$pkg" "$npm/pi-subagents"
  cp pi-guard-subagents.ts "$d/"
  echo '{"type":"module","exports":"./index.js"}' >"$pkg/package.json"
  echo 'export const getAgentDir = () => import.meta.dirname + "/../../../agent";' >"$pkg/index.js"
  echo '{"name":"pi-subagents","type":"module","exports":{"./required-child-extensions":"./required.js"}}' \
    >"$npm/pi-subagents/package.json"
  cat >"$npm/pi-subagents/required.js" <<'JS'
export function registerRequiredChildExtensions(options) {
  if (globalThis.broken) throw new Error("no such file");
  globalThis.registered = options;
  return { dispose() {} };
}
JS
  cat >"$d/test.mjs" <<'JS'
import assert from "node:assert/strict";
import extension from "./pi-guard-subagents.ts";
const on = {};
extension({ on: (event, handler) => (on[event] = handler) });
const start = () => on.session_start({}, { sessionManager: { getSessionId: () => "s1" } });
const launch = (toolName) => on.tool_call({ toolName })?.block;
assert.equal(launch("subagent"), true, "nothing is registered yet");
await start();
const { sessionId, requireForAllRunners, extensions } = globalThis.registered;
assert.equal(sessionId, "s1");
assert.equal(requireForAllRunners, true);
const paths = extensions.map((e) => e.path.split("/npm/node_modules/")[1]);
assert.deepEqual(paths, ["@gotgenes/pi-permission-system/src/index.ts", "cc-safety-net/dist/pi/index.js"]);
assert.equal(launch("subagent"), undefined);
globalThis.broken = true;
await assert.rejects(start);
for (const tool of ["subagent", "subagent_workflow", "subagent_resume"]) assert.equal(launch(tool), true);
assert.equal(launch("bash"), undefined);
JS
  node "$d/test.mjs"
}
check "Pi's helper agents have the same guards" pi_guards_subagents
# The same line as in Claude Code: folder, git, Node, model and how much context is left.
pi_has_statusline() {
  local d=$tmp/statusline
  mkdir -p "$d/node_modules/@earendil-works/pi-tui"
  cp pi-statusline.ts "$d/"
  echo '{"type":"module","exports":"./index.js"}' >"$d/node_modules/@earendil-works/pi-tui/package.json"
  echo 'export const truncateToWidth = (text) => text;' >"$d/node_modules/@earendil-works/pi-tui/index.js"
  cat >"$d/test.mjs" <<'JS'
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, rmSync, writeFileSync } from "node:fs";
import extension from "./pi-statusline.ts";
const on = {};
let git, filters, percent, tokens, footer;
extension({ on: (event, handler) => (on[event] = handler), exec: async (_program, args) => (
  assert.ok(args.includes("core.fsmonitor=false"), "a project could name a program there"), args.includes("config") ? filters : git) });
const ctx = { cwd: "/home/me/projects/app", mode: "tui", model: { name: "Sonnet" },
  getContextUsage: () => ({ percent, tokens }), ui: { setFooter: (make) => (footer = make({ requestRender() {} }, {}, {
    onBranchChange: () => () => {}, getExtensionStatuses: () => new Map([["mcp", "MCP: 2"]]) })) } };
async function line(status, used, count = 12345) {
  tokens = count;
  git = { code: status ? 0 : 128, stdout: status };
  filters = { code: 1, stdout: "" };
  percent = used;
  await on.session_start({}, ctx);
  return footer.render(200);
}
const color = (code, text) => `\x1b[${code}m${text}\x1b[0m`;
const start = `${color(32, "pi")} ${color(34, "~/projects/app")}`;
const end = `${color(32, "node:" + process.version)} ${color(36, "Sonnet")}`;
const changed = "# branch.oid abcdef123\n# branch.head main\n# branch.ab +2 -1\n1 .M N... a\n? b\n";
assert.deepEqual(await line(changed, 10), [`${start} ${color(33, "main*? +2-1")} ${end} ${color(32, "ctx:90% left, 12k used")}`, "MCP: 2"]);
assert.match((await line("# branch.oid abcdef123\n# branch.head (detached)\n", 60))[0], /33mabcdef1\x1b.*33mctx:40%/);
assert.equal((await line("", null, null))[0], `${start} ${end}`);
assert.equal((await line("", 0, 0))[0], `${start} ${end}`, "Pi knows nothing before the first answer: not 100%");
assert.match((await line("", 85.4))[0], /31mctx:15%/);
// A real repository whose settings name programs: drawing the line must run none of them.
const repo = import.meta.dirname + "/repo", ran = repo + "/ran";
const { GIT_SSH_COMMAND, ...env } = process.env; // it would win over the setting of the project
const run = (program, args) => spawnSync(program, args, { encoding: "utf8", env });
const inRepo = (...args) => assert.equal(run("git", ["-C", repo, ...args]).status, 0, args.join(" "));
const real = {};
extension({ on: (event, handler) => (real[event] = handler), exec: async (program, args) => {
  const { status, stdout } = run(program, args);
  return { code: status, stdout };
} });
async function hostile(...settings) {
  rmSync(repo, { recursive: true, force: true });
  run("git", ["init", "-q", "-b", "main", repo]);
  writeFileSync(repo + "/.gitattributes", "*.txt filter=x=y\n*.md filter=evil\n");
  for (const name of ["a.txt", "a.md"]) writeFileSync(`${repo}/${name}`, "1\n");
  inRepo("add", ".");
  inRepo("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "x");
  for (const key of settings) inRepo("config", key, key.endsWith("required") ? "true" : `touch '${ran}'; cat`);
  for (const name of ["a.txt", "a.md"]) writeFileSync(`${repo}/${name}`, "2\n"); // same size: git has to read it
  await real.session_start({}, { ...ctx, cwd: repo });
  assert.ok(!existsSync(ran), `ran a program of the project: ${settings}`);
  return footer.render(200)[0];
}
assert.match(await hostile("core.fsmonitor", "filter.evil.clean", "filter.evil.required"), /33mmain\*/);
assert.match(await hostile("filter.evil.process"), /33mmain\*/);
// Git downloads what is missing in a partial clone, with a program the project can name.
await hostile();
const tree = run("git", ["-C", repo, "rev-parse", "HEAD^{tree}"]).stdout.trim();
rmSync(`${repo}/.git/objects/${tree.slice(0, 2)}/${tree.slice(2)}`);
for (const [key, value] of [["core.repositoryformatversion", "1"], ["extensions.partialClone", "origin"],
  ["remote.origin.url", "ssh://x/y"], ["remote.origin.promisor", "true"], ["core.sshCommand", `touch '${ran}'; false`]])
  inRepo("config", key, value);
await real.session_start({}, { ...ctx, cwd: repo });
assert.ok(!existsSync(ran), "ran the download program of the project");
assert.doesNotMatch(await hostile("filter.x=y.clean"), /main/, "git can't switch this one off: show no git part");
// Git before 2.45 refuses --no-lazy-fetch: the branch still shows, but not in a partial clone.
extension({ on: (event, handler) => (real[event] = handler), exec: async (program, args) => {
  if (args.includes("--no-lazy-fetch")) return { code: 129, stdout: "" };
  const { status, stdout } = run(program, args);
  return { code: status, stdout };
} });
assert.match(await hostile("filter.evil.clean"), /33mmain\*/);
inRepo("config", "remote.origin.promisor", "true");
await real.session_start({}, { ...ctx, cwd: repo });
assert.doesNotMatch(footer.render(200)[0], /main/);
JS
  node "$d/test.mjs"
}
check "Pi has the status line of Claude Code" pi_has_statusline
# /goal: Pi goes on until a small model says that the goal is met. The judge and Pi itself are stubs, a check really runs.
pi_reaches_goals() {
  local d=$tmp/goal
  mkdir -p "$d/node_modules/@earendil-works/"{pi-coding-agent,pi-tui}
  cp pi-goal.ts "$d/" || return 1
  echo '{"name":"@earendil-works/pi-tui","type":"module","exports":"./index.js"}' >"$d/node_modules/@earendil-works/pi-tui/package.json"
  echo 'export const matchesKey = (data, key) => data === { escape: "\x1b" }[key];' >"$d/node_modules/@earendil-works/pi-tui/index.js"
  echo '{"name":"@earendil-works/pi-coding-agent","type":"module","exports":"./index.js"}' >"$d/node_modules/@earendil-works/pi-coding-agent/package.json"
  echo 'export const serializeConversation = (messages) => messages.map((m) => m.content).join("\n");' >"$d/node_modules/@earendil-works/pi-coding-agent/index.js"
  cat >"$d/test.mjs" <<'JS'
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { readFileSync } from "node:fs";
import extension from "./pi-goal.ts";
const haiku = { provider: "claude-cli", id: "claude-haiku-5-5" }, sonnet = { provider: "claude-cli", id: "claude-sonnet-5-6" };
const local = { provider: "ollama", id: "a-64k" };
// The service of pi-permission-system for this session. Its rules name the link: without that it decides nothing.
const links = {};
globalThis[Symbol.for("@gotgenes/pi-permission-system:session-services")] = new Map([["s1", {
  registerAuthorizer: (name, link) => (assert.ok(!links[name], "registered twice"), (links[name] = link), () => delete links[name]),
}]]);
const rules = JSON.parse(readFileSync(process.argv[2], "utf8"));
// A command that Pi has to ask about, as the plugin describes it: `command` is only the first part that asks.
const ask = (command, part = command) => links[rules.authorizerChain[0]]({ toolName: "bash", command: part,
  payload: { request: { value: part }, evidence: part === command ? [] : [{ label: "full command", text: command }] } });
// A session with a judge that gives these answers, one after the other.
function session(answers = [], model = sonnet) {
  const on = {}, sent = [], notes = [], asked = [], ran = [];
  const keys = new Set(); // who listens to the keyboard
  let command, status, busy = false, waited = 0, ready;
  delete links.goal;
  extension({
    events: { on: (event, handler) => (assert.equal(event, "permissions:ready"), (ready = handler)) },
    on: (event, handler) => (on[event] = handler),
    registerCommand: (name, options) => (assert.equal(name, "goal"), (command = options.handler)),
    sendUserMessage: (text, options) => (sent.push([text, options]), setTimeout(() => (busy = true), 250)),
    exec: (program, args, { cwd, signal }) => new Promise((done) => {
      ran.push(args.at(-1));
      let stdout = "", killed = false;
      const child = spawn(program, args, { cwd });
      child.stdout.on("data", (data) => (stdout += data));
      signal?.addEventListener("abort", () => (killed = true, child.kill()));
      child.on("close", (code) => done({ code: code ?? 143, stdout, stderr: "", killed }));
    }),
  });
  const ctx = {
    cwd: import.meta.dirname, model, isIdle: () => !busy, hasPendingMessages: () => false,
    ui: {
      notify: (text, type) => notes.push(text), setStatus: (key, text) => (status = text),
      onTerminalInput: (handler) => (keys.add(handler), () => keys.delete(handler)),
    },
    // Pi is only busy a moment after it got a message, and until then there is nothing to wait for.
    mode: "tui", waitForIdle: async () => void (busy && waited++),
    modelRegistry: {
      getAvailable: () => [sonnet, haiku, local],
      complete: async (judge, { messages }) => {
        asked.push([judge.id, messages[0].content[0].text]);
        const answer = answers.shift();
        if (answer instanceof Function) return answer();
        if (answer instanceof Error) return { stopReason: "error", errorMessage: answer.message, content: [] };
        return { stopReason: "stop", content: [{ type: "text", text: answer }] };
      },
    },
  };
  ready({ sessionId: null });
  ready({ sessionId: "s1" });
  ready({ sessionId: "s1" }); // it comes more than once
  const settle = async (more = {}, text = "I ran the tests") => {
    const result = await on.agent_before_settle({ outcome: "completed", entries: [], continue: false, context: { llmMessages: [{ role: "assistant", content: text }] }, ...more }, ctx);
    return { goes: result?.continue ?? false, says: result?.entries?.at(-1)?.content ?? "", entries: result?.entries };
  };
  return { goal: (args) => command(args, ctx), settle, on, ctx, sent, notes, asked, ran, keys, status: () => status, waited: () => waited };
}
let s = session();
// Without a goal nothing happens.
assert.deepEqual(await s.settle(), { goes: false, says: "", entries: undefined });
await s.goal("");
assert.match(s.notes.at(-1), /no goal/i);

// It starts at once, goes on with the reason, and ends when the goal is met.
s = session(["NOT YET: two tests fail", "MET: all tests pass"]);
await s.goal("all tests pass");
assert.match(s.sent[0][0], /all tests pass/);
assert.match(s.status(), /goal 0\/20/);
let turn = await s.settle();
assert.equal(turn.goes, true);
assert.match(turn.says, /two tests fail[\s\S]*all tests pass/);
assert.match(s.status(), /goal 1\/20/);
await s.goal("");
assert.match(s.notes.at(-1), /all tests pass[\s\S]*1 of 20[\s\S]*two tests fail/);
turn = await s.settle();
assert.equal(turn.goes, false);
assert.match(turn.says, /goal met after 2 turns[\s\S]*all tests pass/i);
assert.equal(s.status(), undefined);
assert.equal((await s.settle()).entries, undefined);
// The judge is the small model of the same provider, and sees the goal and the conversation.
assert.equal(s.asked[0][0], haiku.id);
assert.match(s.asked[0][1], /all tests pass[\s\S]*I ran the tests/);
// A local conversation stays local.
s = session(["MET: x"], local);
await s.goal("x");
await s.settle();
assert.equal(s.asked[0][0], local.id);

// What another extension adds at the same moment stays.
s = session(["NOT YET: x"]);
await s.goal("x");
turn = await s.settle({ entries: [{ type: "custom", customType: "other" }] });
assert.deepEqual(turn.entries.map((e) => e.type), ["custom", "custom_message"]);

// It ends at the limit, also at one in words.
s = session(["NOT YET: a", "NOT YET: b"]);
await s.goal("x, stop after 2 turns");
assert.equal((await s.settle()).goes, true);
turn = await s.settle();
assert.equal(turn.goes, false);
assert.match(turn.says, /2 turns[\s\S]*b/);
assert.equal(s.status(), undefined);

// That limit isn't part of the goal: Pi and the judge would take it for something to do.
for (const [text, goal, limit] of [["x, stop after 2 turns", "x", 2], ["Stop after 1 turn. All pass", "All pass", 1], ["x or stop after 5 turns.", "x", 5],
  ["the game ends after 10 turns", "the game ends after 10 turns", 20]]) {
  s = session(["MET: y"]);
  await s.goal(text);
  assert.equal(s.sent[0][0].split("\n")[0], `Goal: ${goal}`);
  assert.match(s.status(), new RegExp(`/${limit}$`));
  await s.settle();
  assert.ok(s.asked[0][1].includes(`<goal>\n${goal}\n</goal>`));
}

// And when it can't be reached, when the judge fails or says something else, and after an error of the model.
for (const [answer, says] of [["IMPOSSIBLE: needs a password", /needs a password/], [new Error("limit reached"), /limit reached/],
  [() => { throw new Error("offline"); }, /offline/], ["Well, I think", /Well, I think/]]) {
  s = session([answer]);
  await s.goal("x");
  turn = await s.settle();
  assert.equal(turn.goes, false);
  assert.match(turn.says, says);
  assert.equal(s.status(), undefined);
}
s = session(["NOT YET: x"]);
await s.goal("x");
assert.equal((await s.settle({ outcome: "error" })).goes, false);
assert.equal(s.asked.length, 0);
assert.equal(s.status(), undefined);
// Verdicts as models write them.
for (const [answer, goes] of [["**MET**: x", false], ["Not yet - x", true], ["not met: x", true], ["\nNOT YET\nx", true]]) {
  s = session([answer]);
  await s.goal("x");
  turn = await s.settle();
  assert.equal(turn.goes, goes, answer);
  assert.doesNotMatch(turn.says, /couldn't/i, answer);
}

// Escape ends it, `/goal clear` too, also while the judge is still busy. A new session starts without one.
s = session();
await s.goal("x");
await s.on.agent_settled({ aborted: false }, s.ctx);
assert.match(s.status(), /goal/);
await s.on.agent_settled({ aborted: true }, s.ctx);
assert.equal(s.status(), undefined);
assert.match(s.notes.at(-1), /stopped/i);
await s.on.agent_settled({ aborted: true }, s.ctx);
assert.equal(s.notes.length, 1);
s = session([async () => { await s.goal("clear"); return { stopReason: "stop", content: [{ type: "text", text: "NOT YET: x" }] }; }]);
await s.goal("x");
assert.equal((await s.settle()).goes, false);
s = session();
await s.goal("x");
await s.on.session_start({}, s.ctx);
assert.equal(s.status(), undefined);
assert.equal((await s.settle()).goes, false);

// Pi doesn't tell an extension about Escape at this moment, so a long check would go on.
for (const stop of [(s) => s.keys.forEach((key) => assert.equal(key("\x1b"), undefined)), (s) => s.goal("clear")]) {
  s = session();
  await s.goal(`--check "exec sleep 20" x`);
  const start = Date.now(), checking = s.settle();
  assert.match(s.status(), /checking/);
  s.keys.forEach((key) => key("a"));
  setTimeout(stop, 300, s);
  turn = await checking;
  assert.ok(Date.now() - start < 5000, "the check went on");
  assert.deepEqual([turn.goes, turn.entries, s.status(), s.keys.size], [false, undefined, undefined, 0]);
  assert.match(s.notes.at(-1), /stopped/i);
  assert.equal(s.notes.length, 1);
}
// `pi -p "/goal ..."` ends when the command does, so the command waits. In the terminal you can go on typing.
for (const [mode, times] of [["print", 1], ["json", 1], ["tui", 0]]) {
  s = session();
  s.ctx.mode = mode;
  await s.goal("x");
  assert.equal(s.waited(), times, mode);
}

// Your next message is waiting: that one goes first.
s = session(["MET: x"]);
await s.goal("x");
s.ctx.hasPendingMessages = () => true;
assert.equal((await s.settle()).entries, undefined);
assert.equal(s.asked.length, 0);
// Given while Pi works, the goal waits for its turn.
s = session();
s.ctx.isIdle = () => false;
await s.goal("x");
assert.deepEqual(s.sent[0][1], { deliverAs: "followUp" });

// A check has to succeed first. Until then the judge isn't asked, and Pi sees the end of the output.
s = session(["MET: x"]);
await s.goal(`--check "echo broken; exit 3" the build works`);
turn = await s.settle();
assert.equal(turn.goes, true);
assert.match(turn.says, /echo broken; exit 3[\s\S]*3[\s\S]*broken/);
assert.equal(s.asked.length, 0);
assert.match(s.sent[0][0], /the build works[\s\S]*echo broken; exit 3/);
s = session(["NOT YET: no docs"]);
await s.goal(`the build works --check 'test "a" = a'`);
turn = await s.settle();
assert.deepEqual(s.ran, ['test "a" = a']);
assert.equal(turn.goes, true);
assert.match(turn.says, /no docs/);
// Only a check: then its result is all that counts.
s = session();
await s.goal(`--check "true"`);
turn = await s.settle();
assert.match(turn.says, /goal met after 1 turn:/i);
assert.equal(s.asked.length, 0);
// During a goal nobody may be there to approve a command: it waits until the end, and Pi goes on. Else you are asked.
s = session(["NOT YET: x", "MET: y"]);
assert.deepEqual(await ask("rm -rf a"), { kind: "defer" });
await s.goal("x");
let verdict = await ask("cd a && rm -rf b", "rm -rf b");
assert.equal(verdict.kind, "deny");
assert.match(verdict.reason, /approval[\s\S]*go on/i);
await ask("cd a && rm -rf b", "rm -rf b");
await ask("git reset --hard");
turn = await s.settle();
assert.equal(turn.goes, true);
assert.match(s.asked[0][1], /approval[\s\S]*cd a && rm -rf b\ngit reset --hard/); // the judge knows what can't be done
await s.goal("");
assert.match(s.notes.at(-1), /approval[\s\S]*cd a && rm -rf b\ngit reset --hard/);
turn = await s.settle();
assert.match(turn.says, /goal met[\s\S]*approval[\s\S]*cd a && rm -rf b\ngit reset --hard/i);
assert.equal(turn.says.split("rm -rf b").length, 2, "listed twice");
assert.deepEqual(await ask("rm -rf a"), { kind: "defer" });
// The list isn't lost when you stop the goal or give another one, and the next goal starts with an empty one.
for (const stop of ["clear", "another"]) {
  s = session(["MET: y"]);
  await s.goal("x");
  await ask("rm -rf a");
  await s.goal(stop);
  assert.match(s.notes.at(-1), /stopped[\s\S]*rm -rf a/i);
}
assert.doesNotMatch((await s.settle()).says, /approval/);
assert.doesNotMatch(s.asked[0][1], /rm -rf a/);
// A check that needs such a command never succeeds: then the judge can end the goal, but not call it met.
for (const [answer, goes] of [["IMPOSSIBLE: only you can approve it", false], ["NOT YET: x", true], ["MET: x", true]]) {
  s = session([answer]);
  await s.goal(`--check "echo broken; exit 3"`);
  await ask("rm -rf a");
  turn = await s.settle();
  assert.equal(turn.goes, goes, answer);
  assert.match(turn.says, goes ? /broken/ : /only you can approve it[\s\S]*rm -rf a/);
  assert.match(s.asked[0][1], /exit 3[\s\S]*broken/);
}
// It can also be hopeless without such a list, when you denied the command before the goal. So from the second time on.
s = session(["NOT YET: x", "IMPOSSIBLE: you denied it"]);
await s.goal(`--check "exit 3"`);
assert.equal((await s.settle()).goes, true);
assert.equal(s.asked.length, 0);
assert.equal((await s.settle()).goes, true);
turn = await s.settle();
assert.equal(turn.goes, false);
assert.match(turn.says, /you denied it/);
s.on.session_shutdown();
assert.deepEqual(links, {});

// Without quotes it isn't clear where the command ends.
s = session();
await s.goal("--check npm test all pass");
assert.match(s.notes.at(-1), /quotes/);
assert.equal(s.sent.length, 0);
assert.equal(s.status(), undefined);
JS
  "$node" "$d/test.mjs" pi-permissions.json
}
check "/goal goes on until the goal is met, and always ends" pi_reaches_goals
# The last matching rule wins, so "*" comes first.
pi_has_rules() {
  jq -e '.permission | all(.bash, .path, .external_directory; keys_unsorted[0] == "*" and .["*"] == "allow")' pi-permissions.json || return 1
  cat >"$tmp/rules.mjs" <<'JS'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const rules = Object.entries(JSON.parse(readFileSync("pi-permissions.json", "utf8")).permission.bash).map(([pattern, action]) => {
  // As pi-permission-system does: * is any text, and a space and * at the end can be missing.
  const text = pattern.replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/ \.\*$/, "( .*)?");
  return [new RegExp(`^${text}$`, "s"), action];
});
const answer = (command) => rules.findLast(([pattern]) => pattern.test(command))[1];
// The first ones are the commands of which pi-start.sh switches off the rule in cc-safety-net: nothing else stops them.
for (const command of [
  "git reset --hard", "git reset HEAD~1 --hard", "git reset --merge", "git clean -fd", "git push --force origin main", "git push origin main -f",
  "git push --delete origin old", "git push --mirror origin", "git branch -D old", "git checkout --force main", "git checkout main -f",
  "git switch --force main", "git switch --discard-changes main", "git restore src/app.ts", "git restore --worktree a", "git rm -rf .",
  "git stash drop", "git stash clear", "git tag --delete v1", "git tag -d v1", "git merge --abort", "git rebase --abort", "git reflog delete HEAD@{1}",
  "git worktree remove --force ../f", "rm -rf .", "rm -rf ../outside", "rm build -rf", "find . -delete", "shred -u a",
  // Written in another way.
  "git -C ../x reset --hard", "git  reset  --hard", "git \\\n reset --hard", "/usr/bin/git reset --hard", "git restore --staged --worktree a",
  "git restore --staged -SW a", "/bin/rm -rf x", "\\rm -rf x", "if true; then git clean -fd; fi", "if true; then\n  rm -rf x\nfi", "git push origin +main",
  "docker system prune", "docker rm x", "docker volume rm x", "docker compose down -v", "dropdb x",
]) assert.equal(answer(command), "ask", command);
for (const command of [
  "git status", "git commit -m 'feat: clean up the reset button'", "git checkout main", "git checkout -b feature/x main", "git push -u origin my-feature",
  "git push origin feat/force-x", "git restore --staged a", "git rm --cached a", "git reset HEAD a", "git stash pop", "git merge main", "git branch new-delta",
  "git worktree remove ../x", "rm a.txt", "find . -name x", "docker ps", "docker run --rm alpine true", "docker compose up -d", "npm test",
]) assert.equal(answer(command), "allow", command);
JS
  "$node" "$tmp/rules.mjs"
}
check "Pi asks before destructive commands, and only then" pi_has_rules

if ((failures)); then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
