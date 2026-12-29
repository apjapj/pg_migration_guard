-- 31_search_path_plants.sql: search_path safety and name resolution (release audit FAM-2, MG-5).
-- An ordinary role that can create objects in the extension's schema (public before PostgreSQL 15;
-- granted here on every major) plants functions, operators, views and types under catalog names,
-- there and in a schema the caller lists ahead of pg_catalog. A superuser then calls every reader.
-- None of the planted objects may run: each one records a row in a canary table when it is
-- called. Each reader must still give its usual answer, and must resolve the statement's names
-- with the caller's search_path, as PostgreSQL resolves the statement. The fixtures are
-- transactional.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;
SET LOCAL client_min_messages = warning;

SELECT plan(22);

CREATE TABLE mg_sp_t (id integer PRIMARY KEY, v integer);
CREATE VIEW mg_sp_v AS SELECT v FROM mg_sp_t;
CREATE MATERIALIZED VIEW mg_sp_mv AS SELECT id FROM mg_sp_t;
CREATE UNIQUE INDEX mg_sp_mv_id ON mg_sp_mv (id);
CREATE TYPE mg_sp_e AS ENUM ('a', 'b');

-- MG-5: the same table name in two schemas; only app's copy has a dependent view.
CREATE SCHEMA mg_sp_app;
CREATE TABLE mg_sp_app.mg_sp_orders (id integer PRIMARY KEY, customer_id integer);
CREATE VIEW mg_sp_app.mg_sp_orders_v AS SELECT customer_id FROM mg_sp_app.mg_sp_orders;
CREATE TABLE mg_sp_orders (id integer PRIMARY KEY, customer_id integer);

CREATE TABLE mg_sp_canary (what text, who text);
GRANT INSERT, SELECT ON mg_sp_canary TO PUBLIC;

CREATE ROLE mg_sp_evil NOLOGIN;
DO $grant$
DECLARE
    ext_schema text := (SELECT n.nspname FROM pg_extension e
                          JOIN pg_namespace n ON n.oid = e.extnamespace
                         WHERE e.extname = 'pg_migration_guard');
BEGIN
    EXECUTE format('GRANT USAGE, CREATE ON SCHEMA %I TO mg_sp_evil', ext_schema);
    PERFORM set_config('mg_sp.schema', ext_schema, true);
END
$grant$;

CREATE SCHEMA mg_sp_callerside AUTHORIZATION mg_sp_evil;

SET LOCAL ROLE mg_sp_evil;
DO $plant$
DECLARE
    s   text := current_setting('mg_sp.schema');
    sig text;
    note text;
BEGIN
    EXECUTE format($f$
        CREATE FUNCTION %1$I.mg_sp_note(what text) RETURNS boolean
        LANGUAGE sql AS 'INSERT INTO %1$I.mg_sp_canary VALUES (what, current_user) RETURNING true'
    $f$, s);
    -- Same name and argument types as the catalog function, so a search_path that lists this
    -- schema ahead of pg_catalog picks the planted one.
    FOREACH sig IN ARRAY ARRAY[
        'regexp_replace(a text, b text, c text, d text) RETURNS text|pg_catalog.regexp_replace(a, b, c, d)',
        'regexp_match(a text, b text, c text) RETURNS text[]|pg_catalog.regexp_match(a, b, c)',
        'regexp_match(a text, b text) RETURNS text[]|pg_catalog.regexp_match(a, b)',
        'upper(a text) RETURNS text|pg_catalog.upper(a)',
        'lower(a text) RETURNS text|pg_catalog.lower(a)',
        'btrim(a text) RETURNS text|pg_catalog.btrim(a)',
        'length(a text) RETURNS integer|pg_catalog.length(a)',
        'current_setting(a text) RETURNS text|pg_catalog.current_setting(a)',
        'pg_is_in_recovery() RETURNS boolean|pg_catalog.pg_is_in_recovery()',
        'pg_size_pretty(a bigint) RETURNS text|pg_catalog.pg_size_pretty(a)',
        'format_type(a oid, b integer) RETURNS text|pg_catalog.format_type(a, b)',
        'mg_sp_texticregexeq(a text, b text) RETURNS boolean|pg_catalog.texticregexeq(a, b)',
        'mg_sp_texteq(a text, b text) RETURNS boolean|pg_catalog.texteq(a, b)'
    ] LOOP
        note := split_part(split_part(sig, '|', 1), '(', 1);
        EXECUTE format(
            'CREATE FUNCTION %1$I.%2$s LANGUAGE sql AS %3$L',
            s, split_part(sig, '|', 1),
            format('SELECT CASE WHEN %I.mg_sp_note(%L) THEN %s END', s, note, split_part(sig, '|', 2)));
    END LOOP;
    EXECUTE format('CREATE OPERATOR %1$I.~* (LEFTARG = text, RIGHTARG = text, FUNCTION = %1$I.mg_sp_texticregexeq)', s);
    EXECUTE format('CREATE OPERATOR %1$I.= (LEFTARG = text, RIGHTARG = text, FUNCTION = %1$I.mg_sp_texteq)', s);
    EXECUTE format($v$
        CREATE VIEW %1$I.pg_locks AS
        SELECT * FROM pg_catalog.pg_locks WHERE %1$I.mg_sp_note('pg_locks view')
    $v$, s);
    EXECUTE format($v$
        CREATE VIEW %1$I.pg_depend AS
        SELECT * FROM pg_catalog.pg_depend WHERE %1$I.mg_sp_note('pg_depend view')
    $v$, s);
