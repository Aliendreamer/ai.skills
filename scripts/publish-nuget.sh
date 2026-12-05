#!/usr/bin/env bash
# Pack + push the dotnet tool (AiSkills.Cli) to NuGet.
# Reads nuget_token from config.conf (git-crypt keeps the working copy plaintext locally).
# Run AFTER `pnpm release:version` has set the version. Version is taken from the npm
# package so npm + NuGet stay in lockstep.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

[ -f config.conf ] || { echo "✗ config.conf not found — unlock git-crypt first." >&2; exit 1; }

conf() { grep -E "^$1=" config.conf | head -1 | cut -d= -f2- | tr -d '\r'; }

# `|| true` matters: conf() ends in a pipeline, and under `set -euo pipefail` a grep that matches
# nothing makes the assignment fail, so the script would exit 1 with NO message and the guard below
# would never run. That is exactly what a locked git-crypt looks like from here.
NUGET_TOKEN="$(conf nuget_token || true)"
[ -n "$NUGET_TOKEN" ] || {
  echo "✗ nuget_token not found in config.conf (add: nuget_token=...)." >&2
  echo "  If config.conf is still git-crypt encrypted, unlock it first: git-crypt unlock" >&2
  exit 1
}

VERSION="$(node -p "require('./apps/cli-npx/package.json').version")"

# Guard: refuse to re-publish an existing version.
if curl -fsSL "https://api.nuget.org/v3-flatcontainer/aiskills.cli/index.json" 2>/dev/null \
     | grep -q "\"${VERSION}\""; then
  echo "✗ AiSkills.Cli ${VERSION} is already on NuGet — bump first: pnpm release:version" >&2
  exit 1
fi

echo "→ packing AiSkills.Cli@${VERSION}…"
dotnet pack apps/cli-dotnet/AiSkills.slnx -c Release -p:Version="$VERSION" -o apps/cli-dotnet/dist
echo "→ pushing to NuGet…"
# Push only this version's package: dist/ keeps every earlier .nupkg, and a glob would re-push them all.
dotnet nuget push "apps/cli-dotnet/dist/AiSkills.Cli.${VERSION}.nupkg" \
  -s https://api.nuget.org/v3/index.json -k "$NUGET_TOKEN" --skip-duplicate
echo "✓ nuget push complete"
