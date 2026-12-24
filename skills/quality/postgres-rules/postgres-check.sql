-- Reports what a repo can't show about the Postgres rules in SKILL.md: timeouts, grants, extensions, table health.
--
-- Read-only: one SELECT over system catalogs and statistics. It reads no rows from your tables, and prints no query text.
-- Run it yourself, in a terminal the agent can't see, once for each database:
--
--   psql -X -f postgres-check.sql "$DATABASE_URL" > postgres-check.txt
--
-- A superuser or a member of pg_monitor sees everything. Other roles get UNKNOWN where they can't.
-- Postgres 15 to 19.

BEGIN TRANSACTION READ ONLY;
-- Built-in functions only. Otherwise another role could plant a function in public that runs with your rights.
SET LOCAL search_path = pg_catalog;

WITH
db AS (
    SELECT oid, datname, datfrozenxid FROM pg_database WHERE datname = current_database()
),
app_role AS (
    SELECT oid, rolname, rolbypassrls, rolcreaterole
    FROM pg_roles
    WHERE rolcanlogin AND NOT rolsuper AND NOT rolreplication AND rolname !~ '^pg_'
),
-- Every role whose grants a login role can use, itself included. Counts roles that need SET ROLE.
member AS (
    SELECT a.oid AS role_oid, r.oid AS via_oid, r.rolname AS via_name, r.rolsuper AS via_super
    FROM app_role a
    JOIN pg_roles r ON pg_has_role(a.oid, r.oid, 'MEMBER')
),
via AS (
    SELECT DISTINCT via_oid AS oid FROM member
),
rel AS (
    SELECT c.oid, n.nspname, c.relname, format('%I.%I', n.nspname, c.relname) AS name,
           c.relkind, c.relowner, c.reltuples, c.reloptions
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE c.relkind IN ('r', 'p', 'f', 'm', 'v')
      AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
      AND NOT EXISTS (
          SELECT FROM pg_depend d
          WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e'
      )
),
-- Tables only, not views: a view is how a role gets masked data.
tbl AS (
    SELECT * FROM rel WHERE relkind <> 'v'
),
-- Includes views: writing to one can change the table beneath it.
via_access AS MATERIALIZED (
    SELECT v.oid,
           (SELECT t.name FROM rel t
            WHERE (t.relkind IN ('r', 'p', 'f')
                   OR (t.relkind = 'v' AND pg_relation_is_updatable(t.oid, true) <> 0))
              AND (has_table_privilege(v.oid, t.oid, 'INSERT, UPDATE, DELETE, TRUNCATE')
                   OR has_any_column_privilege(v.oid, t.oid, 'INSERT, UPDATE'))
            LIMIT 1) AS writes,
           EXISTS (SELECT FROM rel t WHERE has_any_column_privilege(v.oid, t.oid, 'SELECT')) AS reads
    FROM via v
),
access AS MATERIALIZED (
    SELECT m.role_oid, min(va.writes) AS writes, bool_or(va.reads) AS reads
    FROM member m
    JOIN via_access va ON va.oid = m.via_oid
    GROUP BY m.role_oid
),
-- The value Postgres applies to each role in this database: role in database, role, database, all roles, server.
-- When this session overrides the server's value, that value is not visible from here, so it stays null.
effective AS MATERIALIZED (
    SELECT a.oid AS role_oid, s.name,
           coalesce(own.value,
                    CASE WHEN s.source NOT IN ('database', 'user', 'database user', 'client', 'session')
                         THEN CASE WHEN s.unit = 'ms' AND s.setting <> '0' THEN s.setting || 'ms' ELSE s.setting END
                    END) AS value
    FROM app_role a
    CROSS JOIN pg_settings s
    CROSS JOIN db
    LEFT JOIN LATERAL (
        SELECT substr(cfg, length(s.name) + 2) AS value
        FROM pg_db_role_setting rs
        CROSS JOIN unnest(rs.setconfig) cfg
        WHERE rs.setrole IN (a.oid, 0) AND rs.setdatabase IN (db.oid, 0)
          AND split_part(cfg, '=', 1) = s.name
        ORDER BY rs.setrole = 0, rs.setdatabase = 0
        LIMIT 1
    ) own ON true
    WHERE s.name IN ('lock_timeout', 'statement_timeout', 'idle_in_transaction_session_timeout',
                     'default_transaction_read_only')
),
timeout AS (
    SELECT e.role_oid, e.name, e.value, a.rolname, ac.writes, ac.reads,
           e.value ~ '^\s*0+(\.0+)?\s*[a-z]*\s*$' AS is_off
    FROM effective e
    JOIN app_role a ON a.oid = e.role_oid
    JOIN access ac ON ac.role_oid = e.role_oid
),
-- A guess from column names. It misses columns with unusual names.
personal AS MATERIALIZED (
    SELECT t.oid, c.attnum, format('%s.%I', t.name, c.attname) AS name
    FROM tbl t
    JOIN pg_attribute c ON c.attrelid = t.oid AND c.attnum > 0 AND NOT c.attisdropped
    WHERE c.attname ~* ('e_?mail|phone|mobile|(^|_)(ssn|egn|dob|iban|cvv)(_|$)|birth|passport|national_?id|tax_?id'
        || '|social_?security|(first|last|full|given|family|middle)_?name|surname|address|street|postal|zip_?code'
        || '|card_?num|credit_?card|password|passwd|secret|api_?key|token')
),
via_personal AS MATERIALIZED (
    SELECT v.oid, p.name
    FROM via v
    JOIN personal p ON has_column_privilege(v.oid, p.oid, p.attnum, 'SELECT')
),
role_personal AS (
    SELECT m.role_oid, count(DISTINCT vp.name) AS columns,
           array_to_string((array_agg(DISTINCT vp.name))[1:8], ', ') AS examples
    FROM member m
    JOIN via_personal vp ON vp.oid = m.via_oid
    GROUP BY m.role_oid
),
vacuum_setting AS (
    SELECT max(setting) FILTER (WHERE name = 'autovacuum') AS autovacuum,
           max(setting) FILTER (WHERE name = 'track_counts') AS track_counts,
           max(setting) FILTER (WHERE name = 'autovacuum_vacuum_scale_factor')::float8 AS scale,
           max(setting) FILTER (WHERE name = 'autovacuum_vacuum_threshold')::float8 AS base,
           -- From Postgres 18; -1 turns it off.
           nullif(max(setting) FILTER (WHERE name = 'autovacuum_vacuum_max_threshold')::float8, -1) AS cap,
           max(setting) FILTER (WHERE name = 'autovacuum_freeze_max_age')::bigint AS freeze_age
    FROM pg_settings
),
connection AS (
    SELECT (SELECT setting::int FROM pg_settings WHERE name = 'max_connections') AS allowed,
           (SELECT count(*) FROM pg_stat_activity WHERE datid IS NOT NULL) AS used
),
result (status, rule, item, finding) AS (
    -- 1. lock_timeout for the roles that run ALTER TABLE
    SELECT CASE WHEN t.value IS NULL THEN 'UNKNOWN' WHEN t.is_off THEN 'INFO' ELSE 'OK' END, 1, 'role ' || t.rolname,
           CASE WHEN t.value IS NULL THEN 'Owns tables. The server''s lock_timeout is hidden by your own setting; run this as another role.'
                WHEN t.is_off THEN 'Owns tables, so it can run ALTER TABLE, and has no lock_timeout. Check that every migration sets one.'
                ELSE 'lock_timeout is ' || t.value || '. Turn it off for CREATE INDEX CONCURRENTLY.' END
    FROM timeout t
    WHERE t.name = 'lock_timeout' AND EXISTS (SELECT FROM tbl WHERE tbl.relowner = t.role_oid)

    -- 2. Left behind by a failed CREATE INDEX CONCURRENTLY
    UNION ALL
    SELECT 'WARN', 2, format('index %I.%I', n.nspname, c.relname),
           'Invalid: it slows writes and no query uses it. Unless it is being built right now, drop it with DROP INDEX CONCURRENTLY and build it again.'
    FROM pg_index i
    JOIN pg_class c ON c.oid = i.indexrelid AND c.relkind = 'i'
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE NOT (i.indisvalid AND i.indisready) AND n.nspname !~ '^pg_'

    -- 4. Idle transactions
    UNION ALL
    SELECT CASE WHEN t.value IS NULL THEN 'UNKNOWN' WHEN t.is_off THEN 'WARN' ELSE 'OK' END, 4, 'role ' || t.rolname,
           CASE WHEN t.value IS NULL THEN 'The server''s idle_in_transaction_session_timeout is hidden by your own setting; run this as another role.'
                WHEN t.is_off THEN 'No idle_in_transaction_session_timeout.'
                ELSE 'idle_in_transaction_session_timeout is ' || t.value || '.' END
    FROM timeout t
    WHERE t.name = 'idle_in_transaction_session_timeout'
    UNION ALL
    SELECT 'WARN', 4, 'session ' || pid,
           format('Role %s has been idle in a transaction for %s seconds.', usename,
                  extract(epoch FROM now() - state_change)::bigint)
    FROM pg_stat_activity
    WHERE state LIKE 'idle in transaction%' AND state_change < now() - interval '1 minute'
    UNION ALL
    SELECT 'UNKNOWN', 4, 'idle transactions', 'Sessions of other roles are hidden. Run this as a member of pg_read_all_stats.'
    WHERE NOT pg_has_role('pg_read_all_stats', 'USAGE')

    -- 5. statement_timeout
    UNION ALL
    SELECT CASE WHEN t.value IS NULL THEN 'UNKNOWN' WHEN NOT t.is_off THEN 'OK'
                WHEN t.reads AND t.writes IS NULL THEN 'WARN' ELSE 'INFO' END,
           5, 'role ' || t.rolname,
           CASE WHEN t.value IS NULL THEN 'The server''s statement_timeout is hidden by your own setting; run this as another role.'
                WHEN NOT t.is_off THEN 'statement_timeout is ' || t.value || '.'
                WHEN t.reads AND t.writes IS NULL THEN 'Can only read, so it looks like a reporting or AI role, and has no statement_timeout.'
                ELSE 'No statement_timeout. Set one if this is a reporting or AI role.' END
    FROM timeout t
    WHERE t.name = 'statement_timeout'

    -- 6. Connections
    UNION ALL
    SELECT CASE WHEN used >= 0.8 * allowed OR allowed > 500 THEN 'WARN' ELSE 'INFO' END, 6, 'max_connections',
           format('%s of %s connections in use. ', used, allowed)
           || CASE WHEN used >= 0.8 * allowed THEN 'Nearly full: add a pooler such as PgBouncer before raising the limit.'
                   WHEN allowed > 500 THEN 'A limit this high usually means that a pooler is missing.'
                   ELSE 'SQL can''t show whether a pooler is in front.' END
    FROM connection

    -- 7. pg_stat_statements. Its own settings exist only when the library is loaded.
    UNION ALL
    SELECT CASE WHEN loaded AND installed THEN 'OK' ELSE 'WARN' END, 7, 'pg_stat_statements',
           CASE WHEN loaded AND installed THEN 'Loaded and installed in this database.'
                WHEN loaded THEN 'Loaded, but not installed in this database. Run CREATE EXTENSION pg_stat_statements.'
                ELSE 'Not loaded. Add it to shared_preload_libraries, restart, then run CREATE EXTENSION.' END
    FROM (SELECT EXISTS (SELECT FROM pg_settings WHERE name = 'pg_stat_statements.max') AS loaded,
                 EXISTS (SELECT FROM pg_extension WHERE extname = 'pg_stat_statements') AS installed) s

    -- 11. Roles that must never reach an app or an agent
    UNION ALL
    SELECT 'INFO', 11, 'superusers',
           'Can log in: ' || string_agg(rolname, ', ' ORDER BY rolname) || '. No app or agent should connect as one of these.'
    FROM pg_roles
    WHERE rolsuper AND rolcanlogin
    HAVING count(*) > 0
    UNION ALL
    SELECT 'WARN', 11, 'role ' || a.rolname,
           'Can become or act as a superuser through: ' || string_agg(m.via_name, ', ' ORDER BY m.via_name) || '.'
    FROM app_role a
    JOIN member m ON m.role_oid = a.oid
    WHERE m.via_super
       OR m.via_name IN ('pg_execute_server_program', 'pg_write_server_files', 'pg_read_server_files')
    GROUP BY a.rolname
    UNION ALL
    SELECT 'INFO', 11, 'role ' || rolname,
           concat_ws(' and ', CASE WHEN rolcreaterole THEN 'Can create roles' END,
                     CASE WHEN rolbypassrls THEN 'Ignores row-level security' END) || '. Don''t use it for an app or an agent.'
    FROM app_role
    WHERE rolcreaterole OR rolbypassrls

    -- 12. Read-only in name only
    UNION ALL
    SELECT CASE WHEN ac.writes IS NULL THEN 'OK' ELSE 'WARN' END, 12, 'role ' || a.rolname,
           CASE WHEN ac.writes IS NULL THEN 'Read-only by default, and has no write grants on tables or views.'
                ELSE 'Read-only by default, but it can turn that off, and it has write grants, for example on ' || ac.writes || '. Revoke them.' END
    FROM effective e
    JOIN app_role a ON a.oid = e.role_oid
    JOIN access ac ON ac.role_oid = e.role_oid
    WHERE e.name = 'default_transaction_read_only' AND e.value::boolean
    UNION ALL
    SELECT 'WARN', 12, format('schema %I', nspname),
           'Every role can create objects here. Run REVOKE CREATE ON SCHEMA ... FROM PUBLIC.'
    FROM pg_namespace
    WHERE nspname !~ '^pg_' AND nspname <> 'information_schema' AND has_schema_privilege('public', oid, 'CREATE')

    -- 13. Personal data
    UNION ALL
    SELECT CASE WHEN ac.writes IS NULL THEN 'WARN' ELSE 'INFO' END, 13, 'role ' || a.rolname,
           format('Can read %s table column(s) that look personal or secret: %s%s. ', rp.columns, rp.examples,
                  CASE WHEN rp.columns > 8 THEN ', ...' ELSE '' END)
           || CASE WHEN ac.writes IS NULL THEN 'Give a reporting or AI role masked views instead.'
                   ELSE 'Fine for an app; not for an AI role.' END
    FROM role_personal rp
    JOIN app_role a ON a.oid = rp.role_oid
    JOIN access ac ON ac.role_oid = rp.role_oid

    -- 14. Backups
    UNION ALL
    SELECT CASE WHEN s.setting = 'off' THEN 'WARN'
                WHEN w.last_failed_time > coalesce(w.last_archived_time, '-infinity') THEN 'WARN'
                WHEN w.last_archived_time IS NULL THEN 'UNKNOWN' ELSE 'OK' END,
           14, 'WAL archiving',
           CASE WHEN s.setting = 'off' THEN 'Off. Without it, or a provider or tool that streams WAL, you can only restore to the last full backup.'
                WHEN w.last_failed_time > coalesce(w.last_archived_time, '-infinity') THEN 'The last attempt failed, at ' || w.last_failed_time || '.'
                WHEN w.last_archived_time IS NULL THEN 'On, but nothing has been archived since the statistics were reset.'
                ELSE 'Last archived at ' || w.last_archived_time || '.' END
    FROM pg_settings s
    CROSS JOIN pg_stat_archiver w
    WHERE s.name = 'archive_mode'
    UNION ALL
    SELECT 'UNKNOWN', 14, 'restore drill', 'SQL can''t show whether a backup restores. Ask when one was last restored and checked.'

    -- 15. Autovacuum
    UNION ALL
    SELECT CASE WHEN autovacuum = 'on' AND track_counts = 'on' THEN 'OK' ELSE 'WARN' END, 15, 'autovacuum',
           CASE WHEN autovacuum <> 'on' THEN 'Off for the whole server. Turn it on.'
                WHEN track_counts <> 'on' THEN 'Can''t work, because track_counts is off. Turn it on.'
                ELSE 'On for the server.' END
    FROM vacuum_setting
    UNION ALL
    SELECT 'WARN', 15, 'table ' || t.name, 'autovacuum is turned off for this table.'
    FROM tbl t
    CROSS JOIN LATERAL pg_options_to_table(t.reloptions) o
    WHERE o.option_name = 'autovacuum_enabled' AND NOT o.option_value::boolean
    UNION ALL
    SELECT 'WARN', 15, 'table ' || t.name,
           format('%s dead rows against %s live ones. Autovacuum is not keeping up, or something holds it back.',
                  s.n_dead_tup, s.n_live_tup)
    FROM tbl t
    JOIN pg_stat_user_tables s ON s.relid = t.oid
    WHERE s.n_dead_tup > 100000 AND s.n_dead_tup > 0.3 * s.n_live_tup
    UNION ALL
    SELECT 'INFO', 15, 'table ' || t.name,
           format('About %s rows on the default settings, so it is vacuumed only after about %s dead rows. If it changes often, lower autovacuum_vacuum_scale_factor for it.',
                  t.reltuples::bigint, least(v.base + v.scale * t.reltuples, v.cap)::bigint)
    FROM tbl t
    CROSS JOIN vacuum_setting v
    WHERE t.relkind = 'r' AND t.reltuples > 10000000
      AND NOT EXISTS (
          SELECT FROM pg_options_to_table(t.reloptions) o
          WHERE o.option_name IN ('autovacuum_enabled', 'autovacuum_vacuum_scale_factor', 'autovacuum_vacuum_threshold')
      )
    UNION ALL
    SELECT 'WARN', 15, 'database ' || db.datname,
           format('Its oldest transaction id is %s transactions old. Postgres stops accepting writes at about 2 billion.', age(db.datfrozenxid))
    FROM db
    CROSS JOIN vacuum_setting v
    WHERE age(db.datfrozenxid) > least(2 * v.freeze_age, 1000000000)
)
SELECT status, rule, item, finding
FROM result
ORDER BY array_position(ARRAY['WARN', 'UNKNOWN', 'INFO', 'OK'], status), rule, item, finding;

ROLLBACK;
