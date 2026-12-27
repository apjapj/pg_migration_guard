-- 03_index_blockers.sql: a live blocker makes the index form wait. The test uses dblink for the
-- second session; it opens a short transaction, checks the readers, then rolls back.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

BEGIN;

SELECT plan(4);

SELECT dblink_connect('migration_guard_blocker', format('dbname=%s', current_database()));
SELECT dblink_exec('migration_guard_blocker',
                   'BEGIN; LOCK TABLE migration_guard_forms IN SHARE UPDATE EXCLUSIVE MODE;');

SELECT is(
    (SELECT blocker_count
       FROM migration_guard('CREATE INDEX mg_blocker_idx ON migration_guard_forms (form)')),
    1,
    'a conflicting live lock is counted as one blocker'
);

SELECT is(
    (SELECT would_wait
       FROM migration_guard('CREATE INDEX mg_blocker_idx ON migration_guard_forms (form)')),
    true,
    'the form would wait behind the blocker'
);

SELECT is(
    (SELECT array_length(blocking_sessions, 1)
       FROM migration_guard('CREATE INDEX mg_blocker_idx ON migration_guard_forms (form)')),
    1,
    'the blocker pid is in the blocking session array'
);

SELECT is(
    (SELECT count(*)
       FROM migration_guard('CREATE INDEX mg_blocker_idx ON migration_guard_forms (form)')),
    1::bigint,
    'the reader still returns exactly one action row'
);

SELECT dblink_exec('migration_guard_blocker', 'ROLLBACK');
SELECT dblink_disconnect('migration_guard_blocker');

SELECT * FROM finish();
ROLLBACK;
