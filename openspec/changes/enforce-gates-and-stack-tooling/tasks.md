# Tasks

## 1. Gate script

- [x] 1.1 Add `skills/agent-setup/context-hooks/kit/quality-gate.sh` and `gates.txt.example`, writing a scratch-repo
  test script first. Verify: the tests cover every scenario of the first five `quality-gate` requirements, including no
  `jq`, a command over the time limit, and output containing `No such file`; `bash -n` and `shellcheck` pass
- [x] 1.2 Try it in a real Claude Code session in a scratch repo with a failing gate. Verify: the agent is sent back,
  and an unchanged second stop goes through with the message
- [x] 1.3 Document it in `context-hooks/SKILL.md` (what ships, wiring, opting out, testing) and bump its version.
  Verify: the documented commands run as written

## 2. developer-flow

- [x] 2.1 Add the dead-code row, what enforces the gates, the no-hooks rule and the no-weakening rule; bump the version.
  Verify: both scenarios of "The workflow states what enforces the gates" are answered by the text

## 3. dotnet-webapi

- [x] 3.1 Add the agent-tooling section (pinned marketplace, four plugins, language server disclosure, teammate command,
  other agents), the FastEndpoints precedence rule and the gate commands; bump the version. Verify: in a scratch repo
  the marketplace adds at the pin and all four plugins install at project scope
- [x] 3.2 Run the three gate commands on a minimal `.slnx` with a test project. Verify: they pass when clean, and each
  fails on a matching defect

## 4. fe-ssr-tanstack and nx-monorepo

- [x] 4.1 Scaffold the template in the scratch directory and settle what knip needs on it. Verify: knip exits zero on
  the scaffold and non-zero once an unused export is added
- [x] 4.2 Add knip (dependency, script, verify step), the pinned `typescript-magician` install and the gate
  commands to the prompt; bump the version. Verify: the install command, copied from the prompt, produces the skill
  folder and lock file
- [x] 4.3 Add `typecheck` and `knip` to the PR gate in `prompts/nx-monorepo/PROMPT.md` and give the workspace gate
  command; bump the version. Verify: it matches the command in `design.md`

## 5. First commit

- [x] 5.1 Regenerate `catalog.json` and `.claude-plugin/marketplace.json`. Verify: catalog validation, `nx affected`
  lint, test and build, `markdownlint-cli2` and `openspec validate --strict` all pass; then commit groups 1 to 4

## 6. setup-flow

- [x] 6.1 Add gate discovery, approval, writing `gates.txt`, wiring the Stop hook and the merge rule. Verify: a dry run
  against a scratch repo gives one hook entry, and a re-run adds no second one
- [x] 6.2 Add the .NET marketplace offer, the Claude Code version check and the teammate command to plugin detection.
  Verify: the resulting `settings.json` matches the shape in the Claude Code docs
- [ ] 6.3 Move `--ref` to the commit from 5.1, bump the version, regenerate the catalog, and commit. Verify: once 5.1
  is on GitHub, the documented install command delivers `quality-gate.sh`

## Workflow follow-up

- Pushing is the owner's step. 6.3 can only be verified after the first commit is pushed.
- Archive the change after the owner has approved and tried it.
