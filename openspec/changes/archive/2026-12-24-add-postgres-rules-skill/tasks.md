# Tasks

## 1. Database check

- [x] 1.1 Write `scripts/test-postgres-rules.sh` with failing cases against throwaway Postgres 15, 18 and 19
  containers: a database with every fault, a healthy one, and a run as an ordinary role. Verify: it fails only because
  the SQL file is missing
- [x] 1.2 Write `postgres-check.sql`. Verify: all cases pass on the three versions, and the database is unchanged

## 2. Skill

- [x] 2.1 Write `SKILL.md`: the 15 rules, repo review, database check, restore drill, report format. Verify: every SQL
  example runs on the versions it names, and the search patterns find a planted fault

## 3. Store

- [x] 3.1 Add it to `README.md`, regenerate the catalog. Verify: catalog validation, markdownlint, shellcheck and
  `openspec validate --strict` pass
