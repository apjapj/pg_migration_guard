-- 30_dependents.sql: migration_guard_dependents() lists what else a DROP or an ALTER COLUMN TYPE
-- breaks. Every verdict is checked against PostgreSQL itself: each statement really runs inside a
-- subtransaction that is always rolled back, and the test compares what PostgreSQL refused or
-- dropped with what the function said beforehand. The fixtures are transactional.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;
SET LOCAL client_min_messages = warning;

SELECT plan(60);

CREATE SCHEMA migration_guard_dep;
CREATE TABLE migration_guard_dep.p (
    id       integer PRIMARY KEY,
    v_col    integer,                 -- read by two views and a materialized view
    f_col    integer,                 -- read by a function with a SQL-standard body
    s_col    integer,                 -- read by a function whose body is a string (a blind spot)
    t_col    integer,                 -- named by a trigger's UPDATE OF list
    pol_col  integer,                 -- read by a row-level security policy
    g_src    integer,                 -- read by a generated column
    g        integer GENERATED ALWAYS AS (g_src * 2) STORED,
    r_col    integer DEFAULT 1 CONSTRAINT p_r_col_check CHECK (r_col > 0),
    r2       integer,
    "Mixed"  integer,
    free_col integer
);
CREATE INDEX p_r_idx ON migration_guard_dep.p (r_col, r2);
CREATE STATISTICS migration_guard_dep.p_r_stat ON r_col, r2 FROM migration_guard_dep.p;
CREATE SEQUENCE migration_guard_dep.p_r2_seq OWNED BY migration_guard_dep.p.r2;
CREATE INDEX p_mixed_idx ON migration_guard_dep.p ("Mixed");
CREATE TABLE migration_guard_dep.ch (id integer PRIMARY KEY, pid integer REFERENCES migration_guard_dep.p (id));
CREATE VIEW migration_guard_dep.v1 AS SELECT id, v_col FROM migration_guard_dep.p;
CREATE VIEW migration_guard_dep.v2 AS SELECT * FROM migration_guard_dep.v1;
CREATE MATERIALIZED VIEW migration_guard_dep.mv AS SELECT v_col FROM migration_guard_dep.p;
CREATE FUNCTION migration_guard_dep.f_body() RETURNS integer LANGUAGE sql
    BEGIN ATOMIC SELECT max(f_col) FROM migration_guard_dep.p; END;
CREATE FUNCTION migration_guard_dep.f_row(r migration_guard_dep.p) RETURNS integer LANGUAGE sql
    AS 'SELECT 1';
CREATE FUNCTION migration_guard_dep.f_string() RETURNS integer LANGUAGE sql
    AS 'SELECT max(s_col) FROM migration_guard_dep.p';
CREATE FUNCTION migration_guard_dep.trg() RETURNS trigger LANGUAGE plpgsql
    AS $$BEGIN RETURN NEW; END$$;
CREATE TRIGGER p_t_col_trg BEFORE UPDATE OF t_col ON migration_guard_dep.p
    FOR EACH ROW EXECUTE FUNCTION migration_guard_dep.trg();
ALTER TABLE migration_guard_dep.p ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_pol ON migration_guard_dep.p USING (pol_col > 0);
CREATE TABLE migration_guard_dep.pt (id integer, k integer) PARTITION BY RANGE (id);
CREATE TABLE migration_guard_dep.pt1 PARTITION OF migration_guard_dep.pt FOR VALUES FROM (0) TO (10);
CREATE TABLE migration_guard_dep.par (id integer);
CREATE TABLE migration_guard_dep.kid () INHERITS (migration_guard_dep.par);
CREATE TABLE migration_guard_dep.lone (id integer, w integer);
-- A table whose row type is stored elsewhere: as a column, an array, through a domain, and inside a
-- composite type; and a table whose row type only a composite type uses.
CREATE TABLE migration_guard_dep.rt (x integer, y integer);
CREATE TABLE migration_guard_dep.rt_holder (r migration_guard_dep.rt);
CREATE TABLE migration_guard_dep.rt_arr (a migration_guard_dep.rt[]);
CREATE DOMAIN migration_guard_dep.rt_dom AS migration_guard_dep.rt;
CREATE TABLE migration_guard_dep.rt_dholder (d migration_guard_dep.rt_dom);
CREATE TYPE migration_guard_dep.rt_comp AS (q migration_guard_dep.rt);
CREATE TABLE migration_guard_dep.rt_free (x integer);
CREATE TYPE migration_guard_dep.rt_free_comp AS (q migration_guard_dep.rt_free);
CREATE VIEW migration_guard_dep.lone_v AS SELECT id FROM migration_guard_dep.lone;

