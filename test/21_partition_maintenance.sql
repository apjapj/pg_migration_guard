-- 21_partition_maintenance.sql: ATTACH PARTITION, DETACH PARTITION,
-- DETACH PARTITION CONCURRENTLY, VACUUM FULL and CLUSTER. Fixtures live outside the test
-- transaction because dblink must see them; cleanup is by exact name only. The test measures both
-- relations for the partition forms, the rewrite and scan fields, the live blocker reader, the
-- transaction restrictions and the concurrent detach. Nothing is executed by the readers.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS mg_pm_attach_parent CASCADE;
DROP TABLE IF EXISTS mg_pm_attach_child CASCADE;
DROP TABLE IF EXISTS mg_pm_detach_parent CASCADE;
DROP TABLE IF EXISTS mg_pm_detach_part CASCADE;
DROP TABLE IF EXISTS mg_pm_conc_parent CASCADE;
DROP TABLE IF EXISTS mg_pm_conc_part CASCADE;
DROP TABLE IF EXISTS mg_pm_vac CASCADE;
DROP TABLE IF EXISTS mg_pm_cluster CASCADE;

CREATE TABLE mg_pm_attach_parent (id integer, d date) PARTITION BY RANGE (d);
CREATE TABLE mg_pm_attach_child (id integer, d date);
INSERT INTO mg_pm_attach_child SELECT g, '2026-01-15'::date FROM generate_series(1, 100) g;

CREATE TABLE mg_pm_detach_parent (id integer, d date) PARTITION BY RANGE (d);
CREATE TABLE mg_pm_detach_part
    PARTITION OF mg_pm_detach_parent FOR VALUES FROM ('2026-01-01') TO ('2026-02-01');

CREATE TABLE mg_pm_conc_parent (id integer, d date) PARTITION BY RANGE (d);
CREATE TABLE mg_pm_conc_part
    PARTITION OF mg_pm_conc_parent FOR VALUES FROM ('2026-01-01') TO ('2026-02-01');

CREATE TABLE mg_pm_vac (id integer PRIMARY KEY, v text);
INSERT INTO mg_pm_vac SELECT g, 'x' FROM generate_series(1, 5000) g;
CREATE INDEX mg_pm_vac_idx ON mg_pm_vac (v);

CREATE TABLE mg_pm_cluster (id integer PRIMARY KEY, v text);
INSERT INTO mg_pm_cluster SELECT g, 'x' FROM generate_series(1, 5000) g;
CREATE INDEX mg_pm_cluster_idx ON mg_pm_cluster (v);

CREATE TEMP TABLE mg_pm_rel AS
SELECT (SELECT relfilenode FROM pg_class WHERE oid = 'mg_pm_vac'::regclass) AS vac_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_pm_cluster'::regclass) AS cluster_rel,
       (SELECT relfilenode FROM pg_class WHERE oid = 'mg_pm_attach_parent'::regclass) AS attach_rel;

SELECT plan(41);

