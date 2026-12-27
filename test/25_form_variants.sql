-- 25_form_variants.sql: the rank 3 variants of existing forms. Fixtures live outside the test
-- transaction because dblink must see them. The test measures the variant fields, the real locks,
-- the printed command refusals and the reader's remaining fail-closed cases.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP VIEW IF EXISTS mg_fv_drop_view CASCADE;
DROP TABLE IF EXISTS mg_fv_drop CASCADE;
DROP VIEW IF EXISTS mg_fv_trunc_view CASCADE;
DROP TABLE IF EXISTS mg_fv_trunc CASCADE;
DROP TABLE IF EXISTS mg_fv_reindex CASCADE;
DROP TABLE IF EXISTS mg_fv_vac CASCADE;
DROP TABLE IF EXISTS mg_fv_cluster CASCADE;
DROP TABLE IF EXISTS mg_fv_default CASCADE;
DROP TABLE IF EXISTS mg_fv_parent CASCADE;
DROP TYPE IF EXISTS mg_fv_enum CASCADE;

CREATE TABLE mg_fv_parent (id integer) PARTITION BY RANGE (id);
CREATE TABLE mg_fv_default (LIKE mg_fv_parent);
INSERT INTO mg_fv_default SELECT g FROM generate_series(1, 1000) g;
CREATE TYPE mg_fv_enum AS ENUM ('a', 'b');
CREATE TABLE mg_fv_trunc (id serial PRIMARY KEY, v text);
INSERT INTO mg_fv_trunc (v) SELECT 'x' FROM generate_series(1, 100) g;
CREATE VIEW mg_fv_trunc_view AS SELECT * FROM mg_fv_trunc;
CREATE TABLE mg_fv_drop (id integer);
CREATE VIEW mg_fv_drop_view AS SELECT * FROM mg_fv_drop;
CREATE TABLE mg_fv_reindex (id integer PRIMARY KEY, v text);
INSERT INTO mg_fv_reindex SELECT g, md5(g::text) FROM generate_series(1, 1000) g;
CREATE INDEX mg_fv_reindex_idx ON mg_fv_reindex (v);
CREATE TABLE mg_fv_vac (id integer);
INSERT INTO mg_fv_vac SELECT g FROM generate_series(1, 1000) g;
CREATE TABLE mg_fv_cluster (id integer PRIMARY KEY, v text);
INSERT INTO mg_fv_cluster SELECT g, md5(g::text) FROM generate_series(1, 1000) g;
CREATE INDEX mg_fv_cluster_idx ON mg_fv_cluster (v);
ALTER TABLE mg_fv_cluster CLUSTER ON mg_fv_cluster_idx;

CREATE TEMP TABLE mg_fv_rel AS
SELECT (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_default'::regclass) AS default_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_trunc'::regclass) AS trunc_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_reindex'::regclass) AS reindex_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_reindex_idx'::regclass) AS reindex_idx_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_vac'::regclass) AS vac_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_cluster'::regclass) AS cluster_rel;

SELECT plan(52);

SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_fv_parent ATTACH PARTITION mg_fv_default DEFAULT')),
    'attach-partition-default',
    'ATTACH PARTITION DEFAULT is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TABLE mg_fv_parent ATTACH PARTITION mg_fv_default DEFAULT')),
    'SHARE UPDATE EXCLUSIVE',
    'ATTACH PARTITION DEFAULT takes SHARE UPDATE EXCLUSIVE on the parent'
);
SELECT is(
    (SELECT second_lock_mode FROM migration_guard_forms WHERE form = 'attach-partition-default'),
    'ACCESS EXCLUSIVE',
    'ATTACH PARTITION DEFAULT carries the partition lock'
);
SELECT ok(
    (SELECT rewrites = 'no' AND scans = 'no'
       FROM migration_guard('ALTER TABLE mg_fv_parent ATTACH PARTITION mg_fv_default DEFAULT')),
    'ATTACH PARTITION DEFAULT neither rewrites nor scans'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TYPE mg_fv_enum ADD VALUE ''c'' BEFORE ''b''')),
    'alter-type-add-value-ordered',
    'ALTER TYPE ADD VALUE BEFORE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TYPE mg_fv_enum ADD VALUE ''c'' AFTER ''a''')),
    'EXCLUSIVE',
    'ALTER TYPE ADD VALUE AFTER takes EXCLUSIVE on the type'
);
SELECT ok(
    (SELECT NOT blocks_reads AND NOT blocks_writes AND rewrites = 'no' AND scans = 'no'
       FROM migration_guard('ALTER TYPE mg_fv_enum ADD VALUE ''c'' BEFORE ''b''')),
    'the ordered enum form is a type-only change'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TYPE mg_fv_enum ADD VALUE IF NOT EXISTS ''d''')),
    'alter-type-add-value-if-not-exists',
    'ALTER TYPE ADD VALUE IF NOT EXISTS is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('TRUNCATE mg_fv_trunc RESTART IDENTITY')),
    'truncate-restart-identity',
    'TRUNCATE RESTART IDENTITY is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('TRUNCATE mg_fv_trunc RESTART IDENTITY')),
    'ACCESS EXCLUSIVE',
    'TRUNCATE RESTART IDENTITY takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT form FROM migration_guard('TRUNCATE mg_fv_trunc CASCADE')),
    'truncate-cascade',
    'TRUNCATE CASCADE is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('DROP TABLE mg_fv_drop CASCADE')),
    'drop-table-cascade',
    'DROP TABLE CASCADE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('DROP TABLE mg_fv_drop CASCADE')),
    'ACCESS EXCLUSIVE',
    'DROP TABLE CASCADE takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT form FROM migration_guard('REINDEX (VERBOSE) TABLE mg_fv_reindex')),
    'reindex-verbose-table',
    'REINDEX VERBOSE TABLE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('REINDEX (VERBOSE) TABLE mg_fv_reindex')),
    'SHARE',
    'REINDEX VERBOSE TABLE takes SHARE'
);
SELECT is(
    (SELECT form FROM migration_guard('REINDEX (VERBOSE) INDEX mg_fv_reindex_idx')),
    'reindex-verbose-index',
    'REINDEX VERBOSE INDEX is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('REINDEX (VERBOSE) INDEX mg_fv_reindex_idx')),
    'ACCESS EXCLUSIVE',
    'REINDEX VERBOSE INDEX takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT form FROM migration_guard('VACUUM (FULL, VERBOSE) mg_fv_vac')),
    'vacuum-full-options',
    'VACUUM FULL option lists are recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('VACUUM (FULL, VERBOSE) mg_fv_vac')),
    'ACCESS EXCLUSIVE',
    'VACUUM FULL option lists take ACCESS EXCLUSIVE'
);
SELECT ok(
    (SELECT rewrites = 'yes' AND scans = 'yes'
       FROM migration_guard('VACUUM (FULL, ANALYZE) mg_fv_vac')),
    'VACUUM FULL option lists still rewrite and scan'
);
SELECT is(
    (SELECT form FROM migration_guard('CLUSTER')),
    'cluster-all',
    'CLUSTER without a table is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('CLUSTER')),
    'ACCESS EXCLUSIVE',
    'CLUSTER without a table claims ACCESS EXCLUSIVE'
);
SELECT ok(
    (SELECT object_name IS NULL AND rewrites = 'yes' AND scans = 'yes'
       FROM migration_guard('CLUSTER')),
    'CLUSTER without a table has no single object and still rewrites and scans'
);

SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE mg_fv_parent ATTACH PARTITION mg_fv_default DEFAULT')),
    NULL::text,
    'ATTACH PARTITION DEFAULT has no safer command'
);
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TYPE mg_fv_enum ADD VALUE ''c'' BEFORE ''b''')),
    NULL::text,
    'ordered ALTER TYPE ADD VALUE has no safer command'
);
SELECT is(
    (SELECT command FROM migration_guard_command('TRUNCATE mg_fv_trunc RESTART IDENTITY')),
    NULL::text,
    'TRUNCATE RESTART IDENTITY has no safer command'
);
SELECT is(
    (SELECT command FROM migration_guard_command('DROP TABLE mg_fv_drop CASCADE')),
    NULL::text,
    'DROP TABLE CASCADE has no safer command'
);
SELECT is(
    (SELECT command FROM migration_guard_command('REINDEX (VERBOSE) TABLE mg_fv_reindex')),
    NULL::text,
    'REINDEX VERBOSE TABLE has no safer command'
);
SELECT is(
    (SELECT command FROM migration_guard_command('VACUUM (FULL, VERBOSE) mg_fv_vac')),
    NULL::text,
    'VACUUM FULL option lists have no safer command'
);
SELECT is(
    (SELECT command FROM migration_guard_command('CLUSTER')),
    NULL::text,
    'CLUSTER without a table has no safer command'
);

