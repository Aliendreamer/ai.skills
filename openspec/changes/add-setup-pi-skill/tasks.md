# Tasks

## 1. Skill

- [x] 1.1 Take everything that belongs to one machine out of the setup; add `config.conf` and `--prepare`
- [x] 1.2 `SKILL.md`: look, ask, explain, prepare, fill in, install, check, go on
- [x] 1.3 `scripts/test-setup-pi.sh` covers the install, the sandbox, the MCP rules and the extensions
- [x] 1.4 Independent review of the sandbox and the install; every confirmed finding has a test

- [x] 1.5 Audit with the real bubblewrap: every hole found has a test, and the README names what stays open
- [x] 1.6 Docker for one start with `PI_DOCKER=1`
- [x] 1.7 Docker, .NET, Node.js and Python as saved choices in `config.conf`, asked once by the skill
- [x] 1.8 The other projects read-only, without their hidden files; questions only before destructive commands
- [x] 1.9 `/goal`: go on until a goal is met, with an optional check

## 2. Store

- [x] 2.1 `README.md` entry; regenerate `catalog.json` and `.claude-plugin/marketplace.json`
- [x] 2.2 `pnpm validate`, `pnpm lint:md`, `pnpm format:check`, tests and `openspec validate add-setup-pi-skill --strict`

## 3. Trial

- [x] 3.1 `pi check` passes on a real machine with this version
- [ ] 3.2 The skill is followed once from the start by an agent