-- Every object in the fixture schema that a statement could drop, by the identity the function
-- prints, with the table it is part of (NULL for an object of its own). Columns are listed when they
-- are generated or store one of the schema's own types. Column defaults are left out: a dropped
-- column's own default goes with it and is not listed.
CREATE FUNCTION pg_temp.mgd_objects() RETURNS TABLE (name text, part_of oid)
LANGUAGE sql AS $$
    SELECT (pg_identify_object('pg_class'::regclass, c.oid, 0)).identity, NULL::oid
      FROM pg_class c
     WHERE c.relnamespace = 'migration_guard_dep'::regnamespace AND c.relkind NOT IN ('i', 'I', 't')
    UNION ALL
    SELECT (pg_identify_object('pg_class'::regclass, x.indexrelid, 0)).identity, x.indrelid
      FROM pg_index x JOIN pg_class c ON c.oid = x.indexrelid
     WHERE c.relnamespace = 'migration_guard_dep'::regnamespace
       AND NOT EXISTS (SELECT 1 FROM pg_depend d
                        WHERE d.classid = 'pg_class'::regclass AND d.objid = x.indexrelid
                          AND d.refclassid = 'pg_constraint'::regclass AND d.deptype = 'i')
    UNION ALL
    SELECT (pg_identify_object('pg_class'::regclass, a.attrelid, a.attnum)).identity, a.attrelid
      FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
     WHERE c.relnamespace = 'migration_guard_dep'::regnamespace AND a.attgenerated <> ''
       AND NOT a.attisdropped
    UNION ALL
    SELECT (pg_identify_object('pg_class'::regclass, a.attrelid, a.attnum)).identity, a.attrelid
      FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid JOIN pg_type y ON y.oid = a.atttypid
     WHERE c.relnamespace = 'migration_guard_dep'::regnamespace AND a.attnum > 0
       AND NOT a.attisdropped AND a.attgenerated = '' AND y.typnamespace = 'migration_guard_dep'::regnamespace
    UNION ALL
    SELECT (pg_identify_object('pg_type'::regclass, y.oid, 0)).identity, NULL
      FROM pg_type y WHERE y.typnamespace = 'migration_guard_dep'::regnamespace AND y.typtype = 'd'
    UNION ALL
    SELECT (pg_identify_object('pg_proc'::regclass, f.oid, 0)).identity, NULL
      FROM pg_proc f WHERE f.pronamespace = 'migration_guard_dep'::regnamespace
    UNION ALL
    SELECT (pg_identify_object('pg_constraint'::regclass, k.oid, 0)).identity, k.conrelid
      FROM pg_constraint k
     WHERE k.connamespace = 'migration_guard_dep'::regnamespace AND k.contype <> 'n'
    UNION ALL
    SELECT (pg_identify_object('pg_trigger'::regclass, t.oid, 0)).identity, t.tgrelid
      FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
     WHERE c.relnamespace = 'migration_guard_dep'::regnamespace AND NOT t.tgisinternal
    UNION ALL
    SELECT (pg_identify_object('pg_policy'::regclass, y.oid, 0)).identity, y.polrelid
      FROM pg_policy y JOIN pg_class c ON c.oid = y.polrelid
     WHERE c.relnamespace = 'migration_guard_dep'::regnamespace
    UNION ALL
    SELECT (pg_identify_object('pg_statistic_ext'::regclass, s.oid, 0)).identity, s.stxrelid
      FROM pg_statistic_ext s WHERE s.stxnamespace = 'migration_guard_dep'::regnamespace
