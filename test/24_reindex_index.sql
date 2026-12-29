-- 24_reindex_index.sql: REINDEX INDEX and REINDEX INDEX CONCURRENTLY. Fixtures live outside the
-- test transaction because dblink must see them. The test measures the index and table locks, the
-- index rewrite, the table staying in place, live blockers, the transaction refusal, the printed
-- command and the fail-closed table target.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS mg_ri_base CASCADE;

CREATE TABLE mg_ri_base (id integer PRIMARY KEY, v text);
INSERT INTO mg_ri_base SELECT g, md5(g::text) FROM generate_series(1, 20000) g;
CREATE INDEX mg_ri_plain_idx ON mg_ri_base (v);
CREATE INDEX mg_ri_conc_idx ON mg_ri_base (v);

CREATE TEMP TABLE mg_ri_rel AS
SELECT (SELECT relfilenode FROM pg_class WHERE oid = 'mg_ri_plain_idx'::regclass) AS plain_idx,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_ri_conc_idx'::regclass) AS conc_idx,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_ri_base'::regclass) AS base_rel;

SELECT plan(25);

SELECT is(
    (SELECT form FROM migration_guard('REINDEX INDEX mg_ri_plain_idx')),
    'reindex-index',
    'REINDEX INDEX is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('REINDEX INDEX mg_ri_plain_idx')),
    'ACCESS EXCLUSIVE',
    'REINDEX INDEX takes ACCESS EXCLUSIVE on the index'
);
SELECT ok(
    (SELECT blocks_reads AND blocks_writes
       FROM migration_guard('REINDEX INDEX mg_ri_plain_idx')),
    'REINDEX INDEX blocks index reads and table writes'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('REINDEX INDEX mg_ri_plain_idx')),
    'yes',
    'REINDEX INDEX rewrites the index'
);
SELECT is(
    (SELECT scans FROM migration_guard('REINDEX INDEX mg_ri_plain_idx')),
    'yes',
    'REINDEX INDEX scans the table'
);
SELECT is(
    (SELECT object_name FROM migration_guard('REINDEX INDEX mg_ri_plain_idx')),
    'mg_ri_plain_idx',
    'the object is the index, not the table'
);
SELECT is(
    (SELECT form FROM migration_guard('REINDEX INDEX CONCURRENTLY mg_ri_conc_idx')),
    'reindex-index-concurrently',
    'REINDEX INDEX CONCURRENTLY is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('REINDEX (CONCURRENTLY) INDEX mg_ri_conc_idx')),
    'reindex-index-concurrently',
    'REINDEX (CONCURRENTLY) INDEX is the same form'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('REINDEX (CONCURRENTLY) INDEX mg_ri_conc_idx')),
    'SHARE UPDATE EXCLUSIVE',
    'REINDEX INDEX CONCURRENTLY takes SHARE UPDATE EXCLUSIVE on the index'
);
SELECT ok(
    (SELECT NOT blocks_reads AND NOT blocks_writes
       FROM migration_guard('REINDEX (CONCURRENTLY) INDEX mg_ri_conc_idx')),
    'REINDEX INDEX CONCURRENTLY permits reads and writes'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('REINDEX (CONCURRENTLY) INDEX mg_ri_conc_idx')),
    'yes',
    'REINDEX INDEX CONCURRENTLY rewrites the index'
);
SELECT is(
    (SELECT scans FROM migration_guard('REINDEX (CONCURRENTLY) INDEX mg_ri_conc_idx')),
    'yes',
    'REINDEX INDEX CONCURRENTLY scans the table'
);
SELECT ok(
    (SELECT command LIKE 'REINDEX (CONCURRENTLY) INDEX%'
       FROM migration_guard_command('REINDEX INDEX mg_ri_plain_idx')),
    'the plain form prints the concurrent form'
);
SELECT is(
    (SELECT command FROM migration_guard_command('REINDEX INDEX CONCURRENTLY mg_ri_conc_idx')),
    NULL::text,
    'the concurrent form has no further safer form'
);
SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script(
           'REINDEX INDEX mg_ri_plain_idx;
            REINDEX INDEX CONCURRENTLY mg_ri_conc_idx')),
    ARRAY['reindex-index', 'reindex-index-concurrently'],
    'the script reader carries both forms'
);
SELECT is(
    (SELECT form FROM migration_guard('REINDEX INDEX mg_ri_base')),
    'not recognised',
    'a table is not accepted as an index'
);

SELECT dblink_connect('mg_ri_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ri_exec', 'BEGIN; REINDEX INDEX mg_ri_plain_idx;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_ri_plain_idx'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'REINDEX INDEX observed ACCESS EXCLUSIVE on the index'
);
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_ri_base'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareLock' AND granted),
    1::bigint,
    'REINDEX INDEX observed SHARE on the table'
);
SELECT dblink_exec('mg_ri_exec', 'ROLLBACK');
SELECT dblink_disconnect('mg_ri_exec');

SELECT dblink_connect('mg_ri_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ri_hold', 'BEGIN; REINDEX INDEX mg_ri_conc_idx;');
SELECT ok(
    (SELECT blocker_count FROM migration_guard('REINDEX INDEX CONCURRENTLY mg_ri_conc_idx')) >= 1,
    'the concurrent form reports the live holder'
);
SELECT dblink_connect('mg_ri_conc', format('dbname=%s application_name=mg_ri_conc', current_database()));
SELECT dblink_send_query('mg_ri_conc', 'REINDEX INDEX CONCURRENTLY mg_ri_conc_idx');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'mg_ri_base'::regclass
           AND pid <> pg_backend_pid() AND NOT granted;
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'the concurrent reindex did not reach a waiting lock';
    END IF;
END
$$;
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_ri_base'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareUpdateExclusiveLock' AND NOT granted),
    1::bigint,
    'the concurrent reindex observed a waiting SHARE UPDATE EXCLUSIVE on the table'
);
SELECT dblink_exec('mg_ri_hold', 'ROLLBACK');
\set wait_conn 'mg_ri_conc'
\set wait_app 'mg_ri_conc'
\set wait_idx 'mg_ri_conc_idx'
\set wait_want 1
\set wait_count 0
\ir wait_concurrent.psql
SELECT dblink_disconnect('mg_ri_conc');
SELECT dblink_disconnect('mg_ri_hold');

SELECT throws_ok(
    'REINDEX INDEX CONCURRENTLY mg_ri_conc_idx',
    '25001',
    'REINDEX CONCURRENTLY cannot run inside a transaction block',
    'the concurrent form refuses a transaction block'
);

REINDEX INDEX mg_ri_plain_idx;
REINDEX INDEX CONCURRENTLY mg_ri_conc_idx;

SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_ri_plain_idx'::regclass),
    (SELECT plain_idx FROM mg_ri_rel),
    'REINDEX INDEX rebuilt the index'
);
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_ri_conc_idx'::regclass),
    (SELECT conc_idx FROM mg_ri_rel),
    'REINDEX INDEX CONCURRENTLY rebuilt the index'
);
SELECT is(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_ri_base'::regclass),
    (SELECT base_rel FROM mg_ri_rel),
    'neither reindex rewrote the table'
);
SELECT ok(
    (SELECT indisvalid FROM pg_index WHERE indexrelid = 'mg_ri_conc_idx'::regclass),
    'the concurrent reindex left a valid index'
);

SELECT * FROM finish();

DROP TABLE IF EXISTS mg_ri_base CASCADE;
