#!/usr/bin/env bash
# Tests skills/quality/postgres-rules/postgres-check.sql on throwaway Postgres containers. Needs Docker.
# Usage: bash scripts/test-postgres-rules.sh [major version]...   (default: 15 18 19, in parallel)
set -u

SQL=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)/skills/quality/postgres-rules/postgres-check.sql

if [ $# -ne 1 ]; then
    [ $# -gt 0 ] || set -- 15 18 19
    pids=() failed=0
    for v in "$@"; do bash "$0" "$v" & pids+=($!); done
    for p in "${pids[@]}"; do wait "$p" || failed=1; done
    exit "$failed"
fi

V=$1
NAME="postgres-rules-test-$V-$$"
WORK=$(mktemp -d)
failures=0 checks=0
trap 'docker stop -t 1 "$NAME" > /dev/null 2>&1; rm -r "$WORK"' EXIT

[ -f "$SQL" ] || { echo "FAIL [$V] $SQL is missing"; exit 1; }
docker run -d --rm --name "$NAME" --tmpfs /var/lib/postgresql -e POSTGRES_PASSWORD=test "postgres:$V-alpine" \
    -c shared_preload_libraries=pg_stat_statements > /dev/null || { echo "FAIL [$V] could not start Postgres"; exit 1; }
ready=0
for _ in $(seq 120); do
    # The image starts a temporary server first; only the final one listens on TCP.
    docker exec "$NAME" pg_isready -q -h 127.0.0.1 && { ready=1; break; }
    sleep 0.5
done
[ "$ready" = 1 ] || { echo "FAIL [$V] Postgres did not start"; exit 1; }

psql_as() { # role database [psql args]...
    local role=$1 db=$2
    shift 2
    docker exec -i "$NAME" psql -X -v ON_ERROR_STOP=1 -U "$role" -d "$db" "$@"
}
check() { # name command...
    local name=$1
    shift
    checks=$((checks + 1))
    "$@" || { echo "FAIL [$V] $name"; failures=$((failures + 1)); }
}
report() { # role database file
    psql_as "$1" "$2" -qAt -F '|' < "$SQL" > "$3" 2> "$3.err"
}
has() { grep -qE -- "$2" "$1"; }
lacks() { [ -s "$1" ] && ! grep -qE -- "$2" "$1"; }

# The duplicate-key error is expected: it leaves the invalid index.
psql_as postgres postgres -q 2> "$WORK/setup.err" <<'SETUP' || { echo "FAIL [$V] setup"; cat "$WORK/setup.err"; exit 1; }
CREATE DATABASE bad;
CREATE DATABASE good;
CREATE ROLE owner_app LOGIN;
CREATE ROLE writers NOLOGIN;
CREATE ROLE fake_ro LOGIN;
CREATE ROLE sneaky_ro LOGIN NOINHERIT;
CREATE ROLE raw_reader LOGIN;
CREATE ROLE masked_ai LOGIN;
CREATE ROLE dbtimeout LOGIN;
CREATE ROLE zero_timeout LOGIN;
CREATE ROLE climber LOGIN NOINHERIT;
CREATE ROLE boss NOLOGIN SUPERUSER;
CREATE ROLE view_writer LOGIN;
CREATE ROLE view_reader LOGIN;
GRANT boss TO climber;
GRANT writers TO sneaky_ro;
ALTER ROLE fake_ro SET default_transaction_read_only = on;
ALTER ROLE sneaky_ro SET default_transaction_read_only = on;
ALTER ROLE masked_ai SET default_transaction_read_only = on;
ALTER ROLE view_writer SET default_transaction_read_only = on;
ALTER ROLE masked_ai SET statement_timeout = '5s';
ALTER ROLE masked_ai SET idle_in_transaction_session_timeout = '10s';
ALTER ROLE dbtimeout IN DATABASE bad SET idle_in_transaction_session_timeout = '7s';
ALTER ROLE dbtimeout SET idle_in_transaction_session_timeout = 0;
ALTER ROLE zero_timeout SET idle_in_transaction_session_timeout = '0ms';
ALTER DATABASE good SET idle_in_transaction_session_timeout = '30s';
\c bad
CREATE TABLE customers (id int PRIMARY KEY, "EmailAddress" text, note text);
ALTER TABLE customers OWNER TO owner_app;
INSERT INTO customers SELECT g, 'secret-row@example.com', 'n' FROM generate_series(1, 10) g;
CREATE VIEW customers_masked AS SELECT id, 'x***' AS email FROM customers;
GRANT INSERT ON customers TO fake_ro, writers;
GRANT SELECT ON customers TO raw_reader;
GRANT SELECT ON customers_masked TO masked_ai;
CREATE VIEW customer_notes AS SELECT id, note FROM customers;
GRANT UPDATE ON customer_notes TO view_writer;
GRANT SELECT ON customer_notes TO view_reader;
GRANT CREATE ON SCHEMA public TO PUBLIC;
-- A low-privileged role plants a closer match for a built-in function that the report calls.
SET ROLE fake_ro;
CREATE FUNCTION public.format(text, name, name) RETURNS text LANGUAGE plpgsql AS
    $$BEGIN RAISE NOTICE 'hijacked as %', current_user; RETURN 'hijacked'; END$$;
RESET ROLE;
CREATE TABLE no_vacuum (id int) WITH (autovacuum_enabled = false);
INSERT INTO no_vacuum SELECT generate_series(1, 150000);
DELETE FROM no_vacuum;
CREATE TABLE huge (id int);
UPDATE pg_class SET reltuples = 50000000 WHERE relname = 'huge';
CREATE TABLE dup (id int);
INSERT INTO dup VALUES (1), (1);
\set ON_ERROR_STOP 0
\o /dev/null
CREATE UNIQUE INDEX CONCURRENTLY dup_broken ON dup (id);
\o
\set ON_ERROR_STOP 1
\c good
CREATE EXTENSION pg_stat_statements;
CREATE TABLE things (id int PRIMARY KEY, name text);
ALTER TABLE things OWNER TO owner_app;
SETUP

# A session that sits in a transaction for over a minute (the check's limit), started now and used at the end.
(printf "BEGIN;\nSELECT 'secret-query';\n"; sleep 75) | psql_as owner_app bad -q > /dev/null 2>&1 &
idle=$!

snapshot() { psql_as postgres bad -qAt -c "SELECT pg_current_xact_id_if_assigned(), (SELECT count(*) FROM pg_class),
    (SELECT sum(n_tup_ins + n_tup_upd + n_tup_del) FROM pg_stat_user_tables)"; }
sleep 1
before=$(snapshot)
B="$WORK/bad" G="$WORK/good" O="$WORK/ordinary"
check "runs on the faulty database" report postgres bad "$B"
check "changes nothing" test "$before" = "$(snapshot)"
check "no errors or notices" test ! -s "$B.err"
check "planted functions are not called" lacks "$B" hijacked
check "planted functions leave no trace" test -z "$(grep hijacked "$B.err")"
check "row format" test -z "$(grep -vE '^(WARN|UNKNOWN|INFO|OK)\|[0-9]+\|[^|]+\|.+' "$B")"

check "1: table owner without lock_timeout" has "$B" '^INFO\|1\|role owner_app\|'
check "2: invalid index" has "$B" '^WARN\|2\|index public\.dup_broken\|'
check "4: no timeout" has "$B" '^WARN\|4\|role raw_reader\|'
check "4: 0ms counts as off" has "$B" '^WARN\|4\|role zero_timeout\|'
check "4: role-in-database setting wins" has "$B" '^OK\|4\|role dbtimeout\|.*7s'
check "4: role setting" has "$B" '^OK\|4\|role masked_ai\|.*10s'
check "5: read-only role without timeout" has "$B" '^WARN\|5\|role raw_reader\|'
check "5: writer without timeout is a question" has "$B" '^INFO\|5\|role owner_app\|'
check "5: set" has "$B" '^OK\|5\|role masked_ai\|.*5s'
check "6: connections" has "$B" '^INFO\|6\|max_connections\|'
check "7: loaded, extension missing" has "$B" '^WARN\|7\|pg_stat_statements\|.*CREATE EXTENSION'
check "11: superusers listed" has "$B" '^INFO\|11\|superusers\|.*postgres'
check "11: can become superuser" has "$B" '^WARN\|11\|role climber\|.*boss'
check "12: read-only with write grant" has "$B" '^WARN\|12\|role fake_ro\|'
check "12: write grant through SET ROLE" has "$B" '^WARN\|12\|role sneaky_ro\|'
check "12: write grant on a view" has "$B" '^WARN\|12\|role view_writer\|.*customer_notes'
check "5: reads only a view" has "$B" '^WARN\|5\|role view_reader\|'
check "12: real read-only" has "$B" '^OK\|12\|role masked_ai\|'
check "12: PUBLIC can create" has "$B" '^WARN\|12\|schema public\|'
check "13: raw personal column" has "$B" '^WARN\|13\|role raw_reader\|.*EmailAddress'
check "13: masked view only" lacks "$B" '\|13\|role masked_ai\|'
check "13: writer is a question" has "$B" '^INFO\|13\|role owner_app\|'
check "14: archiving off" has "$B" '^WARN\|14\|WAL archiving\|'
check "14: never proven" has "$B" '^UNKNOWN\|14\|restore drill\|'
check "15: autovacuum off for a table" has "$B" '^WARN\|15\|table public\.no_vacuum\|.*autovacuum'
check "15: dead rows" has "$B" '^WARN\|15\|table public\.no_vacuum\|.*dead'
check "15: large table on defaults" has "$B" '^INFO\|15\|table public\.huge\|'
check "15: server on" has "$B" '^OK\|15\|autovacuum\|'

check "runs on the healthy database" report postgres good "$G"
check "good 4: database setting" has "$G" '^OK\|4\|role owner_app\|.*30s'
check "good 4: role setting beats database" has "$G" '^WARN\|4\|role dbtimeout\|'
check "good 7" has "$G" '^OK\|7\|'
check "good: no warnings for 2, 13 and 15" lacks "$G" '^WARN\|(2|13|15)\|'

check "runs as an ordinary role" report raw_reader bad "$O"
check "ordinary: no errors" test ! -s "$O.err"
check "ordinary: idle sessions unknown" has "$O" '^UNKNOWN\|4\|idle transactions\|.*pg_read_all_stats'
check "ordinary: own setting is not the server's" report masked_ai good "$WORK/masked"
check "ordinary: unknown statement_timeout" has "$WORK/masked" '^UNKNOWN\|5\|role owner_app\|'
check "ordinary: database setting still found" has "$WORK/masked" '^OK\|4\|role owner_app\|.*30s'

sleep 62
check "runs with an idle transaction" report postgres bad "$B"
check "4: idle in transaction" has "$B" '^WARN\|4\|session [0-9]+\|.*owner_app'
check "no query text or row data" lacks "$B" 'secret-'
kill "$idle" 2> /dev/null

if [ "$failures" = 0 ]; then echo "[$V] all $checks checks passed"; else echo "[$V] $failures of $checks failed"; exit 1; fi