$$;

-- Run a statement for real, always roll it back, and return what it dropped (leaving out the parts
-- of the table named by skip, and that table) or the error PostgreSQL raised.
CREATE FUNCTION pg_temp.mgd_run(stmt text, skip regclass DEFAULT NULL) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    b_name text[];
    b_part oid[];
    gone   text;
    skip_name text;
BEGIN
    BEGIN
        skip_name := (pg_identify_object('pg_class'::regclass, skip, 0)).identity;
        SELECT array_agg(o.name), array_agg(o.part_of) INTO b_name, b_part FROM pg_temp.mgd_objects() o;
        EXECUTE stmt;
        SELECT coalesce(string_agg(b.n, ' | ' ORDER BY b.n), '') INTO gone
          FROM unnest(b_name, b_part) AS b(n, p)
         WHERE b.n NOT IN (SELECT o.name FROM pg_temp.mgd_objects() o)
           AND (skip IS NULL OR (b.p IS DISTINCT FROM skip::oid
                                 AND b.n <> skip_name));
        RAISE EXCEPTION 'mgd-rollback:%', gone;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM LIKE 'mgd-rollback:%' THEN
            RETURN substr(SQLERRM, 14);
        END IF;
        RETURN 'error: ' || SQLERRM;
    END;
END
$$;

-- The function's rows for a statement, by effect, in the same form as mgd_run().
CREATE FUNCTION pg_temp.mgd_listed(stmt text, effects text[]) RETURNS text
LANGUAGE sql AS $$
    SELECT coalesce(string_agg(d.dependent_name, ' | ' ORDER BY d.dependent_name), '')
      FROM migration_guard_dependents(stmt) d
     WHERE d.effect = ANY (effects) AND d.dependent_type <> 'default value';
$$;

CREATE TEMP TABLE mgd_before AS SELECT * FROM pg_temp.mgd_objects();

-- DROP TABLE

SELECT is(
    pg_temp.mgd_listed('DROP TABLE migration_guard_dep.p', ARRAY['blocks']),
    'ch_pid_fkey on migration_guard_dep.ch | migration_guard_dep.f_body() | migration_guard_dep.f_row(migration_guard_dep.p) | migration_guard_dep.mv | migration_guard_dep.v1',
    'DROP TABLE: the foreign key, the SQL-body function, the row-type function and both views block'
);
SELECT is(
    pg_temp.mgd_listed('DROP TABLE migration_guard_dep.p', ARRAY['dropped by CASCADE']),
    'migration_guard_dep.v2',
    'DROP TABLE: the view on a view goes only with CASCADE'
);
SELECT is(
    pg_temp.mgd_listed('DROP TABLE migration_guard_dep.p', ARRAY['dropped with it']),
    'migration_guard_dep.p_r2_seq',
    'DROP TABLE: the owned sequence goes silently; the table''s own indexes and constraints are not listed'
);
SELECT is(
    (SELECT depth FROM migration_guard_dependents('DROP TABLE migration_guard_dep.p')
      WHERE dependent_name = 'migration_guard_dep.v2'),
    2,
    'DROP TABLE: the view on a view is at depth 2'
);
SELECT matches(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.p'),
    '^error: cannot drop table migration_guard_dep.p because other objects depend on it',
    'measured: PostgreSQL refuses the plain DROP TABLE'
);
SELECT is(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.p CASCADE', 'migration_guard_dep.p'),
    pg_temp.mgd_listed('DROP TABLE migration_guard_dep.p CASCADE',
                       ARRAY['blocks', 'dropped by CASCADE', 'dropped with it']),
    'measured: DROP TABLE CASCADE drops exactly the listed objects, besides the table''s own parts'
);
SELECT is(
    (SELECT count(*)::integer FROM migration_guard_dependents('DROP TABLE migration_guard_dep.p CASCADE')
      WHERE effect = 'blocks'),
    0,
    'DROP TABLE CASCADE: nothing blocks'
);
SELECT ok(
    position('f_string' IN pg_temp.mgd_listed('DROP TABLE migration_guard_dep.p CASCADE',
                                              ARRAY['blocks', 'dropped by CASCADE', 'dropped with it'])) = 0,
    'blind spot: a function whose body is a string is not listed'
);
SELECT matches(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.p CASCADE; SELECT migration_guard_dep.f_string()'),
    '^error: relation "migration_guard_dep.p" does not exist',
    'measured: that function survives the DROP and fails only when it runs'
);

