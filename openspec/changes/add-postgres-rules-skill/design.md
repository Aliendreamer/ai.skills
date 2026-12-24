# Design

## Context

The source is a 15-line list. As written it leaves out what makes several rules fail in practice. The points below were
tested on Postgres 15, 18 and 19 or read in upstream docs.

| Rule | What the skill has to add | Source |
| --- | --- | --- |
| 1 | A waiting `ALTER TABLE` also blocks every later `SELECT` on the table | tested |
| 2 | `CONCURRENTLY` fails in a transaction, and several statements sent as one string count as one | tested |
| 2 | A `lock_timeout` during the build leaves an invalid index, so rule 1's timeout must be off for it | tested |
| 2 | It is not supported on a partitioned parent | tested |
| 2 | Npgsql's `IsCreatedConcurrently()` leaves the transaction itself, but fails in idempotent scripts | Npgsql source |
| 3 | Postgres 19 has `REPACK (CONCURRENTLY)`; older versions need `pg_repack` or `pg_squeeze` | tested on 19 |
| 5 | A role can turn off its own `statement_timeout` | tested |
| 6 | Transaction pooling never supports `SET`, `LISTEN` or session advisory locks | PgBouncer features page |
| 8 | `BUFFERS` is on by default with `ANALYZE` from 18, not in 15 | tested |
| 9 | `EXPLAIN (GENERIC_PLAN)` works in 18 and 19, not 15; 19 counts generic plans in `pg_stat_statements` | tested |
| 12 | A role can turn off its own `default_transaction_read_only` and write | tested |

## Goals / Non-Goals

**Goals:** rules an agent can apply while writing, a repo review, and a database report that needs no agent access.

**Non-Goals:** query and schema tuning beyond the 15 rules, changing a database, installing PgBouncer or backup tools.

## Approaches

- **A. Repo review only.** Simple, but it can't see timeouts, grants or autovacuum settings.
- **B. Repo review plus a SQL report the user runs.** Chosen by the user. It covers what the repo can't show and
  keeps rule 11.
- **C. The agent connects to the database.** Rejected: it breaks rule 11.

## Decisions

- **One new skill in `quality`,** next to the other audits. It is guidance as well as an audit, so its description
  triggers on writing migrations too.
- **The check is one `SELECT` in a `READ ONLY` transaction.** It works in any SQL client and in `psql -f`. It does not
  set `statement_timeout` itself: that would hide the server's value, which it has to report.
- **It reads catalogs only.** Nothing in it takes a lock that blocks application queries.
- **It pins `search_path` to `pg_catalog`.** It is often run as a superuser, and a function planted in `public` would
  otherwise run with those rights.
- **Roles are judged by grants, not by name.** A role that can read and not write is treated as a reporting or AI role
  for rules 5 and 13. For others the row is `INFO`, and the agent asks the user what the role is for.
- **Grants through membership count,** including roles that need `SET ROLE`, because the role can still use them.
- **Personal data is found by column name.** It is a hint: it misses oddly named columns, and the skill says so.
- **Superusers are listed, not judged.** Every server has at least one; the agent asks whether an app uses it.
- **The user runs it in a separate terminal,** not with `!`, which would put the connection string in the conversation.

## Risks / Trade-offs

- `SECURITY DEFINER` functions can write on behalf of a read-only role, and the check doesn't analyse them. The skill
  states this limit.
- The report covers one database. The skill says to run it once for each.
- On servers with very many tables and roles the grant checks take longer. They can be cancelled safely.
