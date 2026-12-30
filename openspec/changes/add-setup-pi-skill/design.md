# Design

## Context

The setup was built and used on one WSL2 machine first, with its own databases and local model. For the store, everything
that belongs to that machine was taken out. What a person has on theirs goes in their own `config.conf` and lists.

## Goals / Non-Goals

**Goals:** the same setup on every machine; one folder that controls it; a person's changes survive an update; the
project's existing file rules count for Pi as well; low context cost.

**Non-Goals:** limiting the network; protecting secrets inside a project that no rule names; Docker inside Pi by default; macOS and
native Windows.

## Decisions

- **bubblewrap around the whole process**, not a container and not a Pi plugin. Plugins leave out MCP servers. A container
  needs its own copy of every tool and can't share `localhost` simply. Anthropic's sandbox-runtime always cuts the network.
- **One folder, `~/projects/pi`.** Our code is replaced on update. `config.conf`, `pi-*.txt`, `pi-*.json` and
  `pi-instructions.md` belong to the owner: kept once they are changed, with a message when ours differ. An unchanged one follows the setup.
- **Rules come from the project's `.claude/settings.json`** (`denyRead`, `Read(...)` denies) and the owner's
  `pi-hidden.txt`, and the user's own `~/.claude/settings.json`. Matching files are covered with `/dev/null`, and the folders
  above them are mounted, so that they can't be renamed. When in doubt, a rule hides more.
- **Of the system, only named folders are shown.** A list of what to hide missed other disks and Windows drives outside `/mnt`.
- **Outside the sandbox, programs come only from folders where Pi can't write**: the system's and hidden ones in the home.
- **Links are not trusted where Pi can write.** One in Pi's home where something is mounted stops the start. A rule also
  counts through a linked folder of the project.
- **Newer versions than asked for** replace packages with known holes, with `overrides` in `install_pi.sh` and the lock files.
- **Docker only when the owner asks for it**, with `PI_DOCKER=1` for one start or saved in `config.conf`. It undoes the
  sandbox, so it is off by default and `pi` warns at every start. A saved choice doesn't stop Pi while Docker is off.
- **Languages are switched off by command, not hidden.** `pi-off.sh` takes the place of `npm`, `python3` and so on in the
  first folder of the PATH. Hiding the programs would break Pi, Serena and system tools that need them, so it is no lock.
- **Pi can write in the project, so nothing found there may open a folder outside it** or switch a rule off. Links,
  unreadable rules and closed folders stop the start with a message.
- **`config.conf` becomes environment variables** and the file itself is hidden. Pi can still read the values it runs with.
- **MCP servers are optional.** One with an address is left out while it doesn't answer, because Pi would show an error at
  every start. `onlyWith` limits one to projects whose `.mcp.json` has a given text.
- **Hints instead of refusals.** A refused call shows as an error to the user. The call runs, and its result says once per
  session what to use next time. Text already in the context is never changed, so it stays cached.
- **`allowRead` counts only where Pi can't have written it.** Settings files that exist are read-only for Pi, but it can make
  one where there is none. Empty files in every project would prevent that, and show up in git. A new file can only add rules.

## Risks / Trade-offs

- What was ever committed stays readable through git. All projects share Pi's home folder with its chats and extensions;
  a home for each would split them. The README says both.
- Files created or renamed while Pi runs are not hidden until the next start. The README says so.
- Pinned versions of Pi and its plugins age. They are in `install_pi.sh` and
  `pi-plugins.txt`, with everything they need in `lock`: a new version means new lock files.
- Starting in a folder with many projects takes a few seconds, because every rule is looked up each time.
