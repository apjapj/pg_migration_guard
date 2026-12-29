-- 06_grants.sql: the readers work for a grantee with and without pg_read_all_stats. The roles are
-- transactional test fixtures; the grants matrix is documented in INSTALL.md.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

DROP ROLE IF EXISTS mg_reader_no_stats;
DROP ROLE IF EXISTS mg_reader_stats;
CREATE ROLE mg_reader_no_stats;
CREATE ROLE mg_reader_stats;

GRANT SELECT ON migration_guard_forms, migration_guard_standby TO mg_reader_no_stats, mg_reader_stats;
GRANT EXECUTE ON FUNCTION
    migration_guard_lock_name(text),
    migration_guard_lock_conflicts(text, text),
    migration_guard_lock_strength(text),
    migration_guard_lock_tree_roots(),
    migration_guard_queue_effect(text, boolean, boolean),
    migration_guard_normalise(text),
    migration_guard_split(text),
    migration_guard_blockers(oid, text),
    migration_guard_blockers2(oid, text, oid, text),
    migration_guard_blockers_type(oid, text),
    migration_guard(text),
    migration_guard_text(text),
    migration_guard_command(text),
    migration_guard_conflicts(text),
    migration_guard_advice(text),
    migration_guard_script(text),
    migration_guard_script_text(text),
    migration_guard_dependents(text),
    migration_guard(text, text),
    migration_guard_text(text, text),
    migration_guard_command(text, text),
    migration_guard_conflicts(text, text),
    migration_guard_advice(text, text),
    migration_guard_script(text, text),
    migration_guard_script_text(text, text),
    migration_guard_dependents(text, text)
TO mg_reader_no_stats, mg_reader_stats;
GRANT pg_read_all_stats TO mg_reader_stats;

SELECT plan(15);

SET LOCAL ROLE mg_reader_no_stats;
SELECT is(
    (SELECT form FROM migration_guard('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'create-index',
    'a grantee without pg_read_all_stats can call the reader'
);
SELECT is(
    (SELECT blocker_count FROM migration_guard('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    0,
    'without pg_read_all_stats the blocker count is still available'
);
SELECT is(
    (SELECT form FROM migration_guard_command('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'create-index',
    'without pg_read_all_stats the command reader is available'
);
SELECT is(
    (SELECT count(*) FROM migration_guard_conflicts('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    0::bigint,
    'without pg_read_all_stats the live-conflict reader is available'
);
SELECT is(
    (SELECT certainty FROM migration_guard_advice('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'measured',
    'without pg_read_all_stats the advice reader is available'
);
SELECT is(
    (SELECT effect FROM migration_guard_dependents('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'not checked',
    'without pg_read_all_stats the dependents reader is available'
);
SELECT is(
    (SELECT form FROM migration_guard_script('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'create-index',
    'without pg_read_all_stats the script reader is available'
);
SELECT ok(
    migration_guard_script_text('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')
        LIKE '%statement 1%',
    'without pg_read_all_stats the script text reader is available'
);
RESET ROLE;

SET LOCAL ROLE mg_reader_stats;
SELECT is(
    (SELECT form FROM migration_guard('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'create-index',
    'a grantee with pg_read_all_stats can call the reader'
);
SELECT is(
    (SELECT blocker_count FROM migration_guard('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    0,
    'with pg_read_all_stats the blocker count is unchanged'
);
SELECT is(
    (SELECT form FROM migration_guard_command('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'create-index',
    'with pg_read_all_stats the command reader is available'
);
SELECT is(
    (SELECT count(*) FROM migration_guard_conflicts('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    0::bigint,
    'with pg_read_all_stats the live-conflict reader is available'
);
SELECT is(
    (SELECT certainty FROM migration_guard_advice('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'measured',
    'with pg_read_all_stats the advice reader is available'
);
SELECT is(
    (SELECT form FROM migration_guard_script('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')),
    'create-index',
    'with pg_read_all_stats the script reader is available'
);
SELECT ok(
    migration_guard_script_text('CREATE INDEX mg_grant_idx ON migration_guard_forms (form)')
        LIKE '%statement 1%',
    'with pg_read_all_stats the script text reader is available'
);
RESET ROLE;

REVOKE ALL ON FUNCTION
    migration_guard_lock_name(text),
    migration_guard_lock_conflicts(text, text),
    migration_guard_lock_strength(text),
    migration_guard_lock_tree_roots(),
    migration_guard_queue_effect(text, boolean, boolean),
    migration_guard_normalise(text),
    migration_guard_split(text),
    migration_guard_blockers(oid, text),
    migration_guard_blockers2(oid, text, oid, text),
    migration_guard_blockers_type(oid, text),
    migration_guard(text),
    migration_guard_text(text),
    migration_guard_command(text),
    migration_guard_conflicts(text),
    migration_guard_advice(text),
    migration_guard_script(text),
    migration_guard_script_text(text),
    migration_guard_dependents(text),
    migration_guard(text, text),
    migration_guard_text(text, text),
    migration_guard_command(text, text),
    migration_guard_conflicts(text, text),
    migration_guard_advice(text, text),
    migration_guard_script(text, text),
    migration_guard_script_text(text, text),
    migration_guard_dependents(text, text)
FROM mg_reader_no_stats, mg_reader_stats;
REVOKE ALL ON migration_guard_forms, migration_guard_standby FROM mg_reader_no_stats, mg_reader_stats;
REVOKE pg_read_all_stats FROM mg_reader_stats;
DROP ROLE mg_reader_no_stats;
DROP ROLE mg_reader_stats;

SELECT * FROM finish();
ROLLBACK;
