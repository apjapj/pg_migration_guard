-- 28_coverage_families.sql: new reviewed families for the 2026-12-16 coverage work:
-- constraint lifecycle (DROP CONSTRAINT and PG 18+ NOT NULL constraints) and PG 19 REPACK.
-- Fixtures are exact mg_cf_ names; PostgreSQL-version-specific execution is guarded, and
-- assertions still have one row on every major.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS mg_cf_child, mg_cf_nn, mg_cf_nn2, mg_cf_repack, mg_cf_canary CASCADE;
CREATE TABLE mg_cf_child (id integer PRIMARY KEY, val integer, note text);
INSERT INTO mg_cf_child VALUES (1, 10, 'a'), (2, 20, 'b');
ALTER TABLE mg_cf_child ADD CONSTRAINT mg_cf_ck CHECK (val >= 0);
CREATE TABLE mg_cf_nn (id integer, note text);
INSERT INTO mg_cf_nn VALUES (1, 'a'), (2, 'b');
CREATE TABLE mg_cf_nn2 (id integer, note text);
INSERT INTO mg_cf_nn2 VALUES (1, 'a'), (2, 'b');
DO $$ BEGIN IF current_setting('server_version_num')::int >= 180000 THEN EXECUTE 'ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note NOT VALID'; END IF; END $$;
CREATE TABLE mg_cf_repack (id bigint PRIMARY KEY, note text, v text);
INSERT INTO mg_cf_repack SELECT g, 'note ' || g, md5(g::text) FROM generate_series(1, 500) g;
CREATE INDEX mg_cf_repack_v_idx ON mg_cf_repack (v);
CREATE TABLE mg_cf_canary (id integer);
INSERT INTO mg_cf_canary VALUES (1);
CREATE TEMP TABLE mg_cf_proof (family text, name text, ok boolean);

SELECT plan(35);

-- Constraint lifecycle: DROP CONSTRAINT, all supported majors.
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_cf_child DROP CONSTRAINT mg_cf_ck')),
    'drop-constraint', 'DROP CONSTRAINT is recognised');
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TABLE mg_cf_child DROP CONSTRAINT mg_cf_ck')),
    'ACCESS EXCLUSIVE', 'DROP CONSTRAINT takes ACCESS EXCLUSIVE');
SELECT ok(
    (SELECT rewrites = 'no' AND scans = 'no' AND blocks_reads AND blocks_writes
       FROM migration_guard('ALTER TABLE mg_cf_child DROP CONSTRAINT mg_cf_ck')),
    'DROP CONSTRAINT takes no rewrite, no scan, and blocks reads and writes');
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_cf_child DROP CONSTRAINT IF EXISTS mg_cf_ck CASCADE')),
    'drop-constraint', 'DROP CONSTRAINT IF EXISTS CASCADE is the same form');
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE mg_cf_child DROP CONSTRAINT mg_cf_ck')),
    NULL::text, 'DROP CONSTRAINT has no single safer command');
SELECT is(
    (SELECT certainty FROM migration_guard('ALTER TABLE mg_cf_child DROP CONSTRAINT mg_cf_ck')),
    'measured', 'DROP CONSTRAINT is a measured row');

SELECT dblink_connect('mg_cf_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_cf_exec', 'BEGIN; ALTER TABLE mg_cf_child DROP CONSTRAINT mg_cf_ck;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'mg_cf_child'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock' AND granted),
    1::bigint, 'DROP CONSTRAINT observed ACCESS EXCLUSIVE');
SELECT dblink_exec('mg_cf_exec', 'ROLLBACK');
SELECT dblink_disconnect('mg_cf_exec');

CREATE TEMP TABLE mg_cf_rel AS
SELECT (SELECT relfilenode FROM pg_class WHERE oid = 'mg_cf_child'::regclass) AS rel;
ALTER TABLE mg_cf_child DROP CONSTRAINT mg_cf_ck;
SELECT is(
    (SELECT relfilenode FROM pg_class WHERE oid = 'mg_cf_child'::regclass),
    (SELECT rel FROM mg_cf_rel), 'DROP CONSTRAINT did not rewrite the table');