SELECT is(
    (SELECT form
       FROM migration_guard(
           'ALTER TABLE mg_pm_attach_parent ATTACH PARTITION mg_pm_attach_child
            FOR VALUES FROM (''2026-01-01'') TO (''2026-02-01'')')),
    'attach-partition',
    'ATTACH PARTITION is recognised'
);
SELECT is(
    (SELECT lock_mode
       FROM migration_guard(
           'ALTER TABLE mg_pm_attach_parent ATTACH PARTITION mg_pm_attach_child
            FOR VALUES FROM (''2026-01-01'') TO (''2026-02-01'')')),
    'SHARE UPDATE EXCLUSIVE',
    'ATTACH PARTITION takes SHARE UPDATE EXCLUSIVE on the parent'
);
SELECT is(
    (SELECT second_lock_mode FROM migration_guard_forms WHERE form = 'attach-partition'),
    'ACCESS EXCLUSIVE',
    'ATTACH PARTITION carries the partition lock'
);
SELECT ok(
    (SELECT detail LIKE '%second lock ACCESS EXCLUSIVE%'
       FROM migration_guard(
           'ALTER TABLE mg_pm_attach_parent ATTACH PARTITION mg_pm_attach_child
            FOR VALUES FROM (''2026-01-01'') TO (''2026-02-01'')')),
    'ATTACH PARTITION names the second relation lock'
);
SELECT is(
    (SELECT form
       FROM migration_guard(
           'ALTER TABLE mg_pm_detach_parent DETACH PARTITION mg_pm_detach_part')),
    'detach-partition',
    'DETACH PARTITION is recognised'
);
SELECT is(
    (SELECT lock_mode
       FROM migration_guard(
           'ALTER TABLE mg_pm_detach_parent DETACH PARTITION mg_pm_detach_part')),
    'ACCESS EXCLUSIVE',
    'DETACH PARTITION takes ACCESS EXCLUSIVE on the parent'
);
SELECT is(
    (SELECT second_lock_mode FROM migration_guard_forms WHERE form = 'detach-partition'),
    'ACCESS EXCLUSIVE',
    'DETACH PARTITION carries the partition lock'
);
SELECT is(
    (SELECT form
       FROM migration_guard(
           'ALTER TABLE mg_pm_conc_parent DETACH PARTITION mg_pm_conc_part CONCURRENTLY')),
    'detach-partition-concurrently',
    'DETACH PARTITION CONCURRENTLY is recognised'
);
SELECT is(
    (SELECT lock_mode
       FROM migration_guard(
           'ALTER TABLE mg_pm_conc_parent DETACH PARTITION mg_pm_conc_part CONCURRENTLY')),
    'SHARE UPDATE EXCLUSIVE',
    'DETACH PARTITION CONCURRENTLY takes SHARE UPDATE EXCLUSIVE'
);
SELECT is(
    (SELECT second_lock_mode FROM migration_guard_forms WHERE form = 'detach-partition-concurrently'),
    'SHARE UPDATE EXCLUSIVE',
    'DETACH PARTITION CONCURRENTLY carries the partition lock'
);
SELECT is(
    (SELECT form FROM migration_guard('VACUUM FULL mg_pm_vac')),
    'vacuum-full',
    'VACUUM FULL is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('VACUUM FULL mg_pm_vac')),
    'ACCESS EXCLUSIVE',
    'VACUUM FULL takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('VACUUM FULL mg_pm_vac')),
    'yes',
    'VACUUM FULL rewrites the table'
);
SELECT is(
    (SELECT scans FROM migration_guard('VACUUM FULL mg_pm_vac')),
    'yes',
    'VACUUM FULL scans the table'
);
SELECT is(
    (SELECT form FROM migration_guard('VACUUM (FULL) mg_pm_vac')),
    'vacuum-full',
    'VACUUM (FULL) is the same form'
);
SELECT is(
    (SELECT form FROM migration_guard('CLUSTER mg_pm_cluster USING mg_pm_cluster_idx')),
    'cluster',
    'CLUSTER is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('CLUSTER mg_pm_cluster USING mg_pm_cluster_idx')),
    'ACCESS EXCLUSIVE',
    'CLUSTER takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT rewrites FROM migration_guard('CLUSTER mg_pm_cluster USING mg_pm_cluster_idx')),
    'yes',
    'CLUSTER rewrites the table'
);
SELECT is(
    (SELECT scans FROM migration_guard('CLUSTER mg_pm_cluster USING mg_pm_cluster_idx')),
    'yes',
    'CLUSTER scans the table'
);
SELECT ok(
    (SELECT command LIKE 'ALTER TABLE mg_pm_detach_parent DETACH PARTITION mg_pm_detach_part CONCURRENTLY%'
       FROM migration_guard_command(
           'ALTER TABLE mg_pm_detach_parent DETACH PARTITION mg_pm_detach_part')),
    'DETACH PARTITION prints the concurrent form'
);
SELECT is(
    (SELECT command
       FROM migration_guard_command(
           'ALTER TABLE mg_pm_attach_parent ATTACH PARTITION mg_pm_attach_child
            FOR VALUES FROM (''2026-01-01'') TO (''2026-02-01'')')),
    NULL::text,
    'ATTACH PARTITION has no single safer SQL'
);
SELECT is(
    (SELECT command FROM migration_guard_command('VACUUM FULL mg_pm_vac')),
    NULL::text,
    'VACUUM FULL has no single safer SQL'
);
SELECT is(
    (SELECT command FROM migration_guard_command('CLUSTER mg_pm_cluster USING mg_pm_cluster_idx')),
    NULL::text,
    'CLUSTER has no single safer SQL'
);
SELECT is(
    (SELECT command
       FROM migration_guard_command(
           'ALTER TABLE mg_pm_conc_parent DETACH PARTITION mg_pm_conc_part CONCURRENTLY')),
    NULL::text,
    'DETACH PARTITION CONCURRENTLY is already the safer form'
);

SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script(
           'ALTER TABLE mg_pm_attach_parent ATTACH PARTITION mg_pm_attach_child
              FOR VALUES FROM (''2026-01-01'') TO (''2026-02-01'');
            ALTER TABLE mg_pm_detach_parent DETACH PARTITION mg_pm_detach_part;
            ALTER TABLE mg_pm_conc_parent DETACH PARTITION mg_pm_conc_part CONCURRENTLY;
            VACUUM FULL mg_pm_vac;
            CLUSTER mg_pm_cluster USING mg_pm_cluster_idx')),
    ARRAY['attach-partition', 'detach-partition', 'detach-partition-concurrently',
          'vacuum-full', 'cluster'],
    'the script reader carries all five forms per statement'
);

SELECT dblink_connect('mg_pm_exec', format('dbname=%s', current_database()));

SELECT dblink_exec('mg_pm_exec',
    'BEGIN; ALTER TABLE mg_pm_attach_parent ATTACH PARTITION mg_pm_attach_child
     FOR VALUES FROM (''2026-01-01'') TO (''2026-02-01'');');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_pm_attach_parent'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareUpdateExclusiveLock' AND granted),
    1::bigint,
    'ATTACH observed SHARE UPDATE EXCLUSIVE on the parent'
);
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_pm_attach_child'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'ATTACH observed ACCESS EXCLUSIVE on the partition'
);
SELECT dblink_exec('mg_pm_exec', 'ROLLBACK');

SELECT dblink_exec('mg_pm_exec',
    'BEGIN; ALTER TABLE mg_pm_detach_parent DETACH PARTITION mg_pm_detach_part;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_pm_detach_parent'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'DETACH observed ACCESS EXCLUSIVE on the parent'
);
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_pm_detach_part'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'DETACH observed ACCESS EXCLUSIVE on the partition'
);
SELECT dblink_exec('mg_pm_exec', 'ROLLBACK');

SELECT dblink_exec('mg_pm_exec', 'BEGIN; CLUSTER mg_pm_cluster USING mg_pm_cluster_idx;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_pm_cluster'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint,
    'CLUSTER observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_pm_exec', 'ROLLBACK');
SELECT dblink_disconnect('mg_pm_exec');

SELECT dblink_connect('mg_pm_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_pm_hold',
    'BEGIN; LOCK TABLE mg_pm_attach_child IN ACCESS SHARE MODE;');
SELECT is(
    (SELECT blocker_count
       FROM migration_guard(
           'ALTER TABLE mg_pm_attach_parent ATTACH PARTITION mg_pm_attach_child
            FOR VALUES FROM (''2026-01-01'') TO (''2026-02-01'')')),
    1,
    'ATTACH reports a blocker on the partition relation'
);
SELECT dblink_exec('mg_pm_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_pm_hold');

SELECT dblink_connect('mg_pm_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_pm_hold',
    'BEGIN; LOCK TABLE mg_pm_detach_part IN ACCESS SHARE MODE;');
SELECT is(
    (SELECT blocker_count
       FROM migration_guard(
           'ALTER TABLE mg_pm_detach_parent DETACH PARTITION mg_pm_detach_part')),
    1,
    'DETACH reports a blocker on the partition relation'
);
SELECT dblink_exec('mg_pm_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_pm_hold');

SELECT dblink_connect('mg_pm_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_pm_hold',
    'BEGIN; LOCK TABLE mg_pm_vac IN ACCESS SHARE MODE;');
SELECT dblink_connect('mg_pm_vac_exec', format('dbname=%s application_name=mg_pm_vac_exec', current_database()));
SELECT dblink_send_query('mg_pm_vac_exec', 'VACUUM FULL mg_pm_vac');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'mg_pm_vac'::regclass
           AND mode = 'AccessExclusiveLock' AND NOT granted
           AND pid <> pg_backend_pid();
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'VACUUM FULL did not reach a waiting lock';
    END IF;
END
$$;
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_pm_vac'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND NOT granted),
    1::bigint,
    'VACUUM FULL observed a waiting ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_pm_hold', 'ROLLBACK');
DO $$
DECLARE
    busy boolean := true;
BEGIN
    FOR i IN 1..200 LOOP
        SELECT dblink_is_busy('mg_pm_vac_exec') INTO busy;
        EXIT WHEN NOT busy;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF busy THEN
        RAISE EXCEPTION 'VACUUM FULL did not finish';
    END IF;
END
$$;
SELECT dblink_disconnect('mg_pm_vac_exec');
SELECT dblink_disconnect('mg_pm_hold');

SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_pm_vac'::regclass),
    (SELECT vac_rel FROM mg_pm_rel),
    'VACUUM FULL rewrote the table'
);
CLUSTER mg_pm_cluster USING mg_pm_cluster_idx;
SELECT isnt(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_pm_cluster'::regclass),
    (SELECT cluster_rel FROM mg_pm_rel),
    'CLUSTER rewrote the table'
);
SELECT is(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_pm_attach_parent'::regclass),
    (SELECT attach_rel FROM mg_pm_rel),
    'ATTACH did not rewrite the parent'
);

SELECT dblink_connect('mg_pm_conc_exec', format('dbname=%s application_name=mg_pm_conc_exec', current_database()));
SELECT dblink_connect('mg_pm_conc_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_pm_conc_hold',
    'BEGIN; LOCK TABLE mg_pm_conc_parent IN SHARE UPDATE EXCLUSIVE MODE;');
SELECT dblink_send_query('mg_pm_conc_exec',
    'ALTER TABLE mg_pm_conc_parent DETACH PARTITION mg_pm_conc_part CONCURRENTLY');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'mg_pm_conc_parent'::regclass
           AND pid <> pg_backend_pid() AND NOT granted;
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'DETACH CONCURRENTLY did not reach a waiting lock';
    END IF;
END
$$;
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_pm_conc_parent'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareUpdateExclusiveLock'),
    2::bigint,
    'DETACH CONCURRENTLY observed SHARE UPDATE EXCLUSIVE on the parent'
);
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_pm_conc_part'::regclass
        AND pid <> pg_backend_pid() AND mode = 'ShareUpdateExclusiveLock' AND granted),
    1::bigint,
    'DETACH CONCURRENTLY observed SHARE UPDATE EXCLUSIVE on the partition'
);
SELECT dblink_exec('mg_pm_conc_hold', 'ROLLBACK');
DO $$
DECLARE
    busy boolean := true;
BEGIN
    FOR i IN 1..200 LOOP
        SELECT dblink_is_busy('mg_pm_conc_exec') INTO busy;
        EXIT WHEN NOT busy;
        PERFORM pg_sleep(0.1);
    END LOOP;
    IF busy THEN
        RAISE EXCEPTION 'DETACH CONCURRENTLY did not finish';
    END IF;
END
$$;
SELECT dblink_disconnect('mg_pm_conc_exec');
SELECT dblink_disconnect('mg_pm_conc_hold');

SELECT dblink_connect('mg_pm_tx_vac', format('dbname=%s', current_database()));
SELECT throws_ok(
    $q$SELECT dblink_exec('mg_pm_tx_vac', 'BEGIN; VACUUM FULL mg_pm_vac')$q$,
    NULL,
    NULL,
    'VACUUM FULL cannot run inside a transaction block'
);
SELECT dblink_disconnect('mg_pm_tx_vac');

SELECT dblink_connect('mg_pm_tx_detach', format('dbname=%s', current_database()));
SELECT throws_ok(
    $q$SELECT dblink_exec('mg_pm_tx_detach', 'BEGIN; ALTER TABLE mg_pm_detach_parent DETACH PARTITION mg_pm_detach_part CONCURRENTLY')$q$,
    NULL,
    NULL,
    'DETACH PARTITION CONCURRENTLY cannot run inside a transaction block'
);
SELECT dblink_disconnect('mg_pm_tx_detach');

SELECT dblink_connect('mg_pm_tx_cluster', format('dbname=%s', current_database()));
SELECT lives_ok(
    $q$SELECT dblink_exec('mg_pm_tx_cluster', 'BEGIN; CLUSTER mg_pm_cluster USING mg_pm_cluster_idx; ROLLBACK')$q$,
    'CLUSTER can run inside a transaction block'
);
SELECT dblink_disconnect('mg_pm_tx_cluster');

SELECT * FROM finish();

DROP TABLE IF EXISTS mg_pm_attach_parent CASCADE;
DROP TABLE IF EXISTS mg_pm_attach_child CASCADE;
DROP TABLE IF EXISTS mg_pm_detach_parent CASCADE;
DROP TABLE IF EXISTS mg_pm_detach_part CASCADE;
DROP TABLE IF EXISTS mg_pm_conc_parent CASCADE;
DROP TABLE IF EXISTS mg_pm_conc_part CASCADE;
DROP TABLE IF EXISTS mg_pm_vac CASCADE;
DROP TABLE IF EXISTS mg_pm_cluster CASCADE;