SELECT is(
    (SELECT form FROM migration_guard('REINDEX (VERBOSE, CONCURRENTLY) INDEX mg_fv_reindex_idx')),
    'not recognised',
    'VERBOSE plus CONCURRENTLY stays fail-closed'
);
SELECT is(
    (SELECT form FROM migration_guard('TRUNCATE mg_fv_trunc RESTART IDENTITY CASCADE')),
    'not recognised',
    'TRUNCATE with both options stays fail-closed'
);
SELECT is(
    (SELECT form FROM migration_guard('DROP TABLE mg_fv_drop, mg_fv_drop_view CASCADE')),
    'not recognised',
    'multi-target DROP TABLE stays fail-closed'
);
SELECT is(
    (SELECT form FROM migration_guard('VACUUM (FULL, FREEZE) mg_fv_vac')),
    'not recognised',
    'VACUUM FULL with an unproved option stays fail-closed'
);

SELECT dblink_connect('mg_fv_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_fv_exec',
    'BEGIN; ALTER TABLE mg_fv_parent ATTACH PARTITION mg_fv_default DEFAULT;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_parent'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareUpdateExclusiveLock' AND granted),
    1::bigint,
    'ATTACH PARTITION DEFAULT observed SHARE UPDATE EXCLUSIVE on the parent'
);
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_default'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'ATTACH PARTITION DEFAULT observed ACCESS EXCLUSIVE on the partition'
);
SELECT dblink_exec('mg_fv_exec', 'ROLLBACK');
ALTER TABLE mg_fv_parent ATTACH PARTITION mg_fv_default DEFAULT;
SELECT is(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_default'::regclass),
    (SELECT default_rel FROM mg_fv_rel),
    'ATTACH PARTITION DEFAULT did not rewrite the partition'
);

SELECT dblink_exec('mg_fv_exec',
    'BEGIN; ALTER TYPE mg_fv_enum ADD VALUE ''c'' BEFORE ''b'';');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE locktype = 'object' AND classid = 'pg_type'::regclass
        AND objid = 'mg_fv_enum'::regtype::oid AND objsubid = 0
        AND pid <> pg_backend_pid() AND mode = 'ExclusiveLock' AND granted),
    1::bigint,
    'ordered ALTER TYPE ADD VALUE observed EXCLUSIVE on the type'
);
SELECT dblink_exec('mg_fv_exec', 'ROLLBACK');

SELECT dblink_exec('mg_fv_exec', 'BEGIN; TRUNCATE mg_fv_trunc RESTART IDENTITY;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_trunc'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'TRUNCATE RESTART IDENTITY observed ACCESS EXCLUSIVE on the table'
);
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_trunc_id_seq'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'TRUNCATE RESTART IDENTITY observed ACCESS EXCLUSIVE on the sequence'
);
SELECT dblink_exec('mg_fv_exec', 'ROLLBACK');

SELECT dblink_exec('mg_fv_exec', 'BEGIN; TRUNCATE mg_fv_trunc CASCADE;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_trunc'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'TRUNCATE CASCADE observed ACCESS EXCLUSIVE on the table'
);
SELECT dblink_exec('mg_fv_exec', 'ROLLBACK');
TRUNCATE mg_fv_trunc RESTART IDENTITY;

SELECT dblink_exec('mg_fv_exec', 'BEGIN; DROP TABLE mg_fv_drop CASCADE;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_drop'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'DROP TABLE CASCADE observed ACCESS EXCLUSIVE on the table'
);
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_drop_view'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'DROP TABLE CASCADE observed ACCESS EXCLUSIVE on the dependent view'
);
SELECT dblink_exec('mg_fv_exec', 'ROLLBACK');

SELECT dblink_exec('mg_fv_exec', 'BEGIN; REINDEX (VERBOSE) TABLE mg_fv_reindex;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_reindex'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareLock' AND granted),
    1::bigint,
    'REINDEX VERBOSE TABLE observed SHARE on the table'
);
SELECT dblink_exec('mg_fv_exec', 'ROLLBACK');

SELECT dblink_exec('mg_fv_exec', 'BEGIN; REINDEX (VERBOSE) INDEX mg_fv_reindex_idx;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_reindex_idx'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'REINDEX VERBOSE INDEX observed ACCESS EXCLUSIVE on the index'
);
SELECT dblink_exec('mg_fv_exec', 'ROLLBACK');
REINDEX (VERBOSE) TABLE mg_fv_reindex;
REINDEX (VERBOSE) INDEX mg_fv_reindex_idx;
SELECT is(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_reindex'::regclass),
    (SELECT reindex_rel FROM mg_fv_rel),
    'verbose reindex did not rewrite the table'
);
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_reindex_idx'::regclass),
    (SELECT reindex_idx_rel FROM mg_fv_rel),
    'verbose reindex rebuilt the index'
);
SELECT dblink_disconnect('mg_fv_exec');