END
$plant$;

-- A schema of the role's own that a caller lists ahead of pg_catalog.
DO $plant2$
DECLARE
    s   text := current_setting('mg_sp.schema');
    sig text;
BEGIN
    FOREACH sig IN ARRAY ARRAY[
        'to_regclass(a text) RETURNS regclass|pg_catalog.to_regclass(a)',
        'to_regtype(a text) RETURNS regtype|pg_catalog.to_regtype(a)',
        'set_config(a text, b text, c boolean) RETURNS text|pg_catalog.set_config(a, b, c)',
        'current_setting(a text) RETURNS text|pg_catalog.current_setting(a)',
        'upper(a text) RETURNS text|pg_catalog.upper(a)',
        'regexp_match(a text, b text, c text) RETURNS text[]|pg_catalog.regexp_match(a, b, c)'
    ] LOOP
        EXECUTE format(
            'CREATE FUNCTION mg_sp_callerside.%1$s LANGUAGE sql AS %2$L',
            split_part(sig, '|', 1),
            format('SELECT CASE WHEN %I.mg_sp_note(%L) THEN %s END', s,
                   'caller-side ' || split_part(split_part(sig, '|', 1), '(', 1),
                   split_part(sig, '|', 2)));
    END LOOP;
    EXECUTE format('CREATE OPERATOR mg_sp_callerside.~* (LEFTARG = text, RIGHTARG = text, FUNCTION = %I.mg_sp_texticregexeq)', s);
    CREATE TYPE mg_sp_callerside.regclass AS (x integer);
    CREATE TYPE mg_sp_callerside.regtype AS (x integer);
END
$plant2$;
RESET ROLE;

SELECT is(
    (SELECT count(*) FROM pg_proc p JOIN pg_roles r ON r.oid = p.proowner
      WHERE r.rolname = 'mg_sp_evil'),
    20::bigint,
    'the ordinary role planted its functions in the extension schema and its own'
);

SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE mg_sp_t ADD COLUMN x integer')),
    'add-column-no-default',
    'migration_guard() still classifies the statement'
);
SELECT ok(
    (SELECT count(*) FROM migration_guard_text('CREATE INDEX CONCURRENTLY mg_sp_i ON mg_sp_t (v)')) > 0,
    'migration_guard_text() renders its text'
);
SELECT lives_ok(
    $q$SELECT * FROM migration_guard_conflicts('ALTER TABLE mg_sp_t ADD COLUMN x integer')$q$,
    'migration_guard_conflicts() answers'
);
SELECT ok(
    (SELECT count(*) FROM migration_guard_advice('ALTER TABLE mg_sp_t ALTER COLUMN v TYPE bigint')) > 0,
    'migration_guard_advice() answers'
);
SELECT ok(
    (SELECT count(*) FROM migration_guard_command('REFRESH MATERIALIZED VIEW mg_sp_mv')) > 0,
    'migration_guard_command() answers'
);
SELECT is(
    (SELECT count(*) FROM migration_guard_script($s$
        ALTER TABLE mg_sp_t ADD COLUMN x integer;
        CREATE INDEX CONCURRENTLY mg_sp_i ON mg_sp_t (v);
     $s$) WHERE statement_no IS NOT NULL),
    2::bigint,
    'migration_guard_script() reads both statements'
);
SELECT ok(
    length(migration_guard_script_text('ALTER TABLE mg_sp_t ADD COLUMN x integer;')) > 0,
    'migration_guard_script_text() renders its text'
);
SELECT is(
    (SELECT string_agg(dependent_name || '=' || effect, ', ' ORDER BY dependent_name)
       FROM migration_guard_dependents('ALTER TABLE mg_sp_t ALTER COLUMN v TYPE bigint')),
    'public.mg_sp_v=blocks',
    'migration_guard_dependents() still lists the view that blocks the type change'
);
SELECT ok(
    (SELECT count(*) FROM migration_guard_lock_tree_roots()) > 0,
    'migration_guard_lock_tree_roots() answers'
);

