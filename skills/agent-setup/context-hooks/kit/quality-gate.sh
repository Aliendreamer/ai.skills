#!/usr/bin/env bash
# Stop: run the repo's quality gates and send the agent back to work while one fails.
#
# UNIVERSAL — copy this file to any repo unchanged. The commands live in gates.txt
# next to it, one per line; no gates.txt means no gate.
#
# Three choices here are deliberate:
#   - It blocks with a JSON decision, not exit 2. Claude Code ignores exit 2 when stderr
#     contains "No such file", which real build output often does.
#   - It enforces its own time limit. A hook that hits Claude Code's timeout counts as a
#     pass, so the limit has to stay below the "timeout" set in settings.json.
#   - It lets the agent go when it was already sent back and has changed nothing since.
#     The failure is then shown to the user instead of looping.
set -u

HERE=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=./state.sh
. "$HERE/state.sh"

GATES="$HERE/gates.txt"
[ -r "$GATES" ] || exit 0

input=$(cat)
cd "${CLAUDE_PROJECT_DIR:-$HERE/../..}" 2>/dev/null || exit 0

commands=()
while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    line=${line#"${line%%[![:space:]]*}"}
    case "$line" in '' | '#'*) continue ;; esac
    commands+=("$line")
done < "$GATES"
[ "${#commands[@]}" -gt 0 ] || exit 0

# Matched as text so that it works without jq. Quotes inside a JSON string are escaped,
# so conversation text in the payload cannot match this.
sent_back=false
[[ $input =~ \"stop_hook_active\"[[:space:]]*:[[:space:]]*true ]] && sent_back=true

session=$(hook_session_id "$input" 2>/dev/null)
# Without a directory that can be trusted nothing is remembered: under /dev/null every lookup
# misses and every write fails, so the gates always run.
if hook_state_ready; then state=$(hook_state_dir); else state=/dev/null; fi

# hash_untracked — one hash per untracked file. One path git cannot hash makes the batch
# stop early, so then go one by one. Fails when a path's content cannot be known.
hash_untracked() {
    local path
    git ls-files -o --exclude-standard -z | xargs -0 git hash-object -- && return 0
    git ls-files -o --exclude-standard -z | while IFS= read -r -d '' path; do
        if [ -L "$path" ]; then readlink "$path"; else git hash-object -- "$path" || exit 1; fi
    done
}

# Identifies the commit, every uncommitted change and the gate list. Prints nothing when
# that cannot be worked out, and the gates then simply run.
fingerprint() {
    local top diff untracked
    top=$(git rev-parse --show-toplevel 2>/dev/null) || return 0
    (
        set -o pipefail
        cd "$top" || exit 1
        if git rev-parse -q --verify HEAD >/dev/null; then
            diff=$(git diff --no-ext-diff --binary HEAD | git hash-object --stdin) || exit 1
        else
            diff=$(git diff --no-ext-diff --binary --cached | git hash-object --stdin) || exit 1
            diff+=$(git diff --no-ext-diff --binary | git hash-object --stdin) || exit 1
        fi
        untracked=$(hash_untracked) || exit 1
        {
            printf '%s\n%s\n%s\n' "$PWD" "$diff" "$untracked"
            git rev-parse -q --verify HEAD
            git ls-files -o --exclude-standard -z | tr '\0' '\n'
            cat "$GATES"
        } | git hash-object --stdin
    ) 2>/dev/null
}

# emit <block|notice> <text> — the hook's answer. Without jq the text is replaced by a
# fixed one that points at the log, because a missing tool must not open the gate.
emit() {
    if command -v jq >/dev/null 2>&1; then
        if [ "$1" = block ]; then
            jq -cn --arg t "$2" '{decision:"block",reason:$t}'
        else
            jq -cn --arg t "$2" '{systemMessage:$t}'
        fi
    elif [ "$1" = block ]; then
        printf '{"decision":"block","reason":"Quality gates failed. Read the output in %s and fix the cause."}\n' \
            "$(printf '%s' "$log" | sed 's/[\\"]/\\&/g')"
    else
        printf '{"systemMessage":"Quality gate notice (install jq for details): gates failing, or no time limit available."}\n'
    fi
}

before=$(fingerprint)
[ -n "$before" ] && [ -e "$state/gate-pass-$before" ] && exit 0
if $sent_back && [ -n "$before" ] && [ -e "$state/gate-fail-$before" ]; then
    emit notice "Quality gates are still failing: $(cat "$state/gate-fail-$before")"
    exit 0
fi

log="$state/gate-${session:-unknown}.log"
: 2>/dev/null > "$log" || log=/dev/null

budget=${QUALITY_GATE_BUDGET:-540}
case "$budget" in '' | *[!0-9]*) budget=540 ;; esac
budget=$((10#$budget))
limiter=$(command -v timeout || command -v gtimeout)
notice=''
if [ -z "$limiter" ] && hook_claim_once gate-no-limit "${session:-unknown}"; then
    notice='The quality gate has no time limit here: install GNU coreutils to get "timeout".'
fi

# Output goes to a file, not a pipe: reading a pipe would also wait for any background
# process a gate leaves behind, past every time limit.
out=$(mktemp 2>/dev/null) || out=/dev/null
[ "$out" = /dev/null ] || trap 'rm -f "$out"' EXIT

failed=''
details=''
SECONDS=0
for command in "${commands[@]}"; do
    left=$((budget - SECONDS))
    why=''
    if [ -z "$limiter" ]; then
        bash -c "$command" </dev/null >"$out" 2>&1 || why="exit $?"
    elif [ "$left" -le 0 ]; then
        [ "$out" = /dev/null ] || : > "$out"
        why='not run, time limit reached'
    else
        "$limiter" -k 5 "$left" bash -c "$command" </dev/null >"$out" 2>&1 || why="exit $?"
        [ -n "$why" ] && [ "$SECONDS" -ge "$budget" ] && why="stopped at the ${budget}s time limit"
    fi
    { printf '$ %s\n' "$command"; cat "$out"; echo; } >> "$log"
    [ -n "$why" ] || continue
    failed+="${failed:+; }$command ($why)"
    details+=$'\n\n'"\$ $command ($why)"$'\n'"$(tail -n 30 "$out" | tail -c 4000)"
done

if [ -z "$failed" ]; then
    [ -n "$before" ] && : 2>/dev/null > "$state/gate-pass-$before"
    [ -n "$notice" ] && emit notice "$notice"
    exit 0
fi

# Taken after the run: files the gates wrote themselves are not a change by the agent.
# When it cannot be recorded, one trip back is all the agent gets, so it is never trapped.
after=$(fingerprint)
if [ -n "$after" ] && printf '%s\n' "$failed" 2>/dev/null > "$state/gate-fail-$after"; then
    :
elif $sent_back; then
    emit notice "Quality gates are still failing: $failed"
    exit 0
fi
emit block "Quality gates failed. Fix the cause; do not remove or weaken a gate to get past it. Full output: $log$details"
exit 0
