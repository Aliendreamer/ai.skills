# postgres-rules Specification

## Purpose

Defines how the Postgres rules skill keeps migrations, queries, roles and backups safe in production, and how it checks
a live database without giving the agent access to it.

## Requirements

### Requirement: The fifteen rules

The skill SHALL cover all 15 rules under their original numbers. Each rule SHALL say why it matters, what to do, and
any case where it does not apply or needs care. The skill SHALL credit the source and use its own wording.

#### Scenario: Writing an index migration

- **WHEN** an agent adds an index to an existing table in an EF Core or plain SQL migration
- **THEN** the skill tells it to use `CONCURRENTLY`, to run that statement outside a transaction, and to check for an
  invalid index if the build fails

#### Scenario: Index on a table created in the same migration

- **WHEN** the table is created in the same migration as its index
- **THEN** the skill accepts a plain `CREATE INDEX`

### Requirement: Repo review

The skill SHALL describe how to review migrations, queries and configuration against the rules, and SHALL report each
finding with its rule number, file and line, reason and fix. It SHALL list the rules that the review could not check.

#### Scenario: Only the repo is available

- **WHEN** a repo is reviewed without a database report
- **THEN** rules that depend on the database are listed as not checked, not as passed

### Requirement: The database check is read-only and run by the user

`postgres-check.sql` SHALL run in a read-only transaction, read only system catalogs and statistics, and never read
rows from user tables. The skill SHALL have the user run it outside the agent's session, and SHALL NOT ask for a
connection string or password.

#### Scenario: Running the check

- **WHEN** the user runs the file with `psql`
- **THEN** it prints one result table and changes nothing in the database

#### Scenario: Another role planted a function

- **WHEN** a role has created a function in `public` that matches a built-in function the check calls
- **THEN** the check calls only the built-in function

#### Scenario: Agent finds a connection string

- **WHEN** the repo or environment holds a connection string
- **THEN** the skill tells the agent not to use it to run the check

### Requirement: The report contains no query text or row data

The report SHALL contain only settings, counts, and the names of roles, schemas, tables, columns and indexes.

#### Scenario: A session is idle in a transaction

- **WHEN** a session has been idle in a transaction for over a minute
- **THEN** the report shows its role, process id and age, and not its query

### Requirement: What the check reports

Each row SHALL have a status of `WARN`, `UNKNOWN`, `INFO` or `OK`, a rule number, the item and the finding. The check
SHALL cover rules 1, 2, 4, 5, 6, 7, 11, 12, 13, 14 and 15 as far as SQL can show them.

#### Scenario: Timeout set at different levels

- **WHEN** a timeout is set for the role, the database or the server
- **THEN** the check uses the value that Postgres would apply to that role in this database

#### Scenario: Read-only role that can still write

- **WHEN** a role has `default_transaction_read_only = on` and write grants, its own or through another role
- **THEN** the check warns under rule 12

#### Scenario: Read-only role that can write through a view

- **WHEN** a role has `default_transaction_read_only = on` and a write grant on an updatable view
- **THEN** the check warns under rule 12 and names the view

#### Scenario: Read-only role that sees personal data

- **WHEN** a role without write grants can read a table column whose name suggests personal data or a secret
- **THEN** the check warns under rule 13 and names the column

#### Scenario: Role is limited to masked views

- **WHEN** a role can read a view over such a table and not the table itself
- **THEN** the check does not warn under rule 13 for that role

#### Scenario: Failed concurrent index build

- **WHEN** an invalid index exists
- **THEN** the check warns under rule 2 and names it

### Requirement: Missing permission is not a pass

When the role that runs the check can't see something, the check SHALL report it as `UNKNOWN` and say what is needed.

#### Scenario: Run by an ordinary role

- **WHEN** the check runs as a role without `pg_read_all_stats`
- **THEN** it finishes without an error and reports idle transactions as `UNKNOWN`

### Requirement: Supported versions

The check SHALL run on every Postgres version that is supported upstream, currently 15 to 19.

#### Scenario: Oldest and newest version

- **WHEN** the check runs on Postgres 15 and on Postgres 19
- **THEN** it finishes without an error on both

### Requirement: Restore drill

The skill SHALL give a restore drill checklist and SHALL NOT report backups as verified unless a restore was run.

#### Scenario: Archiving is on

- **WHEN** the database check shows that WAL archiving works
- **THEN** the skill still reports rule 14 as unproven until a restore drill has been done
