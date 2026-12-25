#!/usr/bin/env bash
# Tests for skills/agent-setup/context-hooks/kit/quality-gate.sh, run against throwaway repos.
# Usage: bash scripts/test-quality-gate.sh
set -u

KIT=$(CDPATH='' cd -- "$(dirname -- "$0")/../skills/agent-setup/context-hooks/kit" && pwd)
WORK=$(mktemp -d)
trap 'rm -r "$WORK" < /dev/null' EXIT
failures=0
count=0

# new_repo [no-git] — a fresh repo with the kit installed; sets REPO and an isolated TMPDIR.
new_repo() {
    count=$((count + 1))
    REPO="$WORK/repo $count"
    export TMPDIR="$WORK/tmp$count"
    mkdir -p "$REPO/.claude/claude-hooks" "$TMPDIR"
    cp -R "$KIT/." "$REPO/.claude/claude-hooks/"
    printf 'ran.log\n' > "$REPO/.gitignore"
    printf 'one\n' > "$REPO/tracked.txt"
    [ "${1:-}" = no-git ] || git -C "$REPO" init -q
}
commit() {
    git -C "$REPO" add -A
    git -C "$REPO" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm x
}
gates() { printf '%s\n' "$@" > "$REPO/.claude/claude-hooks/gates.txt"; }

# stop [true] — fire the hook; sets OUT, ERR and CODE. Pass true for stop_hook_active.
stop() {
    OUT=$(cd "$WORK" && printf '{"session_id":"s1","stop_hook_active":%s}' "${1:-false}" |
        CLAUDE_PROJECT_DIR="$REPO" "$REPO/.claude/claude-hooks/quality-gate.sh" 2> "$WORK/err")
    CODE=$?
    ERR=$(cat "$WORK/err")
}
runs() { if [ -f "$REPO/ran.log" ]; then wc -l < "$REPO/ran.log" | tr -d ' '; else echo 0; fi; }

check() { # check <description> <command...>
    local name=$1
    shift
    if "$@"; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s\n     code=%s out=%s err=%s\n' "$name" "$CODE" "$OUT" "$ERR"
        failures=$((failures + 1))
    fi
}
blocked() { [ "$CODE" = 0 ] && [ -z "$ERR" ] && printf '%s' "$OUT" | jq -e '.decision == "block"' > /dev/null 2>&1; }
silent() { [ "$CODE" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; }
released() {
    [ "$CODE" = 0 ] && printf '%s' "$OUT" | jq -e '(.decision | not) and (.systemMessage | length > 0)' > /dev/null 2>&1
}
says() { printf '%s' "$OUT" | grep -qF -- "$1"; }
ran() { [ "$(runs)" = "$1" ]; }

# --- the list -------------------------------------------------------------------------------
new_repo; gates '# comment' '' 'pwd >> ran.log' '  echo two >> ran.log'; commit; stop
check 'listed commands run and a pass is silent' silent
check 'both commands ran' ran 2
check 'commands run from the repository root' grep -qxF "$REPO" "$REPO/ran.log"

new_repo; commit; stop
check 'a missing list opts out' silent
new_repo; gates '# only a comment' ''; commit; stop
check 'a list with only comments opts out' silent

new_repo; gates 'cat >> ran.log' 'echo second >> ran.log'; commit; stop
check 'a command that reads stdin does not swallow the list' grep -qx second "$REPO/ran.log"

new_repo; printf 'echo a >> ran.log\r\necho b >> ran.log' > "$REPO/.claude/claude-hooks/gates.txt"; commit; stop
check 'CRLF and a missing final newline are handled' ran 2

# --- blocking -------------------------------------------------------------------------------
new_repo; gates 'echo "boom \"quoted\""; exit 3' 'echo x >> ran.log' 'echo x >> ran.log'; commit; stop
check 'a failing command blocks' blocked
check 'the later commands still ran' ran 2
check 'the reason carries the output' says boom
new_repo; gates 'ls "No such file"; exit 2'; commit; stop
check 'output that looks like a missing script still blocks' blocked

new_repo; gates 'sleep 20' 'echo x >> ran.log'; commit
export QUALITY_GATE_BUDGET=1; stop; unset QUALITY_GATE_BUDGET
check 'a command over the time limit blocks' blocked
check 'the reason says it was the time limit' says 'time limit'

new_repo; gates 'kill -9 $$'; commit; stop
check 'a killed command is not reported as a time limit' says 'exit 137'

new_repo; gates 'sleep 8 & true' 'false'; commit
SECONDS=0; stop
check 'a background process left by a gate does not hold the hook' test "$SECONDS" -lt 5
check 'and the later failure still blocks' blocked

new_repo; gates 'false'; commit
export QUALITY_GATE_BUDGET=090; stop; unset QUALITY_GATE_BUDGET
check 'a time limit with a leading zero still runs the gates' blocked

# A PATH holding everything the hook needs except the named tools.
path_without() {
    local bin tool
    bin=$(mktemp -d "$WORK/bin.XXXXXX")
    for tool in bash env git sh cat sed tr grep find mkdir rm mktemp tail head sleep dirname id wc xargs timeout jq; do
        case " $* " in *" $tool "*) continue ;; esac
        ln -s "$(command -v "$tool")" "$bin/$tool"
    done
    printf '%s' "$bin"
}
SAVED=$PATH
new_repo; gates 'echo hidden-detail; exit 1'; commit
PATH=$(path_without jq); stop; PATH=$SAVED
check 'without jq a failure still blocks' blocked
log=$(printf '%s' "$OUT" | jq -r .reason 2> /dev/null | grep -o '/[^ ]*\.log' | head -n 1)
check 'without jq the reason points at the saved output' grep -q hidden-detail "${log:-/nonexistent}"

