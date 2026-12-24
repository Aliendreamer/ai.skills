# Proposal

## Why

Agents write migrations, queries and database roles that work locally and then lock tables, exhaust connections or
expose personal data in production. The store has no Postgres skill. The user wants The Postgres Guy's 15 "house
rules" made into one.

## What Changes

- New skill `skills/quality/postgres-rules/` that covers the 15 rules: why each matters, what to do, and when it does
  not apply. Agents use it while writing migrations, queries and roles, and to review a repo.
- `postgres-check.sql`: a read-only report of the settings, grants and table health that a repo can't show. The user
  runs it and pastes the result, so the agent never gets a connection string.
- A restore drill checklist, because neither check can prove that a backup restores.

Not included: general query and schema tuning, which vendor skills such as Supabase's already cover. The skill links
to them.

## Capabilities

### New Capabilities

- `postgres-rules`: what the Postgres rules skill covers, how a repo is reviewed against it, and what the database
  check reports and never does.

### Modified Capabilities

<!-- None. -->

## Impact

- New: `skills/quality/postgres-rules/` (`SKILL.md`, `postgres-check.sql`) and `scripts/test-postgres-rules.sh`.
- Edited: `README.md`, and the generated `catalog.json` and `.claude-plugin/marketplace.json`.
- Tests need Docker. The skill itself needs only a SQL client. No new repo dependencies.
