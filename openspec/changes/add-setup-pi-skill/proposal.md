# Proposal

## Why

Pi (pi.dev) is a small coding agent for the terminal that works with a Claude subscription and with local models. By
itself it has no sandbox: it can read SSH keys, other projects and every `.env` file. Setting it up well also takes many
choices about plugins, permissions and context size. A skill gives every machine and every person the same safe start,
and leaves the choices to them.

## What Changes

- New skill `skills/workflow/setup-pi/`. The agent looks at the machine, asks what to set up, explains what will happen,
  waits for a yes, installs and offers a check.
- `install_pi.sh` puts everything in one folder, `~/projects/pi`, and links the `pi` command. With `--prepare` it places
  the files without downloading, so that lists and settings can be changed first.
- `pi.sh` starts Pi in a bubblewrap sandbox where it changes only the project, reads the ones next to it, and follows the file rules the project has for
  Claude Code. `pi check` tries from inside what must be hidden and what must work.
- `config.conf`, git-ignored, holds the models, tokens and addresses of that machine.
- Extensions for Pi: local Ollama models, the project's Claude Code skills, guards for helper agents, a status line, and
  hints that steer Pi to its own tools and to Serena without refusing calls.

## Capabilities

### New Capabilities

- `setup-pi`: how Pi is installed and updated, what its sandbox shows and hides, how it is configured per machine, and how
  the agent leads the user through it.

### Modified Capabilities

None.

## Impact

- New: `skills/workflow/setup-pi/` and `scripts/test-setup-pi.sh`.
- Edited: `README.md`, the generated `catalog.json` and `.claude-plugin/marketplace.json`.
- Runtime, on the user's machine: Linux or WSL2, bubblewrap, jq, Node 22.19 or newer, uv, curl. No new repo dependencies.
