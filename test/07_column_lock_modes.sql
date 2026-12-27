-- 07_column_lock_modes.sql: run each reviewed column form in a second session over dblink and
-- compare the lock PostgreSQL actually took with the forms row. Fixtures live outside the test
-- transaction because the dblink sessions must see them; cleanup is exact-name only.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS migration_guard_column_lock_evidence CASCADE;
CREATE TABLE migration_guard_column_lock_evidence (id integer, v text);
INSERT INTO migration_guard_column_lock_evidence VALUES (1, 'x');

SELECT plan(5);

SELECT dblink_connect('mg_col_exec', format('dbname=%s', current_database()));

SELECT dblink_exec('mg_col_exec',
                   'BEGIN; ALTER TABLE migration_guard_column_lock_evidence ADD COLUMN c1 integer;');
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'add-column-no-default'
      WHERE l.relation = 'migration_guard_column_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'ADD COLUMN without default observed lock matches the forms row'
);
SELECT dblink_exec('mg_col_exec', 'ROLLBACK');

SELECT dblink_exec('mg_col_exec',
                   'BEGIN; ALTER TABLE migration_guard_column_lock_evidence ADD COLUMN c2 integer DEFAULT 0;');
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'add-column-constant-default'
      WHERE l.relation = 'migration_guard_column_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'ADD COLUMN with constant default observed lock matches the forms row'
);
SELECT dblink_exec('mg_col_exec', 'ROLLBACK');

SELECT dblink_exec('mg_col_exec',
                   'BEGIN; ALTER TABLE migration_guard_column_lock_evidence ADD COLUMN c3 float8 DEFAULT random();');
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'add-column-volatile-default'
      WHERE l.relation = 'migration_guard_column_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'ADD COLUMN with volatile default observed lock matches the forms row'
);
SELECT dblink_exec('mg_col_exec', 'ROLLBACK');

SELECT dblink_exec('mg_col_exec',
                   'BEGIN; ALTER TABLE migration_guard_column_lock_evidence ALTER COLUMN id TYPE bigint;');
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'alter-column-type'
      WHERE l.relation = 'migration_guard_column_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'ALTER COLUMN TYPE observed lock matches the forms row'
);
SELECT dblink_exec('mg_col_exec', 'ROLLBACK');

SELECT dblink_exec('mg_col_exec',
                   'BEGIN; ALTER TABLE migration_guard_column_lock_evidence ALTER COLUMN id SET NOT NULL;');
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'set-not-null'
      WHERE l.relation = 'migration_guard_column_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'SET NOT NULL observed lock matches the forms row'
);
SELECT dblink_exec('mg_col_exec', 'ROLLBACK');

SELECT dblink_disconnect('mg_col_exec');
SELECT * FROM finish();

DROP TABLE IF EXISTS migration_guard_column_lock_evidence CASCADE;