SELECT is(
    pg_temp.mgd_listed('DROP TABLE migration_guard_dep.pt', ARRAY['dropped with it']),
    'migration_guard_dep.pt1',
    'DROP TABLE of a partitioned table: its partition goes silently'
);
SELECT is(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.pt', 'migration_guard_dep.pt'),
    'migration_guard_dep.pt1',
    'measured: the plain DROP TABLE succeeds and drops the partition'
);
SELECT is(
    pg_temp.mgd_listed('DROP TABLE migration_guard_dep.par', ARRAY['blocks']),
    'migration_guard_dep.kid',
    'DROP TABLE of an inheritance parent: the child table blocks'
);
SELECT matches(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.par'),
    '^error: cannot drop table migration_guard_dep.par because other objects depend on it',
    'measured: PostgreSQL refuses it'
);
SELECT is(
    (SELECT count(*)::integer FROM migration_guard_dependents('DROP TABLE IF EXISTS migration_guard_dep.lone_v')),
    1,
    'DROP TABLE naming a view: one row'
);
SELECT is(
    (SELECT effect || ': ' || detail FROM migration_guard_dependents('DROP TABLE IF EXISTS migration_guard_dep.lone_v')),
    'blocks: the statement fails: migration_guard_dep.lone_v is not a table; use the DROP command for its kind',
    'DROP TABLE naming a view: the statement fails, whatever depends on the view'
);
SELECT matches(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.lone_v'),
    '^error: "lone_v" is not a table',
    'measured: PostgreSQL refuses it'
);
SELECT is(
    (SELECT effect || '/' || certainty FROM migration_guard_dependents('DROP TABLE migration_guard_dep.pt1')),
    'none found/measured',
    'DROP TABLE of a table nothing depends on: one none-found row'
);

SELECT is(
    pg_temp.mgd_listed('DROP TABLE migration_guard_dep.rt', ARRAY['blocks']),
    'migration_guard_dep.rt_arr.a | migration_guard_dep.rt_comp.q | migration_guard_dep.rt_dom | migration_guard_dep.rt_holder.r',
    'DROP TABLE: the columns and the domain that store its row type block'
);
SELECT is(
    (SELECT string_agg(DISTINCT dependent_type, ', ' ORDER BY dependent_type)
       FROM migration_guard_dependents('DROP TABLE migration_guard_dep.rt')),
    'composite type column, domain, table column',
    'DROP TABLE: a column storing the row type is a column, not a generated column'
);
SELECT matches(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.rt'),
    '^error: cannot drop table migration_guard_dep.rt because other objects depend on it',
    'measured: PostgreSQL refuses the plain DROP TABLE'
);
SELECT is(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.rt CASCADE', 'migration_guard_dep.rt'),
    pg_temp.mgd_listed('DROP TABLE migration_guard_dep.rt CASCADE',
                       ARRAY['blocks', 'dropped by CASCADE', 'dropped with it']),
    'measured: CASCADE drops exactly those columns, the domain and the column of the domain'
);

-- DROP COLUMN

SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN r_col', ARRAY['dropped with it']),
    'migration_guard_dep.p_r_idx | migration_guard_dep.p_r_stat | p_r_col_check on migration_guard_dep.p',
    'DROP COLUMN: the two-column index, the statistics object and the CHECK go silently'
);
SELECT is(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN r_col'),
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN r_col', ARRAY['dropped with it']),
    'measured: the plain DROP COLUMN succeeds and drops exactly those'
);
SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN r2', ARRAY['dropped with it']),
    'migration_guard_dep.p_r2_seq | migration_guard_dep.p_r_idx | migration_guard_dep.p_r_stat',
    'DROP COLUMN: the sequence owned by the column goes too'
);
SELECT is(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN r2'),
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN r2', ARRAY['dropped with it']),
    'measured: and PostgreSQL drops exactly those'
);
SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN v_col', ARRAY['blocks'])
      || ' / ' || pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN v_col', ARRAY['dropped by CASCADE']),
    'migration_guard_dep.mv | migration_guard_dep.v1 / migration_guard_dep.v2',
    'DROP COLUMN: the views block, the view on a view goes with CASCADE'
);
SELECT matches(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN v_col'),
    '^error: cannot drop column v_col of table migration_guard_dep.p because other objects depend on it',
    'measured: PostgreSQL refuses the plain DROP COLUMN'
);
SELECT is(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN v_col CASCADE'),
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN v_col CASCADE',
                       ARRAY['dropped by CASCADE', 'dropped with it']),
    'measured: DROP COLUMN CASCADE drops exactly the listed objects'
);
-- On PostgreSQL 14 a generated column goes silently with the column it reads; from 15 on it
-- blocks. The function reads that from pg_depend, and the test from PostgreSQL itself.
SELECT is(
    (SELECT dependent_type || ' ' || dependent_name || ': ' || effect
       FROM migration_guard_dependents('ALTER TABLE migration_guard_dep.p DROP COLUMN g_src')),
    'generated column migration_guard_dep.p.g: '
      || CASE WHEN pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN g_src') LIKE 'error:%'
              THEN 'blocks' ELSE 'dropped with it' END,
    'DROP COLUMN: the generated column that reads the column, with the verdict this major measures'
);
SELECT is(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN g_src CASCADE'),
    'migration_guard_dep.p.g',
    'measured: and CASCADE drops that generated column'
);
SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN pol_col', ARRAY['blocks'])
      || ' / ' || pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN t_col', ARRAY['blocks'])
      || ' / ' || pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN f_col', ARRAY['blocks']),
    'p_pol on migration_guard_dep.p / p_t_col_trg on migration_guard_dep.p / migration_guard_dep.f_body()',
    'DROP COLUMN: the policy, the trigger and the SQL-body function each block their column'
);
SELECT ok(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN pol_col') LIKE 'error: cannot drop column%'
    AND pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN t_col') LIKE 'error: cannot drop column%'
    AND pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN f_col') LIKE 'error: cannot drop column%',
    'measured: PostgreSQL refuses all three'
);
SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN id', ARRAY['blocks'])
      || ' / ' || pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN id', ARRAY['dropped with it']),
    'ch_pid_fkey on migration_guard_dep.ch | migration_guard_dep.v1 / p_pkey on migration_guard_dep.p',
    'DROP COLUMN of the key: the referencing foreign key and the view block; the primary key goes silently'
);
SELECT is(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p DROP COLUMN id CASCADE'),
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN id CASCADE',
                       ARRAY['dropped by CASCADE', 'dropped with it']),
    'measured: DROP COLUMN id CASCADE drops exactly the listed objects'
);
SELECT is(
    (SELECT effect FROM migration_guard_dependents('ALTER TABLE migration_guard_dep.p DROP COLUMN s_col')),
    'none found',
    'blind spot: only a none-found row for a column read only by a string-bodied function'
);
SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p DROP COLUMN "Mixed"', ARRAY['dropped with it']),
    'migration_guard_dep.p_mixed_idx',
    'DROP COLUMN: a quoted mixed-case column name is resolved'
);

-- ALTER COLUMN TYPE

SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p ALTER COLUMN v_col TYPE bigint', ARRAY['blocks']),
    'migration_guard_dep.mv | migration_guard_dep.v1',
    'ALTER COLUMN TYPE: the view and the materialized view block (the view on a view is not reached)'
);
SELECT matches(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p ALTER COLUMN v_col TYPE bigint'),
    'used by a view or rule',
    'measured: PostgreSQL refuses it for the view'
);
SELECT ok(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p ALTER COLUMN f_col TYPE bigint', ARRAY['blocks']) = 'migration_guard_dep.f_body()'
    AND pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p ALTER COLUMN f_col TYPE bigint') ~ 'used by a function or procedure',
    'ALTER COLUMN TYPE: the SQL-body function blocks, measured'
);
SELECT ok(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p ALTER COLUMN t_col TYPE bigint', ARRAY['blocks']) = 'p_t_col_trg on migration_guard_dep.p'
    AND pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p ALTER COLUMN t_col TYPE bigint') ~ 'used in a trigger definition',
    'ALTER COLUMN TYPE: the trigger blocks, measured'
);
SELECT ok(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p ALTER COLUMN pol_col TYPE bigint', ARRAY['blocks']) = 'p_pol on migration_guard_dep.p'
    AND pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p ALTER COLUMN pol_col TYPE bigint') ~ 'used in a policy definition',
    'ALTER COLUMN TYPE: the policy blocks, measured'
);
SELECT ok(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p ALTER COLUMN g_src TYPE bigint', ARRAY['blocks']) = 'migration_guard_dep.p.g'
    AND pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p ALTER COLUMN g_src TYPE bigint')
        ~ '(used by a generated column|unexpected object depending on column)',
    'ALTER COLUMN TYPE: the generated column blocks, measured'
);
SELECT is(
    (SELECT string_agg(dependent_type || ' ' || dependent_name || ': ' || effect || '/' || certainty, ' | '
                       ORDER BY dependent_type, dependent_name)
       FROM migration_guard_dependents('ALTER TABLE migration_guard_dep.p ALTER COLUMN r_col TYPE bigint')),
    'default value migration_guard_dep.p.r_col: rebuilt/depends | index migration_guard_dep.p_r_idx: rebuilt/depends | statistics object migration_guard_dep.p_r_stat: rebuilt/depends | table constraint p_r_col_check on migration_guard_dep.p: rebuilt/depends',
    'ALTER COLUMN TYPE: the default, index, statistics object and CHECK are re-created, nothing blocks'
);
SELECT is(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.p ALTER COLUMN r_col TYPE bigint'),
    '',
    'measured: PostgreSQL accepts it and every one of them still exists afterwards'
);
SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p ALTER COLUMN id TYPE bigint', ARRAY['blocks'])
      || ' / ' || pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.p ALTER COLUMN id TYPE bigint', ARRAY['rebuilt']),
    'migration_guard_dep.v1 / ch_pid_fkey on migration_guard_dep.ch | p_pkey on migration_guard_dep.p',
    'ALTER COLUMN TYPE of the key: the view blocks; the primary key and the referencing foreign key are re-created'
);
SELECT is(
    pg_temp.mgd_run('DROP VIEW migration_guard_dep.v2; DROP VIEW migration_guard_dep.v1; ALTER TABLE migration_guard_dep.p ALTER COLUMN id TYPE bigint'),
    'migration_guard_dep.v1 | migration_guard_dep.v2',
    'measured: with the views gone, the key changes type and keeps both constraints'
);
SELECT matches(
    pg_temp.mgd_run('DROP VIEW migration_guard_dep.v2; DROP VIEW migration_guard_dep.v1; ALTER TABLE migration_guard_dep.p ALTER COLUMN id TYPE text'),
    'foreign key constraint "ch_pid_fkey" cannot be implemented',
    'measured: the rebuilt foreign key fails when the two types stop matching, as its detail warns'
);
SELECT is(
    (SELECT effect FROM migration_guard_dependents('ALTER TABLE migration_guard_dep.p ALTER COLUMN free_col TYPE bigint')),
    'none found',
    'ALTER COLUMN TYPE of a column nothing depends on: one none-found row'
);
SELECT is(
    pg_temp.mgd_listed('ALTER TABLE migration_guard_dep.rt ALTER COLUMN x TYPE bigint', ARRAY['blocks']),
    'migration_guard_dep.rt_arr.a | migration_guard_dep.rt_dholder.d | migration_guard_dep.rt_holder.r',
    'ALTER COLUMN TYPE: every table column storing the row type blocks (as a value, an array or a domain)'
);
SELECT matches(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.rt ALTER COLUMN x TYPE bigint'),
    'because column "[a-z_]+\.[a-z]+" uses its row type',
    'measured: PostgreSQL refuses it'
);
SELECT is(
    pg_temp.mgd_run('DROP TABLE migration_guard_dep.rt_holder, migration_guard_dep.rt_arr, migration_guard_dep.rt_dholder; ALTER TABLE migration_guard_dep.rt ALTER COLUMN x TYPE bigint'),
    'migration_guard_dep.rt_arr | migration_guard_dep.rt_arr.a | migration_guard_dep.rt_dholder | migration_guard_dep.rt_dholder.d | migration_guard_dep.rt_holder | migration_guard_dep.rt_holder.r',
    'measured: with those three tables gone, the type change succeeds (a composite type alone does not block)'
);
SELECT is(
    (SELECT effect FROM migration_guard_dependents('ALTER TABLE migration_guard_dep.rt_free ALTER COLUMN x TYPE bigint')),
    'none found',
    'ALTER COLUMN TYPE: a row type used only inside a composite type no table stores does not block'
);
SELECT is(
    pg_temp.mgd_run('ALTER TABLE migration_guard_dep.rt_free ALTER COLUMN x TYPE bigint'),
    '',
    'measured: PostgreSQL accepts it'
);

