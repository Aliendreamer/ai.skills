#!/bin/sh
# Starts Pi with the plugins from pi-plugins.txt and the models from config.conf (PI_MODEL).
# shellcheck disable=SC2016 # jq expands its own variables
set -eu
here=${AGENTS_DIR:-/opt/agents}
plugins=${PLUGINS_DIR:-/opt/pi-plugins}
settings=$HOME/.pi/agent/settings.json

case ${1:-} in
  install | remove | uninstall)
    echo "Plugins are listed in pi-plugins.txt, next to pi.sh. After a change there: pi install" >&2
    echo "Try one for a single session: pi -e npm:<name>" >&2
    exit 1
    ;;
esac

edit_json() { # file, jq arguments
  file=$1
  shift
  mkdir -p "${file%/*}"
  [ -s "$file" ] || echo '{}' >"$file"
  new=$(mktemp "$file.XXXXXX") # sessions that start together must not share it
  jq "$@" "$file" >"$new"
  mv "$new" "$file"
}

# Pi keeps its own settings in this file too, so replace only the parts the repo decides. pi-mcp-adapter takes the
# place of Pi's built-in MCP. In pi-settings.json, bashIntent keeps pi-claude-code-ui from having the model describe
# each command, at a cost, and compaction says how many tokens of a model's context stay free.
edit_json "$settings" --rawfile list "$here/pi-plugins.txt" --arg here "$here" \
  --slurpfile ours "$here/pi-settings.json" \
  '. + $ours[0] | .packages = ($list | split("\n") | map(select(startswith("npm:"))))
  | .extensions = [$here + "/pi-ollama.ts", $here + "/pi-claude-skills.ts", $here + "/pi-guard-subagents.ts",
    $here + "/pi-use-tools.ts", $here + "/pi-goal.ts", $here + "/pi-statusline.ts", "-builtin:mcp"]'

# `pi install` put the plugins in a folder that Pi can't change. Pi looks for them in its home: link them there.
ln -sfn "$plugins" "$HOME/.pi/agent/npm"

# The blocked commands and files. Your own additions go in config.local.json next to it. This file is only
# ours, so -n replaces them without reading the old one.
edit_json "$HOME/.pi/agent/extensions/pi-permission-system/config.json" \
  -n --slurpfile rules "$here/pi-permissions.json" '$rules[0]'

# cc-safety-net blocks destructive commands and secrets by itself; config.conf it can't know about. It can't ask, so the
# rules for commands that pi-permissions.json asks about are off here. What stays blocked: all of your home or .git, disks,
# and what is hidden in a script or an interpreter. Also `git checkout` of files: no pattern can tell a file from a
# branch, and Pi can use `git restore`, which asks. Take a rule out here before you take its question out there.
edit_json "$HOME/.cc-safety-net/policy.json" -n --arg conf "${PI_CONFIG:?}" \
  '{version: 1, secret_protection: {deny_paths: [$conf]}, destructive_command_protection: {overrides: ([
    "git.reset-hard", "git.reset-merge", "git.clean-force", "git.push-force", "git.push-delete", "git.push-mirror",
    "git.branch-force-delete", "git.checkout-force", "git.switch-force", "git.switch-discard-changes",
    "git.restore-unstaged", "git.restore-worktree", "git.rm-force", "git.stash-drop", "git.stash-clear", "git.tag-delete",
    "git.merge-abort", "git.rebase-abort", "git.reflog-delete", "git.worktree-remove-force",
    "rm.recursive-force-cwd-self", "rm.recursive-force-home-cwd", "rm.recursive-force-outside-cwd",
    "find.delete", "find.exec-rm-recursive-force", "shred.target"
  ] | map({(.): "off"}) | add)}}'

# pi-mcp.json has the owner's MCP servers. One with a web address is left out while it doesn't answer, and one with
# `onlyWith` in a project whose .mcp.json doesn't have that text: Pi would show an error at every start. Switched off
# are the project's own servers that need Docker, because there is none here. Every session has its own copy.
project=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
theirs=$project/.mcp.json
[ -f "$theirs" ] || theirs=/dev/null
skip=
# Serena works on a project, not on a folder with several.
[ -e "$project/.git" ] || [ -e "$project/.serena" ] || skip=serena
for url in $(jq -r '.mcpServers[].url // empty' "$here/pi-mcp.json"); do
  case $url in *'${'*) continue ;; esac # Pi fills in the setting, so it can't be tried here
  curl -s -m 2 -o /dev/null "$url" || skip="$skip $url"
done
edit_json "$HOME/.config/mcp/mcp.json" -n --slurpfile ours "$here/pi-mcp.json" --rawfile text "$theirs" --arg skip "$skip" '
  ($skip | split(" ")) as $skip | (($text | fromjson? // {}).mcpServers // {}) as $theirs
  | $ours[0] | .mcpServers |= (($theirs | with_entries(select(.value.command == "docker") | .value = {disabled: true}))
  + with_entries(select(
      (.key | IN($skip[]) | not) and (.value.url | IN($skip[]) | not)
      and (.value.onlyWith // "" | inside($text)) and ((.value.disabled | not) or $theirs[.key])
    ) | del(.value.onlyWith)))'

# `pi install` brought Serena's helpers for our languages. It downloads others when a project needs them.
if [ -d /opt/serena/home ]; then
  mkdir -p "$SERENA_HOME/language_servers/static"
  ln -sfn /opt/serena/home/language_servers/static/* "$SERENA_HOME/language_servers/static/"
fi

# Pi reads only AGENTS.md where a project has CLAUDE.md as well. pi-agent-guidance adds it, for these providers.
edit_json "$HOME/.pi/agent/agent-guidance.json" -n '{providers: {"claude-cli": ["CLAUDE.md"], "ollama": ["CLAUDE.md"]}}'

# modern-web-guidance: send no usage data to Google, and let Pi run the version from the list by name.
edit_json "$HOME/.mwgrc" -n '{telemetry: false}'
export PATH="$PATH:$HOME/.pi/agent/npm/node_modules/.bin"

# /websearch and /curator of pi-web-access show their results in a browser window, which can't open here.
# It also refuses private addresses: allow a search engine on this machine (SEARXNG_BASE_URL).
edit_json "$HOME/.pi/agent/web-search.json" '.workflow = "none" | .commands.websearch.enabled = false |
  .commands.curator.enabled = false | .ssrf.allowRanges = ["127.0.0.1/32"]'

# Subcommands take no model.
case ${1:-} in
  update | list | config | auth | mcp) exec pi "$@" ;;
esac

# Ctrl+P goes through these models. A new session starts with the first one, as long as no model from an earlier session
# is saved; a continued session keeps its own. A local model that isn't available is left out.
models=
for model in ${PI_MODEL:-}; do
  case $model in
    claude/*) model=claude-cli/${model#claude/} ;;
    ollama/*)
      model=$(ollama-64k "${model#ollama/}") || continue
      model=ollama/$model
      ;;
  esac
  models="$models $model"
done
edit_json "$settings" --arg models "$models" \
  'del(.defaultProvider, .defaultModel) | .enabledModels = ($models | split(" ") | map(select(. != "")))'

# The tool for MCP servers takes 1000 tokens of context: leave it out when there are none.
jq -e '.mcpServers != {}' "$HOME/.config/mcp/mcp.json" >/dev/null ||
  [ -f "$project/.mcp.json" ] || [ -f "$project/.pi/mcp.json" ] || [ -f "$HOME/.pi/agent/mcp.json" ] ||
  set -- --exclude-tools mcp "$@"
exec pi --append-system-prompt "$here/pi-instructions.md" "$@"
