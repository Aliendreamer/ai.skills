# setup-pi

## ADDED Requirements

### Requirement: The user chooses and agrees first

The skill SHALL look at the machine, ask what to set up, explain what will be installed, what Pi can and cannot reach and
what stays open, and wait for agreement before it installs. It SHALL NOT assume models, services or folders. It SHALL NOT
ask for a token in the chat, read an existing `config.conf` or run `sudo`.

#### Scenario: First setup

- **WHEN** a user asks to set up Pi
- **THEN** the skill asks about models, hidden files, MCP servers, plugins, Docker and languages, explains the steps and waits for a yes

#### Scenario: A missing system package

- **WHEN** bubblewrap is not installed
- **THEN** the skill gives the user the exact command and does not run it

### Requirement: One folder that belongs to its owner

The installer SHALL put everything in `~/projects/pi`, or the folder in `PI_DIR`, and link the `pi` command to it. It SHALL
keep the lists and rules that the owner changed, and `config.conf`, on every later run and name the ones that differ. It SHALL NOT replace a
`pi` command that is another program, also when that is a link, nor write in a folder that has something else in it. It SHALL
say so when another `pi` comes first on the PATH.

#### Scenario: Update after own changes

- **WHEN** the owner removed a plugin from the list and runs a newer version of the setup
- **THEN** the scripts are replaced, the list is unchanged and the installer says that it differs

#### Scenario: Prepare first

- **WHEN** the installer runs with `--prepare`
- **THEN** the files are in place, nothing is downloaded, and the installer in that folder completes the installation

#### Scenario: A pi from npm

- **WHEN** `~/.local/bin/pi` is a link that npm made
- **THEN** it stays, and the installer says how to start this one

#### Scenario: Without .NET 10

- **WHEN** .NET is missing or too old
- **THEN** the installation completes without Serena's helper for C#, and says so

### Requirement: Installing runs no code of packages

The installer runs outside the sandbox. It SHALL NOT run install scripts of packages, and SHALL install the versions and
checksums from the lock files of the setup. A package that has no ready-made form SHALL be named in the installer, with its
source and its builder in the lock files.

#### Scenario: A package with an install script

- **WHEN** a plugin, or a package that it needs, has a `postinstall` script
- **THEN** the package is installed and the script does not run

### Requirement: Settings per machine

`config.conf` SHALL be ignored by git, readable only by its owner and hidden from Pi. Each setting SHALL reach Pi as an
environment variable and SHALL NOT replace a variable that the sandbox sets. Pi SHALL NOT start with a line that can't be
read, and the message SHALL name the line number, not its content.

#### Scenario: A line with a missing quote

- **WHEN** line 9 of `config.conf` has an opening quote and no closing one
- **THEN** Pi does not start, and the message names line 9 without showing its value

### Requirement: The sandbox shows only the project

Pi SHALL see the project it starts in, named folders of the system and its own tools read-only, and its own home folder. It
SHALL NOT see the rest of the user's home folder, other disks, Windows drives, passwords in the user's git settings or,
unless the user asks for it, the Docker socket. No program from a folder where Pi can write SHALL run outside the sandbox. The setup's own folder and the project's rule files
SHALL be read-only for it.

#### Scenario: Started in the home folder

- **WHEN** the user starts `pi` in the home folder or above it, also when `HOME` is a link, in a system folder, on a Windows
  drive or in a Windows profile
- **THEN** it refuses

#### Scenario: A planted link

- **WHEN** Pi's own home has a link where the sandbox mounts something
- **THEN** `pi` does not start and the message names the link

#### Scenario: A planted program

- **WHEN** the PATH has a folder of a project, and Pi left a `jq` there
- **THEN** `pi` starts the one of the system

#### Scenario: Docker for one start

- **WHEN** the user runs `PI_DOCKER=1 pi`
- **THEN** Pi has the Docker socket until it ends, with a warning that this opens the whole machine

#### Scenario: Docker as a saved choice

- **WHEN** `config.conf` has `PI_DOCKER=1`
- **THEN** Pi has the Docker socket at every start, each time with the warning
- **AND** `PI_DOCKER=0 pi` starts without it
- **AND** while Docker isn't running, Pi starts without it and says so

#### Scenario: A machine without .NET

- **WHEN** `dotnet` is not installed
- **THEN** no other folder is opened in its place

### Requirement: The owner chooses the languages