SELECT ok(
    (SELECT form FROM migration_guard('ALTER TABLE mg_cf_child DROP CONSTRAINT mg_cf_ck; DROP TABLE mg_cf_canary')) = 'not recognised',
    'a stacked DROP CONSTRAINT statement is refused');

-- PG 18+ NOT NULL constraints: classification on every major, actual fixture on 18+.
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note NOT VALID')),
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN 'add-not-null-not-valid' ELSE 'not recognised' END,
    'ADD CONSTRAINT NOT NULL NOT VALID is proved on 18+ only');
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_cf_nn ADD NOT NULL note NOT VALID')),
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN 'add-not-null-not-valid' ELSE 'not recognised' END,
    'unnamed ADD NOT NULL NOT VALID is the same form on 18+');
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck2 NOT NULL note')),
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN 'add-not-null-valid' ELSE 'not recognised' END,
    'ADD CONSTRAINT NOT NULL valid form is proved on 18+ only');
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_cf_nn VALIDATE CONSTRAINT mg_cf_nn_ck')),
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN 'validate-not-null' ELSE 'not recognised' END,
    'VALIDATE CONSTRAINT of a NOT NULL constraint is proved on 18+ only');
SELECT is(
    (SELECT coalesce(lock_mode,'null') || '/' || coalesce(rewrites,'null') || '/' || coalesce(scans,'null')
       FROM migration_guard('ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note NOT VALID')),
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN 'ACCESS EXCLUSIVE/no/no' ELSE 'null/null/null' END,
    'ADD NOT NULL NOT VALID takes ACCESS EXCLUSIVE with no rewrite and no scan');
SELECT is(
    (SELECT coalesce(lock_mode,'null') || '/' || coalesce(rewrites,'null') || '/' || coalesce(scans,'null')
       FROM migration_guard('ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck2 NOT NULL note')),
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN 'ACCESS EXCLUSIVE/no/yes' ELSE 'null/null/null' END,
    'ADD NOT NULL valid takes ACCESS EXCLUSIVE and scans');
SELECT is(
    (SELECT coalesce(lock_mode,'null') || '/' || coalesce(rewrites,'null') || '/' || coalesce(scans,'null')
       FROM migration_guard('ALTER TABLE mg_cf_nn VALIDATE CONSTRAINT mg_cf_nn_ck')),
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN 'SHARE UPDATE EXCLUSIVE/no/yes' ELSE 'null/null/null' END,
    'VALIDATE NOT NULL takes SHARE UPDATE EXCLUSIVE and scans');
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN
        (SELECT command FROM migration_guard_command('ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note'))
          = 'ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note NOT VALID; ALTER TABLE mg_cf_nn VALIDATE CONSTRAINT mg_cf_nn_ck'
    ELSE
        (SELECT command FROM migration_guard_command('ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note')) IS NULL
    END,
    'ADD NOT NULL valid prints the two-step NOT VALID and VALIDATE sequence');
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN
        (SELECT command FROM migration_guard_command('ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note NOT VALID'))
          = 'ALTER TABLE mg_cf_nn VALIDATE CONSTRAINT mg_cf_nn_ck'
    ELSE
        (SELECT command FROM migration_guard_command('ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note NOT VALID')) IS NULL
    END,
    'ADD NOT NULL NOT VALID prints the VALIDATE statement');
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE mg_cf_nn VALIDATE CONSTRAINT mg_cf_nn_ck')),
    NULL::text, 'VALIDATE NOT NULL has no further safer command');
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE mg_cf_nn ADD NOT NULL note NOT VALID')),
    NULL::text, 'unnamed ADD NOT NULL has no named command');
SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script(
           'ALTER TABLE mg_cf_nn ADD CONSTRAINT mg_cf_nn_ck NOT NULL note NOT VALID;
            ALTER TABLE mg_cf_nn VALIDATE CONSTRAINT mg_cf_nn_ck')),
    CASE WHEN current_setting('server_version_num')::int >= 180000
         THEN ARRAY['add-not-null-not-valid', 'validate-not-null']
         ELSE ARRAY['not recognised', 'not recognised'] END,
    'the script reader carries both NOT NULL constraint forms');

DO $$
DECLARE
    ae_count integer;
    validated boolean;
BEGIN
    IF current_setting('server_version_num')::int >= 180000 THEN
        EXECUTE 'ALTER TABLE mg_cf_nn2 ADD CONSTRAINT mg_cf_nn2_ck NOT NULL note NOT VALID';
        SELECT count(*) INTO ae_count FROM pg_locks
         WHERE relation = 'mg_cf_nn2'::regclass AND pid = pg_backend_pid()
           AND mode = 'AccessExclusiveLock' AND granted;
        SELECT convalidated INTO validated FROM pg_constraint
         WHERE conrelid = 'mg_cf_nn2'::regclass AND conname = 'mg_cf_nn2_ck';
        INSERT INTO mg_cf_proof VALUES ('nn', 'not_valid_lock', ae_count >= 1);
        INSERT INTO mg_cf_proof VALUES ('nn', 'not_valid_unvalidated', validated IS FALSE);
        EXECUTE 'ALTER TABLE mg_cf_nn2 VALIDATE CONSTRAINT mg_cf_nn2_ck';
        SELECT convalidated INTO validated FROM pg_constraint
         WHERE conrelid = 'mg_cf_nn2'::regclass AND conname = 'mg_cf_nn2_ck';
        INSERT INTO mg_cf_proof VALUES ('nn', 'validate_validated', validated IS TRUE);
        INSERT INTO mg_cf_proof VALUES ('nn', 'validate_lock',
            EXISTS (SELECT 1 FROM pg_locks
                     WHERE relation = 'mg_cf_nn2'::regclass AND pid = pg_backend_pid()
                       AND mode = 'ShareUpdateExclusiveLock' AND granted));
    ELSE
        INSERT INTO mg_cf_proof VALUES ('nn', 'skip', true);
    END IF;
END
$$;
SELECT ok(
    (SELECT bool_and(ok) FROM mg_cf_proof WHERE family = 'nn'),
    'NOT NULL NOT VALID and VALIDATE fixture passed on 18+ (guarded on older majors)');
SELECT ok(
    (SELECT form FROM migration_guard('ALTER TABLE mg_cf_nn ADD CONSTRAINT x NOT NULL note NOT VALID; DROP TABLE mg_cf_canary')) = 'not recognised',
    'a stacked ADD NOT NULL statement is refused');

-- PG 19 REPACK family: classification on every major, actual fixture on 19.0.
SELECT is(
    (SELECT form FROM migration_guard('REPACK mg_cf_repack')),
    CASE WHEN current_setting('server_version_num')::int >= 190000 THEN 'repack' ELSE 'not recognised' END,
    'REPACK is proved on 19+ only');
SELECT is(
    (SELECT form FROM migration_guard('REPACK (CONCURRENTLY) mg_cf_repack')),
    CASE WHEN current_setting('server_version_num')::int >= 190000 THEN 'repack-concurrently' ELSE 'not recognised' END,
    'REPACK (CONCURRENTLY) is proved on 19+ only');
SELECT is(
    (SELECT coalesce(lock_mode,'null') || '/' || coalesce(rewrites,'null') || '/' || coalesce(scans,'null')
       FROM migration_guard('REPACK mg_cf_repack')),
    CASE WHEN current_setting('server_version_num')::int >= 190000 THEN 'ACCESS EXCLUSIVE/yes/yes' ELSE 'null/null/null' END,
    'REPACK takes ACCESS EXCLUSIVE, rewrites and scans');
