#!/bin/bash
# Pi, the coding agent, in a sandbox. See README.md.
#
#   pi [...]      start Pi in the current project
#   pi check      try from inside what must work and what must be hidden
#   pi install    run install_pi.sh, after a change in the plugin list
#   PI_SIBLINGS=0 pi [...]  without the other projects, for this start
#   PI_DOCKER=1 pi [...]    with Docker, for this start. That is access to the whole machine. To keep it: config.conf
#
# bubblewrap limits the files of Pi and of everything it starts. It sees the system read-only, the project, and
# read-only the other projects next to this folder; your home folder is replaced by its own. pi-hidden.txt and your own
# ~/.claude/settings.json hide files in every project, `denyRead` and `Read(...)` in a project's .claude/settings.json
# only there. The network is not limited, so your localhost works as usual.
#
# Pi can write in the project, so nothing found there may open a folder outside it, or run outside the sandbox.
set -euo pipefail
shopt -s nullglob extglob

user_path=$PATH PATH=/usr/bin:/bin
here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
# shellcheck source-path=SCRIPTDIR source=pi-path.sh
. "$here/pi-path.sh"
config=$here/config.conf

[[ $* == install ]] && PI_PATH=$user_path exec "$here/install_pi.sh"
for program in bwrap jq git node; do need "$program"; done
tools=$here/tools private=$here/home # private is what Pi sees as your home
if ! cmp -s "$here/pi-plugins.txt" "$tools/pi-plugins.txt"; then
  echo "pi: not installed yet, or the plugin list has changed. Run: $here/install_pi.sh" >&2
  exit 1
