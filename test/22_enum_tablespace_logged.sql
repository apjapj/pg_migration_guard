-- 22_enum_tablespace_logged.sql: ALTER TYPE ADD VALUE, SET TABLESPACE,
-- SET LOGGED and SET UNLOGGED. Fixtures live outside the test transaction because dblink must see
-- them. The test measures the type lock, same-transaction use, rollback, table locks, relfilenode,
-- reltablespace, filepath and persistence. Nothing is executed by the readers.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS mg_ta_ts_tab CASCADE;
DROP TABLE IF EXISTS mg_ta_unlog CASCADE;
DROP TYPE IF EXISTS mg_ta_enum CASCADE;
DROP TABLESPACE IF EXISTS mg_ta_ts;

COPY (SELECT 1) TO PROGRAM 'rm -rf /tmp/pg_migration_guard_tablespace && mkdir -p /tmp/pg_migration_guard_tablespace';
CREATE TABLESPACE mg_ta_ts LOCATION '/tmp/pg_migration_guard_tablespace';

CREATE TYPE mg_ta_enum AS ENUM ('a', 'b');
CREATE TABLE mg_ta_ts_tab (id integer PRIMARY KEY, v text);
INSERT INTO mg_ta_ts_tab SELECT g, 'x' FROM generate_series(1, 1000) g;
CREATE INDEX mg_ta_ts_tab_idx ON mg_ta_ts_tab (v);
CREATE TABLE mg_ta_unlog (id integer PRIMARY KEY, v text);
INSERT INTO mg_ta_unlog SELECT g, 'x' FROM generate_series(1, 1000) g;

CREATE TEMP TABLE mg_ta_rel AS
SELECT (SELECT relfilenode FROM pg_class WHERE oid='mg_ta_ts_tab'::regclass) AS ts_rel,
       (SELECT relfilenode FROM pg_class WHERE oid='mg_ta_unlog'::regclass) AS unlog_rel;

SELECT plan(37);

SELECT is(
    (SELECT form FROM migration_guard('ALTER TYPE mg_ta_enum ADD VALUE ''c''')),
    'alter-type-add-value',
    'ALTER TYPE ADD VALUE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TYPE mg_ta_enum ADD VALUE ''c''')),
    'EXCLUSIVE',
    'ALTER TYPE ADD VALUE takes EXCLUSIVE on the type'
);
SELECT is(
    (SELECT object_name FROM migration_guard('ALTER TYPE mg_ta_enum ADD VALUE ''c''')),
    'mg_ta_enum',
    'the target is named as the type'
);
SELECT ok(
    (SELECT NOT blocks_reads AND NOT blocks_writes
       FROM migration_guard('ALTER TYPE mg_ta_enum ADD VALUE ''c''')),
    'the type lock does not claim a table read or write block'
);
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TYPE mg_ta_enum ADD VALUE ''c''')),
    NULL::text,
    'ALTER TYPE ADD VALUE has no safer SQL'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts')),
    'set-tablespace',
    'SET TABLESPACE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts')),
    'ACCESS EXCLUSIVE',
    'SET TABLESPACE takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts')),
    'yes',
    'SET TABLESPACE copies the relation'
);
SELECT is(
    (SELECT scans FROM migration_guard('ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts')),
    'yes',
    'SET TABLESPACE scans the relation'
);
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts')),
    NULL::text,
    'SET TABLESPACE has no safer SQL'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_ta_unlog SET LOGGED')),
    'set-logged',
    'SET LOGGED is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TABLE mg_ta_unlog SET LOGGED')),
    'ACCESS EXCLUSIVE',
    'SET LOGGED takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('ALTER TABLE mg_ta_unlog SET LOGGED')),
    'yes',
    'SET LOGGED rewrites the table'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_ta_unlog SET UNLOGGED')),
    'set-unlogged',
    'SET UNLOGGED is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TABLE mg_ta_unlog SET UNLOGGED')),
    'ACCESS EXCLUSIVE',
    'SET UNLOGGED takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('ALTER TABLE mg_ta_unlog SET UNLOGGED')),
    'yes',
    'SET UNLOGGED rewrites the table'
);
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE mg_ta_unlog SET LOGGED')),
    NULL::text,
    'SET LOGGED has no safer SQL'
);
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE mg_ta_unlog SET UNLOGGED')),
    NULL::text,
    'SET UNLOGGED has no safer SQL'
);

SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script(
           'ALTER TYPE mg_ta_enum ADD VALUE ''c'';
            ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts;
            ALTER TABLE mg_ta_unlog SET LOGGED;
            ALTER TABLE mg_ta_unlog SET UNLOGGED')),
    ARRAY['alter-type-add-value', 'set-tablespace', 'set-logged', 'set-unlogged'],
    'the script reader carries all four forms per statement'
);

SELECT dblink_connect('mg_ta_enum_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ta_enum_exec', 'BEGIN; ALTER TYPE mg_ta_enum ADD VALUE ''c'';');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE locktype = 'object' AND classid = 'pg_type'::regclass
        AND objid = 'mg_ta_enum'::regtype::oid AND objsubid = 0
        AND mode = 'ExclusiveLock' AND granted
        AND pid <> pg_backend_pid()),
    1::bigint,
    'ALTER TYPE ADD VALUE observed EXCLUSIVE on the type'
);
SELECT throws_ok(
    $q$SELECT dblink_exec('mg_ta_enum_exec', 'SELECT ''c''::mg_ta_enum')$q$,
    NULL,
    NULL,
    'a value added in a transaction is not usable in that transaction'
);
SELECT dblink_disconnect('mg_ta_enum_exec');

SELECT dblink_connect('mg_ta_enum_rollback', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ta_enum_rollback',
    'BEGIN; ALTER TYPE mg_ta_enum ADD VALUE ''d''; ROLLBACK');
SELECT dblink_disconnect('mg_ta_enum_rollback');
SELECT is(
    (SELECT count(*) FROM pg_enum WHERE enumtypid='mg_ta_enum'::regtype AND enumlabel='d'),
    0::bigint,
    'rolling back ADD VALUE removes the value'
);
SELECT dblink_connect('mg_ta_enum_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ta_enum_hold', 'BEGIN; ALTER TYPE mg_ta_enum ADD VALUE ''e'';');
SELECT is(
    (SELECT blocker_count FROM migration_guard('ALTER TYPE mg_ta_enum ADD VALUE ''f''')),
    1,
    'ALTER TYPE ADD VALUE reports a live type-lock holder'
);
SELECT dblink_exec('mg_ta_enum_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_ta_enum_hold');
SELECT is(
    (SELECT count(*) FROM pg_enum WHERE enumtypid='mg_ta_enum'::regtype AND enumlabel='f'),
    0::bigint,
    'the second value was not executed'
);

