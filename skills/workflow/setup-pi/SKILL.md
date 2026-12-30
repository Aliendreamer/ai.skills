---
name: setup-pi
description: "Use when installing, changing, checking or removing the Pi coding agent (pi.dev) on a Linux or WSL2 machine: sets it up in ~/projects/pi inside a bubblewrap sandbox where Pi can change only the project it starts in and read the ones next to it, with Claude or local Ollama models, plugins, MCP servers and files to hide. Asks what to set up, explains each step before doing it, and offers the checks. Trigger terms - setup pi, install pi, pi coding agent, pi sandbox, pi check, pi plugins, pi-hidden, pi config.conf."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [pi, coding-agent, sandbox, bubblewrap, ollama, claude, mcp, setup]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: Aliendreamer
---

# Setup Pi

Sets up Pi, a coding agent for the terminal, in one folder (`~/projects/pi`) with a `pi` command that always starts
it in a sandbox. The files are next to this SKILL.md, called `<skill-dir>` below. `README.md` there has the details:
read the part you need, not all of it.

**Assume nothing about the machine or the person.** Look or ask: which models, which folder, what else runs there.

## Guards

- **Never ask for a token or key in the chat, and never read `config.conf`** once it exists. The user types secrets
  into that file themselves.
- **Never run `sudo`.** Give the user the exact command.
- **Never overwrite the owner's files**: `config.conf`, `pi-*.txt`, `pi-*.json`, `pi-instructions.md`. The installer
  keeps them too. Change only what the user agreed to.
- If a command can't run here (your own sandbox, no network, no write access), hand it to the user and wait for the
  output. Don't look for a way around.

## Steps

1. **Look.** Linux or WSL2? If not, stop: the sandbox needs it. Which of `bwrap jq node npm uv python3 curl claude
   ollama dotnet bat delta glow` are there? Node must be 22.19 or newer. Is there already a Pi: `type -a pi`,
   `~/projects/pi`? One that isn't from this setup starts without a sandbox: say so, and ask what to do with it. If
   this setup is already there, ask whether to update, change or check it, and skip what isn't needed.

2. **Ask what to set up.** In one go, with your suggestion for each:

   | Question | Goes in |
   | --- | --- |
   | Folder, if not `~/projects/pi` | `PI_DIR` in front of the installer |
   | Models: Claude subscription, local ones in Ollama (which, at what address), or both. Which one first? | `config.conf` |
   | Files Pi must never read, in any project, such as `.env` | `pi-hidden.txt` |
   | A SearXNG for web search, if they run one | `config.conf` |
   | MCP servers Pi should have, and in which projects | `pi-mcp.json` |
   | Docker in Pi: never, for one start when needed (`PI_DOCKER=1 pi`), or always. Suggest never | `config.conf` |
   | .NET, Node.js, Python: which may Pi use? Suggest the ones that are installed | `config.conf` |
   | May Pi read the other projects next to its folder (`~/projects`)? Read-only, without the files their rules hide | `config.conf` |
   | Plugins to leave out or add. Show the list with a few words on each | `pi-plugins.txt` |

3. **Explain, then wait for a yes.** Say in plain words what will happen:
   - what goes where: about 1 GB in that folder, and one link, `~/.local/bin/pi`
   - what Pi can reach: the project it starts in, the other projects next to its folder (only to read, and not with
     `PI_SIBLINGS=0`), the network and `localhost`. What it can't: the rest of the home folder, other disks, Windows
     drives, Docker
   - when Pi asks: before commands that destroy something, such as `rm -rf` or `git reset --hard`. The rest runs without
     a question
   - what stays open: a secret in any of these projects that no rule names, one that was ever committed,
     the keys Pi runs with, and the chats of other projects, because all share one home folder
   - what the user has to do: packages that need `sudo`, and the token

   If they want Docker in Pi, say before the yes that it opens the whole machine, also the hidden files: for that
   session, or in every project if they save it.

4. **Prepare.** `bash <skill-dir>/install_pi.sh --prepare` puts the files in place and downloads nothing. If it says
   that a file of the owner differs, show the difference and ask.

5. **Fill in.** Write the agreed changes to the lists. For `config.conf`, tell the user which lines to set. For Claude
   that is: run `claude setup-token` and paste what it prints after `CLAUDE_CODE_OAUTH_TOKEN=`. For a local model:
   `ollama pull <model>`; it must support tools. The choices from step 2 are `1` or `0` after `PI_DOCKER=`, `PI_DOTNET=`,
   `PI_NODE=`, `PI_PYTHON=` and `PI_SIBLINGS=`. An older `config.conf` doesn't have these lines: the user adds
   the ones they want to change.

6. **Install.** `<folder>/install_pi.sh`. If it stops, show the message, fix the cause and run it again: it continues
   with what is already there.

7. **Offer the check.** `pi check`, run in a project, shows that what must be hidden is hidden, and that the models,
   Serena and the browser work. It starts a sandbox and calls the chosen models once. Ask before running it. If it can't
   run here, the user runs it in their own terminal.

   Explain every `FAIL` with its cause and the fix. Don't call the setup done while one is open, unless the user chose to
   leave it.

8. **Show how to go on.** `cd <project> && pi`, `pi -c` for the last chat, `/goal <what must be true>` to let Pi work
   until it is, `/trust` once in a project with skills. All later changes happen in the folder: settings and rules
   count at the next start, the plugin list after `pi install`.

## Change, update, remove

- **Change:** edit the file from the table in step 2. After a change of the plugin list: `pi install`.
- **Update:** run steps 4, 6 and 7 with the newer skill. Our code is replaced, the owner's files stay.
- **Remove:** the user deletes the folder and the link `~/.local/bin/pi`. Say first that `home` in it has their chats.
