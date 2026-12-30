#!/bin/bash
# Installs or updates Pi in ~/projects/pi (or $PI_DIR) and links pi.sh there as the `pi` command. See README.md.
# With --prepare it only puts the files there, so that you can change the lists and settings before the downloads.
set -euo pipefail
shopt -s nullglob

user_path=${PI_PATH:-$PATH} PATH=/usr/bin:/bin
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
# shellcheck source-path=SCRIPTDIR source=pi-path.sh
. "$here/pi-path.sh"
install_dir=$(realpath -m "${PI_DIR:-$HOME/projects/pi}")
# Away from the project that this may be started in: Pi could have left settings there, such as a uv.toml, and the
# programs below run outside the sandbox. uv also looks in the folders above, so tell it not to.
cd /
export UV_NO_CONFIG=1
pi_version=1.12.0 # and in lock/pi.json

for program in bwrap jq git uv node npm curl; do need "$program"; done
node -e 'const [a, b] = process.versions.node.split("."); process.exit(a > 22 || (a == 22 && b >= 19) ? 0 : 1)' ||
  { echo "install_pi: Pi needs Node 22.19 or newer" >&2; exit 1; }
# From the setup: copy our files to where Pi will live. The code is ours; the lists and rules belong to the owner.
if [[ ! -d $here/tools ]]; then
  dir=$install_dir
  if [[ -n $(ls -A "$dir" 2>/dev/null) && ! -e $dir/pi-start.sh ]]; then
    echo "install_pi: $dir has something else in it. Choose another folder: PI_DIR=<folder> in front of this" >&2
    exit 1
  fi
  mkdir -p "$dir"/tools/{pi,plugins} # with this folder, it installs there and copies nothing
  cp "$here"/{install_pi.sh,pi.sh,pi-path.sh,README.md,ollama-64k.sh,pi-check.sh,pi-off.sh,pi-start.sh,tsconfig.json} "$here"/*.ts "$dir/"
  # The exact version and checksum of everything that Pi, the plugins and Serena need themselves.
  cp "$here/lock/pi.json" "$dir/tools/pi/package-lock.json"
  cp "$here/lock/plugins.json" "$dir/tools/plugins/package-lock.json"
  cp "$here"/lock/serena{,-build}.txt "$dir/tools/"
  chmod +x "$dir"/{install_pi,pi,pi-off,ollama-64k}.sh # what installed the skill may have dropped that
  mkdir -p "$dir/tools/shipped" # the lists as we gave them: one that is still the same is ours to update
  for file in "$here"/pi-*.{txt,json,md}; do
    mine=$dir/${file##*/} shipped=$dir/tools/shipped/${file##*/}
    if [[ ! -e $mine ]] || cmp -s "$shipped" "$mine"; then cp "$file" "$mine"; fi
    cp "$file" "$shipped"
    cmp -s "$file" "$mine" || echo "install_pi: kept your $mine. The new one differs: $file" >&2
  done
  for line in /config.conf /home/ /tools/; do # secrets, chats and downloads
    grep -qsxF "$line" "$dir/.gitignore" || printf '\n%s\n' "$line" >>"$dir/.gitignore"
  done
  here=$dir
fi
if [[ ! -e $here/config.conf ]]; then
  (umask 077 && cat >"$here/config.conf") <<'EOF'
# Settings of Pi on this machine. Git ignores this file, and Pi can't read it. Every line reaches Pi as an environment
# variable, so an MCP server in pi-mcp.json can use one as ${NAME}.

# Pi switches between these with Ctrl+P and starts with the first: claude/<model> or ollama/<model>.
PI_MODEL="claude/claude-sonnet-5-6 claude/claude-opus-5-6 claude/claude-haiku-5-5"

# For claude/ models: what `claude setup-token` prints. Valid for a year.
CLAUDE_CODE_OAUTH_TOKEN=

# For ollama/ models. Empty: http://127.0.0.1:11434
OLLAMA_URL=

# A SearXNG on this machine for web search. Empty: what pi-web-access uses by itself.
SEARXNG_BASE_URL=

# What Pi can use, 1 or 0. For one start, put it in front: PI_DOCKER=1 pi
# CAREFUL: through Docker, Pi can reach every file of this machine, also the hidden ones.
PI_DOCKER=0
PI_DOTNET=1
PI_NODE=1
PI_PYTHON=1
# Whether Pi can read the other projects next to its folder. It never sees the files that their rules hide.
PI_SIBLINGS=1
EOF
  echo "install_pi: made a new $here/config.conf. Fill it in" >&2
fi
if [[ ${1:-} == --prepare ]]; then
  echo "Prepared: $here. Look through the lists, then run $here/install_pi.sh"
  exit
fi
tools=$here/tools
if wrong=$(tr -d '\r' <"$here/pi-plugins.txt" | grep -vE '^[[:space:]]*(#|$)|^npm:(@[^/@ ]+/)?[^/@ ]+@[0-9][^@ ]*$'); then
  echo "install_pi: in pi-plugins.txt, write npm:<name>@<exact version>, not: $wrong" >&2
  exit 1
fi
mkdir -p "$tools"/{pi,plugins}
# The list as a package.json, so that npm also removes what is no longer in it. --ignore-scripts: this runs outside the
# sandbox, so no package may run its own code here. Those in the list work without.
# overrides: newer versions than pi-web-access and Pi ask for, because theirs have known holes. When `npm audit` finds
# nothing without them, they can go.
jq -Rn '{private: true, overrides: {linkedom: "0.18.15", htmlparser2: "12.0.0"}, dependencies: ([inputs | rtrimstr("\r") | select(startswith("npm:")) | capture("^npm:(?<key>.+)@(?<value>[^@]+)$")] | from_entries)}' \
  "$here/pi-plugins.txt" >"$tools/plugins/package.json"
echo '{"private": true, "overrides": {"minimatch": "11.0.31"}}' >"$tools/pi/package.json"
# Pi depends on an old package, deep down. Only Pi can change that, so don't show npm's warning.
npm install --prefix "$tools/pi" --loglevel=error --ignore-scripts --save-exact --no-audit --no-fund "@earendil-works/pi-coding-agent@$pi_version"
npm install --prefix "$tools/plugins" --ignore-scripts --legacy-peer-deps --no-audit --no-fund
if jq -e '.mcpServers.serena' "$here/pi-mcp.json" >/dev/null; then
  uv venv --quiet --allow-existing --python /usr/bin/python3 "$tools/serena"
  # Ready-made packages only. proxy-tools has none: its source and what builds it are in the lock files too.
  uv pip install --quiet --python "$tools/serena/bin/python" --no-deps --require-hashes -r "$tools/serena.txt" \
    --only-binary :all: --no-binary proxy-tools --build-constraints "$tools/serena-build.txt"
  # The helper for Python comes through uv, the first time a project needs it.
  export SERENA_HOME=$tools/serena/home SERENA_USAGE_REPORTING=false npm_config_ignore_scripts=true
  "$tools/serena/bin/serena" download-ls-dependencies typescript bash
  if ! type -P dotnet >/dev/null; then
    echo "install_pi: no .NET here, so Serena can't read C#. To add it: install .NET 10 or newer, then \`pi install\`" >&2
  elif ! out=$("$tools/serena/bin/serena" download-ls-dependencies csharp 2>&1); then
    echo "install_pi: Serena can't read C# here: $(tail -1 <<<"$out")" >&2
  fi
fi
if grep -q '^npm:@playwright/cli@' "$here/pi-plugins.txt"; then
  PLAYWRIGHT_BROWSERS_PATH=$tools/browsers "$tools/plugins/node_modules/.bin/playwright-cli" \
    install-browser chromium --only-shell
fi
cp "$here/pi-plugins.txt" "$tools/" # what is installed now
link=$HOME/.local/bin/pi
target=$(readlink -f "$link" || true)
if [[ -e $link && ! -e ${target%/*}/pi-start.sh ]]; then # npm makes a link as well
  echo "install_pi: $link is another program, so it stays. Start Pi with $here/pi.sh" >&2
else
  mkdir -p "${link%/*}" && ln -sfn "$here/pi.sh" "$link"
fi
found=$(PATH=$user_path type -P pi || true)
if [[ -z $found ]]; then
  echo "install_pi: ~/.local/bin is not on your PATH, so there is no \`pi\` command yet" >&2
elif [[ $(readlink -f "$found") != "$here/pi.sh" ]]; then
  echo "install_pi: CAREFUL, \`pi\` starts $found, WITHOUT this sandbox. Remove that one, or put ~/.local/bin before it on your PATH" >&2
fi
echo "Done. Next, in a project: pi check"