SELECT is(
    (SELECT coalesce(lock_mode,'null') || '/' || coalesce(rewrites,'null') || '/' || coalesce(scans,'null')
       FROM migration_guard('REPACK (CONCURRENTLY) mg_cf_repack')),
    CASE WHEN current_setting('server_version_num')::int >= 190000 THEN 'SHARE UPDATE EXCLUSIVE/yes/yes' ELSE 'null/null/null' END,
    'REPACK (CONCURRENTLY) takes SHARE UPDATE EXCLUSIVE and rewrites and scans');
SELECT is(
    (SELECT command FROM migration_guard_command('REPACK mg_cf_repack')),
    CASE WHEN current_setting('server_version_num')::int >= 190000 THEN 'REPACK (CONCURRENTLY) mg_cf_repack' ELSE NULL END,
    'REPACK prints the concurrent form');
SELECT is(
    (SELECT command FROM migration_guard_command('REPACK (VERBOSE, ANALYZE) mg_cf_repack')),
    CASE WHEN current_setting('server_version_num')::int >= 190000 THEN 'REPACK (VERBOSE, ANALYZE, CONCURRENTLY) mg_cf_repack' ELSE NULL END,
    'REPACK option list prints the concurrent option added');
SELECT is(
    (SELECT command FROM migration_guard_command('REPACK (CONCURRENTLY) mg_cf_repack')),
    NULL::text, 'REPACK CONCURRENTLY has no further safer command');
SELECT is(
    (SELECT form FROM migration_guard('REPACK (CONCURRENTLY, ANALYZE) mg_cf_repack (id, note)')),
    CASE WHEN current_setting('server_version_num')::int >= 190000 THEN 'repack-concurrently' ELSE 'not recognised' END,
    'REPACK CONCURRENTLY with a column list and ANALYZE is the same form');
SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script('REPACK mg_cf_repack; REPACK (CONCURRENTLY) mg_cf_repack')),
    CASE WHEN current_setting('server_version_num')::int >= 190000
         THEN ARRAY['repack', 'repack-concurrently']
         ELSE ARRAY['not recognised', 'not recognised'] END,
    'the script reader carries both REPACK forms');

DO $$
DECLARE
    rel_before oid;
    rel_after oid;
    ae_count integer;
BEGIN
    IF current_setting('server_version_num')::int >= 190000 THEN
        PERFORM dblink_connect('mg_cf_plain', format('dbname=%s', current_database()));
        PERFORM dblink_exec('mg_cf_plain', 'BEGIN; REPACK mg_cf_repack;');
        SELECT count(*) INTO ae_count FROM pg_locks
         WHERE relation = 'mg_cf_repack'::regclass AND pid <> pg_backend_pid()
           AND mode = 'AccessExclusiveLock' AND granted;
        INSERT INTO mg_cf_proof VALUES ('repack', 'plain_lock', ae_count >= 1);
        PERFORM dblink_exec('mg_cf_plain', 'ROLLBACK');
        PERFORM dblink_disconnect('mg_cf_plain');
        SELECT relfilenode INTO rel_before FROM pg_class WHERE oid = 'mg_cf_repack'::regclass;
        PERFORM dblink_connect('mg_cf_plain', format('dbname=%s', current_database()));
        PERFORM dblink_exec('mg_cf_plain', 'REPACK mg_cf_repack');
        PERFORM dblink_disconnect('mg_cf_plain');
        SELECT relfilenode INTO rel_after FROM pg_class WHERE oid = 'mg_cf_repack'::regclass;
        INSERT INTO mg_cf_proof VALUES ('repack', 'plain_rewrite', rel_before <> rel_after);
    ELSE
        INSERT INTO mg_cf_proof VALUES ('repack', 'skip', true);
    END IF;
END
$$;

-- The concurrent REPACK proof runs in top-level autocommit statements so the observing
-- session does not keep an old transaction open while REPACK (CONCURRENTLY) waits.
SELECT CASE WHEN current_setting('server_version_num')::int >= 190000
            THEN dblink_connect('mg_cf_hold', format('dbname=%s', current_database())) END;
