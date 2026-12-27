-- 23_refresh_matview.sql: REFRESH MATERIALIZED VIEW and its concurrent form. Fixtures live
-- outside the test transaction because dblink must see them. The test measures the lock, rewrite,
-- scan field, the unique-index requirement, live blockers and the printed concurrent form.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP MATERIALIZED VIEW IF EXISTS mg_mv CASCADE;
DROP MATERIALIZED VIEW IF EXISTS mg_mv_noidx CASCADE;
DROP TABLE IF EXISTS mg_mv_base CASCADE;

CREATE TABLE mg_mv_base (id integer PRIMARY KEY, v text);
INSERT INTO mg_mv_base SELECT g, 'x' FROM generate_series(1, 1000) g;
CREATE MATERIALIZED VIEW mg_mv AS SELECT * FROM mg_mv_base;
CREATE UNIQUE INDEX mg_mv_id ON mg_mv (id);
CREATE MATERIALIZED VIEW mg_mv_noidx AS SELECT * FROM mg_mv_base;
CREATE UNIQUE INDEX mg_mv_partial ON mg_mv_noidx (id) WHERE id > 0;

CREATE TEMP TABLE mg_mv_rel AS
SELECT relfilenode FROM pg_class WHERE oid = 'mg_mv'::regclass;

SELECT plan(22);

SELECT is(
    (SELECT form FROM migration_guard('REFRESH MATERIALIZED VIEW mg_mv')),
    'refresh-materialized-view',
    'REFRESH MATERIALIZED VIEW is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('REFRESH MATERIALIZED VIEW mg_mv')),
    'ACCESS EXCLUSIVE',
    'REFRESH MATERIALIZED VIEW takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('REFRESH MATERIALIZED VIEW mg_mv')),
    'yes',
    'REFRESH MATERIALIZED VIEW rewrites the view'
);
SELECT is(
    (SELECT scans FROM migration_guard('REFRESH MATERIALIZED VIEW mg_mv')),
    'yes',
    'REFRESH MATERIALIZED VIEW scans the query'
);
SELECT is(
    (SELECT form FROM migration_guard('REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv')),
    'refresh-materialized-view-concurrently',
    'REFRESH MATERIALIZED VIEW CONCURRENTLY is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv')),
    'EXCLUSIVE',
    'REFRESH MATERIALIZED VIEW CONCURRENTLY takes EXCLUSIVE'
);
SELECT ok(
    (SELECT NOT blocks_reads AND blocks_writes
       FROM migration_guard('REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv')),
    'the concurrent refresh allows reads and blocks writes'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv')),
    'no',
    'the concurrent refresh keeps the relfilenode'
);
SELECT ok(
    (SELECT command LIKE 'REFRESH MATERIALIZED VIEW CONCURRENTLY%'
       FROM migration_guard_command('REFRESH MATERIALIZED VIEW mg_mv')),
    'the plain form prints the concurrent form when a unique index exists'
);
SELECT is(
    (SELECT command FROM migration_guard_command('REFRESH MATERIALIZED VIEW mg_mv_noidx')),
    NULL::text,
    'the plain form prints no concurrent command without a unique index'
);
SELECT is(
    (SELECT certainty FROM migration_guard_command('REFRESH MATERIALIZED VIEW mg_mv_noidx')),
    'not established',
    'the missing unique index is named as not established'
);
SELECT is(
    (SELECT command FROM migration_guard_command('REFRESH MATERIALIZED VIEW mg_mv_noidx')),
    NULL::text,
    'a partial unique index does not qualify the concurrent form'
);
SELECT is(
    (SELECT command FROM migration_guard_command('REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv')),
    NULL::text,
    'the concurrent form has no further safer form'
);
SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script(
           'REFRESH MATERIALIZED VIEW mg_mv;
            REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv')),
    ARRAY['refresh-materialized-view', 'refresh-materialized-view-concurrently'],
    'the script reader carries both forms'
);
SELECT is(
    (SELECT form FROM migration_guard('REFRESH MATERIALIZED VIEW mg_mv_base')),
    'not recognised',
    'a table is not accepted as a materialized view'
);

SELECT dblink_connect('mg_mv_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_mv_exec', 'BEGIN; REFRESH MATERIALIZED VIEW mg_mv;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_mv'::regclass AND pid <> pg_backend_pid()
        AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'REFRESH observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_mv_exec', 'ROLLBACK');
SELECT dblink_disconnect('mg_mv_exec');

SELECT dblink_connect('mg_mv_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_mv_hold', 'BEGIN; REFRESH MATERIALIZED VIEW mg_mv;');
SELECT is(
    (SELECT blocker_count FROM migration_guard('REFRESH MATERIALIZED VIEW mg_mv')),
    1,
    'REFRESH reports the live holder'
);
SELECT dblink_exec('mg_mv_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_mv_hold');

SELECT dblink_connect('mg_mv_block', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_mv_block', 'BEGIN; REFRESH MATERIALIZED VIEW mg_mv;');
SELECT dblink_connect('mg_mv_conc', format('dbname=%s application_name=mg_mv_conc', current_database()));
SELECT dblink_send_query('mg_mv_conc', 'REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'mg_mv'::regclass
           AND pid <> pg_backend_pid() AND NOT granted;
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'the concurrent refresh did not reach a waiting lock';
    END IF;
END
$$;
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_mv'::regclass AND pid <> pg_backend_pid()
        AND mode = 'ExclusiveLock' AND NOT granted),
    1::bigint,
    'the concurrent refresh observed a waiting EXCLUSIVE lock'
);
SELECT ok(
    (SELECT blocker_count FROM migration_guard('REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv')) >= 1,
    'the concurrent form reports the live holder'
);
SELECT dblink_exec('mg_mv_block', 'ROLLBACK');
DO $$
DECLARE
    busy boolean := true;
BEGIN
    FOR i IN 1..200 LOOP
        SELECT dblink_is_busy('mg_mv_conc') INTO busy;
        EXIT WHEN NOT busy;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF busy THEN
        RAISE EXCEPTION 'the concurrent refresh did not finish';
    END IF;
END
$$;
SELECT dblink_disconnect('mg_mv_conc');
SELECT dblink_disconnect('mg_mv_block');

REFRESH MATERIALIZED VIEW mg_mv;
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_mv'::regclass),
    (SELECT relfilenode FROM mg_mv_rel),
    'the plain refresh changed the materialized view relfilenode'
);
CREATE TEMP TABLE mg_mv_after_plain AS
SELECT relfilenode FROM pg_class WHERE oid = 'mg_mv'::regclass;
REFRESH MATERIALIZED VIEW CONCURRENTLY mg_mv;
SELECT is(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_mv'::regclass),
    (SELECT relfilenode FROM mg_mv_after_plain),
    'the concurrent refresh did not change the relfilenode'
);
SELECT ok(
    EXISTS (SELECT 1 FROM pg_index
             WHERE indexrelid = 'mg_mv_id'::regclass AND indisvalid),
    'the unique index remains valid after refresh'
);

SELECT * FROM finish();

DROP MATERIALIZED VIEW IF EXISTS mg_mv CASCADE;
DROP MATERIALIZED VIEW IF EXISTS mg_mv_noidx CASCADE;
DROP TABLE IF EXISTS mg_mv_base CASCADE;
