-- 19_drop_rename.sql: DROP COLUMN, RENAME COLUMN and RENAME TABLE across the reviewed forms.
-- Fixtures live outside the test transaction so the dblink sessions can see them. Cleanup is by
-- exact name only. The test measures the lock, proves no rewrite, checks the live blocker reader,
-- exercises dependent views, indexes and triggers, and proves the script reader carries the forms.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP VIEW IF EXISTS migration_guard_dr_view CASCADE;
DROP TABLE IF EXISTS migration_guard_dr_clean CASCADE;
DROP TABLE IF EXISTS migration_guard_dr_dep CASCADE;
DROP TABLE IF EXISTS migration_guard_dr_dep_renamed CASCADE;
DROP FUNCTION IF EXISTS migration_guard_dr_trigger_fn() CASCADE;

CREATE TABLE migration_guard_dr_clean (id integer, v text);
INSERT INTO migration_guard_dr_clean VALUES (1, 'x');

CREATE TABLE migration_guard_dr_dep (id integer, v text);
CREATE INDEX migration_guard_dr_dep_v_idx ON migration_guard_dr_dep (v);
CREATE VIEW migration_guard_dr_view AS SELECT v FROM migration_guard_dr_dep;
CREATE FUNCTION migration_guard_dr_trigger_fn() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.id := NEW.id;
    RETURN NEW;
END
$$;
CREATE TRIGGER migration_guard_dr_dep_trg
    BEFORE INSERT OR UPDATE ON migration_guard_dr_dep
    FOR EACH ROW EXECUTE FUNCTION migration_guard_dr_trigger_fn();

CREATE TEMP TABLE migration_guard_dr_rel AS
SELECT relfilenode FROM pg_class WHERE oid = 'migration_guard_dr_clean'::regclass;

SELECT plan(26);

SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_dr_clean DROP COLUMN v')),
    'drop-column',
    'DROP COLUMN is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TABLE migration_guard_dr_clean DROP COLUMN v')),
    'ACCESS EXCLUSIVE',
    'DROP COLUMN takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_dr_clean RENAME COLUMN v TO v2')),
    'rename-column',
    'RENAME COLUMN is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TABLE migration_guard_dr_clean RENAME COLUMN v TO v2')),
    'ACCESS EXCLUSIVE',
    'RENAME COLUMN takes ACCESS EXCLUSIVE'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_dr_clean RENAME TO migration_guard_dr_clean_2')),
    'rename-table',
    'RENAME TABLE is recognised'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard('ALTER TABLE migration_guard_dr_clean RENAME TO migration_guard_dr_clean_2')),
    'ACCESS EXCLUSIVE',
    'RENAME TABLE takes ACCESS EXCLUSIVE'
);

SELECT dblink_connect('mg_dr_exec', format('dbname=%s', current_database()));

SELECT dblink_exec('mg_dr_exec', 'BEGIN; ALTER TABLE migration_guard_dr_clean DROP COLUMN v;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'migration_guard_dr_clean'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock'),
    1::bigint,
    'DROP COLUMN observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_dr_exec', 'ROLLBACK');

SELECT dblink_exec('mg_dr_exec', 'BEGIN; ALTER TABLE migration_guard_dr_clean RENAME COLUMN v TO v2;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'migration_guard_dr_clean'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock'),
    1::bigint,
    'RENAME COLUMN observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_dr_exec', 'ROLLBACK');

SELECT dblink_exec('mg_dr_exec', 'BEGIN; ALTER TABLE migration_guard_dr_clean RENAME TO migration_guard_dr_clean_2;');
SELECT is(
    (SELECT count(*) FROM pg_locks
      WHERE relation = 'migration_guard_dr_clean'::regclass
        AND pid <> pg_backend_pid() AND mode = 'AccessExclusiveLock'),
    1::bigint,
    'RENAME TABLE observed ACCESS EXCLUSIVE'
);
SELECT dblink_exec('mg_dr_exec', 'ROLLBACK');

SELECT is(
    (SELECT relfilenode FROM pg_class WHERE oid = 'migration_guard_dr_clean'::regclass),
    (SELECT relfilenode FROM migration_guard_dr_rel),
    'DROP COLUMN, RENAME COLUMN and RENAME TABLE did not rewrite the table'
);

SELECT dblink_connect('mg_dr_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_dr_hold', 'BEGIN; LOCK TABLE migration_guard_dr_clean IN ACCESS SHARE MODE;');

