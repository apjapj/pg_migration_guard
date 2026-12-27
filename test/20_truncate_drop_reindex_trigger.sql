-- 20_truncate_drop_reindex_trigger.sql: TRUNCATE, DROP TABLE, REINDEX,
-- REINDEX CONCURRENTLY and CREATE TRIGGER. Fixtures live outside the test transaction because
-- dblink must see them; cleanup is by exact name only. The test measures the lock and scan fields,
-- the table and index relfilenodes, the live blocker reader, the dependency refusal and both
-- REINDEX variants. Nothing is executed by migration_guard() or migration_guard_script().
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP VIEW IF EXISTS mg_td_dep_view CASCADE;
DROP TABLE IF EXISTS mg_td_base CASCADE;
DROP TABLE IF EXISTS mg_td_drop CASCADE;
DROP TABLE IF EXISTS mg_td_trunc CASCADE;
DROP TABLE IF EXISTS mg_td_reindex CASCADE;
DROP TABLE IF EXISTS mg_td_reindex_conc CASCADE;
DROP TABLE IF EXISTS mg_td_trigger CASCADE;
DROP TABLE IF EXISTS mg_td_dep CASCADE;
DROP FUNCTION IF EXISTS mg_td_trgfn() CASCADE;

CREATE TABLE mg_td_base (id integer PRIMARY KEY, v text);
INSERT INTO mg_td_base SELECT g, 'x' FROM generate_series(1, 1000) g;
CREATE INDEX mg_td_base_idx ON mg_td_base (v);
CREATE TABLE mg_td_drop (id integer PRIMARY KEY);
INSERT INTO mg_td_drop VALUES (1);
CREATE TABLE mg_td_trunc (id integer PRIMARY KEY);
INSERT INTO mg_td_trunc VALUES (1);
CREATE TABLE mg_td_reindex (id integer PRIMARY KEY, v text);
INSERT INTO mg_td_reindex SELECT g, 'x' FROM generate_series(1, 1000) g;
CREATE INDEX mg_td_reindex_idx ON mg_td_reindex (v);
CREATE TABLE mg_td_reindex_conc (id integer PRIMARY KEY, v text);
INSERT INTO mg_td_reindex_conc SELECT g, 'x' FROM generate_series(1, 20000) g;
CREATE INDEX mg_td_reindex_conc_idx ON mg_td_reindex_conc (v);
CREATE TABLE mg_td_trigger (id integer PRIMARY KEY);
CREATE FUNCTION mg_td_trgfn() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RETURN NEW;
END
$$;
CREATE TABLE mg_td_dep (id integer PRIMARY KEY);
CREATE VIEW mg_td_dep_view AS SELECT id FROM mg_td_dep;

CREATE TEMP TABLE mg_td_rel AS
SELECT (SELECT relfilenode FROM pg_class WHERE oid = 'mg_td_reindex'::regclass) AS table_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_td_reindex_idx'::regclass) AS index_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_td_reindex_conc_idx'::regclass) AS conc_index_rel;

SELECT plan(41);

