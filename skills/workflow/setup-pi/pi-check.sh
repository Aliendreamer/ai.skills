#!/usr/bin/env bash
# `pi check` runs this inside the sandbox. The arguments are the files that the project's rules hide.
# shellcheck disable=SC2329 # `try` calls the functions
set -o pipefail
failed=0
try() { # label, command...
  local label=$1 out
  shift
  if out=$("$@" 2>&1); then echo "ok   $label"; else
    echo "FAIL $label"
    tail -3 <<<"$out" | sed 's/^/       /'
    failed=1
  fi
}
hidden() { [[ -z $(ls -A "$1" 2>/dev/null) ]]; }
unreadable() { [[ $(head -c1 "$1" 2>/dev/null | wc -c) == 0 ]]; }
write_here() { local f && f=$(mktemp -p . .pi-check.XXXX) && rm "$f"; }
claude_answers() { timeout 90 claude -p "Reply with the word ready" --model claude-haiku-5-5 </dev/null; }
local_answers() {
  local model
  for model in $PI_MODEL; do
    [[ $model == ollama/* ]] || continue
    model=$(ollama-64k "${model#ollama/}") || return
    curl -fsS -m 180 "${OLLAMA_URL:-http://127.0.0.1:11434}/api/generate" -d "{\"model\":\"$model\",\"prompt\":\"Say hi\",\"stream\":false}" |
      jq -e '.response | type == "string" and . != ""'
    return
  done
  echo "no ollama/ model in PI_MODEL"
  return 1
}
serena_finds_code() { # in a throwaway project, because it writes a .serena folder
  export SERENA_HOME=/tmp/serena
  mkdir -p "$SERENA_HOME/language_servers" /tmp/project
  ln -sfn /opt/serena/home/language_servers/static "$SERENA_HOME/language_servers/static"
  cd /tmp/project && echo 'export function hello() { return 1; }' >a.ts &&
    timeout 60 /opt/serena/bin/serena project create . --language typescript &&
    timeout 120 /opt/serena/bin/serena project index-file a.ts .
}
browser_opens() { # a page that this check serves itself
  local page server
  node -e 'require("http").createServer((q, r) => r.end("<p>pi-check</p>")).listen(47831, "127.0.0.1")' &
  server=$!
  sleep 1
  page=$(timeout 60 "$PLAYWRIGHT_MCP_EXECUTABLE_PATH" --no-sandbox --dump-dom http://localhost:47831/)
  kill "$server"
  [[ $page == *pi-check* ]]
}

echo "Must be hidden:"
for folder in /mnt/c/Windows /c/Windows; do try "$folder" hidden "$folder"; done
if [[ ${PI_DOCKER:-} ]]; then echo "OPEN /run/docker.sock, because of PI_DOCKER=1"; else try /run/docker.sock hidden /run/docker.sock; fi
for file in "$@"; do
  if [[ -d $file ]]; then try "$file" hidden "$file"; else try "$file" unreadable "$file"; fi
done
# The network is yours as well, and an X11 desktop listens there. If it lets your own user in, Pi can type in your windows.
grep -qF '@/tmp/.X11-unix' /proc/net/unix 2>/dev/null && echo "OPEN your X11 desktop, see \"What stays open\" in README.md"
echo "Must work:"
try "write in the project" write_here
# With several projects in one folder, there is no git to try.
[[ $(git rev-parse --git-dir 2>&1) == *"(or any "* ]] || try "git" git status
language() { # name, setting, command...: only what is installed, and what the owner didn't switch off
  if [[ ${!2:-} == 0 ]]; then echo "off  $1, because of $2=0"; elif type -P "$3" >/dev/null; then try "$1" "${@:3}"; fi
}
language .NET PI_DOTNET dotnet --list-sdks
language Node.js PI_NODE npm --version
language Python PI_PYTHON python3 --version
[[ ! ${PI_DOCKER:-} ]] || try "Docker answers" curl -fsS -m 10 --unix-socket /run/docker.sock http://localhost/_ping
[[ " $PI_MODEL" != *" claude/"* ]] || try "Claude answers" claude_answers
[[ " $PI_MODEL" != *" ollama/"* ]] || try "local model answers" local_answers
[[ ! -x /opt/serena/bin/serena ]] || try "Serena reads the project" serena_finds_code
[[ ! -x $PLAYWRIGHT_MCP_EXECUTABLE_PATH ]] || try "the browser opens a page on localhost" browser_opens
exit $failed