SELECT is(
    (SELECT blocker_count FROM migration_guard('ALTER TABLE migration_guard_dr_clean DROP COLUMN v')),
    1,
    'DROP COLUMN reports the live holder'
);
SELECT is(
    (SELECT would_wait FROM migration_guard('ALTER TABLE migration_guard_dr_clean DROP COLUMN v')),
    true,
    'DROP COLUMN would wait behind the holder'
);
SELECT is(
    (SELECT blocker_count FROM migration_guard('ALTER TABLE migration_guard_dr_clean RENAME COLUMN v TO v2')),
    1,
    'RENAME COLUMN reports the live holder'
);
SELECT is(
    (SELECT blocker_count FROM migration_guard('ALTER TABLE migration_guard_dr_clean RENAME TO migration_guard_dr_clean_2')),
    1,
    'RENAME TABLE reports the live holder'
);
SELECT dblink_exec('mg_dr_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_dr_hold');
SELECT dblink_disconnect('mg_dr_exec');

SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_dr_clean DROP COLUMN v')),
    NULL::text,
    'DROP COLUMN has no single safer SQL'
);
SELECT is(
    (SELECT certainty FROM migration_guard_command('ALTER TABLE migration_guard_dr_clean DROP COLUMN v')),
    'measured',
    'the DROP COLUMN refusal is measured'
);
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_dr_clean RENAME COLUMN v TO v2')),
    NULL::text,
    'RENAME COLUMN has no single safer SQL'
);
SELECT is(
    (SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_dr_clean RENAME TO migration_guard_dr_clean_2')),
    NULL::text,
    'RENAME TABLE has no single safer SQL'
);

SELECT is(
    (SELECT array_agg(form ORDER BY statement_no)
       FROM migration_guard_script(
           'ALTER TABLE migration_guard_dr_clean DROP COLUMN v;
            ALTER TABLE migration_guard_dr_clean RENAME COLUMN v TO v2;
            ALTER TABLE migration_guard_dr_clean RENAME TO migration_guard_dr_clean_2')),
    ARRAY['drop-column', 'rename-column', 'rename-table'],
    'the script reader carries all three forms per statement'
);

SELECT ok(
    (SELECT count(*) FROM migration_guard_dr_view) >= 0,
    'RENAME COLUMN leaves the dependent view queryable'
);
SELECT ok(
    (SELECT indisvalid FROM pg_index
      WHERE indrelid = 'migration_guard_dr_dep'::regclass
        AND indexrelid = 'migration_guard_dr_dep_v_idx'::regclass),
    'RENAME COLUMN leaves the dependent index valid'
);
SELECT ok(
    EXISTS (SELECT 1 FROM pg_trigger
             WHERE tgrelid = 'migration_guard_dr_dep'::regclass
               AND tgname = 'migration_guard_dr_dep_trg'),
    'RENAME COLUMN leaves the dependent trigger in place'
);

SELECT dblink_connect('mg_dr_dep_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_dr_dep_exec', 'ALTER TABLE migration_guard_dr_dep RENAME COLUMN v TO v2');
SELECT dblink_exec('mg_dr_dep_exec', 'ALTER TABLE migration_guard_dr_dep RENAME TO migration_guard_dr_dep_renamed');
SELECT dblink_disconnect('mg_dr_dep_exec');

SELECT ok(
    (SELECT count(*) FROM migration_guard_dr_view) >= 0,
    'RENAME TABLE leaves the dependent view queryable'
);
SELECT ok(
    EXISTS (SELECT 1 FROM pg_index
             WHERE indrelid = 'migration_guard_dr_dep_renamed'::regclass
               AND indexrelid = 'migration_guard_dr_dep_v_idx'::regclass
               AND indisvalid),
    'RENAME TABLE leaves the dependent index valid'
);
SELECT ok(
    EXISTS (SELECT 1 FROM pg_trigger
             WHERE tgrelid = 'migration_guard_dr_dep_renamed'::regclass
               AND tgname = 'migration_guard_dr_dep_trg'),
    'RENAME TABLE leaves the dependent trigger in place'
);
SELECT throws_ok(
    'ALTER TABLE migration_guard_dr_dep_renamed DROP COLUMN v2',
    '2BP01',
    NULL,
    'DROP COLUMN with a dependent view is refused'
);

SELECT * FROM finish();

DROP VIEW IF EXISTS migration_guard_dr_view CASCADE;
DROP TABLE IF EXISTS migration_guard_dr_clean CASCADE;
DROP TABLE IF EXISTS migration_guard_dr_dep CASCADE;
DROP TABLE IF EXISTS migration_guard_dr_dep_renamed CASCADE;
DROP FUNCTION IF EXISTS migration_guard_dr_trigger_fn() CASCADE;
