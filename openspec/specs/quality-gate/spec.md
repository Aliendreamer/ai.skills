# quality-gate Specification

## Purpose

Defines how a repository's quality gates are listed, run and enforced, so that an agent cannot quietly finish a change
while the repository's own checks are failing.

## Requirements

### Requirement: Gate commands are project-owned

The gate SHALL run the commands in a project-owned list, one command per line, from the repository root. Blank lines
and lines starting with `#` SHALL be ignored. A missing or empty list SHALL mean the gate does nothing. Refreshing the
hook scripts SHALL NOT overwrite the list.

#### Scenario: Listed commands run

- **WHEN** the agent tries to finish and the list holds two commands
- **THEN** both run from the repository root

#### Scenario: No list opts out

- **WHEN** the list is missing, empty, or holds only comments
- **THEN** the agent finishes normally and nothing is run

#### Scenario: Scripts are refreshed

- **WHEN** the hook kit is installed again over an existing setup
- **THEN** the repository's list is unchanged

### Requirement: A failing gate sends the agent back to work

When any gate command exits non-zero, the gate SHALL prevent the agent from finishing and SHALL tell it which commands
failed, with the end of their output. Every command SHALL run even when an earlier one failed. The block SHALL NOT
depend on what the failing command printed.

#### Scenario: One command fails

- **WHEN** the first of three commands fails
- **THEN** all three run, the agent is not allowed to finish, and it is told which command failed and why

#### Scenario: All commands pass

- **WHEN** every command exits zero
- **THEN** the agent finishes and no text is added to the conversation

#### Scenario: Output resembles a missing script

- **WHEN** a failing command prints `No such file or directory`
- **THEN** the agent is still not allowed to finish

### Requirement: A gate that cannot complete is not a pass

The gate SHALL limit its own running time to less than the hook's timeout, and SHALL report a command that exceeds the
limit as failed. A missing optional helper program SHALL NOT turn a failing gate into a passing one.

#### Scenario: Command runs too long

- **WHEN** a command is still running when the gate's time limit is reached
- **THEN** it is stopped and reported to the agent as failed by timeout

#### Scenario: jq is missing

- **WHEN** a command fails on a machine without `jq`
- **THEN** the agent is still not allowed to finish and is told where the output was saved

### Requirement: An unchanged passing tree is not checked again

The gate SHALL skip its commands when the commit, the uncommitted and untracked content, and the gate list are all the
same as when the gate last passed.

#### Scenario: Conversation-only turn

- **WHEN** the gate passed and the agent finishes again without changing a file
- **THEN** no command runs

#### Scenario: Untracked file edited

- **WHEN** the gate passed and an untracked file that git does not ignore then changes
- **THEN** the commands run again

### Requirement: The gate cannot trap the agent

When the agent was already sent back by the gate and tries to finish again without changing anything, the gate SHALL
let it finish and SHALL show the user that the gates are still failing.

#### Scenario: Agent cannot fix the failure

- **WHEN** the gate failed, the agent was sent back, and it finishes again with an identical tree
- **THEN** it is allowed to finish and the user sees a message naming the failing commands

#### Scenario: Agent changed something

- **WHEN** the gate failed, the agent edited a file, and it finishes again
- **THEN** the commands run again

### Requirement: The user approves the gate list

`setup-flow` SHALL derive the gate commands from the repository's own CI configuration and scripts, SHALL show them to
the user, and SHALL write the list and wire the hook only after the user agrees.

#### Scenario: User approves

- **WHEN** the user approves the proposed commands
- **THEN** the list is written, the hook is wired, and the report names both

#### Scenario: User declines

- **WHEN** the user declines
- **THEN** neither the list nor the hook is added, and the rest of the setup completes

#### Scenario: Setup is re-run

- **WHEN** `setup-flow` runs in a repository that already has the hook and a list
- **THEN** the hook is not added twice and the existing list is kept unless the user approves a change

### Requirement: The workflow states what enforces the gates

`developer-flow` SHALL include dead-code detection among its gate categories, SHALL say that the hook enforces the
gates only where it is installed, and SHALL require the agent to run the gates itself everywhere else. It SHALL forbid
making a gate pass by removing or weakening it.

#### Scenario: Agent without hooks

- **WHEN** `developer-flow` is followed by an agent that has no Stop hook
- **THEN** it instructs the agent to run every gate and read the output before reporting the change done

#### Scenario: Gate fails

- **WHEN** a listed gate fails
- **THEN** the agent fixes the cause, and changes the gate list only when the user asks
