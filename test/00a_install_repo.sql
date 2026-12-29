-- 00a_install_repo.sql: repository-specific install assertions (restored from main) run after
-- the template-owned 00_install.sql. The test runs in a transaction and rolls back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(17);

SELECT has_extension('pg_migration_guard');

SELECT is(
    (SELECT extversion FROM pg_extension WHERE extname = 'pg_migration_guard'),
    '0.2.0',
    'the extension reports version 0.2.0'
);

SELECT ok(
    to_regclass('public.migration_guard_forms') IS NOT NULL,
    'the classifier forms table exists'
);

SELECT is(
    (SELECT count(*) FROM migration_guard_forms),
    59::bigint,
    'the forms table has the fifty-nine reviewed rows including the new families'
);

SELECT ok(
    to_regprocedure('public.migration_guard(text)') IS NOT NULL,
    'the row reader exists'
);

SELECT ok(
    to_regprocedure('public.migration_guard_text(text)') IS NOT NULL,
    'the text reader exists'
);

SELECT ok(
    to_regprocedure('public.migration_guard_conflicts(text)') IS NOT NULL,
    'the live-conflict reader exists'
);

SELECT ok(
    to_regprocedure('public.migration_guard_advice(text)') IS NOT NULL,
    'the advice reader exists'
);

SELECT ok(
    to_regprocedure('public.migration_guard_dependents(text)') IS NOT NULL,
    'the dependents reader exists'
);
SELECT ok(
    to_regprocedure('public.migration_guard_script(text)') IS NOT NULL
    AND to_regprocedure('public.migration_guard_script_text(text)') IS NOT NULL,
    'the script readers exist'
);

SELECT is(
    (SELECT count(*) FROM migration_guard_standby),
    6::bigint,
    'the standby table has one note per supported major'
);

SELECT ok(
    NOT has_table_privilege('public', 'migration_guard_standby', 'SELECT'),
    'the standby table is not readable by PUBLIC'
);

SELECT ok(
    NOT has_table_privilege('public', 'migration_guard_forms', 'SELECT'),
    'the forms table is not readable by PUBLIC'
);

SELECT ok(
    NOT has_function_privilege('public', 'migration_guard(text)', 'EXECUTE')
    AND NOT has_function_privilege('public', 'migration_guard_text(text)', 'EXECUTE'),
    'the readers are not executable by PUBLIC'
);
SELECT ok(
    NOT has_function_privilege('public', 'migration_guard_script(text)', 'EXECUTE')
    AND NOT has_function_privilege('public', 'migration_guard_script_text(text)', 'EXECUTE'),
    'the script readers are not executable by PUBLIC'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1 FROM pg_class c
         WHERE c.relnamespace = 'public'::regnamespace
           AND c.relname IN ('migration_guard_history', 'migration_guard_alert')
    ),
    'the skeleton has no history or alert table'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1 FROM pg_proc p
          JOIN pg_depend d ON d.objid = p.oid
                          AND d.classid = 'pg_proc'::regclass
                          AND d.refclassid = 'pg_extension'::regclass
          JOIN pg_extension e ON e.oid = d.refobjid
         WHERE e.extname = 'pg_migration_guard'
           AND (p.prosrc ~* '(^|[^a-z_])notify([^a-z_]|$)' OR p.prosrc ~* 'pg_notify')
    ),
    'no extension function sends a NOTIFY'
);

SELECT * FROM finish();
ROLLBACK;