new_repo; gates 'true'; commit
PATH=$(path_without timeout); stop; PATH=$SAVED
check 'without timeout the user is told there is no limit' released
printf 'changed\n' > "$REPO/tracked.txt"
PATH=$(path_without timeout); stop; PATH=$SAVED
check 'and is told only once per session' silent

# --- unchanged trees ------------------------------------------------------------------------
new_repo; gates 'echo x >> ran.log'; commit; stop; stop
check 'an unchanged passing tree is not checked again' ran 1
printf 'new\n' > "$REPO/un tracked.txt"; stop
check 'a new untracked file is checked' ran 2
printf 'newer\n' > "$REPO/un tracked.txt"; stop
check 'an edited untracked file is checked' ran 3
printf 'two\n' > "$REPO/tracked.txt"; stop
check 'an edited tracked file is checked' ran 4
commit; stop
check 'a new commit is checked' ran 5
gates 'echo x >> ran.log' '# edited'; stop
check 'an edited gate list is checked' ran 6

new_repo; gates 'echo x >> ran.log'; commit
ln -s nowhere "$REPO/a-dangling-link"; printf '1\n' > "$REPO/z.txt"; stop; stop
check 'a dangling symlink does not defeat the skip' ran 1
printf '2\n' > "$REPO/z.txt"; stop
check 'a file listed after a dangling symlink is still checked' ran 2
git init -q "$REPO/nested"; printf '1\n' > "$REPO/nested/f"; stop; stop
check 'a tree that cannot be fully hashed is checked every time' ran 4

# --- never trapping the agent ---------------------------------------------------------------
new_repo; gates 'echo x >> ran.log; exit 1 # lint'; commit; stop; stop true
check 'an identical failing tree lets the agent finish' released
check 'the user sees which command failed' says '# lint'
check 'without running it again' ran 1
printf 'try\n' > "$REPO/tracked.txt"; stop true
check 'a changed tree is checked and blocks again' blocked
stop
check 'a fresh turn checks a known-red tree again' ran 3

new_repo; gates 'echo x > report.txt; exit 1'; commit; stop; stop true
check 'a gate that writes a file does not count as an agent change' released

new_repo no-git; gates 'echo x >> ran.log; exit 1'; stop
check 'outside git a failure blocks' blocked
stop true
check 'outside git the second stop goes through' released

new_repo; gates 'echo x >> ran.log'; stop; stop
check 'a repository without commits works' ran 1

new_repo; gates 'exit 1'; commit
export TMPDIR=/nonexistent; stop
check 'an unwritable state directory still blocks' blocked
stop true
check 'and still lets the agent go the second time' released

# --- the state directory --------------------------------------------------------------------
# /tmp is shared, so someone else can create the directory first. A symlink stands in for that here:
# a directory owned by another user would need root to set up.
state_dir() { printf '%s/cc-hook-state-%s' "$TMPDIR" "$(id -u)"; }
hijack() { mkdir "$TMPDIR/theirs"; ln -s "$TMPDIR/theirs" "$(state_dir)"; }
untouched() { [ -z "$(ls -A "$TMPDIR/theirs")" ]; }
private() { [ -n "$(find "$(state_dir)" -maxdepth 0 -perm 700)" ]; }
remind() {
    OUT=$(printf '{"session_id":"s1"}' | "$REPO/.claude/claude-hooks/dev-flow-reminder.sh" 2> "$WORK/err")
    CODE=$?
    ERR=$(cat "$WORK/err")
}

new_repo; gates 'echo x >> ran.log'; commit; stop
check 'the state directory is private' private
new_repo; gates 'echo x >> ran.log'; commit; mkdir -m 755 "$(state_dir)"; stop
check 'an older, readable state directory is made private' private

new_repo; gates 'echo x >> ran.log'; commit; hijack; stop; stop
check 'a pass recorded in a hijacked state directory is not trusted' ran 2
check 'nothing is written through a hijacked state directory' untouched
new_repo; gates 'exit 1'; commit; hijack; stop
check 'a hijacked state directory still blocks' blocked
stop true
check 'and lets the agent go the second time' released

new_repo; printf 'flow\n' > "$REPO/.claude/claude-hooks/context/dev-flow.full.txt"; remind
check 'the reminder speaks once' says flow
remind
check 'and then stays silent' silent
new_repo; printf 'flow\n' > "$REPO/.claude/claude-hooks/context/dev-flow.full.txt"; hijack; remind
check 'the reminder stays silent on a hijacked state directory' silent
check 'and writes nothing through it' untouched

printf '\n%s failure(s)\n' "$failures"
[ "$failures" -eq 0 ]