fi
[[ -f $config ]] || { echo "pi: $config is missing. $here/install_pi.sh makes a new one" >&2; exit 1; }
# What the owner chose for Pi, 1 or 0: in config.conf, or in front of `pi` for one start.
declare -A use=([PI_DOCKER]=0 [PI_DOTNET]=1 [PI_NODE]=1 [PI_PYTHON]=1 [PI_SIBLINGS]=1)
choose() { # name, value, where it is from
  case $2 in
    '') ;;
    0 | 1) use[$1]=$2 ;;
    *) echo "pi: $1 must be 1 or 0, in $3" >&2; exit 1 ;;
  esac
}
vars=() number=0
setting='^([A-Za-z_][A-Za-z0-9_]*)=("([^"]*)"|'"'([^']*)'|([^\"']*))[[:space:]]*([[:space:]]#.*)?\$"
while IFS= read -r line || [[ $line ]]; do
  number=$((number + 1)) line=${line%$'\r'}
  [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
  [[ $line =~ $setting ]] || { echo "pi: can't read line $number of $config. Write NAME=\"value\"" >&2; exit 1; }
  name=${BASH_REMATCH[1]} value=${BASH_REMATCH[5]%%[[:space:]]#*} # without quotes, up to a comment
  value=${BASH_REMATCH[3]}${BASH_REMATCH[4]}${value%"${value##*[![:space:]]}"}
  [[ $name != OLLAMA_URL ]] || value=${value%/}
  if [[ ${use[$name]:-} ]]; then choose "$name" "$value" "line $number of $config"; continue; fi
  [[ -z $value ]] || vars+=("$name=$value")
done <"$config"
for name in "${!use[@]}"; do choose "$name" "${!name:-}" "your environment"; done
# The nearest folder with a .git. Not from git itself: Pi can write the settings that git would answer from.
project=$(pwd -P)
dir=$project
until [[ -e $dir/.git || $dir == / ]]; do dir=$(dirname "$dir"); done
[[ $dir == / ]] || project=$dir
# Not your home folder or anything above it, nor its hidden folders, the system's, or a Windows drive or profile.
system='^/((etc|proc|sys|dev|boot|run/user)(/.*)?|(usr|var|run|home|root|opt|srv|media|mnt|tmp))?$'
windows='^(/mnt)?/[a-z](/windows(/.*)?|/users(/[^/]*(/\..*|/appdata(/.*)?)?)?)?$|^/mnt/wslg?(/.*)?$'
if [[ $HOME/ == "${project%/}"/* || $project == "$HOME"/.* || $project/ == "$here"/* || $project =~ $system ||
  ${project,,} =~ $windows || -d $project/AppData/Local || -d $project/Windows/System32 ]]; then
  echo "pi: start it in a project, not in $project" >&2
  exit 1
fi
# The other projects in the folder that this one is in, if the project is in there too. This script, started in each of
# them, lists what the rules hide there (PI_LIST_HIDDEN). It takes a while, so it runs next to the search in the project.
shelf=${here%/*}
[[ ${use[PI_SIBLINGS]} == 1 && ! ${PI_LIST_HIDDEN:-} && $project == "$shelf"/* && $HOME/ != "$shelf"/* ]] || shelf=
siblings=() lists=() folders=()
[[ ! $shelf ]] || folders=("$shelf"/{*,.[!.]*}/)
for folder in "${folders[@]}"; do
  folder=${folder%/}
  [[ ! -L $folder && $folder != "$project" && $folder != "$here" ]] || continue
  exec {list}< <(cd "$folder" && HOME=$home_link PATH=$user_path PI_DOCKER=0 PI_LIST_HIDDEN=1 "$here/pi.sh")
  siblings+=("$folder") lists+=("$list")
done

# Of the system only these folders. Whatever else is at the top, such as other disks, stays out.
args=()
for folder in /{usr,etc,sys,nix,snap,bin,sbin} /lib*; do
  if [[ -L $folder ]]; then args+=(--symlink "$(readlink "$folder")" "$folder")
  elif [[ -d $folder ]]; then args+=(--ro-bind "$folder" "$folder"); fi
done
args+=(
  --tmpfs /run --tmpfs /tmp --tmpfs /var/tmp --symlink ../run /var/run
  --ro-bind-try /var/lib/ca-certificates /var/lib/ca-certificates --ro-bind-try /var/cache/fontconfig /var/cache/fontconfig
  --dev /dev --proc /proc --unshare-pid --unshare-ipc --die-with-parent
)
# On older kernels a program could type into your terminal. This prevents it, but Pi then misses a resized window.
[[ $(cat /proc/sys/dev/tty/legacy_tiocsti 2>/dev/null) == 0 ]] || args+=(--new-session)
[[ -d /opt/google ]] && args+=(--ro-bind /opt/google /opt/google)
# Only if the owner asks for it: whoever reaches Docker can start a container with every file of this machine in it. That
# the socket is mounted read-only doesn't change that, nor does the question before a docker command in
# pi-permissions.json. So say it at every start, also when the choice is saved.
docker=
if [[ ${use[PI_DOCKER]} == 1 ]]; then
  if [[ -S /run/docker.sock ]]; then
    docker=1 args+=(--ro-bind /run/docker.sock /run/docker.sock)
    echo "pi: Docker is open. Through it Pi can reach the whole machine, also the files that are hidden" >&2
  elif [[ ${PI_DOCKER:-} == 1 ]]; then
    echo "pi: PI_DOCKER=1, but there is no Docker at /run/docker.sock" >&2
    exit 1
  else # the saved choice: Docker may just not be running
    echo "pi: there is no Docker at /run/docker.sock now, so Pi starts without it" >&2
  fi
fi
# /etc/resolv.conf is a link into a folder that is hidden above.
resolv=$(realpath -m /etc/resolv.conf)
[[ $resolv == /etc/* || ! -e $resolv ]] || args+=(--ro-bind "$resolv" "$resolv")
mkdir -p "$private"
# Every session has its own list of MCP servers.
args+=(--bind "$private" "$HOME" --tmpfs "$HOME/.config/mcp")

# The rules of the project and of every project in it. The list also has what is refused below: a linked .claude folder,
# and a folder of yours that can't be searched. Pi could close one and open it again after the start.
mapfile -d '' settings < <(find "$project" \( -name node_modules -o -name .git -o -path "$here" \) -prune -o \
  \( -path '*/.claude/settings.json' -o -path '*/.claude/settings.local.json' -o -name .claude -type l \
  -o -type d -uid "$UID" ! -perm -u+rx \) -print0 2>/dev/null)
# And of the folders above it: a .git in a subfolder, which Pi can make, must not switch the project's rules off.
dir=$project
while [[ $dir != / ]]; do
  dir=$(dirname "$dir")
  [[ $dir != "$HOME" ]] || continue # your own ones, below
  settings+=("${dir%/}"/.claude/settings{,.local}.json)
  [[ -d $dir/.claude && ! -x $dir/.claude ]] && settings+=("$dir/.claude")
done
# Your own rules and those of your organization count in every project. Pi can't change them, so they may be links.
claude=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
own=("$claude"/settings{,.local}.json /etc/claude-code/managed-settings.json /etc/claude-code/managed-settings.d/*.json)

resolve() { # base, pattern: sets path, without . and .. and a /* or /** at the end
  case $2 in
    \~ | \~/*) path=$HOME/${2#\~} ;;
    /*) path=$2 path=${path/#"$home_link"\//"$HOME/"} ;;
    *) path=$1/$2 ;;
  esac
  path=$(realpath -ms -- "$path")
  while [[ $path == */@(\*|\*\*) ]]; do path=${path%/*}; done
  # A folder above the project may be written with a link in it. Links in the project are looked up below.
  local head=${path%%[*?[]*}
  [[ $head == "$path" ]] || head=${head%/*}
  [[ $head/ == "$project"/* ]] || path=$(realpath -m -- "${head:-/}")${path#"$head"}
  path=${path#//} path=/${path#/}
  path=${path%/} # the root is empty
}
match=() named=() closed=() allowed=() denied=()
is_own() { [[ " ${own[*]} " == *" $1 "* ]]; }
# Does an allowRead give this folder back? Pi can make a settings file where there is none, and it would count at the next
# start. So only one that Pi can't have made: in your own settings, in the file of the rule, or in a folder that the rule
# keeps Pi out of altogether. A rule about a folder further down doesn't: started above it, Pi can write in there. And a
# project's file gives back that project, not the folders around it: Pi can write in a project that you gave back yourself.
given_back() { # folder, path of the rule, its file, its base
  local i closes=
  if is_own "$3"; then [[ $HOME/ != "$2"/* && ${2%/*} != "$HOME" ]] || closes=1 # no start above these
  elif [[ $4/ == "$2"/* ]]; then closes=1; fi
  for ((i = 0; i < ${#allowed[@]}; i += 3)); do # path, file, base
    [[ $1/ == "${allowed[i]}"/* ]] || continue
    if is_own "${allowed[i + 1]}" || [[ ${allowed[i + 1]} == "$3" || ($closes && ${allowed[i + 2]}/ == "$2"/* && ${allowed[i]}/ == "${allowed[i + 2]}"/*) ]]; then return 0; fi
    echo "pi: not applied, because Pi could have written it: allowRead in ${allowed[i + 1]}. Your own settings can have it" >&2
  done
  return 1
}
literal() { # find reads paths as patterns, a folder must stay literal
  # shellcheck disable=SC2001 # a class of characters, not one
  sed 's/[][*?\\]/\\&/g' <<<"$1"
}
# Adds to what is searched below. `*` matches any depth, so a rule hides rather more than less. A name without a folder
# counts everywhere.
hide() { # base, pattern, file it is from, base of a rule for the whole project (empty: the same), can allowRead undo it
  local path paths=() found literal rest whole=$1
  resolve "${4:-$1}" "$2"
  denied+=("$path" "$3" "$1" "${5:-}")
  [[ $project/ == "$path"/* ]] && whole=$project
  if [[ $whole/ == "$path"/* ]]; then
    if [[ ${5:-} ]] && given_back "$whole" "$path" "$3" "$1"; then return; fi
    if [[ $whole == "$project" ]]; then
      echo "pi: the rule $2 in $3 hides the whole project, so Pi has nothing to work with" >&2
      exit 1
    fi
    closed+=("$path")
    return
  fi
  resolve "$1" "$2"
  [[ $1/ != "$path"/* ]] || return 0 # all of ~/.claude, which Pi doesn't see
  [[ ${path#"$1"}/ == */node_modules/* ]] && { echo "pi: not applied, rules don't count in node_modules: $2 in $3" >&2; return; }
  [[ $path == */.git ]] && { echo "pi: not applied, git needs the folder: $2 in $3" >&2; return; }
  literal=$(literal "$1")
  rest=${path#"$1"/}
  if [[ $rest == "$path" ]]; then paths=("$path"); else paths=("$literal/$rest"); fi
  [[ $rest == */* || $2 == @(/|\~/)* ]] || paths+=("$literal/*/$rest")
  # find has no **: a/**/b is a/b or a/<anything>/b.
  while [[ ${paths[*]} == *'/**/'* ]]; do
    local all=("${paths[@]}")
    paths=()
    for found in "${all[@]}"; do
      if [[ $found == *'/**/'* ]]; then paths+=("${found/'/**/'/'/'}" "${found/'/**/'/'/*/'}"); else paths+=("$found"); fi
    done
  done
  for found in "${paths[@]}"; do
    # These folders are large, so only a rule that names one looks in there.
    if [[ $rest == .git/* || $rest == */.git/* ]]; then
      named+=(-o -path "$found" -o -path "$found/*")
    else
      match+=(-o -path "$found" -o -path "$found/*")
    fi
  done
}
rules=()
read_rules() { # file, base: one line for each rule, with where it is from
  local text
  # In a permission rule, //x is a path from the root and /x one from the project. Unreadable rules would hide nothing.
  text=$(jq -r '(.sandbox.filesystem.allowRead // [] | .[] | "allow " + .),
    (.sandbox.filesystem.denyRead // [] | .[] | "sandbox " + .),
    (.permissions.deny // [] | .[] | if . == "Read" or . == "*" then "Read **" elif startswith("Read(") then .[5:-1]
      | "Read " + if startswith("//") then .[1:] elif startswith("/") then "." + . else . end else empty end)' "$1") ||
    { echo "pi: can't read the rules in $1" >&2; exit 1; }
  while IFS= read -r line; do [[ -z $line ]] || rules+=("$1" "$2" "$line"); done <<<"$text"
}
for file in "${settings[@]}"; do
  [[ -e $file || -L $file ]] || continue
  # A link could open any file or folder to Pi. Check that first, also for an empty file.
  if [[ $(realpath -m "$file") != "$file" ]]; then
    echo "pi: $file is a link, or in a linked folder. Pi's rules must be real files" >&2
    exit 1
  fi
  [[ ! -d $file ]] || { echo "pi: can't look for rules and hidden files in $file. Make it readable: chmod u+rx" >&2; exit 1; }
  [[ ! -s $file ]] || read_rules "$file" "${file%/.claude/*}"
done
for file in "${own[@]}"; do [[ ! -s $file ]] || read_rules "$file" "$project"; done
# First what allowRead gives back: "deny my home folder, allow this project" can be in two files.
for pass in allow deny; do
  for ((i = 0; i < ${#rules[@]}; i += 3)); do
    file=${rules[i]} base=${rules[i + 1]} kind=${rules[i + 2]%% *} pattern=${rules[i + 2]#* }
    # In your own settings, a relative path of the sandbox starts at ~/.claude. It still hides such names in the project.
    from=
    [[ $kind == Read ]] || ! is_own "$file" || from=$claude
    if [[ $pass == allow && $kind == allow ]]; then
      resolve "${from:-$base}" "$pattern"
      allowed+=("$path" "$file" "$base")
    elif [[ $pass == deny && $kind != allow ]]; then
      hide "$base" "$pattern" "$file" "$from" "${kind#Read}"
    fi
  done
done

# The owner's own list, for every project: a name or path counts at any depth.
if [[ -f $here/pi-hidden.txt ]]; then
  while read -r pattern || [[ $pattern ]]; do
    while [[ $pattern == ./* ]]; do pattern=${pattern##.+(/)}; done
    case $pattern in
      '' | '#'*) ;;
      /* | \~/* | '**/'*) hide "$project" "$pattern" pi-hidden.txt ;;
      *) hide "$project" "**/$pattern" pi-hidden.txt ;;
    esac
  done < <(tr -d '\r' <"$here/pi-hidden.txt")
fi

# In a worktree, git keeps its data in the main copy of the project. That copy must name this worktree, because Pi
# could have changed the link here.
common=
if [[ -f $project/.git ]] && main=$(git -C "$project" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
  main=$(realpath "$main")
  # Only a real one: a folder around the project would open everything in it.
  if [[ ${main##*/} == @(*.git|.bare) && $project/ != "$main"/* && $here/ != "$main"/* ]]; then
    for link in "$main"/worktrees/*/gitdir; do
      [[ $(<"$link") == "$project/.git" ]] && common=$main && break
    done
  fi
fi
# The rules count there too. One for all of it, or for a folder above it, keeps it out.
both=("${match[@]}" "${named[@]}") inside=()
if [[ $common ]]; then
  by=
  for ((i = 0; i < ${#denied[@]}; i += 4)); do # path, file, base, can allowRead undo it
    [[ $common/ == "${denied[i]}"/* ]] || continue
    if [[ ${denied[i + 3]} ]] && given_back "$common" "${denied[@]:i:3}"; then continue; fi
    by=${denied[i + 1]}
  done
  ((${#both[@]})) && [[ $(find "$common" -maxdepth 0 \( "${both[@]:1}" \)) ]] && by=${by:-a rule}
  if [[ $by ]]; then
    echo "pi: git doesn't work in this worktree, because $by hides $common" >&2
    common=
  fi
fi
if [[ $common ]]; then
  for found in "${both[@]}"; do
    [[ $found == */* ]] || continue # -o and -path
    # As it is written, if it names .git or this folder. One that isn't called .git is a folder like any other, so there
    # every rule counts. And .git/x of the project is x in here.
    [[ $found == */.git/* || $found == "$common"/* || $common != */.git ]] && inside+=(-o -path "$found")
    [[ $found == */.git/* && $(find "$project" -maxdepth 0 -path "${found%%/.git/*}") ]] &&
      inside+=(-o -path "$(literal "$common")/${found#*/.git/}")
  done
fi

# The search for settings above found no closed folder of yours, but it doesn't look in .git. A rule gets there by name, or
# through a link: where one leads can't be seen if the folder is closed. Nothing here looks in node_modules.
if ((${#both[@]})) && { ((${#named[@]} + ${#inside[@]})) ||
  [[ $(find "$project" \( -name node_modules -o -name .git -o -path "$here" \) -prune -o -type l -print -quit 2>/dev/null) ]]; }; then
  shut=$(find "$project" ${common:+"$common"} \( -name node_modules -o -path "$here" \) -prune -o \
    -type d -uid "$UID" ! -perm -u+rx -print -quit 2>/dev/null)
  [[ ! $shut ]] || { echo "pi: can't look for hidden files in $shut. Make it readable: chmod u+rx" >&2; exit 1; }
fi

# One search for all the rules, for the files that are there now. A second one for rules about .git.
hidden=()
failed() { echo "pi: the search for hidden files failed. Are there too many rules?" >&2; exit 1; }
search() { # arguments for find. It gives 1 for a folder of another user, which Pi can't open either
  local result=0
  mapfile -d '' -O "${#hidden[@]}" hidden < <(find "$@" -print0 2>/dev/null)
  wait "$!" || result=$?
  ((result <= 1)) || failed
}
((${#match[@]})) && search "$project" \( -name node_modules -o -name .git -o -path "$here" \) -prune -o ! -type d \( "${match[@]:1}" \)
((${#named[@]})) && search "$project" \( -name node_modules -o -path "$here" \) -prune -o ! -type d \( "${named[@]:1}" \)
((${#inside[@]})) && search "$common" ! -type d \( "${inside[@]:1}" \)
# These don't follow links to folders. A rule without wildcards is a path, so just look, whatever links are in it.
for found in "${both[@]}"; do
  [[ $found == */* && ${found//\\[][*?\\]/} != *[][*?\\]* ]] || continue
  # shellcheck disable=SC2001 # needs the character after it
  found=$(sed 's/\\\(.\)/\1/g' <<<"$found")
  [[ ! -e $found ]] || hidden+=("$found")
done
# For the others, search behind the links that stay in the project.
links=()
if ((${#both[@]})); then
  mapfile -d '' all < <(find "$project" \( -name node_modules -o -name .git -o -path "$here" \) -prune -o -type l -xtype d -print0 2>/dev/null)
  mapfile -d '' targets < <(((${#all[@]})) && printf '%s\0' "${all[@]}" | xargs -0 realpath -zm --)
  ((${#targets[@]} == ${#all[@]})) || failed
  for ((i = 0; i < ${#all[@]}; i++)); do
    [[ ${targets[i]}/ == "$project"/* || ($common && ${targets[i]}/ == "$common"/*) ]] && links+=("${all[i]}")
  done
fi
for ((i = 0; i < ${#links[@]}; i += 200)); do # not all at once, because a program takes only so many arguments
  some=("${links[@]:i:200}")
  ((${#match[@]})) && search -L "${some[@]}" \( -name node_modules -o -name .git \) -prune -o ! -type d \( "${match[@]:1}" \)
  ((${#named[@]})) && search -L "${some[@]}" -name node_modules -prune -o ! -type d \( "${named[@]:1}" \)
done
for file in "${hidden[@]}"; do # a link to a folder: what is in there
  [[ ! -d $file ]] || search -L "$file" -name node_modules -prune -o ! -type d
done
# Every file once, by its real path. Pi can't move a hidden file, but it can remove a link that a rule goes through, and then
# the rule finds nothing at the next start. So remember these files where Pi can't write, and keep them hidden.
declare -A direct=() through=()
mapfile -d '' targets < <(((${#hidden[@]})) && printf '%s\0' "${hidden[@]}" | xargs -0 realpath -zm --)
((${#targets[@]} == ${#hidden[@]})) || failed
for ((i = 0; i < ${#hidden[@]}; i++)); do
  file=${targets[i]}
  [[ $file == "$project"/* || ($common && $file == "$common"/*) ]] && [[ -e $file && ! -d $file ]] || continue
  if [[ $file == "${hidden[i]}" ]]; then direct[$file]=1; else through[$file]=1; fi
done
declare -A known=()
if [[ -e $tools/linked.txt ]]; then
  while IFS= read -r file; do
    [[ $file ]] || continue
    known[$file]=1
    [[ $file == "$project"/* || ($common && $file == "$common"/*) ]] && [[ -e $file && ! -d $file && ! ${direct[$file]:-}${through[$file]:-} ]] || continue
    echo "pi: $file stays hidden. A rule reached it through a link that is gone. If you don't want that, remove it from $tools/linked.txt" >&2
    direct[$file]=1
  done <"$tools/linked.txt"
fi
for file in "${!through[@]}"; do
  [[ ! ${direct[$file]:-}${known[$file]:-} ]] || continue
  [[ $file != *$'\n'* ]] || { echo "pi: can't remember a hidden file with a line break in its name: $file" >&2; exit 1; }
  printf '%s\n' "$file" >>"$tools/linked.txt" || exit 1
done
for file in "${!direct[@]}"; do through[$file]=1; done
hidden=("${!through[@]}")
if ((${#hidden[@]} > 2000)); then # each one takes time, and bubblewrap has a limit
  echo "pi: the rules hide ${#hidden[@]} files, too many to start with. Make them narrower. The first: ${hidden[0]}" >&2
  exit 1
fi

if [[ ${PI_LIST_HIDDEN:-} ]]; then # for the other projects, see above
  # A rule with a wildcard for all of this one, such as ~/projects/old*: also its .git, where the search doesn't look.
  if ((${#both[@]})) && [[ $(find "$project" -maxdepth 0 \( "${both[@]:1}" \)) ]]; then closed+=("$project"); fi
  printf '%s\0' "${hidden[@]}" "${closed[@]}" complete
  exit
fi

# The tools you already have, read-only.
[[ ${use[PI_DOTNET]} == 1 ]] && dotnet=$(type -P dotnet) && dotnet=$(readlink -f "$dotnet") || dotnet=
node=$(cd / && node -p process.execPath) || { echo "pi: Node doesn't start" >&2; exit 1; }
prefix=${node%/bin/node}
for folder in "$prefix"/{bin,lib} "$HOME/.local/bin" "$HOME/.local/share/claude" "${dotnet%/*}" "$tools"; do
  [[ -e $folder && $HOME/ != "$folder"/* && $folder != /@(usr|etc|nix|snap|bin|sbin|lib*)?(/*) ]] && args+=(--ro-bind "$folder" "$folder")
done
[[ -n $dotnet && -d ${dotnet%/*}/corefx ]] && args+=(--tmpfs "${dotnet%/*}/corefx") # keys of your certificates
# Your git settings as they count in this project, without those that can hold a password or token, and without signing,
# because Pi doesn't see your keys. The list of what git ignores everywhere comes along.
gitconfig=
while IFS= read -r -d '' entry; do
  key=${entry%%$'\n'*} value=${entry#*$'\n'}
  [[ $entry == *$'\n'* ]] || value=true
  [[ $key =~ ^(user|author|committer|core|init|commit|tag|pull|push|fetch|merge|mergetool|rebase|rerere|diff|difftool|status|log|branch|filter|lfs|safe|alias|color|column|pager|delta|interactive|advice|help)\. ]] || continue
  [[ $key != @(core.excludesfile|*.gpgsign|tag.forcesignannotated|user.signingkey) ]] || continue
  name=${key##*.} sub=${key#*.}
  sub=${sub%"$name"} sub=${sub%.}
  sub=${sub//\\/\\\\} sub=${sub//\"/\\\"} value=${value//\\/\\\\} value=${value//\"/\\\"} value=${value//$'\n'/\\n}
  gitconfig+="[${key%%.*}${sub:+ \"$sub\"}]"$'\n'"$name = \"$value\""$'\n'
done < <(git -C "$project" config --global --includes --list -z 2>/dev/null)
ignore=$(git -C "$project" config --global --includes --type=path --get core.excludesfile 2>/dev/null) ||
  ignore=${XDG_CONFIG_HOME:-$HOME/.config}/git/ignore
if [[ -f $ignore ]]; then
  args+=(--ro-bind "$ignore" /opt/gitignore)
  gitconfig+=$'[core]\nexcludesfile = /opt/gitignore\n'
fi
if [[ $gitconfig ]]; then
  exec {data}< <(printf %s "$gitconfig")
  args+=(--ro-bind-data "$data" "$HOME/.gitconfig")
fi
# Fixed paths, for pi-start.sh and the rules in pi-permissions.json.
args+=(--ro-bind "$here" /opt/agents --ro-bind "$tools/plugins" /opt/pi-plugins --ro-bind-try "$tools/serena" /opt/serena
  --ro-bind "$here/ollama-64k.sh" /opt/bin/ollama-64k --ro-bind /dev/null /opt/agents/config.conf)
[[ -x /usr/bin/batcat ]] && args+=(--symlink /usr/bin/batcat /opt/bin/bat) # Ubuntu's name for it
# A language that is switched off: pi-off.sh answers in place of its commands. Not for `node`, which Pi itself runs on.
off=()
[[ ${use[PI_DOTNET]} == 1 ]] || off+=(dotnet)
[[ ${use[PI_NODE]} == 1 ]] || off+=(npm npx pnpm pnpx yarn corepack)
[[ ${use[PI_PYTHON]} == 1 ]] || off+=(python python3 pip pip3 pipx uv uvx)
for name in "${off[@]}"; do args+=(--symlink ../agents/pi-off.sh "/opt/bin/$name"); done
for name in cache installed_plugins.json; do
  args+=(--ro-bind-try "$HOME/.claude/plugins/$name" "/opt/claude-plugins/$name")
done

# The other projects, before the project itself, which comes on top. One without a complete list of what to hide stays
# out. Pi can't rename anything in there, so nothing needs to be pinned.
others=() others_closed=()
[[ ! $shelf ]] || args+=(--tmpfs "$shelf" --ro-bind "$here" "$here" --ro-bind /dev/null "$config")
for i in "${!siblings[@]}"; do
  list=${lists[i]}
  mapfile -d '' found_there <&"$list"
  exec {list}<&-
  if [[ ${found_there[*]: -1} != complete ]]; then
    echo "pi: starts without ${siblings[i]}, because it can't tell what to hide in there" >&2
    continue
  fi
  args+=(--ro-bind "${siblings[i]}" "${siblings[i]}")
  for file in "${found_there[@]}"; do
    [[ $file == "$shelf"/* && $file/ != "$project"/* && $file != "$here"/* && -e $file ]] || continue
    if [[ -d $file ]]; then others_closed+=("$file"); else others+=("$file"); fi
  done
done
# A rule of one project can name a file in another, so only when all of them are there.
for file in "${others[@]}"; do args+=(--ro-bind /dev/null "$file"); done
for folder in "${others_closed[@]}"; do args+=(--tmpfs "$folder"); done
args+=(--bind "$project" "$project")
[[ $common ]] && args+=(--bind "$common" "$common") # of a worktree, see above
declare -A pinned=() seen=()
pin() { # path: mounts the folders above it, because a mounted folder can't be renamed. Else no rule would match it later.
  local folder=$project rest
  [[ $1 == "$project"/* ]] || folder=$common
  rest=${1#"$folder"/}
  while [[ $rest == */* ]]; do
    folder+=/${rest%%/*} rest=${rest#*/}
    [[ ${pinned[$folder]:-} ]] || args+=(--bind "$folder" "$folder")
    pinned[$folder]=1
  done
}
keep() { # path: read-only for Pi
  pin "$1"
  args+=(--ro-bind "$1" "$1")
}
# Pi must not change its own rules, nor this folder, which starts outside the sandbox.
for file in "${settings[@]}"; do [[ -f $file && $file == "$project"/* ]] && keep "$file"; done
[[ $here == "$project"/* ]] && keep "$here"
[[ $here == "$project"/* || $here != "$HOME"/* ]] && args+=(--ro-bind /dev/null "$config") # the Claude token
for file in "${hidden[@]}"; do
  [[ $file == "$project"/* || ($common && $file == "$common"/*) ]] || continue
  [[ $file != "$here"/* && -e $file && ! -d $file && -z ${seen[$file]:-} ]] || continue
  seen[$file]=1
  pin "$file"
  args+=(--ro-bind /dev/null "$file")
done
for folder in "${closed[@]}"; do # a project in this one that hides all of itself
  for name in "${closed[@]}"; do [[ $folder != "$name"/* ]] || continue 2; done
  pin "$folder"
  args+=(--tmpfs "$folder" --remount-ro "$folder")
done
# Only now: the project could be in one of these.
for folder in ${shelf:+"$shelf"} "${others_closed[@]}"; do args+=(--remount-ro "$folder"); done
args+=(--remount-ro /)
# Pi can write in its home. A link that it left there could lead something that is mounted above to another place.
declare -A checked=()
for path in "${args[@]}"; do
  [[ $path == "$HOME"/* ]] || continue
  folder=$private rest=${path#"$HOME"/}/
  while [[ $rest ]]; do
    folder+=/${rest%%/*} rest=${rest#*/}
    [[ ! ${checked[$folder]:-} ]] || continue
    [[ ! -L $folder ]] || { echo "pi: $folder is a link, and Pi could have made it. Remove it" >&2; exit 1; }
    checked[$folder]=1
  done
done

browser=("$tools"/browsers/chromium_headless_shell-*/chrome-*/chrome-headless-shell)
# These and config.conf, nothing else of your environment. Of two with the same name, the last one counts.
vars+=(
  HOME="$HOME" USER="${USER:-}" SHELL=/bin/bash LANG="${LANG:-C.UTF-8}" TERM="${TERM:-xterm-256color}"
  COLORTERM="${COLORTERM:-}" PATH="/opt/bin:$tools/pi/node_modules/.bin:${node%/*}${dotnet:+:${dotnet%/*}}:$user_path"
  HERDR_AGENT=pi # Herdr sees only bwrap
  PI_CONFIG="$config" DISABLE_AUTOUPDATER=1 CLAUDE_CONFIG_DIR="$HOME/.pi/claude" CC_SAFETY_NET_PROJECT_TIGHTEN_ONLY=1
  SERENA_HOME="$HOME/.pi/serena" SERENA_USAGE_REPORTING=false DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
  PLAYWRIGHT_MCP_EXECUTABLE_PATH="${browser[0]:-}" PLAYWRIGHT_MCP_SANDBOX=false
  PLAYWRIGHT_MCP_OUTPUT_DIR=/tmp/playwright NO_UPDATE_NOTIFIER=1
)
[[ -n $dotnet ]] && vars+=(DOTNET_ROOT="${dotnet%/*}")
[[ $docker ]] && vars+=(PI_DOCKER=1)
for name in PI_DOTNET PI_NODE PI_PYTHON; do [[ ${use[$name]} == 1 ]] || vars+=("$name=0"); done

start=(sh /opt/agents/pi-start.sh "$@")
if [[ $* == check ]]; then
  # Of your keys, one file each that Pi doesn't have in its own home: that it can't be there shows that yours is hidden.
  keys=()
  for folder in .ssh .aws .gnupg .kube .docker; do
    for file in "$HOME/$folder"/{*,.[!.]*}; do
      [[ -e $private/${file#"$HOME"/} ]] || { keys+=("$file"); break; }
    done
  done
  start=(bash /opt/agents/pi-check.sh "${keys[@]}" "${!seen[@]}" "${closed[@]}" "${others[@]}" "${others_closed[@]}")
fi
# The settings go through a pipe, not as arguments: other users of this machine could see the token in the list of
# processes. `env -i` drops everything else, also names that bash can't.
exec {settings_pipe}< <(printf '%s\0' "${vars[@]}")
# shellcheck disable=SC2016 # the second bash expands them
exec env -i /bin/bash -c 'while IFS= read -r -d "" setting; do export "$setting" || exit; done <&"$0"
  eval "exec $0<&-"
  exec "$@"' "$settings_pipe" "$(type -P bwrap)" "${args[@]}" --chdir "$(pwd -P)" "${start[@]}"