SELECT CASE WHEN current_setting('server_version_num')::int >= 190000
            THEN dblink_exec('mg_cf_hold', 'BEGIN; LOCK TABLE mg_cf_repack IN SHARE UPDATE EXCLUSIVE MODE;') END;
SELECT CASE WHEN current_setting('server_version_num')::int >= 190000
            THEN dblink_connect('mg_cf_conc', format('dbname=%s application_name=mg_cf_conc', current_database())) END;
CREATE TEMP TABLE mg_cf_repack_before AS
SELECT CASE WHEN current_setting('server_version_num')::int >= 190000
            THEN (SELECT relfilenode FROM pg_class WHERE oid = 'mg_cf_repack'::regclass) END AS rel;
SELECT CASE WHEN current_setting('server_version_num')::int >= 190000
            THEN dblink_send_query('mg_cf_conc', 'REPACK (CONCURRENTLY) mg_cf_repack') END;
DO $$
DECLARE waited integer;
BEGIN
    IF current_setting('server_version_num')::int >= 190000 THEN
        waited := 0;
        FOR i IN 1..100 LOOP
            SELECT count(*) INTO waited FROM pg_locks
             WHERE relation = 'mg_cf_repack'::regclass AND pid <> pg_backend_pid()
               AND mode = 'ShareUpdateExclusiveLock' AND NOT granted;
            EXIT WHEN waited > 0;
            PERFORM pg_sleep(0.1);
        END LOOP;
        INSERT INTO mg_cf_proof VALUES ('repack', 'conc_lock', waited > 0);
    END IF;
END
$$;
SELECT CASE WHEN current_setting('server_version_num')::int >= 190000
            THEN dblink_exec('mg_cf_hold', 'ROLLBACK') END;
DO $$
DECLARE busy boolean;
BEGIN
    IF current_setting('server_version_num')::int >= 190000 THEN
        busy := true;
        FOR i IN 1..200 LOOP
            SELECT dblink_is_busy('mg_cf_conc') INTO busy;
            EXIT WHEN NOT busy;
            PERFORM pg_sleep(0.05);
        END LOOP;
        IF busy THEN
            RAISE EXCEPTION 'REPACK CONCURRENTLY did not finish';
        END IF;
        PERFORM * FROM dblink_get_result('mg_cf_conc') AS t(x text);
        PERFORM dblink_disconnect('mg_cf_conc');
        PERFORM dblink_disconnect('mg_cf_hold');
        INSERT INTO mg_cf_proof VALUES ('repack', 'conc_rewrite',
            (SELECT relfilenode FROM pg_class WHERE oid = 'mg_cf_repack'::regclass)
              <> (SELECT rel FROM mg_cf_repack_before));
        BEGIN
            EXECUTE 'REPACK (CONCURRENTLY) mg_cf_repack';
            INSERT INTO mg_cf_proof VALUES ('repack', 'conc_tx_refused', false);
        EXCEPTION WHEN active_sql_transaction THEN
            INSERT INTO mg_cf_proof VALUES ('repack', 'conc_tx_refused', true);
        WHEN others THEN
            INSERT INTO mg_cf_proof VALUES ('repack', 'conc_tx_refused', false);
        END;
    ELSE
        INSERT INTO mg_cf_proof VALUES ('repack', 'skip', true);
    END IF;
END
$$;
SELECT ok(
    (SELECT bool_and(ok) FROM mg_cf_proof WHERE family = 'repack'),
    'REPACK plain and concurrent fixture passed on 19+ (guarded on older majors)');
SELECT ok(
    (SELECT form FROM migration_guard('REPACK mg_cf_repack; DROP TABLE mg_cf_canary')) = 'not recognised',
    'a stacked REPACK statement is refused');
SELECT is(
    (SELECT count(*) FROM mg_cf_canary), 1::bigint,
    'the hostile statements did not execute');

SELECT * FROM finish();

DROP TABLE IF EXISTS mg_cf_child, mg_cf_nn, mg_cf_nn2, mg_cf_repack, mg_cf_canary CASCADE;