SELECT is(
    (SELECT form FROM migration_guard('TRUNCATE mg_td_base')),
    'truncate',
    'TRUNCATE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('TRUNCATE mg_td_base')),
    'ACCESS EXCLUSIVE',
    'TRUNCATE takes ACCESS EXCLUSIVE'
);
SELECT ok(
    (SELECT blocks_reads AND blocks_writes FROM migration_guard('TRUNCATE mg_td_base')),
    'TRUNCATE blocks reads and writes'
);
SELECT is(
    (SELECT form FROM migration_guard('DROP TABLE mg_td_drop')),
    'drop-table',
    'DROP TABLE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('DROP TABLE mg_td_drop')),
    'ACCESS EXCLUSIVE',
    'DROP TABLE takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT form FROM migration_guard('REINDEX TABLE mg_td_reindex')),
    'reindex',
    'REINDEX TABLE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('REINDEX TABLE mg_td_reindex')),
    'SHARE',
    'REINDEX TABLE takes SHARE on the table'
);
SELECT is(
    (SELECT blocks_reads FROM migration_guard('REINDEX TABLE mg_td_reindex')),
    false,
    'REINDEX TABLE permits plain table reads'
);
SELECT is(
    (SELECT blocks_writes FROM migration_guard('REINDEX TABLE mg_td_reindex')),
    true,
    'REINDEX TABLE blocks writes'
);
SELECT is(
    (SELECT scans FROM migration_guard('REINDEX TABLE mg_td_reindex')),
    'yes',
    'REINDEX TABLE scans the table to rebuild its indexes'
);
SELECT is(
    (SELECT form FROM migration_guard('REINDEX (CONCURRENTLY) TABLE mg_td_reindex_conc')),
    'reindex-concurrently',
    'REINDEX (CONCURRENTLY) TABLE is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('REINDEX TABLE CONCURRENTLY mg_td_reindex_conc')),
    'reindex-concurrently',
    'REINDEX TABLE CONCURRENTLY is the same form'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('REINDEX (CONCURRENTLY) TABLE mg_td_reindex_conc')),
    'SHARE UPDATE EXCLUSIVE',
    'REINDEX CONCURRENTLY takes SHARE UPDATE EXCLUSIVE on the table'
);
SELECT ok(
    (SELECT NOT blocks_reads AND NOT blocks_writes
       FROM migration_guard('REINDEX (CONCURRENTLY) TABLE mg_td_reindex_conc')),
    'REINDEX CONCURRENTLY permits plain reads and writes'
);
SELECT is(
    (SELECT scans FROM migration_guard('REINDEX (CONCURRENTLY) TABLE mg_td_reindex_conc')),
    'yes',
    'REINDEX CONCURRENTLY scans the table'
);
SELECT is(
    (SELECT form
       FROM migration_guard(
           'CREATE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
            FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn()')),
    'create-trigger',
    'CREATE TRIGGER is recognised'
);
SELECT is(
    (SELECT form
       FROM migration_guard(
           'CREATE OR REPLACE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
            FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn()')),
    'create-trigger',
    'CREATE OR REPLACE TRIGGER is the same form'
);
SELECT is(
    (SELECT lock_mode
       FROM migration_guard(
           'CREATE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
            FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn()')),
    'SHARE ROW EXCLUSIVE',
    'CREATE TRIGGER takes SHARE ROW EXCLUSIVE'
);
SELECT ok(
    (SELECT NOT blocks_reads AND blocks_writes
       FROM migration_guard(
           'CREATE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
            FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn()')),
    'CREATE TRIGGER permits reads and blocks writes'
);
SELECT is(
    (SELECT scans
       FROM migration_guard(
           'CREATE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
            FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn()')),
    'no',
    'CREATE TRIGGER does not scan the table'
);

SELECT ok(
    (SELECT command LIKE 'REINDEX (CONCURRENTLY) TABLE%' AND certainty = 'measured'
       FROM migration_guard_command('REINDEX TABLE mg_td_reindex')),
    'REINDEX prints the concurrent safe form'
);
SELECT is(
    (SELECT command FROM migration_guard_command('TRUNCATE mg_td_base')),
    NULL::text,
    'TRUNCATE has no single safer SQL'
);
SELECT is(
    (SELECT command FROM migration_guard_command('DROP TABLE mg_td_drop')),
    NULL::text,
    'DROP TABLE has no single safer SQL'
);
SELECT is(
    (SELECT command FROM migration_guard_command('REINDEX (CONCURRENTLY) TABLE mg_td_reindex_conc')),
    NULL::text,
    'REINDEX CONCURRENTLY is already the safer form'
);
SELECT is(
    (SELECT command
       FROM migration_guard_command(
           'CREATE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
            FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn()')),
    NULL::text,
    'CREATE TRIGGER has no single safer SQL'
);

SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script(
           'TRUNCATE mg_td_base;
            DROP TABLE mg_td_drop;
            REINDEX TABLE mg_td_reindex;
            REINDEX (CONCURRENTLY) TABLE mg_td_reindex_conc;
            CREATE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
              FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn()')),
    ARRAY['truncate', 'drop-table', 'reindex', 'reindex-concurrently', 'create-trigger'],
    'the script reader carries all five forms per statement'
);

SELECT dblink_connect('mg_td_exec', format('dbname=%s', current_database()));

SELECT dblink_exec('mg_td_exec', 'BEGIN; TRUNCATE mg_td_trunc;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_td_trunc'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'TRUNCATE observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_td_exec', 'ROLLBACK');

SELECT dblink_exec('mg_td_exec', 'BEGIN; DROP TABLE mg_td_drop;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_td_drop'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'DROP TABLE observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_td_exec', 'ROLLBACK');

SELECT dblink_exec('mg_td_exec', 'BEGIN; REINDEX TABLE mg_td_reindex;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_td_reindex'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareLock' AND granted),
    1::bigint,
    'REINDEX TABLE observed SHARE on the table'
);
SELECT dblink_exec('mg_td_exec', 'ROLLBACK');

SELECT dblink_exec('mg_td_exec',
    'BEGIN; CREATE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
     FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn();');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_td_trigger'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareRowExclusiveLock' AND granted),
    1::bigint,
    'CREATE TRIGGER observed SHARE ROW EXCLUSIVE'
);
SELECT dblink_exec('mg_td_exec', 'ROLLBACK');
SELECT dblink_disconnect('mg_td_exec');

SELECT dblink_connect('mg_td_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_td_hold',
    'BEGIN; LOCK TABLE mg_td_reindex_conc IN SHARE UPDATE EXCLUSIVE MODE;');
SELECT dblink_connect('mg_td_conc', format('dbname=%s application_name=mg_td_conc', current_database()));
SELECT dblink_send_query('mg_td_conc',
    'REINDEX INDEX CONCURRENTLY mg_td_reindex_conc_idx');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'mg_td_reindex_conc'::regclass
           AND NOT granted
           AND pid <> pg_backend_pid();
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'the concurrent reindex did not reach a waiting lock';
    END IF;
END
$$;
SELECT is(
    (SELECT lock_mode FROM migration_guard('REINDEX (CONCURRENTLY) TABLE mg_td_reindex_conc')),
    'SHARE UPDATE EXCLUSIVE',
    'REINDEX CONCURRENTLY observed SHARE UPDATE EXCLUSIVE'
);
SELECT ok(
    (SELECT blocker_count FROM migration_guard('REINDEX (CONCURRENTLY) TABLE mg_td_reindex_conc')) >= 1,
    'REINDEX CONCURRENTLY reports the live blocker'
);
SELECT dblink_exec('mg_td_hold', 'ROLLBACK');
\set wait_conn 'mg_td_conc'
\set wait_app 'mg_td_conc'
\set wait_idx 'mg_td_reindex_conc_idx'
\set wait_want 1
\set wait_count 0
\ir wait_concurrent.psql
SELECT dblink_disconnect('mg_td_conc');
SELECT dblink_disconnect('mg_td_hold');

REINDEX TABLE mg_td_reindex;

SELECT is(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_td_reindex'::regclass),
    (SELECT table_rel FROM mg_td_rel),
    'REINDEX and TRUNCATE did not rewrite the table'
);
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_td_reindex_idx'::regclass),
    (SELECT index_rel FROM mg_td_rel),
    'REINDEX rebuilt the index'
);
SELECT ok(
    (SELECT indisvalid FROM pg_index WHERE indexrelid = 'mg_td_reindex_conc_idx'::regclass),
    'REINDEX CONCURRENTLY left a valid index'
);

SELECT dblink_connect('mg_td_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_td_hold', 'BEGIN; LOCK TABLE mg_td_trunc IN ACCESS SHARE MODE;');
SELECT is(
    (SELECT blocker_count FROM migration_guard('TRUNCATE mg_td_trunc')),
    1,
    'TRUNCATE reports the live holder'
);
SELECT is(
    (SELECT would_wait FROM migration_guard('TRUNCATE mg_td_trunc')),
    true,
    'TRUNCATE would wait behind the holder'
);
SELECT dblink_exec('mg_td_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_td_hold');

SELECT dblink_connect('mg_td_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_td_hold', 'BEGIN; LOCK TABLE mg_td_base IN ACCESS SHARE MODE;');
SELECT is(
    (SELECT blocker_count FROM migration_guard('DROP TABLE mg_td_base')),
    1,
    'DROP TABLE reports the live holder'
);
SELECT dblink_exec('mg_td_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_td_hold');

SELECT dblink_connect('mg_td_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_td_hold', 'BEGIN; LOCK TABLE mg_td_reindex IN ROW EXCLUSIVE MODE;');
SELECT is(
    (SELECT blocker_count FROM migration_guard('REINDEX TABLE mg_td_reindex')),
    1,
    'REINDEX reports the live holder'
);
SELECT dblink_exec('mg_td_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_td_hold');

SELECT dblink_connect('mg_td_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_td_hold', 'BEGIN; LOCK TABLE mg_td_trigger IN ROW EXCLUSIVE MODE;');
SELECT is(
    (SELECT blocker_count
       FROM migration_guard(
           'CREATE TRIGGER mg_td_trg BEFORE INSERT ON mg_td_trigger
            FOR EACH ROW EXECUTE FUNCTION mg_td_trgfn()')),
    1,
    'CREATE TRIGGER reports the live holder'
);
SELECT dblink_exec('mg_td_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_td_hold');

SELECT throws_ok(
    'DROP TABLE mg_td_dep',
    '2BP01',
    NULL,
    'DROP TABLE with a dependent view is refused'
);

SELECT * FROM finish();

DROP VIEW IF EXISTS mg_td_dep_view CASCADE;
DROP TABLE IF EXISTS mg_td_base CASCADE;
DROP TABLE IF EXISTS mg_td_drop CASCADE;
DROP TABLE IF EXISTS mg_td_trunc CASCADE;
DROP TABLE IF EXISTS mg_td_reindex CASCADE;
DROP TABLE IF EXISTS mg_td_reindex_conc CASCADE;
DROP TABLE IF EXISTS mg_td_trigger CASCADE;
DROP TABLE IF EXISTS mg_td_dep CASCADE;
DROP FUNCTION IF EXISTS mg_td_trgfn() CASCADE;
