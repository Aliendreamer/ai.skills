#!/bin/sh
# In place of the commands of a language that the owner switched off, see pi.sh. It keeps Pi to the tools they chose. It
# is no lock: the programs are still on the system.
name=${0##*/}
if [ "$name $*" = "npm root -g" ]; then # Pi's plugins ask this when they start
  exec "$(dirname "$(command -v node)")/npm" root -g
fi
case $name in
  dotnet) setting=PI_DOTNET ;;
  npm | npx | pnpm | pnpx | yarn | corepack) setting=PI_NODE ;;
  *) setting=PI_PYTHON ;;
esac
echo "$name is switched off for Pi by its owner, with $setting=0. Don't look for another way: say what you need it for" >&2
exit 127
