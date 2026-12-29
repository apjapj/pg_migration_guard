-- 29_sibling_measured.sql: with pg_lock_tree installed, migration_guard_conflicts() reads its root
-- blocker and hold, and the sibling state is measured. CI installs the test stand-in from
-- test/fixtures/pg_lock_tree_stub (ci/repo-hooks.sh); the family run installs the real pg_lock_tree.
-- Where neither is available (the runner jobs) every assertion is skipped and the reason is printed.
--
-- Until this test the sibling path had no assertion that it worked: test 14 accepts any documented
-- state, and every call with pg_lock_tree installed returned "not established" because the inner
-- format() string carried unescaped %s placeholders (defects/lock-tree-format).
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

SELECT plan(7);

CREATE TEMP TABLE mg_sm_setup AS
SELECT EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_lock_tree') AS available,
       EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_lock_tree') AS was_installed;

DO $$
BEGIN
    IF (SELECT available AND NOT was_installed FROM mg_sm_setup) THEN
        CREATE EXTENSION pg_lock_tree;
    END IF;
END
$$;

DROP TABLE IF EXISTS migration_guard_sm_t CASCADE;
CREATE TABLE migration_guard_sm_t (id integer);

SELECT dblink_connect('mg_sm_holder',
                      format('dbname=%s application_name=mg_sm_holder', current_database()));
SELECT dblink_exec('mg_sm_holder', 'BEGIN; LOCK TABLE migration_guard_sm_t IN ACCESS SHARE MODE;');
SELECT dblink_connect('mg_sm_waiter',
                      format('dbname=%s application_name=mg_sm_waiter', current_database()));
SELECT dblink_send_query('mg_sm_waiter', 'ALTER TABLE migration_guard_sm_t ADD COLUMN w integer');
DO $$
DECLARE
    waited integer := 0;
BEGIN
    FOR i IN 1..100 LOOP
        SELECT count(*) INTO waited FROM pg_locks
         WHERE relation = 'migration_guard_sm_t'::regclass AND NOT granted
           AND pid <> pg_backend_pid();
        EXIT WHEN waited > 0;
        PERFORM pg_sleep(0.05);
    END LOOP;
    IF waited = 0 THEN
        RAISE EXCEPTION 'the waiter did not reach a waiting lock';
    END IF;
END
$$;

CREATE TEMP TABLE mg_sm_holder_pid AS
SELECT pid FROM dblink('mg_sm_holder', 'SELECT pg_backend_pid()') AS t(pid integer);
CREATE TEMP TABLE mg_sm_rows AS
SELECT * FROM migration_guard_conflicts('ALTER TABLE migration_guard_sm_t ADD COLUMN z integer');

SELECT CASE WHEN (SELECT available FROM mg_sm_setup) THEN
    collect_tap(
        is((SELECT count(*) FROM mg_sm_rows), 2::bigint, 'the holder and the waiter are both reported'),
        is((SELECT min(sibling_state) FROM mg_sm_rows WHERE sibling_state <> 'measured'), NULL,
           'with pg_lock_tree installed every row is measured'),
        ok((SELECT sibling_detail LIKE 'pg_lock_tree % in schema %' FROM mg_sm_rows
             WHERE pid = (SELECT pid FROM mg_sm_holder_pid)),
           'the holder''s sibling detail names the pg_lock_tree version and schema'),
        ok((SELECT bool_or(root_pid = (SELECT pid FROM mg_sm_holder_pid)) FROM mg_sm_rows),
           'the root blocker is the holding session'),
        ok((SELECT bool_or(root_hold LIKE '% on %') FROM mg_sm_rows),
           'the root hold names the held lock'),
        ok((SELECT bool_or(root_application = 'mg_sm_holder') FROM mg_sm_rows),
           'the root application is the holder''s'),
        is((SELECT root_depth FROM mg_sm_rows
             WHERE root_pid = (SELECT pid FROM mg_sm_holder_pid)),
           1,
           'root_depth is the deepest chain below the root: one waiter is depth 1')
    )
ELSE
    skip('pg_lock_tree is not available on this server; the stand-in is installed by ci/repo-hooks.sh', 7)
END;

SELECT dblink_exec('mg_sm_holder', 'ROLLBACK');
SELECT dblink_get_result('mg_sm_waiter') IS NOT NULL;
SELECT dblink_disconnect('mg_sm_waiter');
SELECT dblink_disconnect('mg_sm_holder');
DROP TABLE migration_guard_sm_t;
DO $$
BEGIN
    IF (SELECT available AND NOT was_installed FROM mg_sm_setup) THEN
        DROP EXTENSION pg_lock_tree;
    END IF;
END
$$;

SELECT * FROM finish();
