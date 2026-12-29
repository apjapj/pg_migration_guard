-- 13_live_conflicts.sql: real sessions holding and waiting for real locks. The fixture lives
-- outside the test transaction because the dblink sessions must see it; cleanup is exact-name only.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS migration_guard_conflict_t CASCADE;
CREATE TABLE migration_guard_conflict_t (id integer, v integer);
INSERT INTO migration_guard_conflict_t VALUES (1, 1), (2, 2);

SELECT plan(16);

SELECT dblink_connect('mg_conf_holder',
                       format('dbname=%s application_name=mg_conf_holder', current_database()));
SELECT dblink_exec('mg_conf_holder',
                   'BEGIN; LOCK TABLE migration_guard_conflict_t IN ACCESS SHARE MODE;');

CREATE TEMP TABLE mg_conf_holder_pid AS
SELECT pid FROM dblink('mg_conf_holder', 'SELECT pg_backend_pid()') AS t(pid integer);

SELECT is(
    (SELECT count(*)
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    1::bigint,
    'a conflicting holder is one live conflict'
);
SELECT is(
    (SELECT pid
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    (SELECT pid FROM mg_conf_holder_pid),
    'the live conflict names the holder pid'
);
SELECT is(
    (SELECT object_name
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    'migration_guard_conflict_t',
    'the live conflict names the relation, not a numeric oid'
);
SELECT is(
    (SELECT role
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    'holder',
    'the live conflict says holder'
);
SELECT is(
    (SELECT lock_mode
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    'ACCESS SHARE',
    'the live conflict names the mode it holds'
);
SELECT is(
    (SELECT state
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    'idle in transaction',
    'the live conflict carries the session state'
);
SELECT is(
    (SELECT application_name
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    'mg_conf_holder',
    'the live conflict carries the application name'
);
SELECT ok(
    (SELECT xact_age IS NOT NULL
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    'the live conflict carries a transaction age'
);
SELECT is(
    (SELECT blocker_count
       FROM migration_guard('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    1,
    'the row reader counts the same holder'
);
SELECT is(
    (SELECT would_wait
       FROM migration_guard('ALTER TABLE migration_guard_conflict_t ADD COLUMN x integer')),
    true,
    'the row reader says the statement would wait'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_conflicts('CREATE INDEX CONCURRENTLY mg_conf_idx ON migration_guard_conflict_t (id)')),
    0::bigint,
    'a SHARE UPDATE EXCLUSIVE request does not conflict with the holder'
);

-- A real queue: the holder stays, a second session waits for ACCESS EXCLUSIVE.
SELECT dblink_connect('mg_conf_waiter',
                       format('dbname=%s application_name=mg_conf_waiter', current_database()));
CREATE TEMP TABLE mg_conf_waiter_pid AS
SELECT pid FROM dblink('mg_conf_waiter', 'SELECT pg_backend_pid()') AS t(pid integer);
SELECT dblink_send_query('mg_conf_waiter',
                         'ALTER TABLE migration_guard_conflict_t ADD COLUMN blocked_col integer');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'migration_guard_conflict_t'::regclass
           AND NOT granted
           AND pid <> pg_backend_pid();
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.05);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'the waiter did not reach a waiting lock';
    END IF;
END
$$;

SELECT is(
    (SELECT count(*)
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN z integer')),
    2::bigint,
    'a holder and a waiter are two live conflicts'
);
SELECT is(
    (SELECT role
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN z integer')
      WHERE pid = (SELECT pid FROM mg_conf_waiter_pid)),
    'waiter',
    'the waiting session is labelled waiter'
);
SELECT is(
    (SELECT count(DISTINCT pid)
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN z integer')),
    (SELECT count(*)
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN z integer')),
    'there is one row per session'
);
SELECT is(
    (SELECT sibling_state
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN z integer')
      LIMIT 1),
    CASE WHEN EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_lock_tree')
         THEN 'measured' ELSE 'not installed' END,
    'the sibling state is not installed without pg_lock_tree and measured with it'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_conflict_t ADD COLUMN z integer')),
    (SELECT blocker_count::bigint
       FROM migration_guard('ALTER TABLE migration_guard_conflict_t ADD COLUMN z integer')),
    'the live-conflict rows and the blocker count agree'
);

SELECT dblink_exec('mg_conf_holder', 'ROLLBACK');
DO $$
DECLARE
    gone boolean := false;
BEGIN
    FOR i IN 1..200 LOOP
        SELECT NOT EXISTS (
                 SELECT 1 FROM pg_locks
                  WHERE relation = 'migration_guard_conflict_t'::regclass
                    AND NOT granted
                    AND pid <> pg_backend_pid()
               ) INTO gone;
        EXIT WHEN gone;
        PERFORM pg_sleep(0.05);
    END LOOP;
END
$$;
SELECT dblink_disconnect('mg_conf_waiter');
SELECT dblink_disconnect('mg_conf_holder');

SELECT * FROM finish();

DROP TABLE IF EXISTS migration_guard_conflict_t CASCADE;
