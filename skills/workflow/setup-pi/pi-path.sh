# shellcheck shell=bash disable=SC2034,SC2154 # the scripts that read this file use the variables
# For pi.sh and install_pi.sh, which run outside the sandbox: the programs they may start. Pi can write in projects, so
# one found there through PATH (.venv/bin, node_modules/.bin) could be one that it planted. This leaves the folders where
# Pi can't write: the system's, and the hidden ones in your home, such as ~/.local/bin and ~/.nvm.
# Before reading this file: user_path=$PATH PATH=/usr/bin:/bin
shopt -s extglob
home_link=$HOME # as rules may spell it
HOME=$(realpath "$HOME")
IFS=: read -ra folders <<<"$user_path"
for i in "${!folders[@]}"; do [[ ${folders[i]} == /* ]] || unset "folders[i]"; done
safe=
while IFS= read -r folder; do
  case $folder in
    "$HOME"/.* | /usr/@(bin|sbin|games) | /usr/local/@(bin|sbin|games) | /bin | /sbin | /snap/bin) ;;
    "$HOME"/*) continue ;;
    # Not only closed to writing: what Pi made is yours, and it could close that itself.
    *) [[ -d $folder && ! -O $folder && ! -w $folder ]] || continue ;;
  esac
  safe+=$folder:
done < <(realpath -m -- "${folders[@]}" /usr/bin)
PATH=${safe%:}

need() { # program: stops when it is missing, or only where Pi could write
  local found
  type -P "$1" >/dev/null && return
  if found=$(PATH=$user_path type -P "$1"); then
    echo "${0##*/}: $1 is in a folder where Pi could change it: $found. If you trust it: ln -s '$found' ~/.local/bin/" >&2
  else
    echo "${0##*/}: install $1 first" >&2
  fi
  exit 1
}