SELECT dblink_connect('mg_ta_ts_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ta_ts_exec', 'BEGIN; ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation='mg_ta_ts_tab'::regclass AND pid<>pg_backend_pid()
        AND mode='AccessExclusiveLock' AND granted),
    1::bigint,
    'SET TABLESPACE observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_ta_ts_exec', 'ROLLBACK');
SELECT dblink_disconnect('mg_ta_ts_exec');

SELECT dblink_connect('mg_ta_unlog_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ta_unlog_exec', 'BEGIN; ALTER TABLE mg_ta_unlog SET UNLOGGED;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation='mg_ta_unlog'::regclass AND pid<>pg_backend_pid()
        AND mode='AccessExclusiveLock' AND granted),
    1::bigint,
    'SET UNLOGGED observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_ta_unlog_exec', 'ROLLBACK');
SELECT dblink_disconnect('mg_ta_unlog_exec');

ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts;
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid='mg_ta_ts_tab'::regclass),
    (SELECT ts_rel FROM mg_ta_rel),
    'SET TABLESPACE changed the table relfilenode'
);
SELECT ok(
    (SELECT reltablespace <> 0 FROM pg_class WHERE oid='mg_ta_ts_tab'::regclass),
    'SET TABLESPACE changed the relation tablespace'
);
SELECT ok(
    (SELECT pg_relation_filepath('mg_ta_ts_tab'::regclass) LIKE 'pg_tblspc/%'),
    'SET TABLESPACE moved the file under pg_tblspc'
);
SELECT is(
    (SELECT relpersistence FROM pg_class WHERE oid='mg_ta_ts_tab'::regclass),
    'p',
    'SET TABLESPACE preserves persistence'
);

ALTER TABLE mg_ta_unlog SET UNLOGGED;
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid='mg_ta_unlog'::regclass),
    (SELECT unlog_rel FROM mg_ta_rel),
    'SET UNLOGGED changed the table relfilenode'
);
SELECT is(
    (SELECT relpersistence FROM pg_class WHERE oid='mg_ta_unlog'::regclass),
    'u',
    'SET UNLOGGED changed persistence to unlogged'
);
SELECT dblink_connect('mg_ta_logged_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ta_logged_exec', 'BEGIN; ALTER TABLE mg_ta_unlog SET LOGGED;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation='mg_ta_unlog'::regclass AND pid<>pg_backend_pid()
        AND mode='AccessExclusiveLock' AND granted),
    1::bigint,
    'SET LOGGED observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_ta_logged_exec', 'ROLLBACK');
SELECT dblink_disconnect('mg_ta_logged_exec');
ALTER TABLE mg_ta_unlog SET LOGGED;
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid='mg_ta_unlog'::regclass),
    (SELECT unlog_rel FROM mg_ta_rel),
    'SET LOGGED changed the table relfilenode'
);
SELECT is(
    (SELECT relpersistence FROM pg_class WHERE oid='mg_ta_unlog'::regclass),
    'p',
    'SET LOGGED changed persistence to permanent'
);

SELECT dblink_connect('mg_ta_block_ts', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ta_block_ts', 'BEGIN; LOCK TABLE mg_ta_ts_tab IN ACCESS SHARE MODE;');
SELECT is(
    (SELECT blocker_count FROM migration_guard('ALTER TABLE mg_ta_ts_tab SET TABLESPACE mg_ta_ts')),
    1,
    'SET TABLESPACE reports the live holder'
);
SELECT dblink_exec('mg_ta_block_ts', 'ROLLBACK');
SELECT dblink_disconnect('mg_ta_block_ts');

SELECT dblink_connect('mg_ta_block_unlog', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_ta_block_unlog', 'BEGIN; LOCK TABLE mg_ta_unlog IN ACCESS SHARE MODE;');
SELECT is(
    (SELECT blocker_count FROM migration_guard('ALTER TABLE mg_ta_unlog SET UNLOGGED')),
    1,
    'SET UNLOGGED reports the live holder'
);
SELECT dblink_exec('mg_ta_block_unlog', 'ROLLBACK');
SELECT dblink_disconnect('mg_ta_block_unlog');

SELECT * FROM finish();

DROP TABLE IF EXISTS mg_ta_ts_tab CASCADE;
DROP TABLE IF EXISTS mg_ta_unlog CASCADE;
DROP TYPE IF EXISTS mg_ta_enum CASCADE;
DROP TABLESPACE IF EXISTS mg_ta_ts;