SELECT dblink_connect('mg_fv_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_fv_hold',
    'BEGIN; LOCK TABLE mg_fv_vac IN ACCESS SHARE MODE;');
SELECT dblink_connect('mg_fv_vac_exec', format('dbname=%s application_name=mg_fv_vac_exec', current_database()));
SELECT dblink_send_query('mg_fv_vac_exec', 'VACUUM (FULL, VERBOSE) mg_fv_vac');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'mg_fv_vac'::regclass
           AND mode = 'AccessExclusiveLock' AND NOT granted
           AND pid <> pg_backend_pid();
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'VACUUM FULL options did not reach a waiting lock';
    END IF;
END
$$;
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_vac'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND NOT granted),
    1::bigint,
    'VACUUM FULL options observed a waiting ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_fv_hold', 'ROLLBACK');
DO $$
DECLARE
    busy boolean := true;
BEGIN
    FOR i IN 1..200 LOOP
        SELECT dblink_is_busy('mg_fv_vac_exec') INTO busy;
        EXIT WHEN NOT busy;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF busy THEN
        RAISE EXCEPTION 'VACUUM FULL options did not finish';
    END IF;
END
$$;
SELECT dblink_disconnect('mg_fv_vac_exec');
SELECT dblink_disconnect('mg_fv_hold');
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_vac'::regclass),
    (SELECT vac_rel FROM mg_fv_rel),
    'VACUUM FULL options rewrote the table'
);

SELECT dblink_connect('mg_fv_hold2', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_fv_hold2',
    'BEGIN; LOCK TABLE mg_fv_cluster IN ACCESS SHARE MODE;');
SELECT dblink_connect('mg_fv_cluster_exec', format('dbname=%s application_name=mg_fv_cluster_exec', current_database()));
SELECT dblink_send_query('mg_fv_cluster_exec', 'CLUSTER');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'mg_fv_cluster'::regclass
           AND mode = 'AccessExclusiveLock' AND NOT granted
           AND pid <> pg_backend_pid();
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'CLUSTER without a table did not reach a waiting lock';
    END IF;
END
$$;
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_fv_cluster'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND NOT granted),
    1::bigint,
    'CLUSTER without a table observed a waiting ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_fv_hold2', 'ROLLBACK');
DO $$
DECLARE
    busy boolean := true;
BEGIN
    FOR i IN 1..200 LOOP
        SELECT dblink_is_busy('mg_fv_cluster_exec') INTO busy;
        EXIT WHEN NOT busy;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF busy THEN
        RAISE EXCEPTION 'CLUSTER without a table did not finish';
    END IF;
END
$$;
SELECT dblink_disconnect('mg_fv_cluster_exec');
SELECT dblink_disconnect('mg_fv_hold2');
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_fv_cluster'::regclass),
    (SELECT cluster_rel FROM mg_fv_rel),
    'CLUSTER without a table rewrote the marked table'
);

SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script(
           'TRUNCATE mg_fv_trunc RESTART IDENTITY;
            DROP TABLE mg_fv_drop CASCADE;
            VACUUM (FULL, VERBOSE) mg_fv_vac')),
    ARRAY['truncate-restart-identity', 'drop-table-cascade', 'vacuum-full-options'],
    'the script reader carries the variant forms'
);

SELECT * FROM finish();

DROP VIEW IF EXISTS mg_fv_drop_view CASCADE;
DROP TABLE IF EXISTS mg_fv_drop CASCADE;
DROP VIEW IF EXISTS mg_fv_trunc_view CASCADE;
DROP TABLE IF EXISTS mg_fv_trunc CASCADE;
DROP TABLE IF EXISTS mg_fv_reindex CASCADE;
DROP TABLE IF EXISTS mg_fv_vac CASCADE;
DROP TABLE IF EXISTS mg_fv_cluster CASCADE;
DROP TABLE IF EXISTS mg_fv_default CASCADE;
DROP TABLE IF EXISTS mg_fv_parent CASCADE;
DROP TYPE IF EXISTS mg_fv_enum CASCADE;