-- DROP INDEX

SELECT is(
    (SELECT string_agg(dependent_name || ': ' || effect, ' | ' ORDER BY dependent_name)
       FROM migration_guard_dependents('DROP INDEX migration_guard_dep.p_pkey CASCADE')),
    'ch_pid_fkey on migration_guard_dep.ch: dropped by CASCADE | p_pkey on migration_guard_dep.p: blocks',
    'DROP INDEX of a constraint''s index: the constraint blocks even with CASCADE'
);
SELECT matches(
    pg_temp.mgd_run('DROP INDEX migration_guard_dep.p_pkey CASCADE'),
    'because constraint p_pkey on table migration_guard_dep.p requires it',
    'measured: PostgreSQL refuses it, CASCADE or not'
);
SELECT is(
    (SELECT effect FROM migration_guard_dependents('DROP INDEX CONCURRENTLY migration_guard_dep.p_r_idx')),
    'none found',
    'DROP INDEX of a plain index: one none-found row'
);

-- What is not checked, and what is never done

SELECT is(
    (SELECT effect || ': ' || detail FROM migration_guard_dependents('CREATE INDEX ON migration_guard_dep.p (free_col)')),
    'not checked: dependents are listed for DROP TABLE, DROP COLUMN, DROP INDEX and ALTER COLUMN TYPE; create-index is not one of them',
    'another reviewed form gets one not-checked row'
);
SELECT is(
    (SELECT effect || '/' || certainty FROM migration_guard_dependents('DROP TABLE migration_guard_dep.p, migration_guard_dep.ch')),
    'not checked/not established',
    'an unrecognised statement gets one not-checked row'
);
SELECT is(
    (SELECT detail FROM migration_guard_dependents('ALTER TABLE migration_guard_dep.p DROP COLUMN no_such')),
    'column no_such of migration_guard_dep.p was not found',
    'a missing column gets one not-checked row'
);
SELECT set_eq(
    'SELECT * FROM pg_temp.mgd_objects()',
    'SELECT * FROM mgd_before',
    'the function never runs the statement: every fixture object is still there'
);

SELECT * FROM finish();
ROLLBACK;
