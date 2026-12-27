-- 05_index_lock_modes.sql: run each reviewed index form in a second session over dblink and compare
-- the lock mode PostgreSQL actually took with the forms row. Fixtures live outside the test
-- transaction because the dblink sessions must see them; cleanup is exact-name only.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS migration_guard_lock_evidence CASCADE;
CREATE TABLE migration_guard_lock_evidence (id integer, v text);
INSERT INTO migration_guard_lock_evidence VALUES (1, 'x');
CREATE INDEX migration_guard_lock_evidence_drop ON migration_guard_lock_evidence (id);
CREATE INDEX migration_guard_lock_evidence_drop_conc ON migration_guard_lock_evidence (id);
CREATE INDEX migration_guard_lock_evidence_drop2 ON migration_guard_lock_evidence (id);

SELECT plan(4);

SELECT dblink_connect('mg_lock_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_lock_exec',
                   'BEGIN; CREATE INDEX mg_lock_evidence_create ON migration_guard_lock_evidence (id);');
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'create-index'
      WHERE l.relation = 'migration_guard_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'CREATE INDEX observed lock matches the forms row'
);
SELECT dblink_exec('mg_lock_exec', 'ROLLBACK');

SELECT dblink_exec('mg_lock_exec',
                   'BEGIN; DROP INDEX migration_guard_lock_evidence_drop;');
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'drop-index'
      WHERE l.relation = 'migration_guard_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'DROP INDEX observed lock matches the forms row'
);
SELECT dblink_exec('mg_lock_exec', 'ROLLBACK');

SELECT dblink_connect('mg_lock_blocker', format('dbname=%s', current_database()));
SELECT dblink_connect('mg_lock_create_conc', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_lock_blocker',
                   'BEGIN; LOCK TABLE migration_guard_lock_evidence IN SHARE UPDATE EXCLUSIVE MODE;');
SELECT dblink_send_query('mg_lock_create_conc',
                         'CREATE INDEX CONCURRENTLY mg_lock_evidence_create_conc ON migration_guard_lock_evidence (id)');
SELECT pg_sleep(0.5);
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'create-index-concurrently'
      WHERE l.relation = 'migration_guard_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND l.granted = false
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'CREATE INDEX CONCURRENTLY observed waiting lock matches the forms row'
);
SELECT dblink_exec('mg_lock_blocker', 'ROLLBACK');
SELECT pg_sleep(1);
SELECT dblink_disconnect('mg_lock_create_conc');
SELECT dblink_disconnect('mg_lock_blocker');

SELECT dblink_connect('mg_lock_drop_blocker', format('dbname=%s', current_database()));
SELECT dblink_connect('mg_lock_drop_conc', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_lock_drop_blocker',
                   'BEGIN; LOCK TABLE migration_guard_lock_evidence IN SHARE UPDATE EXCLUSIVE MODE;');
SELECT dblink_send_query('mg_lock_drop_conc',
                         'DROP INDEX CONCURRENTLY migration_guard_lock_evidence_drop2');
SELECT pg_sleep(0.5);
SELECT is(
    (SELECT count(*)
       FROM pg_locks l
       JOIN migration_guard_forms f ON f.form = 'drop-index-concurrently'
      WHERE l.relation = 'migration_guard_lock_evidence'::regclass
        AND l.pid <> pg_backend_pid()
        AND l.granted = false
        AND migration_guard_lock_name(l.mode) = f.lock_mode),
    1::bigint,
    'DROP INDEX CONCURRENTLY observed waiting lock matches the forms row'
);
SELECT dblink_exec('mg_lock_drop_blocker', 'ROLLBACK');
SELECT pg_sleep(1);
SELECT dblink_disconnect('mg_lock_drop_conc');
SELECT dblink_disconnect('mg_lock_drop_blocker');

SELECT * FROM finish();

DROP TABLE IF EXISTS migration_guard_lock_evidence CASCADE;
