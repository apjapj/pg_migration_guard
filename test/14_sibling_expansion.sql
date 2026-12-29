-- 14_sibling_expansion.sql: the same live conflicts with the lock-tree fields. The test does not
-- install pg_lock_tree; it asserts the absent state and the shape of the expansion. The measured
-- root fields are asserted in test/29_sibling_measured.sql.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS migration_guard_sibling_t CASCADE;
CREATE TABLE migration_guard_sibling_t (id integer, v integer);
INSERT INTO migration_guard_sibling_t VALUES (1, 1), (2, 2);

SELECT plan(10);

SELECT dblink_connect('mg_sib_holder',
                       format('dbname=%s application_name=mg_sib_holder', current_database()));
SELECT dblink_exec('mg_sib_holder',
                   'BEGIN; LOCK TABLE migration_guard_sibling_t IN ACCESS SHARE MODE;');
SELECT dblink_connect('mg_sib_waiter',
                       format('dbname=%s application_name=mg_sib_waiter', current_database()));
SELECT dblink_send_query('mg_sib_waiter',
                         'ALTER TABLE migration_guard_sibling_t ADD COLUMN blocked_col integer');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited
          FROM pg_locks
         WHERE relation = 'migration_guard_sibling_t'::regclass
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

CREATE TEMP TABLE mg_sib_holder_pid AS
SELECT pid FROM dblink('mg_sib_holder', 'SELECT pg_backend_pid()') AS t(pid integer);

SELECT is(
    (SELECT count(*)
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')),
    2::bigint,
    'the holder and waiter are two live conflicts with or without the sibling'
);
SELECT ok(
    (SELECT sibling_state IN ('not installed', 'measured', 'not supported', 'not established')
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')
      LIMIT 1),
    'the sibling state is one of the documented states'
);
SELECT ok(
    (SELECT sibling_detail IS NOT NULL AND sibling_detail <> ''
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')
      LIMIT 1),
    'the sibling state carries a reason'
);
SELECT ok(
    (SELECT CASE
                WHEN bool_and(sibling_state = 'measured')
                    THEN bool_or(root_pid = (SELECT pid FROM mg_sib_holder_pid))
                ELSE bool_and(root_pid IS NULL)
            END
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')),
    'measured roots name the holder; an absent sibling leaves the root fields NULL'
);
SELECT ok(
    (SELECT CASE
                WHEN bool_and(sibling_state = 'measured')
                    THEN bool_or(root_hold IS NOT NULL)
                ELSE bool_and(root_hold IS NULL)
            END
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')),
    'measured roots carry the root hold; an absent sibling leaves it NULL'
);

SELECT ok(
    (SELECT CASE
                WHEN bool_and(sibling_state = 'measured')
                    THEN bool_or(root_depth = 1)
                ELSE bool_and(root_depth IS NULL)
            END
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')),
    'measured roots carry the chain depth (one waiter is depth 1); an absent sibling leaves it NULL'
);
SELECT ok(
    (SELECT CASE
                WHEN bool_and(sibling_state = 'measured')
                    THEN bool_or(root_longest_wait IS NOT NULL)
                ELSE bool_and(root_longest_wait IS NULL)
            END
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')),
    'measured roots carry the longest wait; an absent sibling leaves it NULL'
);
SELECT ok(
    (SELECT CASE
                WHEN bool_and(sibling_state = 'measured')
                    THEN bool_or(root_application = 'mg_sib_holder')
                ELSE bool_and(root_application IS NULL)
            END
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')),
    'measured roots carry the holder application; an absent sibling leaves it NULL'
);

SELECT is(
    (SELECT count(DISTINCT pid)
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')),
    2::bigint,
    'the sibling fields do not multiply the conflict rows'
);
SELECT is(
    (SELECT certainty
       FROM migration_guard_conflicts('ALTER TABLE migration_guard_sibling_t ADD COLUMN z integer')
      LIMIT 1),
    'measured',
    'the basic conflict fields are measured without the sibling'
);

SELECT dblink_exec('mg_sib_holder', 'ROLLBACK');
DO $$
DECLARE
    gone boolean := false;
BEGIN
    FOR i IN 1..200 LOOP
        SELECT NOT EXISTS (
                 SELECT 1 FROM pg_locks
                  WHERE relation = 'migration_guard_sibling_t'::regclass
                    AND NOT granted
                    AND pid <> pg_backend_pid()
               ) INTO gone;
        EXIT WHEN gone;
        PERFORM pg_sleep(0.05);
    END LOOP;
END
$$;
SELECT dblink_disconnect('mg_sib_waiter');
SELECT dblink_disconnect('mg_sib_holder');

SELECT * FROM finish();

DROP TABLE IF EXISTS migration_guard_sibling_t CASCADE;
