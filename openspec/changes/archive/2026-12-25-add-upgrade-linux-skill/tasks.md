# Tasks

## 1. Script

- [x] 1.1 `skills/workflow/upgrade-linux/upgrade-check.sh` with `--root DIR` and `--help`; read-only; one line per
  check (OK / WARN / BLOCK + hint); exit non-zero on BLOCK. Verify: `bash -n` and `shellcheck` pass
- [x] 1.2 Scratch-tree tests with `--root`: `Prompt=never` blocks and exits non-zero; `*.distUpgrade` files are listed;
  a pin file is listed; a clean tree exits 0
- [x] 1.3 Run against the real `/` on this machine: it changes nothing and reports the real sources

## 2. Skill

- [x] 2.1 `skills/workflow/upgrade-linux/SKILL.md`: frontmatter per the catalog schema, the ordered steps, the
  troubleshooting table by symptom, the file-conflict and leftovers procedures, and the guards
- [x] 2.2 Add it to the README skill list

## 3. Gates

- [x] 3.1 Regenerate `catalog.json` and `.claude-plugin/marketplace.json`; catalog validation passes
- [x] 3.2 `markdownlint-cli2` passes; `openspec validate --strict` passes