Pi SHALL have the installed .NET, Node.js and Python, unless the owner sets `PI_DOTNET`, `PI_NODE` or `PI_PYTHON` to `0` in
`config.conf` or for one start. The commands of a language that is off SHALL fail with a message that names the setting. Pi's
own Node and plugins SHALL keep working. A value other than `1` or `0` SHALL stop the start, without showing the value.

#### Scenario: Python is switched off

- **WHEN** `config.conf` has `PI_PYTHON=0` and Pi runs `python3` or `uv`
- **THEN** the command fails and names `PI_PYTHON=0`
- **AND** `PI_PYTHON=1 pi` has Python for that start

#### Scenario: Node.js is switched off

- **WHEN** `config.conf` has `PI_NODE=0`
- **THEN** `npm` and the other package managers fail, and Pi and its plugins still start

### Requirement: The project's file rules apply

Files that match `denyRead` or a `Read(...)` deny in the `.claude` settings of the project, of a project in it or of a
folder above it, of the user or of their organization, and files in `pi-hidden.txt`, SHALL be unreadable for Pi in the
working copy. Pi SHALL NOT be able to rename a folder above such a file. Pi SHALL NOT start when a rule file of a project is a
link, when one can't be read, or when a folder can't be searched for rules. A rule that isn't applied SHALL cause a message.

#### Scenario: A rule with folders in the middle

- **WHEN** a project denies `src/**/.env`
- **THEN** both `src/.env` and `src/x/y/.env` are hidden

#### Scenario: A rule for the whole project

- **WHEN** a rule such as `Read(./**)` or `denyRead: ["."]` hides the whole project and no `allowRead` gives it back
- **THEN** Pi does not start and the message names the rule and its file

#### Scenario: An allowRead that Pi could have written

- **WHEN** a project hides all of itself, and a new settings file in the folder above it has an `allowRead` for that project
- **THEN** the project stays hidden, with a message that names the file
- **AND** the same `allowRead` in the user's own settings opens it

#### Scenario: Pi can't undo a rule

- **WHEN** the user denies all projects and gives one back, and a settings file in that one gives back all projects
- **THEN** `pi` started above it still refuses

#### Scenario: A rule through a linked folder

- **WHEN** `config` is a link to `deploy/conf` and a rule names `config/secret.json`
- **THEN** the file can't be read by either path

#### Scenario: A rule about .git

- **WHEN** a rule names a file in `.git`
- **THEN** that file is hidden
- **AND** a rule for all of `.git` is not applied, with a message

#### Scenario: A rule about node_modules

- **WHEN** a rule names `node_modules` or something in it
- **THEN** it is not applied, with a message

#### Scenario: A removed link

- **WHEN** a rule hides a file through a link and Pi removes that link
- **THEN** the file is still hidden at the next start, and the message says how the owner can change that

#### Scenario: A rule in a worktree

- **WHEN** a rule names a file in `.git` and `pi` starts in a worktree
- **THEN** the file can't be read in the `.git` of the main copy

#### Scenario: A worktree of a hidden project

- **WHEN** a rule hides the main copy of a worktree and no `allowRead` of the user gives its `.git` back
- **THEN** `pi` starts without that `.git` and says why git doesn't work

#### Scenario: A closed folder

- **WHEN** a folder in the project has no read permission for its owner
- **THEN** Pi does not start and the message names the folder

### Requirement: Optional MCP servers

An MCP server with an address SHALL be left out while it doesn't answer. One with `onlyWith` SHALL be left out in projects
whose `.mcp.json` doesn't have that text.

#### Scenario: The service is off

- **WHEN** a configured server doesn't answer at the start
- **THEN** Pi starts without it and without an error

### Requirement: Steering without refusing

Pi SHALL get a hint, once per session, when it searches or reads files with bash or code with `grep`. The call itself SHALL
run. Of a code file with more than 300 lines read whole, it SHALL get the first 300 and how to find the rest. A long result
with the same text as an earlier one SHALL become a short note.

#### Scenario: Search with bash

- **WHEN** Pi runs `grep -rn foo src` in bash
- **THEN** it gets the result and a hint to use its own tool next time, and no error is shown

### Requirement: A check from the inside

`pi check` SHALL try from inside the sandbox that hidden files and folders can't be read and that writing, git and the
chosen models and tools work. It SHALL print one line for each and exit with an error when one fails.

#### Scenario: Only a local model

- **WHEN** `PI_MODEL` has no Claude model
- **THEN** the check does not try Claude