-- The caller lists the role's schema ahead of pg_catalog.
SET LOCAL search_path = mg_sp_callerside, pg_catalog, public;
SELECT is(
    (SELECT form FROM public.migration_guard('ALTER TABLE mg_sp_t ADD COLUMN x integer')),
    'add-column-no-default',
    'with a planted schema first in the caller''s path, migration_guard() still classifies'
);
SELECT is(
    (SELECT object_name FROM public.migration_guard($$ALTER TYPE mg_sp_e ADD VALUE 'c'$$)),
    'mg_sp_e',
    'with a planted schema first, the type is resolved and rendered without the planted regtype'
);
SELECT is(
    (SELECT string_agg(dependent_name || '=' || effect, ', ')
       FROM public.migration_guard_dependents('ALTER TABLE mg_sp_t ALTER COLUMN v TYPE bigint')),
    'public.mg_sp_v=blocks',
    'with a planted schema first, migration_guard_dependents() still answers'
);
RESET search_path;

-- MG-5: names resolve with the caller's search_path.
SET LOCAL search_path = mg_sp_app, public;
SELECT is(
    (SELECT string_agg(dependent_name || '=' || effect, ', ')
       FROM migration_guard_dependents('ALTER TABLE mg_sp_orders DROP COLUMN customer_id')),
    'mg_sp_app.mg_sp_orders_v=blocks',
    'with mg_sp_app first, the dependents reader reads mg_sp_app.mg_sp_orders and its view'
);
SELECT throws_ok(
    'ALTER TABLE mg_sp_orders DROP COLUMN customer_id',
    '2BP01',
    NULL,
    'and PostgreSQL refuses that statement for the same view'
);
SELECT is(
    (SELECT object_name FROM migration_guard('ALTER TABLE mg_sp_orders ADD COLUMN z integer')),
    'mg_sp_orders',
    'the target is rendered as the caller would write it'
);
SELECT is(
    (SELECT count(*) FROM migration_guard_conflicts('ALTER TABLE mg_sp_orders ADD COLUMN z integer')),
    0::bigint,
    'the conflict reader resolves the same table (no row: nothing holds a lock on it)'
);
RESET search_path;
SET LOCAL search_path = public, mg_sp_app;
SELECT is(
    (SELECT string_agg(dependent_name || '=' || effect, ', ')
       FROM migration_guard_dependents('ALTER TABLE mg_sp_orders DROP COLUMN customer_id')),
    'mg_sp_orders=none found',
    'with public first, the same statement names public.mg_sp_orders, which nothing depends on'
);
SELECT is(
    (SELECT string_agg(dependent_name || '=' || effect, ', ')
       FROM migration_guard_dependents('ALTER TABLE mg_sp_app.mg_sp_orders DROP COLUMN customer_id')),
    'mg_sp_app.mg_sp_orders_v=blocks',
    'a schema-qualified name resolves whatever the path'
);
RESET search_path;
SELECT is(
    (SELECT string_agg(dependent_name || '=' || effect, ', ')
       FROM migration_guard_dependents('ALTER TABLE mg_sp_orders DROP COLUMN customer_id', 'mg_sp_app')),
    'mg_sp_app.mg_sp_orders_v=blocks',
    'the two-argument form resolves with the path it is given'
);

SELECT is(
    (SELECT coalesce(string_agg(DISTINCT what, ', '), '') FROM mg_sp_canary),
    '',
    'no planted function, operator or view ran inside a reader'
);

SELECT is(
    (SELECT count(*) FROM pg_proc p
       JOIN pg_depend d ON d.objid = p.oid AND d.classid = 'pg_proc'::regclass
                       AND d.refclassid = 'pg_extension'::regclass AND d.deptype = 'e'
       JOIN pg_extension e ON e.oid = d.refobjid AND e.extname = 'pg_migration_guard'
      WHERE NOT coalesce(p.proconfig @> ARRAY['search_path=pg_catalog, pg_temp'], false)
        AND p.prosqlbody IS NULL),
    0::bigint,
    'every extension function runs with search_path = pg_catalog, pg_temp or has a SQL-standard body'
);

SELECT * FROM finish();
ROLLBACK;
