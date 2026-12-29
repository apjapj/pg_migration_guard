-- pg_migration_guard 0.2.0: what else a statement breaks (migration_guard_dependents).
--
-- The reviewed forms table has the index and column rows. The classifier recognises a deliberately
-- small set of forms, resolves the target with to_regclass(), reads the reviewed row, and reports
-- live blockers from pg_locks. It never executes the statement, never builds dynamic SQL and never
-- guesses about an unrecognised form.
--
-- Every function with a body that is looked up at run time runs with search_path = pg_catalog,
-- pg_temp, so a function, operator or view created in a schema other roles can write to (public,
-- before PostgreSQL 15) never stands in for a catalog one; every reference to an extension object
-- is schema-qualified. Relation and type names taken from the statement are resolved, and rendered
-- back, with the caller's search_path, as the statement itself would be: each one-argument reader
-- passes current_setting('search_path') to its two-argument form, which switches to that path only
-- for pg_catalog.to_regclass() / to_regtype() and the regclass / regtype output, with every name in
-- those lines qualified.

DO $floor$
BEGIN
  IF pg_catalog.current_setting('server_version_num')::int < 140000 THEN
    RAISE EXCEPTION 'pg_migration_guard needs PostgreSQL 14 or later; this is %', pg_catalog.current_setting('server_version');
  END IF;
END
$floor$;

CREATE TABLE @extschema@.migration_guard_forms (
    form          text        NOT NULL,
    majors        int4range   NOT NULL,
    lock_mode     text        NOT NULL,
    blocks_reads  boolean     NOT NULL,
    blocks_writes boolean     NOT NULL,
    rewrites      text        NOT NULL CHECK (rewrites IN ('yes', 'no', 'depends')),
    scans         text        NOT NULL CHECK (scans IN ('yes', 'no', 'depends')),
    safer         text        NOT NULL,
    evidence      text        NOT NULL,
    second_lock_mode text,
    PRIMARY KEY (form, majors)
);

COMMENT ON TABLE @extschema@.migration_guard_forms IS
    'Reviewed statement forms. A row is present only with evidence on every major in its range.';
COMMENT ON COLUMN @extschema@.migration_guard_forms.rewrites IS
    'Whether the object named by the form is rewritten: yes/no/depends. For an index form this means the index; the table relfilenode is reported separately.';

INSERT INTO @extschema@.migration_guard_forms
    (form, majors, lock_mode, blocks_reads, blocks_writes, rewrites, scans, safer, evidence)
VALUES
    ('create-index', '[14,20)', 'SHARE',
     false, true, 'no', 'yes',
     'CREATE INDEX CONCURRENTLY', 'test/02_index_forms.sql'),
    ('create-index-concurrently', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'no', 'yes',
     'none', 'test/02_index_forms.sql'),
    ('drop-index', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'DROP INDEX CONCURRENTLY', 'test/02_index_forms.sql'),
    ('drop-index-concurrently', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'no', 'no',
     'none', 'test/02_index_forms.sql'),
    ('add-column-no-default', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none', 'test/04_column_forms.sql'),
    ('add-column-constant-default', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none', 'test/04_column_forms.sql'),
    ('add-column-volatile-default', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'ADD COLUMN without a default; backfill in batches; then set the default', 'test/04_column_forms.sql'),
    ('alter-column-type', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'depends', 'depends',
     'new column + backfill + swap', 'test/04_column_forms.sql'),
    ('set-not-null', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'yes',
     'ADD CHECK ... NOT VALID; VALIDATE; SET NOT NULL', 'test/04_column_forms.sql'),
    ('add-check-valid', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'yes',
     'ADD CONSTRAINT ... CHECK ... NOT VALID; VALIDATE CONSTRAINT', 'test/08_constraint_forms.sql'),
    ('add-check-not-valid', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'VALIDATE CONSTRAINT', 'test/08_constraint_forms.sql'),
    ('validate-check', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'no', 'yes',
     'none', 'test/08_constraint_forms.sql'),
    ('add-foreign-key-valid', '[14,20)', 'SHARE ROW EXCLUSIVE',
     false, true, 'no', 'yes',
     'ADD CONSTRAINT ... FOREIGN KEY ... NOT VALID; VALIDATE CONSTRAINT', 'test/08_constraint_forms.sql'),
    ('add-foreign-key-not-valid', '[14,20)', 'SHARE ROW EXCLUSIVE',
     false, true, 'no', 'no',
     'VALIDATE CONSTRAINT', 'test/08_constraint_forms.sql'),
    ('validate-foreign-key', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'no', 'yes',
     'none', 'test/08_constraint_forms.sql'),
    ('add-primary-key', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'yes',
     'CREATE UNIQUE INDEX CONCURRENTLY; ADD ... USING INDEX', 'test/08_constraint_forms.sql'),
    ('add-unique', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'yes',
     'CREATE UNIQUE INDEX CONCURRENTLY; ADD ... USING INDEX', 'test/08_constraint_forms.sql'),
    ('add-primary-key-using-index', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none', 'test/08_constraint_forms.sql'),
    ('add-unique-using-index', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none', 'test/08_constraint_forms.sql'),
    ('drop-column', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none: stop application use, then run under lock_timeout; no single safer SQL', 'test/19_drop_rename.sql'),
    ('rename-column', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none: coordinate the application deploy; use lock_timeout', 'test/19_drop_rename.sql'),
    ('rename-table', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none: coordinate all writers and readers; use lock_timeout', 'test/19_drop_rename.sql'),
    ('truncate', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'no',
     'none: batched DELETE or detach a partition; TRUNCATE is not MVCC-safe', 'test/20_truncate_drop_reindex_trigger.sql'),
    ('truncate-restart-identity', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'no',
     'none: batched DELETE; RESTART IDENTITY also locks owned sequences', 'test/25_form_variants.sql'),
    ('truncate-cascade', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'no',
     'none: batched DELETE; CASCADE also locks dependent tables', 'test/25_form_variants.sql'),
    ('drop-table', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none: stop writes, check dependencies; for a partition, detach first', 'test/20_truncate_drop_reindex_trigger.sql'),
    ('drop-table-cascade', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none: stop writes, check dependencies; CASCADE also drops dependent objects', 'test/25_form_variants.sql'),
    ('reindex', '[14,20)', 'SHARE',
     false, true, 'no', 'yes',
     'REINDEX (CONCURRENTLY) TABLE', 'test/20_truncate_drop_reindex_trigger.sql'),
    ('reindex-concurrently', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'no', 'yes',
     'none: already the concurrent form; still waits for old transactions and cannot run inside a transaction', 'test/20_truncate_drop_reindex_trigger.sql'),
    ('reindex-index', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'REINDEX (CONCURRENTLY) INDEX', 'test/24_reindex_index.sql'),
    ('reindex-index-concurrently', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'yes', 'yes',
     'none: already the concurrent form; still waits for old transactions and cannot run inside a transaction', 'test/24_reindex_index.sql'),
    ('reindex-verbose-table', '[14,20)', 'SHARE',
     false, true, 'no', 'yes',
     'none: the verbose option is not proved with the concurrent form', 'test/25_form_variants.sql'),
    ('reindex-verbose-index', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: the verbose option is not proved with the concurrent form', 'test/25_form_variants.sql'),
    ('create-trigger', '[14,20)', 'SHARE ROW EXCLUSIVE',
     false, true, 'no', 'no',
     'none: create the trigger function first, then create the trigger under lock_timeout in a low-write window', 'test/20_truncate_drop_reindex_trigger.sql'),
    ('attach-partition', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     true, true, 'no', 'depends',
     'a matching CHECK NOT VALID then VALIDATE may reduce the attach scan; the locks remain', 'test/21_partition_maintenance.sql'),
    ('attach-partition-default', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     true, true, 'no', 'no',
     'none: the default partition attach locks both relations', 'test/25_form_variants.sql'),
    ('detach-partition', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'DETACH PARTITION CONCURRENTLY where available; it still waits for old transactions', 'test/21_partition_maintenance.sql'),
    ('detach-partition-concurrently', '[14,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'no', 'no',
     'none: already the concurrent form; it cannot run inside a transaction and waits for old transactions', 'test/21_partition_maintenance.sql'),
    ('vacuum-full', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: no pure-SQL concurrent form; use a maintenance window or an external rewrite', 'test/21_partition_maintenance.sql'),
    ('vacuum-full-options', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: no pure-SQL concurrent form; use a maintenance window or an external rewrite', 'test/25_form_variants.sql'),
    ('cluster', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: no pure-SQL concurrent form; use a maintenance window or an external rewrite', 'test/21_partition_maintenance.sql'),
    ('cluster-all', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: no pure-SQL concurrent form; use a maintenance window or an external rewrite', 'test/25_form_variants.sql'),
    ('alter-type-add-value', '[14,20)', 'EXCLUSIVE',
     false, false, 'no', 'no',
     'none: add the value before the deploy; it cannot be removed', 'test/22_enum_tablespace_logged.sql'),
    ('alter-type-add-value-ordered', '[14,20)', 'EXCLUSIVE',
     false, false, 'no', 'no',
     'none: add the value before the deploy; it cannot be removed', 'test/25_form_variants.sql'),
    ('alter-type-add-value-if-not-exists', '[14,20)', 'EXCLUSIVE',
     false, false, 'no', 'no',
     'none: add the value before the deploy; it cannot be removed', 'test/25_form_variants.sql'),
    ('set-tablespace', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: physical relocation; no pure-SQL concurrent form', 'test/22_enum_tablespace_logged.sql'),
    ('set-logged', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: table rewrite; plan a maintenance window', 'test/22_enum_tablespace_logged.sql'),
    ('set-unlogged', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: table rewrite and crash-loss risk; not a reversible maintenance trick', 'test/22_enum_tablespace_logged.sql'),
    ('refresh-materialized-view', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'REFRESH MATERIALIZED VIEW CONCURRENTLY (requires a unique index)', 'test/23_refresh_matview.sql'),
    ('refresh-materialized-view-concurrently', '[14,20)', 'EXCLUSIVE',
     false, true, 'no', 'yes',
     'none: already the concurrent form; it requires a unique index', 'test/23_refresh_matview.sql');

INSERT INTO @extschema@.migration_guard_forms
    (form, majors, lock_mode, blocks_reads, blocks_writes, rewrites, scans, safer, evidence)
VALUES
    ('add-column-stable-default', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none: the catalog default is fast and does not rewrite; ACCESS EXCLUSIVE remains', 'test/27_real_corpus.sql'),
    ('add-column-generated', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'none: adding a stored generated, identity or serial column rewrites every row; plan a rewrite window or add a plain column and backfill', 'test/27_real_corpus.sql'),
    ('add-column-virtual-generated', '[18,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none: metadata only, but it still takes ACCESS EXCLUSIVE on the table', 'test/27_real_corpus.sql'),
    ('drop-constraint', '[14,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'none: stop writes and use lock_timeout; CASCADE may also lock dependent objects', 'test/28_coverage_families.sql'),
    ('add-not-null-valid', '[18,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'yes',
     'ADD ... NOT NULL ... NOT VALID; VALIDATE CONSTRAINT', 'test/28_coverage_families.sql'),
    ('add-not-null-not-valid', '[18,20)', 'ACCESS EXCLUSIVE',
     true, true, 'no', 'no',
     'VALIDATE CONSTRAINT', 'test/28_coverage_families.sql'),
    ('validate-not-null', '[18,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'no', 'yes',
     'none', 'test/28_coverage_families.sql'),
    ('repack', '[19,20)', 'ACCESS EXCLUSIVE',
     true, true, 'yes', 'yes',
     'REPACK (CONCURRENTLY)', 'test/28_coverage_families.sql'),
    ('repack-concurrently', '[19,20)', 'SHARE UPDATE EXCLUSIVE',
     false, false, 'yes', 'yes',
     'none: already the concurrent form; it cannot run inside a transaction and waits for old transactions', 'test/28_coverage_families.sql');

UPDATE @extschema@.migration_guard_forms
   SET second_lock_mode = 'ACCESS EXCLUSIVE'
 WHERE form = 'drop-index';
UPDATE @extschema@.migration_guard_forms
   SET second_lock_mode = 'SHARE UPDATE EXCLUSIVE'
 WHERE form = 'drop-index-concurrently';

UPDATE @extschema@.migration_guard_forms
   SET second_lock_mode = 'ACCESS EXCLUSIVE'
 WHERE form IN ('attach-partition', 'attach-partition-default');
UPDATE @extschema@.migration_guard_forms
   SET second_lock_mode = 'ACCESS EXCLUSIVE'
 WHERE form = 'detach-partition';
UPDATE @extschema@.migration_guard_forms
   SET second_lock_mode = 'SHARE UPDATE EXCLUSIVE'
 WHERE form = 'detach-partition-concurrently';
UPDATE @extschema@.migration_guard_forms
   SET second_lock_mode = 'SHARE ROW EXCLUSIVE'
 WHERE form IN ('add-foreign-key-valid', 'add-foreign-key-not-valid');
UPDATE @extschema@.migration_guard_forms
   SET second_lock_mode = 'SHARE'
 WHERE form IN ('reindex-index', 'reindex-verbose-index');
UPDATE @extschema@.migration_guard_forms
   SET second_lock_mode = 'SHARE UPDATE EXCLUSIVE'
 WHERE form = 'reindex-index-concurrently';

-- The standby note. One row per major; a major without a row has no proved note and the reader
-- returns not established for it. The text is about the statement's WAL, not its lock mode: a
-- standby reacquires the locks its own redo needs, and those are not the primary's lock modes.
CREATE TABLE @extschema@.migration_guard_standby (
    major       integer     NOT NULL,
    effect      text        NOT NULL,
    evidence    text        NOT NULL,
    certainty   text        NOT NULL CHECK (certainty IN ('measured', 'not established')),
    PRIMARY KEY (major)
);

COMMENT ON TABLE @extschema@.migration_guard_standby IS
    'The proved standby note per PostgreSQL major, from the P1 physical-standby fixture.';

INSERT INTO @extschema@.migration_guard_standby (major, effect, evidence, certainty)
VALUES
    (14,
     'On a standby this statement cannot run: the session is read-only and PostgreSQL refuses the DDL. Its WAL replay is not the statement, and the primary lock modes are not replicated: the startup process reacquires the locks redo needs. In the P1 fixture, replay of table DDL waited with AccessExclusiveLock on the target and cancelled a standby reader after max_standby_streaming_delay, while a CREATE INDEX replay took no conflicting relation lock on the table and did not cancel the plain reader.',
     'ci/standby.sh 14', 'measured'),
    (15,
     'On a standby this statement cannot run: the session is read-only and PostgreSQL refuses the DDL. Its WAL replay is not the statement, and the primary lock modes are not replicated: the startup process reacquires the locks redo needs. In the P1 fixture, replay of table DDL waited with AccessExclusiveLock on the target and cancelled a standby reader after max_standby_streaming_delay, while a CREATE INDEX replay took no conflicting relation lock on the table and did not cancel the plain reader.',
     'ci/standby.sh 15', 'measured'),
    (16,
     'On a standby this statement cannot run: the session is read-only and PostgreSQL refuses the DDL. Its WAL replay is not the statement, and the primary lock modes are not replicated: the startup process reacquires the locks redo needs. In the P1 fixture, replay of table DDL waited with AccessExclusiveLock on the target and cancelled a standby reader after max_standby_streaming_delay, while a CREATE INDEX replay took no conflicting relation lock on the table and did not cancel the plain reader.',
     'ci/standby.sh 16', 'measured'),
    (17,
     'On a standby this statement cannot run: the session is read-only and PostgreSQL refuses the DDL. Its WAL replay is not the statement, and the primary lock modes are not replicated: the startup process reacquires the locks redo needs. In the P1 fixture, replay of table DDL waited with AccessExclusiveLock on the target and cancelled a standby reader after max_standby_streaming_delay, while a CREATE INDEX replay took no conflicting relation lock on the table and did not cancel the plain reader.',
     'ci/standby.sh 17', 'measured'),
    (18,
     'On a standby this statement cannot run: the session is read-only and PostgreSQL refuses the DDL. Its WAL replay is not the statement, and the primary lock modes are not replicated: the startup process reacquires the locks redo needs. In the P1 fixture, replay of table DDL waited with AccessExclusiveLock on the target and cancelled a standby reader after max_standby_streaming_delay, while a CREATE INDEX replay took no conflicting relation lock on the table and did not cancel the plain reader.',
     'ci/standby.sh 18', 'measured'),
    (19,
     'On a standby this statement cannot run: the session is read-only and PostgreSQL refuses the DDL. Its WAL replay is not the statement, and the primary lock modes are not replicated: the startup process reacquires the locks redo needs. In the P1 fixture, replay of table DDL waited with AccessExclusiveLock on the target and cancelled a standby reader after max_standby_streaming_delay, while a CREATE INDEX replay took no conflicting relation lock on the table and did not cancel the plain reader.',
     'ci/standby.sh 19', 'measured');

REVOKE ALL ON TABLE @extschema@.migration_guard_standby FROM PUBLIC;
REVOKE ALL ON TABLE @extschema@.migration_guard_forms FROM PUBLIC;

CREATE FUNCTION @extschema@.migration_guard_lock_name(held text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT CASE held
        WHEN 'AccessShareLock' THEN 'ACCESS SHARE'
        WHEN 'RowShareLock' THEN 'ROW SHARE'
        WHEN 'RowExclusiveLock' THEN 'ROW EXCLUSIVE'
        WHEN 'ShareUpdateExclusiveLock' THEN 'SHARE UPDATE EXCLUSIVE'
        WHEN 'ShareLock' THEN 'SHARE'
        WHEN 'ShareRowExclusiveLock' THEN 'SHARE ROW EXCLUSIVE'
        WHEN 'ExclusiveLock' THEN 'EXCLUSIVE'
        WHEN 'AccessExclusiveLock' THEN 'ACCESS EXCLUSIVE'
        ELSE held
    END;
$fn$;

CREATE FUNCTION @extschema@.migration_guard_lock_conflicts(requested text, held text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT CASE
        WHEN requested = 'ACCESS EXCLUSIVE' OR held = 'ACCESS EXCLUSIVE' THEN true
        WHEN requested = 'EXCLUSIVE'
            THEN held IN ('ROW SHARE', 'ROW EXCLUSIVE', 'SHARE UPDATE EXCLUSIVE',
                          'SHARE', 'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN held = 'EXCLUSIVE'
            THEN requested IN ('ROW SHARE', 'ROW EXCLUSIVE', 'SHARE UPDATE EXCLUSIVE',
                               'SHARE', 'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN requested = 'SHARE ROW EXCLUSIVE'
            THEN held IN ('ROW EXCLUSIVE', 'SHARE UPDATE EXCLUSIVE', 'SHARE',
                          'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN held = 'SHARE ROW EXCLUSIVE'
            THEN requested IN ('ROW EXCLUSIVE', 'SHARE UPDATE EXCLUSIVE', 'SHARE',
                               'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN requested = 'SHARE'
            THEN held IN ('ROW EXCLUSIVE', 'SHARE UPDATE EXCLUSIVE',
                          'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN held = 'SHARE'
            THEN requested IN ('ROW EXCLUSIVE', 'SHARE UPDATE EXCLUSIVE',
                               'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN requested = 'SHARE UPDATE EXCLUSIVE'
            THEN held IN ('SHARE UPDATE EXCLUSIVE', 'SHARE', 'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN held = 'SHARE UPDATE EXCLUSIVE'
            THEN requested IN ('SHARE UPDATE EXCLUSIVE', 'SHARE', 'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN requested = 'ROW EXCLUSIVE'
            THEN held IN ('SHARE', 'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN held = 'ROW EXCLUSIVE'
            THEN requested IN ('SHARE', 'SHARE ROW EXCLUSIVE', 'EXCLUSIVE')
        WHEN requested = 'ROW SHARE' THEN held = 'EXCLUSIVE'
        WHEN held = 'ROW SHARE' THEN requested = 'EXCLUSIVE'
        ELSE false
    END;
$fn$;

CREATE FUNCTION @extschema@.migration_guard_lock_strength(mode text)
RETURNS integer
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT CASE mode
        WHEN 'ACCESS EXCLUSIVE' THEN 8
        WHEN 'EXCLUSIVE' THEN 7
        WHEN 'SHARE ROW EXCLUSIVE' THEN 6
        WHEN 'SHARE' THEN 5
        WHEN 'SHARE UPDATE EXCLUSIVE' THEN 4
        WHEN 'ROW EXCLUSIVE' THEN 3
        WHEN 'ROW SHARE' THEN 2
        WHEN 'ACCESS SHARE' THEN 1
        ELSE 0
    END;
$fn$;

-- The documented pg_lock_tree readers are called here, read-only, with the caller's rights. No
-- sibling table is read. When the sibling is absent or too old this returns one explanatory row, so
-- the caller can distinguish not installed from not supported and from a measured empty answer.
CREATE FUNCTION @extschema@.migration_guard_lock_tree_roots()
RETURNS TABLE (
    read_state      text,
    read_detail     text,
    root_pid        integer,
    root_object     text,
    root_state      text,
    root_application text,
    root_xact_age   interval,
    root_state_age  interval,
    blocked_sessions bigint,
    max_depth       integer,
    longest_wait    interval,
    root_query      text,
    root_hold       text
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    ext_version text;
    ext_schema  text;
    parsed      integer[];
BEGIN
    SELECT e.extversion, n.nspname
      INTO ext_version, ext_schema
      FROM pg_extension e
      JOIN pg_namespace n ON n.oid = e.extnamespace
     WHERE e.extname = 'pg_lock_tree';

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT 'not installed'::text, 'pg_lock_tree is not installed'::text,
               NULL::integer, NULL::text, NULL::text, NULL::text, NULL::interval,
               NULL::interval, NULL::bigint, NULL::integer, NULL::interval,
               NULL::text, NULL::text;
        RETURN;
    END IF;

    parsed := string_to_array(regexp_replace(ext_version, '[^0-9.].*$', ''), '.')::integer[];
    IF parsed IS NULL OR parsed < ARRAY[1, 3, 0] THEN
        RETURN QUERY
        SELECT 'not supported'::text,
               format('pg_lock_tree %s is older than 1.3.0', ext_version),
               NULL::integer, NULL::text, NULL::text, NULL::text, NULL::interval,
               NULL::interval, NULL::bigint, NULL::integer, NULL::interval,
               NULL::text, NULL::text;
        RETURN;
    END IF;

    BEGIN
        RETURN QUERY EXECUTE format($q$
            WITH roots AS (
                SELECT * FROM %I.lock_tree_roots()
            ), holds AS (
                SELECT * FROM %I.lock_tree_root_holds()
            )
            SELECT 'measured'::text,
                   format('pg_lock_tree %%s in schema %%s', %L, %L),
                   r.root_pid, r.root_object, r.state, r.application_name,
                   r.xact_age, r.state_age, r.blocked_sessions, r.max_depth,
                   r.longest_wait, r.query,
                   coalesce(
                       (SELECT string_agg(h.held_mode || ' on ' || h.object || ' for '
                                          || h.waiting_mode || ' (' || h.waiting_sessions
                                          || ' waiting)', '; ')
                          FROM holds h
                         WHERE h.root_pid = r.root_pid),
                       'none')
              FROM roots r
            UNION ALL
            SELECT 'measured'::text, 'no root blockers'::text,
                   NULL, NULL, NULL, NULL, NULL, NULL, NULL::bigint, NULL::integer,
                   NULL::interval, NULL, NULL
             WHERE NOT EXISTS (SELECT 1 FROM roots)
        $q$, ext_schema, ext_schema, ext_version, ext_schema);
    EXCEPTION WHEN others THEN
        RETURN QUERY
        SELECT 'not established'::text, SQLERRM,
               NULL::integer, NULL::text, NULL::text, NULL::text, NULL::interval,
               NULL::interval, NULL::bigint, NULL::integer, NULL::interval,
               NULL::text, NULL::text;
    END;
END
$fn$;

CREATE FUNCTION @extschema@.migration_guard_queue_effect(
    lock_mode text,
    blocks_reads boolean,
    blocks_writes boolean
)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT CASE
        WHEN blocks_reads AND blocks_writes THEN
            'waiters queue behind this lock: it blocks reads and writes, so every later SELECT and write queues behind the waiters and can outlast the statement by the transaction that holds it. Run it under SET lock_timeout = ''5s''; <statement>; or BEGIN; SET LOCAL lock_timeout = ''5s''; <statement>; COMMIT;. The value is policy, not a measurement.'
        WHEN blocks_writes THEN
            'waiters queue behind this lock: writes wait, while plain reads do not. A later write queues behind the waiters and can outlast the statement by the transaction that holds it. Run it under SET lock_timeout = ''5s''; <statement>; or BEGIN; SET LOCAL lock_timeout = ''5s''; <statement>; COMMIT;. The value is policy, not a measurement.'
        ELSE
            'ordinary reads and writes do not wait, but a session requesting a conflicting lock (for example the same concurrent build or validation) queues behind it. Run it under SET lock_timeout = ''5s''; <statement>; or BEGIN; SET LOCAL lock_timeout = ''5s''; <statement>; COMMIT;. The value is policy, not a measurement.'
    END;
$fn$;

CREATE FUNCTION @extschema@.migration_guard_conflicts(statement text, caller_path text)
RETURNS TABLE (
    action_no        integer,
    object_name      text,
    form             text,
    requested_lock   text,
    pid              integer,
    role             text,
    lock_mode        text,
    granted          boolean,
    state            text,
    xact_age         interval,
    state_age        interval,
    application_name text,
    query            text,
    root_pid         integer,
    root_depth       integer,
    root_longest_wait interval,
    root_application text,
    root_hold        text,
    sibling_state    text,
    sibling_detail   text,
    certainty        text,
    detail           text
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    r          record;
    rel        oid;
    has_stats  boolean;
BEGIN
    SELECT * INTO r FROM @extschema@.migration_guard(statement, caller_path) LIMIT 1;

    IF r.form = 'not recognised' THEN
        RETURN QUERY
        SELECT NULL::integer, r.object_name, r.form, NULL::text, NULL::integer,
               NULL::text, NULL::text, NULL::boolean, NULL::text, NULL::interval,
               NULL::interval, NULL::text, NULL::text, NULL::integer, NULL::integer,
               NULL::interval, NULL::text, NULL::text, 'not established'::text,
               r.detail, 'not established'::text, r.detail;
        RETURN;
    END IF;

    PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);

    rel := pg_catalog.to_regclass(r.object_name);

    PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
    IF rel IS NULL THEN
        RETURN QUERY
        SELECT r.action_no, r.object_name, r.form, r.lock_mode, NULL::integer,
               NULL::text, NULL::text, NULL::boolean, NULL::text, NULL::interval,
               NULL::interval, NULL::text, NULL::text, NULL::integer, NULL::integer,
               NULL::interval, NULL::text, NULL::text, 'not established'::text,
               format('target relation %s was not found', r.object_name),
               'not established'::text, r.detail;
        RETURN;
    END IF;

    has_stats := pg_has_role(current_user, 'pg_read_all_stats', 'MEMBER')
                 OR current_setting('is_superuser') = 'on';

    RETURN QUERY
    WITH candidates AS (
        SELECT DISTINCT ON (l.pid)
               l.pid,
               l.granted,
               l.mode AS raw_mode,
               a.state,
               a.xact_start,
               a.state_change,
               a.application_name,
               a.query
          FROM pg_locks l
          LEFT JOIN pg_stat_activity a ON a.pid = l.pid
         WHERE l.locktype = 'relation'
           AND l.database = (SELECT oid FROM pg_database WHERE datname = current_database())
           AND l.relation = rel
           AND l.pid IS NOT NULL
           AND l.pid <> pg_backend_pid()
           AND @extschema@.migration_guard_lock_conflicts(
                   r.lock_mode,
                   @extschema@.migration_guard_lock_name(l.mode))
         ORDER BY l.pid, l.granted,
                  @extschema@.migration_guard_lock_strength(
                      @extschema@.migration_guard_lock_name(l.mode)) DESC
    ), roots AS MATERIALIZED (
        SELECT * FROM @extschema@.migration_guard_lock_tree_roots()
    ), sibling AS (
        SELECT read_state, read_detail FROM roots LIMIT 1
    )
    SELECT r.action_no,
           r.object_name,
           r.form,
           r.lock_mode,
           c.pid,
           CASE WHEN c.granted THEN 'holder' ELSE 'waiter' END,
           @extschema@.migration_guard_lock_name(c.raw_mode),
           c.granted,
           CASE WHEN has_stats THEN c.state ELSE NULL END,
           CASE WHEN has_stats AND c.xact_start IS NOT NULL
                THEN now() - c.xact_start ELSE NULL END,
           CASE WHEN has_stats AND c.state_change IS NOT NULL
                THEN now() - c.state_change ELSE NULL END,
           CASE WHEN has_stats THEN c.application_name ELSE NULL END,
           CASE WHEN has_stats THEN c.query ELSE NULL END,
           rt.root_pid,
           rt.max_depth,
           rt.longest_wait,
           rt.root_application,
           rt.root_hold,
           s.read_state,
           CASE WHEN s.read_state = 'measured' AND rt.root_pid IS NULL
                THEN 'not established: the session is not a root in lock_tree_roots()'
                ELSE s.read_detail END,
           CASE WHEN has_stats THEN 'measured' ELSE 'not established' END,
           CASE WHEN has_stats
                THEN format('conflicting %s session %s',
                            CASE WHEN c.granted THEN 'holder' ELSE 'waiter' END, c.pid)
                ELSE format('conflicting %s session %s; session details are not established without pg_read_all_stats',
                            CASE WHEN c.granted THEN 'holder' ELSE 'waiter' END, c.pid)
           END
      FROM candidates c
      CROSS JOIN sibling s
      LEFT JOIN roots rt ON rt.read_state = 'measured' AND rt.root_pid = c.pid
     ORDER BY c.granted, c.pid;
END
$fn$;

CREATE FUNCTION @extschema@.migration_guard_advice(statement text, caller_path text)
RETURNS TABLE (
    action_no         integer,
    object_name       text,
    form              text,
    lock_mode         text,
    queue_effect      text,
    standby_effect    text,
    standby_evidence  text,
    certainty         text,
    detail            text
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    r       record;
    sb      record;
    v_major integer := current_setting('server_version_num')::integer / 10000;
BEGIN
    SELECT * INTO r FROM @extschema@.migration_guard(statement, caller_path) LIMIT 1;

    IF r.form = 'not recognised' THEN
        RETURN QUERY
        SELECT NULL::integer, r.object_name, r.form, NULL::text, NULL::text,
               NULL::text, NULL::text, 'not established'::text, r.detail;
        RETURN;
    END IF;

    SELECT * INTO sb
      FROM @extschema@.migration_guard_standby s
     WHERE s.major = v_major;

    RETURN QUERY
    SELECT r.action_no,
           r.object_name,
           r.form,
           r.lock_mode,
           @extschema@.migration_guard_queue_effect(
               r.lock_mode, r.blocks_reads, r.blocks_writes),
           coalesce(sb.effect,
                    format('not established: no standby note is proved for PostgreSQL %s', v_major)),
           coalesce(sb.evidence, 'none'),
           CASE WHEN sb.major IS NULL THEN 'not established' ELSE sb.certainty END,
           format('queue effect from the reviewed lock row; standby note: %s',
                  coalesce(sb.evidence, 'none'));
END
$fn$;

CREATE FUNCTION @extschema@.migration_guard_blockers2(
    rel1 oid,
    requested1 text,
    rel2 oid,
    requested2 text
)
RETURNS TABLE (blocker_count integer, blocking_sessions integer[], would_wait boolean)
LANGUAGE sql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT count(DISTINCT l.pid)::integer,
           coalesce(array_agg(DISTINCT l.pid) FILTER (WHERE l.pid IS NOT NULL),
                    ARRAY[]::integer[]),
           count(DISTINCT l.pid) > 0
      FROM pg_locks l
     WHERE l.locktype = 'relation'
       AND l.database = (SELECT oid FROM pg_database WHERE datname = current_database())
       AND l.pid IS NOT NULL
       AND l.pid <> pg_backend_pid()
       AND (
            (l.relation = rel1
             AND @extschema@.migration_guard_lock_conflicts(
                     requested1, @extschema@.migration_guard_lock_name(l.mode)))
         OR (rel2 IS NOT NULL
             AND l.relation = rel2
             AND @extschema@.migration_guard_lock_conflicts(
                     coalesce(requested2, requested1),
                     @extschema@.migration_guard_lock_name(l.mode)))
       );
$fn$;

CREATE FUNCTION @extschema@.migration_guard_blockers_type(type_oid oid, requested text)
RETURNS TABLE (blocker_count integer, blocking_sessions integer[], would_wait boolean)
LANGUAGE sql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT count(DISTINCT l.pid)::integer,
           coalesce(array_agg(DISTINCT l.pid) FILTER (WHERE l.pid IS NOT NULL),
                    ARRAY[]::integer[]),
           count(DISTINCT l.pid) > 0
      FROM pg_locks l
     WHERE l.locktype = 'object'
       AND l.database = (SELECT oid FROM pg_database WHERE datname = current_database())
       AND l.classid = 'pg_type'::regclass
       AND l.objid = type_oid
       AND l.objsubid = 0
       AND l.pid IS NOT NULL
       AND l.pid <> pg_backend_pid()
       AND @extschema@.migration_guard_lock_conflicts(
               requested, @extschema@.migration_guard_lock_name(l.mode));
$fn$;

CREATE FUNCTION @extschema@.migration_guard_normalise(statement text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    v             text := statement;
    i             integer := 1;
    n             integer;
    ch            text;
    state         text := 'normal';
    tag           text;
    tag_match     text[];
    depth         integer := 1;
    out           text := '';
    pending_space boolean := false;
BEGIN
    IF v IS NULL THEN
        RETURN NULL;
    END IF;
    n := length(v);

    WHILE i <= n LOOP
        ch := substr(v, i, 1);

        IF state = 'normal' THEN
            IF ch = '-' AND substr(v, i, 2) = '--' THEN
                state := 'line_comment';
                i := i + 2;
            ELSIF ch = '/' AND substr(v, i, 2) = '/*' THEN
                state := 'block_comment';
                depth := 1;
                i := i + 2;
            ELSIF ch = '''' THEN
                IF pending_space AND out <> '' AND right(out, 1) <> ' ' THEN
                    out := out || ' ';
                END IF;
                pending_space := false;
                IF i > 1 AND lower(substr(v, i - 1, 1)) = 'e'
                   AND (i = 2 OR substr(v, i - 2, 1) !~ '[A-Za-z0-9_$]') THEN
                    state := 'escape_string';
                ELSE
                    state := 'string';
                END IF;
                out := out || ch;
                i := i + 1;
            ELSIF ch = '"' THEN
                IF pending_space AND out <> '' AND right(out, 1) <> ' ' THEN
                    out := out || ' ';
                END IF;
                pending_space := false;
                state := 'identifier';
                out := out || ch;
                i := i + 1;
            ELSIF ch = '$' THEN
                tag_match := regexp_match(substr(v, i),
                    '^(\$[A-Za-z_][A-Za-z0-9_]*\$|\$\$)');
                IF pending_space AND out <> '' AND right(out, 1) <> ' ' THEN
                    out := out || ' ';
                END IF;
                pending_space := false;
                IF tag_match IS NOT NULL THEN
                    tag := tag_match[1];
                    state := 'dollar';
                    out := out || tag;
                    i := i + length(tag);
                ELSE
                    out := out || ch;
                    i := i + 1;
                END IF;
            ELSIF ch ~ '[[:space:]]' THEN
                pending_space := true;
                i := i + 1;
            ELSE
                IF pending_space AND out <> '' AND right(out, 1) <> ' ' THEN
                    out := out || ' ';
                END IF;
                pending_space := false;
                out := out || ch;
                i := i + 1;
            END IF;

        ELSIF state = 'line_comment' THEN
            IF ch = E'\n' OR ch = E'\r' THEN
                state := 'normal';
                pending_space := true;
            END IF;
            i := i + 1;

        ELSIF state = 'block_comment' THEN
            IF ch = '/' AND substr(v, i, 2) = '/*' THEN
                depth := depth + 1;
                i := i + 2;
            ELSIF ch = '*' AND substr(v, i, 2) = '*/' THEN
                depth := depth - 1;
                IF depth = 0 THEN
                    state := 'normal';
                    pending_space := true;
                END IF;
                i := i + 2;
            ELSE
                i := i + 1;
            END IF;

        ELSIF state = 'string' THEN
            out := out || ch;
            IF ch = '''' THEN
                IF substr(v, i + 1, 1) = '''' THEN
                    out := out || substr(v, i + 1, 1);
                    i := i + 2;
                ELSE
                    state := 'normal';
                    i := i + 1;
                END IF;
            ELSE
                i := i + 1;
            END IF;

        ELSIF state = 'escape_string' THEN
            IF ch = '\' THEN
                out := out || ch || coalesce(substr(v, i + 1, 1), '');
                i := i + 2;
            ELSIF ch = '''' THEN
                out := out || ch;
                IF substr(v, i + 1, 1) = '''' THEN
                    out := out || substr(v, i + 1, 1);
                    i := i + 2;
                ELSE
                    state := 'normal';
                    i := i + 1;
                END IF;
            ELSE
                out := out || ch;
                i := i + 1;
            END IF;

        ELSIF state = 'identifier' THEN
            out := out || ch;
            IF ch = '"' THEN
                IF substr(v, i + 1, 1) = '"' THEN
                    out := out || substr(v, i + 1, 1);
                    i := i + 2;
                ELSE
                    state := 'normal';
                    i := i + 1;
                END IF;
            ELSE
                i := i + 1;
            END IF;

        ELSIF state = 'dollar' THEN
            IF substr(v, i, length(tag)) = tag THEN
                out := out || tag;
                i := i + length(tag);
                state := 'normal';
            ELSE
                out := out || ch;
                i := i + 1;
            END IF;
        END IF;
    END LOOP;

    IF state <> 'normal' AND state <> 'line_comment' THEN
        RETURN NULL;
    END IF;
    out := btrim(out);
    IF right(out, 1) = ';' THEN
        out := btrim(left(out, length(out) - 1));
    END IF;
    RETURN out;
END
$fn$;

CREATE FUNCTION @extschema@.migration_guard_blockers(relation_oid oid, requested text)
RETURNS TABLE (blocker_count integer, blocking_sessions integer[], would_wait boolean)
LANGUAGE sql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT count(DISTINCT l.pid)::integer,
           coalesce(array_agg(DISTINCT l.pid) FILTER (WHERE l.pid IS NOT NULL),
                    ARRAY[]::integer[]),
           count(DISTINCT l.pid) > 0
      FROM pg_locks l
     WHERE l.locktype = 'relation'
       AND l.database = (SELECT oid FROM pg_database WHERE datname = current_database())
       AND l.relation = relation_oid
       AND l.pid IS NOT NULL
       AND l.pid <> pg_backend_pid()
       AND @extschema@.migration_guard_lock_conflicts(
               requested, @extschema@.migration_guard_lock_name(l.mode));
$fn$;

CREATE FUNCTION @extschema@.migration_guard(statement text, caller_path text)
RETURNS TABLE (
    action_no         integer,
    object_name       text,
    form              text,
    lock_mode         text,
    blocks_reads      boolean,
    blocks_writes     boolean,
    rewrites          text,
    scans             text,
    size_estimate     text,
    blocking_sessions integer[],
    blocker_count     integer,
    would_wait        boolean,
    certainty         text,
    detail            text
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    v             text;
    match         text[];
    form_name       text;
    column_name     text;
    constraint_name text;
    constraint_type text;
    default_expr    text;
    rel           oid;
    secondary_rel oid;
    type_oid      oid;
    index_oid     oid;
    table_oid     oid;
    opts          text;
    body          text;
    ref_match     text[];
    split_count   integer;
    split_error   text;
    reviewed      @extschema@.migration_guard_forms%ROWTYPE;
    blockers      record;
    shown_name    text;
    second_name   text;
BEGIN
    IF statement IS NULL THEN
        RETURN QUERY
        SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
               NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
               NULL::integer[], NULL::integer, NULL::boolean,
               'not established'::text,
               'the statement is NULL';
        RETURN;
    END IF;

    SELECT count(*), min(s.split_error)
      INTO split_count, split_error
      FROM @extschema@.migration_guard_split(statement) s;

    IF split_error IS NOT NULL THEN
        RETURN QUERY
        SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
               NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
               NULL::integer[], NULL::integer, NULL::boolean,
               'not established'::text,
               CASE WHEN split_error = 'the script is empty' THEN 'the statement is empty'
                    ELSE split_error END;
        RETURN;
    END IF;

    IF split_count <> 1 THEN
        RETURN QUERY
        SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
               NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
               NULL::integer[], NULL::integer, NULL::boolean,
               'not established'::text,
               'multiple statements are not parsed';
        RETURN;
    END IF;

    v := @extschema@.migration_guard_normalise(statement);
    IF v IS NOT NULL THEN
        -- ALTER TABLE IF EXISTS has the same reviewed forms when the target exists; a missing
        -- target is refused below by to_regclass().
        v := regexp_replace(v, '^ALTER[[:space:]]+TABLE[[:space:]]+IF[[:space:]]+EXISTS[[:space:]]+', 'ALTER TABLE ', 'i');
    END IF;
    IF v IS NULL OR v = '' THEN
        RETURN QUERY
        SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
               NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
               NULL::integer[], NULL::integer, NULL::boolean,
               'not established'::text,
               'the statement is empty';
        RETURN;
    END IF;

    -- A single statement with several top-level ALTER TABLE actions is not classified. Refusing
    -- it is safer than reading only the first action and missing a stronger lock or rewrite later.
    IF v ~* '^ALTER[[:space:]]+TABLE[[:space:]].*,[[:space:]]*(ADD|DROP|ALTER|RENAME|SET|VALIDATE|ATTACH|DETACH)[[:space:]]' THEN
        RETURN QUERY
        SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
               NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
               NULL::integer[], NULL::integer, NULL::boolean,
               'not established'::text,
               'a multi-action ALTER TABLE is not classified; use one action per statement';
        RETURN;
    END IF;

    IF v ~* '^REFRESH[[:space:]]+MATERIALIZED[[:space:]]+VIEW[[:space:]]' THEN
        match := regexp_match(v,
            '^REFRESH[[:space:]]+MATERIALIZED[[:space:]]+VIEW[[:space:]]+(CONCURRENTLY[[:space:]]+)?("[^"]+"|[^[:space:];]+)$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved REFRESH MATERIALIZED VIEW form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        rel := pg_catalog.to_regclass(match[2]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF rel IS NULL OR (SELECT relkind FROM pg_class WHERE oid = rel) <> 'm' THEN
            RETURN QUERY
            SELECT NULL::integer, match[2], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target materialized view %s was not found', match[2]);
            RETURN;
        END IF;
        secondary_rel := NULL;
        index_oid := NULL;
        form_name := CASE WHEN match[1] IS NULL THEN 'refresh-materialized-view'
                          ELSE 'refresh-materialized-view-concurrently' END;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TYPE[[:space:]]+.*[[:space:]]+ADD[[:space:]]+VALUE[[:space:]]' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TYPE[[:space:]]+([^[:space:]]+)[[:space:]]+ADD[[:space:]]+VALUE[[:space:]]',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved ALTER TYPE ADD VALUE form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        type_oid := pg_catalog.to_regtype(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF type_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target type %s was not found', match[1]);
            RETURN;
        END IF;
        rel := NULL;
        secondary_rel := NULL;
        index_oid := NULL;
        IF v ~* '[[:space:]](BEFORE|AFTER)[[:space:]]+(''[^'']*''|"[^"]*")' THEN
            form_name := 'alter-type-add-value-ordered';
        ELSIF v ~* 'ADD[[:space:]]+VALUE[[:space:]]+IF[[:space:]]+NOT[[:space:]]+EXISTS' THEN
            form_name := 'alter-type-add-value-if-not-exists';
        ELSE
            form_name := 'alter-type-add-value';
        END IF;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
            shown_name := type_oid::pg_catalog.regtype::pg_catalog.text;
            PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
            RETURN QUERY
            SELECT NULL::integer, shown_name, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+ATTACH[[:space:]]+PARTITION[[:space:]]' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ATTACH[[:space:]]+PARTITION[[:space:]]+("[^"]+"|[^[:space:]]+)(?:[[:space:]].*)?$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved ATTACH PARTITION form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        secondary_rel := pg_catalog.to_regclass(match[2]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL OR secondary_rel IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'the parent or partition relation was not found';
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        form_name := CASE WHEN v ~* '[[:space:]]DEFAULT[[:space:]]*$'
                          THEN 'attach-partition-default' ELSE 'attach-partition' END;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+DETACH[[:space:]]+PARTITION[[:space:]]' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+DETACH[[:space:]]+PARTITION[[:space:]]+("[^"]+"|[^[:space:]]+)([[:space:]]+CONCURRENTLY)?$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved DETACH PARTITION form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        secondary_rel := pg_catalog.to_regclass(match[2]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL OR secondary_rel IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'the parent or partition relation was not found';
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        form_name := CASE WHEN match[3] IS NULL THEN 'detach-partition'
                          ELSE 'detach-partition-concurrently' END;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^VACUUM[[:space:]]' THEN
        match := NULL;
        opts := NULL;
        IF v ~* '^VACUUM[[:space:]]*\(' THEN
            match := regexp_match(v,
                '^VACUUM[[:space:]]*\(([^)]*)\)[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:];]+)$',
                'i');
            IF match IS NOT NULL THEN
                opts := upper(regexp_replace(match[1], '[[:space:]]', '', 'g'));
                IF opts !~ '^(FULL|VERBOSE|ANALYZE)(,(FULL|VERBOSE|ANALYZE))*$'
                   OR opts !~ '(^|,)FULL(,|$)' THEN
                    RETURN QUERY
                    SELECT NULL::integer, match[2], 'not recognised'::text, NULL::text,
                           NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                           NULL::integer[], NULL::integer, NULL::boolean,
                           'not established'::text,
                           'only VACUUM FULL with FULL, VERBOSE and ANALYZE options is proved';
                    RETURN;
                END IF;
            END IF;
        ELSE
            match := regexp_match(v,
                '^VACUUM[[:space:]]+FULL[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:];]+)$',
                'i');
        END IF;
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'only VACUUM FULL, with or without VERBOSE and ANALYZE options, is proved in this stage';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(CASE WHEN opts IS NULL THEN match[1] ELSE match[2] END);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, CASE WHEN opts IS NULL THEN match[1] ELSE match[2] END,
                   'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found',
                          CASE WHEN opts IS NULL THEN match[1] ELSE match[2] END);
            RETURN;
        END IF;
        rel := table_oid;
        secondary_rel := NULL;
        index_oid := NULL;
        form_name := CASE WHEN opts IS NULL OR opts = 'FULL'
                          THEN 'vacuum-full' ELSE 'vacuum-full-options' END;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^CLUSTER[[:space:]]*$' THEN
        rel := NULL;
        secondary_rel := NULL;
        index_oid := NULL;
        type_oid := NULL;
        form_name := 'cluster-all';

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^CLUSTER[[:space:]]' THEN
        match := regexp_match(v,
            '^CLUSTER[[:space:]]+(?:VERBOSE[[:space:]]+)?(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:];]+)',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved CLUSTER form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        secondary_rel := NULL;
        index_oid := NULL;
        form_name := 'cluster';

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^CREATE[[:space:]]+(OR[[:space:]]+REPLACE[[:space:]]+)?(CONSTRAINT[[:space:]]+)?TRIGGER[[:space:]]' THEN
        match := regexp_match(v,
            '^CREATE[[:space:]]+(OR[[:space:]]+REPLACE[[:space:]]+)?(CONSTRAINT[[:space:]]+)?TRIGGER[[:space:]].*[[:space:]]ON[[:space:]]+("[^"]+"|[^[:space:]]+)',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved CREATE TRIGGER form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[3]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[3], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[3]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        form_name := 'create-trigger';

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^TRUNCATE[[:space:]]' THEN
        match := regexp_match(v,
            '^TRUNCATE[[:space:]]+(?:TABLE[[:space:]]+)?(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:];,]+)',
            'i');
        IF match IS NULL OR position(',' in v) > 0 THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved TRUNCATE form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        IF v ~* 'RESTART[[:space:]]+IDENTITY' AND v ~* 'CASCADE' THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'TRUNCATE with both RESTART IDENTITY and CASCADE is not proved';
            RETURN;
        ELSIF v ~* 'RESTART[[:space:]]+IDENTITY' THEN
            form_name := 'truncate-restart-identity';
        ELSIF v ~* 'CASCADE' THEN
            form_name := 'truncate-cascade';
        ELSE
            form_name := 'truncate';
        END IF;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^DROP[[:space:]]+TABLE[[:space:]]' THEN
        match := regexp_match(v,
            '^DROP[[:space:]]+TABLE[[:space:]]+(?:IF[[:space:]]+EXISTS[[:space:]]+)?(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:];,]+)',
            'i');
        IF match IS NULL OR position(',' in v) > 0 THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved DROP TABLE form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        form_name := CASE WHEN v ~* 'CASCADE[[:space:]]*$'
                          THEN 'drop-table-cascade' ELSE 'drop-table' END;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^REPACK([[:space:]]|\()' OR v ~* '^REPACK$' THEN
        opts := NULL;
        IF v ~* '^REPACK[[:space:]]*\(' THEN
            match := regexp_match(v, '^REPACK[[:space:]]*\(([^)]*)\)[[:space:]]*(.+)$', 'i');
            IF match IS NULL THEN
                RETURN QUERY
                SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       'no proved REPACK form matches this statement';
                RETURN;
            END IF;
            opts := btrim(regexp_replace(match[1], '[[:space:]]+', ' ', 'g'));
            IF opts !~* '^[[:space:]]*(VERBOSE|ANALYZE|CONCURRENTLY)([[:space:]]+(TRUE|FALSE|ON|OFF|1|0))?([[:space:]]*,[[:space:]]*(VERBOSE|ANALYZE|CONCURRENTLY)([[:space:]]+(TRUE|FALSE|ON|OFF|1|0))?)*[[:space:]]*$' THEN
                RETURN QUERY
                SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       'only REPACK options VERBOSE, ANALYZE and CONCURRENTLY are proved';
                RETURN;
            END IF;
            body := match[2];
        ELSE
            body := btrim(regexp_replace(v, '^REPACK[[:space:]]+', '', 'i'));
        END IF;
        IF body ~* '^USING[[:space:]]+INDEX' THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'a REPACK target table is required by this proved form';
            RETURN;
        END IF;
        match := regexp_match(body, '^("[^"]+"|[^[:space:](;]+)(.*)$');
        IF match IS NULL
           OR match[2] !~* '^[[:space:]]*(\([^)]*\))?[[:space:]]*(USING[[:space:]]+INDEX([[:space:]]+("[^"]+"|[^[:space:];]+))?)?[[:space:]]*$' THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved REPACK form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        secondary_rel := NULL;
        form_name := CASE WHEN opts IS NOT NULL
                            AND opts ~* 'CONCURRENTLY'
                            AND opts !~* 'CONCURRENTLY[[:space:]]+(FALSE|OFF|0)'
                          THEN 'repack-concurrently' ELSE 'repack' END;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^REINDEX[[:space:]]' THEN
        match := regexp_match(v,
            '^REINDEX[[:space:]]*(?:\([[:space:]]*(CONCURRENTLY|VERBOSE)[[:space:]]*\)[[:space:]]+)?(INDEX|TABLE)[[:space:]]+(?:CONCURRENTLY[[:space:]]+)?("[^"]+"|[^[:space:];]+)$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'only single-target REINDEX INDEX and REINDEX TABLE, with CONCURRENTLY or VERBOSE, are proved in this stage';
            RETURN;
        END IF;
        IF match[1] IS NOT NULL AND upper(match[1]) = 'VERBOSE' AND v ~* 'CONCURRENTLY' THEN
            RETURN QUERY
            SELECT NULL::integer, match[3], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'REINDEX with both VERBOSE and CONCURRENTLY is not proved';
            RETURN;
        END IF;
        IF upper(match[2]) = 'INDEX' THEN
            PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
            index_oid := pg_catalog.to_regclass(match[3]);
            PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
            IF index_oid IS NULL OR NOT EXISTS (
                    SELECT 1 FROM pg_index WHERE indexrelid = index_oid) THEN
                RETURN QUERY
                SELECT NULL::integer, match[3], 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       format('target index %s was not found', match[3]);
                RETURN;
            END IF;
            SELECT indrelid INTO table_oid FROM pg_index WHERE indexrelid = index_oid;
            rel := index_oid;
            secondary_rel := table_oid;
            form_name := CASE
                WHEN match[1] IS NOT NULL AND upper(match[1]) = 'VERBOSE' THEN 'reindex-verbose-index'
                WHEN v ~* 'CONCURRENTLY' THEN 'reindex-index-concurrently'
                ELSE 'reindex-index' END;
        ELSE
            PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
            table_oid := pg_catalog.to_regclass(match[3]);
            PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
            IF table_oid IS NULL THEN
                RETURN QUERY
                SELECT NULL::integer, match[3], 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       format('target relation %s was not found', match[3]);
                RETURN;
            END IF;
            rel := table_oid;
            index_oid := NULL;
            form_name := CASE
                WHEN match[1] IS NOT NULL AND upper(match[1]) = 'VERBOSE' THEN 'reindex-verbose-table'
                WHEN v ~* 'CONCURRENTLY' THEN 'reindex-concurrently'
                ELSE 'reindex' END;
        END IF;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^CREATE[[:space:]]' THEN
        match := regexp_match(v,
            '^CREATE[[:space:]]+(UNIQUE[[:space:]]+)?INDEX[[:space:]]+(CONCURRENTLY[[:space:]]+)?(IF[[:space:]]+NOT[[:space:]]+EXISTS[[:space:]]+)?([^[:space:]]+[[:space:]]+)?ON[[:space:]]+(ONLY[[:space:]]+)?("[^"]+"|[^[:space:](]+)',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved index form matches this CREATE statement';
            RETURN;
        END IF;
        IF v ~* '[[:space:]]NULLS[[:space:]]+NOT[[:space:]]+DISTINCT([[:space:]]|$)'
           AND current_setting('server_version_num')::integer < 150000 THEN
            RETURN QUERY
            SELECT NULL::integer, match[6], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'NULLS NOT DISTINCT requires PostgreSQL 15 or later';
            RETURN;
        END IF;

        form_name := CASE WHEN match[2] IS NULL THEN 'create-index'
                          ELSE 'create-index-concurrently' END;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[6]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[6], form_name, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[6]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^DROP[[:space:]]+INDEX[[:space:]]' THEN
        match := regexp_match(v,
            '^DROP[[:space:]]+INDEX[[:space:]]+(CONCURRENTLY[[:space:]]+)?(IF[[:space:]]+EXISTS[[:space:]]+)?("[^"]+"|[^[:space:];,]+)',
            'i');
        IF match IS NULL OR position(',' in v) > 0 THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved index form matches this DROP statement';
            RETURN;
        END IF;

        form_name := CASE WHEN match[1] IS NULL THEN 'drop-index'
                          ELSE 'drop-index-concurrently' END;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        index_oid := pg_catalog.to_regclass(match[3]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF index_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[3], form_name, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target index %s was not found', match[3]);
            RETURN;
        END IF;
        SELECT indrelid INTO table_oid FROM pg_index WHERE indexrelid = index_oid;
        rel := index_oid;
        secondary_rel := table_oid;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, index_oid::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+ADD[[:space:]]+(CONSTRAINT[[:space:]]+[^[:space:]]+[[:space:]]+)?(CHECK|FOREIGN[[:space:]]+KEY|PRIMARY[[:space:]]+KEY|UNIQUE|NOT[[:space:]]+NULL)([[:space:]]|$)' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ADD[[:space:]]+(?:CONSTRAINT[[:space:]]+([^[:space:]]+)[[:space:]]+)?(CHECK|FOREIGN[[:space:]]+KEY|PRIMARY[[:space:]]+KEY|UNIQUE|NOT[[:space:]]+NULL)(.*)$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved constraint form matches this ADD statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        secondary_rel := NULL;
        constraint_name := match[2];
        IF match[3] ~* '^NOT[[:space:]]+NULL$' THEN
            ref_match := regexp_match(match[4],
                '^[[:space:]]+("[^"]+"|[^[:space:]]+)(.*)$');
            IF ref_match IS NULL THEN
                RETURN QUERY
                SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       'the column in the NOT NULL constraint was not recognised';
                RETURN;
            END IF;
            column_name := ref_match[1];
            IF ref_match[2] !~* '^[[:space:]]*(NO[[:space:]]+INHERIT)?[[:space:]]*(NOT[[:space:]]+VALID)?[[:space:]]*$' THEN
                RETURN QUERY
                SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       'no proved NOT NULL constraint form matches this ADD statement';
                RETURN;
            END IF;
            form_name := CASE WHEN ref_match[2] ~* 'NOT[[:space:]]+VALID'
                              THEN 'add-not-null-not-valid' ELSE 'add-not-null-valid' END;
        ELSIF match[3] ~* '^CHECK$' THEN
            form_name := CASE WHEN match[4] ~* 'NOT[[:space:]]+VALID'
                              THEN 'add-check-not-valid' ELSE 'add-check-valid' END;
        ELSIF match[3] ~* '^FOREIGN[[:space:]]+KEY$' THEN
            ref_match := regexp_match(match[4],
                'REFERENCES[[:space:]]+("[^"]+"|[^[:space:](]+)', 'i');
            IF ref_match IS NULL THEN
                RETURN QUERY
                SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       'the referenced table in the FOREIGN KEY is not recognised';
                RETURN;
            END IF;
            PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
            secondary_rel := pg_catalog.to_regclass(ref_match[1]);
            PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
            IF secondary_rel IS NULL THEN
                RETURN QUERY
                SELECT NULL::integer, ref_match[1], 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       format('referenced relation %s was not found', ref_match[1]);
                RETURN;
            END IF;
            form_name := CASE WHEN match[4] ~* 'NOT[[:space:]]+VALID'
                              THEN 'add-foreign-key-not-valid' ELSE 'add-foreign-key-valid' END;
        ELSIF match[3] ~* '^PRIMARY[[:space:]]+KEY$' THEN
            form_name := CASE WHEN match[4] ~* 'USING[[:space:]]+INDEX'
                              THEN 'add-primary-key-using-index' ELSE 'add-primary-key' END;
        ELSE
            form_name := CASE WHEN match[4] ~* 'USING[[:space:]]+INDEX'
                              THEN 'add-unique-using-index' ELSE 'add-unique' END;
        END IF;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+VALIDATE[[:space:]]+CONSTRAINT[[:space:]]' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+VALIDATE[[:space:]]+CONSTRAINT[[:space:]]+([^[:space:]]+)$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved constraint form matches this VALIDATE CONSTRAINT statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        constraint_name := match[2];
        SELECT c.contype INTO constraint_type
          FROM pg_constraint c
         WHERE c.conrelid = table_oid
           AND c.conname = constraint_name
           AND c.contype IN ('c', 'f', 'n');
        IF constraint_type IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('constraint %s is absent or not a CHECK, FOREIGN KEY or NOT NULL constraint', constraint_name);
            RETURN;
        END IF;
        form_name := CASE WHEN constraint_type = 'c' THEN 'validate-check'
                          WHEN constraint_type = 'f' THEN 'validate-foreign-key'
                          ELSE 'validate-not-null' END;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+SET[[:space:]]+TABLESPACE[[:space:]]' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+SET[[:space:]]+TABLESPACE[[:space:]]+([^[:space:];]+)$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved SET TABLESPACE form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        secondary_rel := NULL;
        index_oid := NULL;
        form_name := 'set-tablespace';

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+SET[[:space:]]+(LOGGED|UNLOGGED)([[:space:]]|$)' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+SET[[:space:]]+(LOGGED|UNLOGGED)$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved SET LOGGED/UNLOGGED form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        secondary_rel := NULL;
        index_oid := NULL;
        form_name := CASE WHEN upper(match[2]) = 'LOGGED' THEN 'set-logged' ELSE 'set-unlogged' END;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+DROP[[:space:]]+CONSTRAINT[[:space:]]' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+DROP[[:space:]]+CONSTRAINT[[:space:]]+(?:IF[[:space:]]+EXISTS[[:space:]]+)?("[^"]+"|[^[:space:];]+)(?:[[:space:]]+(RESTRICT|CASCADE))?$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved DROP CONSTRAINT form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        secondary_rel := NULL;
        constraint_name := match[2];
        form_name := 'drop-constraint';

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+DROP[[:space:]]+(COLUMN[[:space:]]+)?' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+DROP[[:space:]]+(?:COLUMN[[:space:]]+)?(?:IF[[:space:]]+EXISTS[[:space:]]+)?([^[:space:];]+)(?:[[:space:]]+(?:CASCADE|RESTRICT))?$',
            'i');
        IF match IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved DROP COLUMN form matches this statement';
            RETURN;
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;
        column_name := match[2];
        form_name := 'drop-column';

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+RENAME[[:space:]]+(COLUMN[[:space:]]+)?' THEN
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+RENAME[[:space:]]+(?:COLUMN[[:space:]]+)?([^[:space:]]+)[[:space:]]+TO[[:space:]]+([^[:space:]]+)$',
            'i');
        IF match IS NOT NULL THEN
            form_name := 'rename-column';
            column_name := match[2] || ' to ' || match[3];
        ELSE
            match := regexp_match(v,
                '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+RENAME[[:space:]]+TO[[:space:]]+([^[:space:]]+)$',
                'i');
            IF match IS NULL THEN
                RETURN QUERY
                SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       'no proved RENAME form matches this statement';
                RETURN;
            END IF;
            form_name := 'rename-table';
            column_name := match[2];
        END IF;
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        table_oid := pg_catalog.to_regclass(match[1]);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF table_oid IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('target relation %s was not found', match[1]);
            RETURN;
        END IF;
        rel := table_oid;
        index_oid := NULL;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSIF v ~* '^ALTER[[:space:]]+TABLE[[:space:]]' THEN
        IF v ~* '[[:space:]]+ADD[[:space:]]+(CONSTRAINT[[:space:]]|EXCLUDE[[:space:]])' THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   'no proved constraint form matches this ADD statement';
            RETURN;
        END IF;
        -- ADD [COLUMN] ...
        match := regexp_match(v,
            '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ADD[[:space:]]+(?:COLUMN[[:space:]]+)?(?:IF[[:space:]]+NOT[[:space:]]+EXISTS[[:space:]]+)?([^[:space:]]+)[[:space:]]+(.+)$',
            'i');
        IF match IS NOT NULL THEN
            PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
            table_oid := pg_catalog.to_regclass(match[1]);
            PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
            IF table_oid IS NULL THEN
                RETURN QUERY
                SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       format('target relation %s was not found', match[1]);
                RETURN;
            END IF;
            rel := table_oid;
            index_oid := NULL;
            secondary_rel := NULL;
            column_name := match[2];
            IF match[3] ~* '(^|[^A-Za-z0-9_])GENERATED[[:space:]]+(ALWAYS|BY[[:space:]]+DEFAULT)[[:space:]]+AS[[:space:]]+IDENTITY([^A-Za-z0-9_]|$)'
               OR match[3] ~* '^(smallserial|serial|bigserial|serial2|serial4|serial8)([[:space:]]|$)' THEN
                form_name := 'add-column-generated';
            ELSIF match[3] ~* '(^|[^A-Za-z0-9_])GENERATED[[:space:]]+ALWAYS[[:space:]]+AS[[:space:]]*\(' THEN
                IF match[3] ~* '\)[[:space:]]+VIRTUAL([[:space:]]|$)' THEN
                    form_name := 'add-column-virtual-generated';
                ELSIF match[3] ~* '\)[[:space:]]+STORED([[:space:]]|$)' THEN
                    form_name := 'add-column-generated';
                ELSE
                    RETURN QUERY
                    SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                           NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                           NULL::integer[], NULL::integer, NULL::boolean,
                           'not established'::text,
                           format('the GENERATED column kind for %s is not classified', column_name);
                    RETURN;
                END IF;
            ELSIF match[3] ~* '(^|[^A-Za-z0-9_])(UNIQUE|REFERENCES|CHECK)([^A-Za-z0-9_]|$)'
               OR match[3] ~* '[[:space:]]PRIMARY[[:space:]]+KEY([[:space:]]|$)' THEN
                RETURN QUERY
                SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                       NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                       NULL::integer[], NULL::integer, NULL::boolean,
                       'not established'::text,
                       format('an inline column constraint for %s is not classified; add the column first, then add the constraint', column_name);
                RETURN;
            ELSIF match[3] ~* '(^|[[:space:]])DEFAULT[[:space:]]' THEN
                default_expr := regexp_replace(match[3], '^.*[[:space:]]DEFAULT[[:space:]]+', '', 'i');
                default_expr := btrim(default_expr);
                default_expr := regexp_replace(default_expr, '[[:space:]]+(NOT[[:space:]]+NULL|NULL)[[:space:]]*$', '', 'i');
                IF default_expr ~* '^\(*[[:space:]]*(NULL|TRUE|FALSE|[-+]?[0-9]+(\.[0-9]+)?|''([^'']|'''')*''(::[[:alnum:]_]+([[:space:]]*\([0-9, ]*\))?)?)[[:space:]]*\)*$' THEN
                    form_name := 'add-column-constant-default';
                ELSIF default_expr ~* '^(now[[:space:]]*\([[:space:]]*\)|current_timestamp|current_date|current_time|statement_timestamp[[:space:]]*\([[:space:]]*\)|transaction_timestamp[[:space:]]*\([[:space:]]*\)|localtimestamp|localtime)([[:space:]]*::[[:alnum:]_]+([[:space:]]*\([0-9, ]*\))?)?$' THEN
                    form_name := 'add-column-stable-default';
                ELSIF default_expr ~* '^(clock_timestamp|random|gen_random_uuid|uuid_generate|nextval|timeofday)[[:space:]]*\(' THEN
                    form_name := 'add-column-volatile-default';
                ELSE
                    RETURN QUERY
                    SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                           NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                           NULL::integer[], NULL::integer, NULL::boolean,
                           'not established'::text,
                           format('the DEFAULT expression for %s is not classified', column_name);
                    RETURN;
                END IF;
            ELSE
                form_name := 'add-column-no-default';
            END IF;
        ELSE
            -- ALTER [COLUMN] ... TYPE ...
            match := regexp_match(v,
                '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ALTER[[:space:]]+(?:COLUMN[[:space:]]+)?([^[:space:]]+)[[:space:]]+TYPE[[:space:]]+(.+)$',
                'i');
            IF match IS NOT NULL THEN
                PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
                table_oid := pg_catalog.to_regclass(match[1]);
                PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
                IF table_oid IS NULL THEN
                    RETURN QUERY
                    SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                           NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                           NULL::integer[], NULL::integer, NULL::boolean,
                           'not established'::text,
                           format('target relation %s was not found', match[1]);
                    RETURN;
                END IF;
                rel := table_oid;
                index_oid := NULL;
                secondary_rel := NULL;
                column_name := match[2];
                form_name := 'alter-column-type';
            ELSE
                -- ALTER [COLUMN] ... SET NOT NULL
                match := regexp_match(v,
                    '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ALTER[[:space:]]+(?:COLUMN[[:space:]]+)?([^[:space:]]+)[[:space:]]+SET[[:space:]]+NOT[[:space:]]+NULL$',
                    'i');
                IF match IS NULL THEN
                    RETURN QUERY
                    SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
                           NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                           NULL::integer[], NULL::integer, NULL::boolean,
                           'not established'::text,
                           'no proved column form matches this ALTER TABLE statement';
                    RETURN;
                END IF;
                PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
                table_oid := pg_catalog.to_regclass(match[1]);
                PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
                IF table_oid IS NULL THEN
                    RETURN QUERY
                    SELECT NULL::integer, match[1], 'not recognised'::text, NULL::text,
                           NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                           NULL::integer[], NULL::integer, NULL::boolean,
                           'not established'::text,
                           format('target relation %s was not found', match[1]);
                    RETURN;
                END IF;
                rel := table_oid;
                index_oid := NULL;
                secondary_rel := NULL;
                column_name := match[2];
                form_name := 'set-not-null';
            END IF;
        END IF;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard_forms f
         WHERE f.form = form_name
           AND f.majors @> (current_setting('server_version_num')::integer / 10000);
        IF NOT FOUND THEN
            RETURN QUERY
            SELECT NULL::integer, rel::text, 'not recognised'::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
                   NULL::integer[], NULL::integer, NULL::boolean,
                   'not established'::text,
                   format('%s is not proved on this PostgreSQL major', form_name);
            RETURN;
        END IF;
    ELSE
        RETURN QUERY
        SELECT NULL::integer, NULL::text, 'not recognised'::text, NULL::text,
               NULL::boolean, NULL::boolean, NULL::text, NULL::text, NULL::text,
               NULL::integer[], NULL::integer, NULL::boolean,
               'not established'::text,
               'no proved form matches this statement';
        RETURN;
    END IF;

    IF form_name = 'cluster-all' THEN
        SELECT coalesce(array_agg(DISTINCT l.pid), ARRAY[]::integer[]) AS blocking_sessions,
               count(DISTINCT l.pid)::integer AS blocker_count,
               count(DISTINCT l.pid) > 0 AS would_wait
          INTO blockers
          FROM pg_locks l
         WHERE l.locktype = 'relation'
           AND l.database = (SELECT oid FROM pg_database WHERE datname = current_database())
           AND l.pid IS NOT NULL
           AND l.pid <> pg_backend_pid()
           AND EXISTS (
               SELECT 1 FROM pg_index i
                WHERE i.indrelid = l.relation AND i.indisclustered
           )
           AND @extschema@.migration_guard_lock_conflicts(
                   reviewed.lock_mode,
                   @extschema@.migration_guard_lock_name(l.mode));
    ELSIF type_oid IS NOT NULL THEN
        SELECT * INTO blockers
          FROM @extschema@.migration_guard_blockers_type(type_oid, reviewed.lock_mode);
    ELSE
        SELECT * INTO blockers
          -- rel, not table_oid: DROP INDEX locks the index, and its blockers are the sessions on the
          -- index. For the table forms rel is the table. The partition forms add a second relation.
          FROM @extschema@.migration_guard_blockers2(
                   rel, reviewed.lock_mode, secondary_rel, reviewed.second_lock_mode);
    END IF;

    -- regclass::text, not oid::text: an oid string is not resolvable by to_regclass() on PostgreSQL
    -- 14 and 15, which made the conflict reader see a missing target. The names are rendered under
    -- the same path the statement's names were resolved with, so an object in the extension's
    -- schema keeps its bare name.
    PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
    shown_name := CASE WHEN type_oid IS NOT NULL THEN type_oid::pg_catalog.regtype::pg_catalog.text
                       WHEN index_oid IS NULL THEN rel::pg_catalog.regclass::pg_catalog.text
                       ELSE index_oid::pg_catalog.regclass::pg_catalog.text END;
    second_name := secondary_rel::pg_catalog.regclass::pg_catalog.text;
    PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);

    RETURN QUERY
    SELECT 1,
           shown_name,
           form_name,
           reviewed.lock_mode,
           reviewed.blocks_reads,
           reviewed.blocks_writes,
           reviewed.rewrites,
           reviewed.scans,
           -- relpages is the estimate from the catalog. Do not call pg_relation_size() or
           -- pg_total_relation_size() here: they open the relation and take AccessShareLock, so a
           -- pre-flight check can queue behind the very waiter it is meant to report.
           CASE WHEN type_oid IS NOT NULL THEN NULL
                ELSE pg_size_pretty(
                    coalesce((SELECT c.relpages::bigint * current_setting('block_size')::bigint
                                FROM pg_class c
                               WHERE c.oid = CASE WHEN index_oid IS NULL THEN rel ELSE index_oid END),
                             0))
           END,
           blockers.blocking_sessions,
           blockers.blocker_count,
           blockers.would_wait,
           CASE WHEN reviewed.rewrites = 'depends' OR reviewed.scans = 'depends'
                THEN 'depends' ELSE 'measured' END,
           format('%s%s; %s; safer: %s; evidence: %s; blockers: %s',
                  form_name,
                  CASE WHEN column_name IS NOT NULL THEN ' on ' || column_name
                       WHEN constraint_name IS NOT NULL THEN ' on constraint ' || constraint_name
                       ELSE '' END,
                  CASE WHEN secondary_rel IS NOT NULL
                       THEN format('second lock %s on %s; ',
                                   coalesce(reviewed.second_lock_mode, 'not established'),
                                   second_name)
                       ELSE '' END,
                  reviewed.safer, reviewed.evidence, blockers.blocker_count);
END
$fn$;

CREATE FUNCTION @extschema@.migration_guard_text(statement text, caller_path text)
RETURNS text
LANGUAGE sql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT CASE
        WHEN r.form = 'not recognised'
            THEN format('not recognised (not established): %s', r.detail)
        ELSE format('%s on %s: %s lock; blocks reads=%s, writes=%s; rewrites=%s; scans=%s; blockers=%s %s; would_wait=%s; queue: %s; standby: %s; %s',
                    r.form, r.object_name, r.lock_mode, r.blocks_reads, r.blocks_writes,
                    r.rewrites, r.scans, r.blocker_count, r.blocking_sessions,
                    r.would_wait, a.queue_effect, a.standby_effect, r.detail)
    END
      FROM @extschema@.migration_guard(statement, caller_path) r
      CROSS JOIN LATERAL @extschema@.migration_guard_advice(statement, caller_path) a;
$fn$;

-- The script splitter. It is a conservative scanner, not a SQL parser: it tracks comments, quoted
-- strings and identifiers, dollar quotes and E strings, and returns one row per statement. Anything
-- it cannot prove becomes one error row, never a guessed split.
CREATE FUNCTION @extschema@.migration_guard_split(script text)
RETURNS TABLE (
    statement_no integer,
    statement    text,
    split_error  text
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    v          text := script;
    n          integer;
    i          integer := 1;
    start_at   integer := 1;
    state      text := 'normal';
    tag        text;
    tag_match  text[];
    depth      integer := 1;
    ch         text;
    seg        text;
    norm_seg   text;
    statements text[] := ARRAY[]::text[];
    idx        integer;
BEGIN
    IF script IS NULL OR btrim(script) = '' THEN
        RETURN QUERY SELECT 1, NULL::text, 'the script is empty';
        RETURN;
    END IF;

    IF current_setting('standard_conforming_strings') <> 'on' THEN
        RETURN QUERY SELECT 1, NULL::text,
            'standard_conforming_strings is off; the splitter cannot prove ordinary string quoting';
        RETURN;
    END IF;

    n := length(v);
    WHILE i <= n LOOP
        ch := substr(v, i, 1);

        IF state = 'normal' THEN
            IF ch = '-' AND substr(v, i, 2) = '--' THEN
                state := 'line_comment';
                i := i + 2;
            ELSIF ch = '/' AND substr(v, i, 2) = '/*' THEN
                state := 'block_comment';
                depth := 1;
                i := i + 2;
            ELSIF ch = '''' THEN
                -- E'...' is an escape string even though the prefix is outside the quotes.
                IF i > 1 AND lower(substr(v, i - 1, 1)) = 'e'
                   AND (i = 2 OR substr(v, i - 2, 1) !~ '[A-Za-z0-9_$]') THEN
                    state := 'escape_string';
                ELSE
                    state := 'string';
                END IF;
                i := i + 1;
            ELSIF ch = '"' THEN
                state := 'identifier';
                i := i + 1;
            ELSIF ch = '$' THEN
                tag_match := regexp_match(substr(v, i),
                    '^(\$[A-Za-z_][A-Za-z0-9_]*\$|\$\$)');
                IF tag_match IS NOT NULL THEN
                    tag := tag_match[1];
                    state := 'dollar';
                    i := i + length(tag);
                ELSE
                    i := i + 1;
                END IF;
            ELSIF ch = ';' THEN
                seg := btrim(substr(v, start_at, i - start_at));
                norm_seg := @extschema@.migration_guard_normalise(seg);
                IF norm_seg ~* '^COPY[[:space:]]+[^;]*FROM[[:space:]]+STDIN' THEN
                    RETURN QUERY SELECT 1, NULL::text,
                        'COPY FROM STDIN carries line-oriented data and is not split';
                    RETURN;
                END IF;
                IF left(norm_seg, 1) = '\' THEN
                    RETURN QUERY SELECT 1, NULL::text,
                        'a psql meta-command is not a SQL statement';
                    RETURN;
                END IF;
                IF coalesce(norm_seg, '') <> '' THEN
                    statements := statements || seg;
                END IF;
                start_at := i + 1;
                i := i + 1;
            ELSE
                i := i + 1;
            END IF;

        ELSIF state = 'line_comment' THEN
            IF ch = E'\n' OR ch = E'\r' THEN
                state := 'normal';
            END IF;
            i := i + 1;

        ELSIF state = 'block_comment' THEN
            IF ch = '/' AND substr(v, i, 2) = '/*' THEN
                depth := depth + 1;
                i := i + 2;
            ELSIF ch = '*' AND substr(v, i, 2) = '*/' THEN
                depth := depth - 1;
                IF depth = 0 THEN
                    state := 'normal';
                END IF;
                i := i + 2;
            ELSE
                i := i + 1;
            END IF;

        ELSIF state = 'string' THEN
            IF ch = '''' THEN
                IF substr(v, i + 1, 1) = '''' THEN
                    i := i + 2;
                ELSE
                    state := 'normal';
                    i := i + 1;
                END IF;
            ELSE
                i := i + 1;
            END IF;

        ELSIF state = 'escape_string' THEN
            IF ch = '\' THEN
                i := i + 2;
            ELSIF ch = '''' THEN
                IF substr(v, i + 1, 1) = '''' THEN
                    i := i + 2;
                ELSE
                    state := 'normal';
                    i := i + 1;
                END IF;
            ELSE
                i := i + 1;
            END IF;

        ELSIF state = 'identifier' THEN
            IF ch = '"' THEN
                IF substr(v, i + 1, 1) = '"' THEN
                    i := i + 2;
                ELSE
                    state := 'normal';
                    i := i + 1;
                END IF;
            ELSE
                i := i + 1;
            END IF;

        ELSIF state = 'dollar' THEN
            IF substr(v, i, length(tag)) = tag THEN
                state := 'normal';
                i := i + length(tag);
            ELSE
                i := i + 1;
            END IF;
        END IF;
    END LOOP;

    IF state = 'line_comment' THEN
        state := 'normal';
    END IF;
    IF state <> 'normal' THEN
        RETURN QUERY SELECT 1, NULL::text,
            CASE state
                WHEN 'string' THEN 'unterminated single-quoted string'
                WHEN 'escape_string' THEN 'unterminated E string'
                WHEN 'identifier' THEN 'unterminated double-quoted identifier'
                WHEN 'block_comment' THEN 'unterminated block comment'
                WHEN 'dollar' THEN 'unterminated dollar-quoted string'
                ELSE 'the splitter ended in state ' || state
            END;
        RETURN;
    END IF;

    seg := btrim(substr(v, start_at));
    norm_seg := @extschema@.migration_guard_normalise(seg);
    IF norm_seg ~* '^COPY[[:space:]]+[^;]*FROM[[:space:]]+STDIN' THEN
        RETURN QUERY SELECT 1, NULL::text,
            'COPY FROM STDIN carries line-oriented data and is not split';
        RETURN;
    END IF;
    IF left(norm_seg, 1) = '\' THEN
        RETURN QUERY SELECT 1, NULL::text,
            'a psql meta-command is not a SQL statement';
        RETURN;
    END IF;
    IF coalesce(norm_seg, '') <> '' THEN
        statements := statements || seg;
    END IF;
    IF cardinality(statements) = 0 THEN
        RETURN QUERY SELECT 1, NULL::text, 'the script is empty';
        RETURN;
    END IF;

    FOR idx IN 1..cardinality(statements) LOOP
        RETURN QUERY SELECT idx, statements[idx], NULL::text;
    END LOOP;
END
$fn$;

-- Fail-closed reader contract. This function only classifies text; it never executes it.
-- It stops with certainty = 'not established' instead of guessing when:
--   * the splitter sees an unterminated quote, dollar quote or block comment;
--   * a multi-action ALTER TABLE would be read as only its first action;
--   * a DO block or a CREATE FUNCTION/PROCEDURE body would have to be split;
--   * the classifier returns 'not recognised' for a statement; or
--   * the matched form has no reviewed row for the current PostgreSQL major.
-- REINDEX SCHEMA/DATABASE/SYSTEM, REINDEX with VERBOSE plus CONCURRENTLY, TRUNCATE with both
-- RESTART IDENTITY and CASCADE, multi-target DROP TABLE and unproved VACUUM options remain
-- refusals. CLUSTER without a table is classified as cluster-all without a per-table object.
-- A caller must treat any such row as a refusal, not as a safe result.
CREATE FUNCTION @extschema@.migration_guard_script(script text, caller_path text)
RETURNS TABLE (
    statement_no         integer,
    form                 text,
    object_name          text,
    lock_mode            text,
    blocks_reads         boolean,
    blocks_writes        boolean,
    rewrites             text,
    scans                text,
    would_wait           boolean,
    blocker_count        integer,
    dangerous            boolean,
    lock_held_until_commit text,
    certainty            text,
    detail               text
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    part          record;
    reviewed      record;
    normalized    text;
    in_tx         boolean := false;
    saw_control   boolean := false;
    first_danger  boolean := false;
    held          text;
    tx_note       text;
    is_danger     boolean;
    control_note  text;
BEGIN
    FOR part IN SELECT * FROM @extschema@.migration_guard_split(script) LOOP
        IF part.split_error IS NOT NULL THEN
            RETURN QUERY
            SELECT 1, 'not established'::text, NULL::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text,
                   NULL::boolean, NULL::integer, NULL::boolean,
                   'not established'::text, 'not established'::text, part.split_error;
            RETURN;
        END IF;

        normalized := upper(btrim(@extschema@.migration_guard_normalise(part.statement)));

        IF normalized LIKE 'BEGIN%'
           OR normalized LIKE 'START TRANSACTION%' THEN
            in_tx := true;
            saw_control := true;
            RETURN QUERY
            SELECT part.statement_no, 'transaction-control'::text, NULL::text, NULL::text,
                   false, false, NULL::text, NULL::text, NULL::boolean, NULL::integer,
                   false, 'not applicable'::text, 'measured'::text,
                   'opens an explicit transaction; locks after it are held until COMMIT';
            CONTINUE;
        ELSIF normalized LIKE 'COMMIT%'
           OR normalized LIKE 'ROLLBACK%'
           OR normalized LIKE 'ABORT%'
           OR normalized = 'END' THEN
            in_tx := false;
            saw_control := true;
            RETURN QUERY
            SELECT part.statement_no, 'transaction-control'::text, NULL::text, NULL::text,
                   false, false, NULL::text, NULL::text, NULL::boolean, NULL::integer,
                   false, 'not applicable'::text, 'measured'::text,
                   'closes the explicit transaction; locks from the statements before it are released';
            CONTINUE;
        END IF;

        -- A multi-action ALTER TABLE is a different, unproved form. Refuse it rather than let the
        -- single-action classifier read only its first action.
        IF normalized ~* '^ALTER[[:space:]]+TABLE[[:space:]]+.*,[[:space:]]*(ADD|DROP|ALTER|RENAME|SET|VALIDATE|ATTACH|DETACH)[[:space:]]' THEN
            RETURN QUERY
            SELECT part.statement_no, 'not established'::text, NULL::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text,
                   NULL::boolean, NULL::integer, NULL::boolean,
                   'not established'::text, 'not established'::text,
                   'a multi-action ALTER TABLE is not classified; use one action per statement';
            CONTINUE;
        END IF;

        -- These constructs contain statement-looking text that the scanner cannot classify safely.
        IF normalized LIKE 'DO %'
           OR normalized LIKE 'DO$%'
           OR normalized ~ '^CREATE[[:space:]]+(OR[[:space:]]+REPLACE[[:space:]]+)?(FUNCTION|PROCEDURE)[[:space:]]' THEN
            RETURN QUERY
            SELECT 1, 'not established'::text, NULL::text, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text,
                   NULL::boolean, NULL::integer, NULL::boolean,
                   'not established'::text, 'not established'::text,
                   'a procedural block or function body is not split with certainty';
            RETURN;
        END IF;

        SELECT * INTO reviewed
          FROM @extschema@.migration_guard(part.statement, caller_path) r
         LIMIT 1;

        IF in_tx THEN
            held := 'yes';
        ELSIF saw_control THEN
            held := 'no';
        ELSE
            held := 'not established';
        END IF;

        IF in_tx THEN
            tx_note := 'inside an explicit transaction: this lock is held until COMMIT; a short statement followed by a long one keeps this lock queue open';
        ELSIF saw_control THEN
            tx_note := 'outside an explicit transaction in this text; if the caller wraps the script, this lock is held until commit';
        ELSE
            tx_note := 'the script does not declare a transaction; if the caller runs these statements in one transaction, every lock is held until commit';
        END IF;

        IF reviewed.form = 'not recognised' THEN
            RETURN QUERY
            SELECT part.statement_no, reviewed.form, reviewed.object_name, NULL::text,
                   NULL::boolean, NULL::boolean, NULL::text, NULL::text,
                   NULL::boolean, NULL::integer, NULL::boolean,
                   held, 'not established'::text,
                   reviewed.detail || '; ' || tx_note;
        ELSE
            is_danger := false;
            IF NOT first_danger AND (reviewed.blocks_reads OR reviewed.blocks_writes) THEN
                first_danger := true;
                is_danger := true;
            END IF;
            RETURN QUERY
            SELECT part.statement_no, reviewed.form, reviewed.object_name, reviewed.lock_mode,
                   reviewed.blocks_reads, reviewed.blocks_writes, reviewed.rewrites, reviewed.scans,
                   reviewed.would_wait, reviewed.blocker_count, is_danger,
                   held, reviewed.certainty,
                   reviewed.detail || '; ' || tx_note;
        END IF;
    END LOOP;
END
$fn$;

CREATE FUNCTION @extschema@.migration_guard_script_text(script text, caller_path text)
RETURNS text
LANGUAGE sql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
    SELECT coalesce(
        string_agg(
            CASE
                WHEN r.form = 'not established'
                    THEN format('not established: %s', r.detail)
                ELSE format('statement %s: %s%s; lock=%s; blocks reads=%s, writes=%s; dangerous=%s; held until commit=%s; %s',
                            r.statement_no, r.form,
                            CASE WHEN r.object_name IS NOT NULL
                                 THEN ' on ' || r.object_name ELSE '' END,
                            coalesce(r.lock_mode, '-'),
                            coalesce(r.blocks_reads::text, '-'),
                            coalesce(r.blocks_writes::text, '-'),
                            coalesce(r.dangerous::text, 'not established'),
                            r.lock_held_until_commit,
                            r.detail)
            END,
            E'\n' ORDER BY r.statement_no),
        'not established: the script is empty')
      FROM @extschema@.migration_guard_script(script, caller_path) r;
$fn$;

CREATE FUNCTION @extschema@.migration_guard_command(statement text, caller_path text)
RETURNS TABLE (
    action_no   integer,
    object_name text,
    form        text,
    command     text,
    cost        text,
    certainty   text,
    detail      text
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    r       record;
    m       text[];
    body    text;
    rel     oid;
BEGIN
    SELECT * INTO r FROM @extschema@.migration_guard(statement, caller_path) LIMIT 1;

    IF r.form = 'not recognised' THEN
        RETURN QUERY
        SELECT NULL::integer, r.object_name, r.form, NULL::text, 'none'::text,
               'not established'::text, r.detail;
        RETURN;
    END IF;

    IF r.form IN ('create-index-concurrently', 'drop-index-concurrently',
                  'validate-check', 'validate-foreign-key',
                  'add-primary-key-using-index', 'add-unique-using-index') THEN
        RETURN QUERY
        SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
               'measured'::text, 'no safer form is claimed for this reviewed row';
        RETURN;
    END IF;

    IF r.form = 'drop-column' THEN
        RETURN QUERY
        SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
               'measured'::text,
               'no single safer SQL; stop application use, then run under lock_timeout and retry';
        RETURN;
    ELSIF r.form = 'rename-column' THEN
        RETURN QUERY
        SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
               'measured'::text,
               'no single safer SQL; coordinate the application deploy and use lock_timeout';
        RETURN;
    ELSIF r.form = 'rename-table' THEN
        RETURN QUERY
        SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
               'measured'::text,
               'no single safer SQL; coordinate all writers and readers and use lock_timeout';
        RETURN;
    END IF;

    IF r.form IN ('add-not-null-valid', 'add-not-null-not-valid') THEN
        m := regexp_match(statement,
            '^[[:space:]]*ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ADD[[:space:]]+CONSTRAINT[[:space:]]+([^[:space:]]+)[[:space:]]+NOT[[:space:]]+NULL[[:space:]]+("[^"]+"|[^[:space:];]+)',
            'i');
        IF m IS NOT NULL THEN
            IF r.form = 'add-not-null-valid' THEN
                body := btrim(regexp_replace(statement, ';[[:space:]]*$', ''))
                        || ' NOT VALID; ALTER TABLE ' || m[1] || ' VALIDATE CONSTRAINT ' || m[2];
                RETURN QUERY
                SELECT 1, r.object_name, r.form, body,
                       'validation scan; two statements; the final lock remains',
                       'measured'::text,
                       'prints a staged sequence; it does not run it';
                RETURN;
            ELSE
                body := 'ALTER TABLE ' || m[1] || ' VALIDATE CONSTRAINT ' || m[2];
                RETURN QUERY
                SELECT 1, r.object_name, r.form, body,
                       'validation scan; the constraint and its lock remain',
                       'measured'::text,
                       'prints the validation statement; it does not run it';
                RETURN;
            END IF;
        ELSE
            RETURN QUERY
            SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
                   'not established'::text,
                   'name the NOT NULL constraint to print the staged sequence';
            RETURN;
        END IF;
    ELSIF r.form = 'repack' THEN
        IF statement ~* '^[[:space:]]*REPACK[[:space:]]*\(' THEN
            body := regexp_replace(statement,
                '^([[:space:]]*REPACK[[:space:]]*\()([^)]*)\)',
                '\1\2, CONCURRENTLY)', 'i');
        ELSE
            body := regexp_replace(statement,
                '^([[:space:]]*REPACK)[[:space:]]+', '\1 (CONCURRENTLY) ', 'i');
        END IF;
        IF body ~* '^[[:space:]]*REPACK[[:space:]]*\([^)]*CONCURRENTLY[^)]*\)' THEN
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'concurrent rewrite; longer, needs free disk, waits for old transactions and cannot run inside a transaction',
                   'measured'::text,
                   'prints the concurrent form; it does not run it';
            RETURN;
        ELSE
            RETURN QUERY
            SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
                   'not established'::text,
                   'no concurrent sequence could be printed for this statement';
            RETURN;
        END IF;
    END IF;

    IF r.form IN ('truncate', 'drop-table', 'reindex-concurrently', 'create-trigger',
                  'drop-constraint', 'add-column-stable-default', 'add-column-generated',
                  'add-column-virtual-generated', 'validate-not-null', 'repack-concurrently',
                  'attach-partition', 'detach-partition-concurrently',
                  'vacuum-full', 'cluster', 'alter-type-add-value',
                  'set-tablespace', 'set-logged', 'set-unlogged',
                  'refresh-materialized-view-concurrently',
                  'attach-partition-default', 'truncate-restart-identity', 'truncate-cascade',
                  'drop-table-cascade', 'alter-type-add-value-ordered',
                  'alter-type-add-value-if-not-exists', 'reindex-verbose-table',
                  'reindex-verbose-index', 'vacuum-full-options', 'cluster-all') THEN
        RETURN QUERY
        SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
               'measured'::text,
               CASE r.form
                   WHEN 'truncate' THEN 'no single safer DDL; batched DELETE or detach a partition, and TRUNCATE is not MVCC-safe'
                   WHEN 'drop-table' THEN 'no single safer DDL; stop writes, check dependencies, and detach a partition first if applicable'
                   WHEN 'reindex-concurrently' THEN 'already the concurrent form; it still waits for old transactions and cannot run inside a transaction'
                   WHEN 'attach-partition' THEN 'no single safer DDL; a matching CHECK NOT VALID then VALIDATE may reduce the scan, but the attach locks remain'
                   WHEN 'detach-partition-concurrently' THEN 'already the concurrent form; it cannot run inside a transaction and waits for old transactions'
                   WHEN 'vacuum-full' THEN 'no pure-SQL concurrent form; use a maintenance window or an external rewrite'
                   WHEN 'cluster' THEN 'no pure-SQL concurrent form; use a maintenance window or an external rewrite'
                   WHEN 'alter-type-add-value' THEN 'add the value before the deploy; enum values cannot be removed'
                   WHEN 'set-tablespace' THEN 'physical relocation; no pure-SQL concurrent form; use a maintenance window'
                   WHEN 'set-logged' THEN 'table rewrite; plan a maintenance window'
                   WHEN 'set-unlogged' THEN 'table rewrite and crash-loss risk; not a reversible maintenance trick'
                   WHEN 'refresh-materialized-view-concurrently' THEN 'already the concurrent form; it requires a unique index'
                   WHEN 'attach-partition-default' THEN 'no single safer DDL; the default partition attach locks both relations'
                   WHEN 'truncate-restart-identity' THEN 'no single safer DDL; batched DELETE; RESTART IDENTITY also locks owned sequences'
                   WHEN 'truncate-cascade' THEN 'no single safer DDL; batched DELETE; CASCADE also locks dependent tables'
                   WHEN 'drop-table-cascade' THEN 'no single safer DDL; stop writes, check dependencies; CASCADE also drops dependent objects'
                   WHEN 'alter-type-add-value-ordered' THEN 'add the value before the deploy; enum values cannot be removed'
                   WHEN 'alter-type-add-value-if-not-exists' THEN 'add the value before the deploy; enum values cannot be removed'
                   WHEN 'reindex-verbose-table' THEN 'none: the verbose option is not proved with the concurrent form'
                   WHEN 'reindex-verbose-index' THEN 'none: the verbose option is not proved with the concurrent form'
                   WHEN 'vacuum-full-options' THEN 'no pure-SQL concurrent form; use a maintenance window or an external rewrite'
                   WHEN 'cluster-all' THEN 'no pure-SQL concurrent form; run one table at a time for per-table evidence'
                   WHEN 'drop-constraint' THEN 'no single safer DDL; stop writes, use lock_timeout; CASCADE may also lock dependent objects'
                   WHEN 'add-column-stable-default' THEN 'the catalog default is fast and does not rewrite; ACCESS EXCLUSIVE remains'
                   WHEN 'add-column-generated' THEN 'adding a stored generated, identity or serial column rewrites every row; plan a rewrite window or add a plain column and backfill'
                   WHEN 'add-column-virtual-generated' THEN 'metadata only, but it still takes ACCESS EXCLUSIVE on the table'
                   WHEN 'validate-not-null' THEN 'already a validation scan under SHARE UPDATE EXCLUSIVE; no further safer form'
                   WHEN 'repack-concurrently' THEN 'already the concurrent form; it cannot run inside a transaction and waits for old transactions'
                   ELSE 'no single safer DDL; create the trigger function first, then create the trigger under lock_timeout in a low-write window'
               END;
        RETURN;
    END IF;

    IF r.form = 'refresh-materialized-view' THEN
        PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
        rel := pg_catalog.to_regclass(r.object_name);
        PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
        IF EXISTS (SELECT 1 FROM pg_index
                    WHERE indrelid = rel
                      AND indisunique AND indisvalid
                      AND indpred IS NULL AND indexprs IS NULL) THEN
            body := 'REFRESH MATERIALIZED VIEW CONCURRENTLY ' || r.object_name;
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'concurrent refresh; longer and requires a unique index',
                   'measured'::text,
                   'prints the concurrent form; it does not run it';
            RETURN;
        ELSE
            RETURN QUERY
            SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
                   'not established'::text,
                   'no unique index on the materialized view, so the concurrent form is not available';
            RETURN;
        END IF;
    ELSIF r.form = 'detach-partition' THEN
        m := regexp_match(statement,
            '^([[:space:]]*ALTER[[:space:]]+TABLE[[:space:]]+.*[[:space:]]+DETACH[[:space:]]+PARTITION[[:space:]]+[^[:space:];]+)([[:space:]]*;)?$',
            'i');
        IF m IS NOT NULL THEN
            body := m[1] || ' CONCURRENTLY';
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'concurrent detach; waits for old transactions and cannot run inside a transaction',
                   'measured'::text,
                   'prints the concurrent form; it does not run it';
            RETURN;
        END IF;
    ELSIF r.form = 'reindex-index' THEN
        body := regexp_replace(statement,
            '^([[:space:]]*REINDEX)[[:space:]]+INDEX[[:space:]]+',
            '\1 (CONCURRENTLY) INDEX ', 'i');
        IF body ~* '^[[:space:]]*REINDEX[[:space:]]+\(CONCURRENTLY\)[[:space:]]+INDEX[[:space:]]' THEN
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'concurrent index rebuild; longer, scans the table twice and can leave an invalid index',
                   'measured'::text,
                   'prints the concurrent form; it does not run it';
            RETURN;
        END IF;
    ELSIF r.form = 'reindex' THEN
        body := regexp_replace(statement,
            '^([[:space:]]*REINDEX)[[:space:]]+TABLE[[:space:]]+',
            '\1 (CONCURRENTLY) TABLE ', 'i');
        IF body ~* '^[[:space:]]*REINDEX[[:space:]]+\(CONCURRENTLY\)[[:space:]]+TABLE[[:space:]]' THEN
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'concurrent index rebuild; longer, needs free disk, and can leave an invalid index',
                   'measured'::text,
                   'prints the concurrent form; it does not run it';
            RETURN;
        END IF;
    ELSIF r.form = 'create-index' THEN
        body := regexp_replace(statement,
            '^([[:space:]]*CREATE[[:space:]]+(UNIQUE[[:space:]]+)?INDEX[[:space:]]+)',
            '\1CONCURRENTLY ', 'i');
        IF body ~* '^[[:space:]]*CREATE[[:space:]]+(UNIQUE[[:space:]]+)?INDEX[[:space:]]+CONCURRENTLY[[:space:]]' THEN
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'concurrent build; two scans; invalid index on failure; waits for old transactions',
                   'measured'::text,
                   'prints the concurrent form; it does not run it';
            RETURN;
        END IF;
    ELSIF r.form = 'drop-index' THEN
        body := regexp_replace(statement,
            '^([[:space:]]*DROP[[:space:]]+INDEX[[:space:]]+)',
            '\1CONCURRENTLY ', 'i');
        IF body ~* '^[[:space:]]*DROP[[:space:]]+INDEX[[:space:]]+CONCURRENTLY[[:space:]]' THEN
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'concurrent drop; waits for old transactions; can fail and leave the index',
                   'measured'::text,
                   'prints the concurrent form; it does not run it';
            RETURN;
        END IF;
    ELSIF r.form IN ('add-check-valid', 'add-foreign-key-valid') THEN
        m := regexp_match(statement,
            '^[[:space:]]*ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ADD[[:space:]]+CONSTRAINT[[:space:]]+([^[:space:]]+)[[:space:]]+',
            'i');
        IF m IS NOT NULL THEN
            body := btrim(regexp_replace(statement, ';[[:space:]]*$', ''))
                    || ' NOT VALID; ALTER TABLE ' || m[1]
                    || ' VALIDATE CONSTRAINT ' || m[2];
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'validation scan; two statements; the final lock remains',
                   'measured'::text,
                   'prints a staged sequence; it does not run it';
            RETURN;
        END IF;
    ELSIF r.form IN ('add-check-not-valid', 'add-foreign-key-not-valid') THEN
        m := regexp_match(statement,
            '^[[:space:]]*ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ADD[[:space:]]+CONSTRAINT[[:space:]]+([^[:space:]]+)[[:space:]]+',
            'i');
        IF m IS NOT NULL THEN
            body := 'ALTER TABLE ' || m[1] || ' VALIDATE CONSTRAINT ' || m[2];
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'validation scan; the constraint and its lock remain',
                   'measured'::text,
                   'prints the validation statement; it does not run it';
            RETURN;
        END IF;
    ELSIF r.form = 'set-not-null' THEN
        m := regexp_match(statement,
            '^[[:space:]]*ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ALTER[[:space:]]+(?:COLUMN[[:space:]]+)?([^[:space:]]+)[[:space:]]+SET[[:space:]]+NOT[[:space:]]+NULL$',
            'i');
        IF m IS NOT NULL THEN
            body := 'ALTER TABLE ' || m[1] || ' ADD CONSTRAINT migration_guard_nn_check CHECK (' || m[2]
                    || ' IS NOT NULL) NOT VALID; ALTER TABLE ' || m[1]
                    || ' VALIDATE CONSTRAINT migration_guard_nn_check; ALTER TABLE ' || m[1]
                    || ' ALTER COLUMN ' || m[2] || ' SET NOT NULL; ALTER TABLE ' || m[1]
                    || ' DROP CONSTRAINT migration_guard_nn_check';
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'validation scan; the final SET NOT NULL keeps a strong lock',
                   'measured'::text,
                   'prints the staged sequence; it does not run it';
            RETURN;
        END IF;
    ELSIF r.form IN ('add-primary-key', 'add-unique') THEN
        m := regexp_match(statement,
            '^[[:space:]]*ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?("[^"]+"|[^[:space:]]+)[[:space:]]+ADD[[:space:]]+(?:CONSTRAINT[[:space:]]+([^[:space:]]+)[[:space:]]+)?(PRIMARY[[:space:]]+KEY|UNIQUE)[[:space:]]*\(([^)]*)\)[[:space:]]*$',
            'i');
        IF m IS NOT NULL THEN
            body := 'CREATE UNIQUE INDEX CONCURRENTLY migration_guard_'
                    || CASE WHEN m[3] ~* '^PRIMARY' THEN 'pk' ELSE 'unique' END
                    || '_idx ON ' || m[1] || ' (' || m[4] || '); ALTER TABLE ' || m[1]
                    || ' ADD CONSTRAINT '
                    || coalesce(m[2], 'migration_guard_' || CASE WHEN m[3] ~* '^PRIMARY' THEN 'pk' ELSE 'unique' END)
                    || ' ' || m[3] || ' USING INDEX migration_guard_'
                    || CASE WHEN m[3] ~* '^PRIMARY' THEN 'pk' ELSE 'unique' END || '_idx';
            RETURN QUERY
            SELECT 1, r.object_name, r.form, body,
                   'concurrent unique build; short final lock; no table rewrite',
                   'measured'::text,
                   'prints the staged sequence; it does not run it';
            RETURN;
        END IF;
    END IF;

    RETURN QUERY
    SELECT 1, r.object_name, r.form, NULL::text, 'none'::text,
           'not established'::text,
           'no proved safer sequence for this form on this PostgreSQL major';
END
$fn$;

-- What else a statement breaks. For DROP TABLE, DROP COLUMN, DROP INDEX and ALTER COLUMN TYPE,
-- migration_guard_dependents() lists the objects that depend on what the statement removes or
-- changes, read from pg_depend: views, materialized views, functions with a SQL-standard body,
-- constraints, indexes, triggers, policies, generated columns, sequences, partitions, child tables,
-- statistics objects, publications, domains and columns that store the table's row type. When it
-- finds nothing it returns one 'none found' row. Like the rest of the extension it never runs the
-- statement.
--
-- The DROP verdicts follow PostgreSQL's own rule: an object with an automatic or internal
-- dependency on something being dropped goes with it silently; an object with only a normal
-- dependency makes the DROP fail unless CASCADE is given, and CASCADE then drops it and everything
-- that depends on it. The ALTER COLUMN TYPE verdicts are per kind of dependent, each one measured by
-- test/30_dependents.sql running the statement in a rolled-back transaction on every major.
--
-- Blind spots, stated rather than guessed: a function whose body is a string (PL/pgSQL, or SQL
-- without BEGIN ATOMIC) records no dependency on the tables it reads, so it is not listed and
-- breaks only when it runs; nor are objects in other databases or the application's own queries.
CREATE FUNCTION @extschema@.migration_guard_dependents(statement text, caller_path text)
RETURNS TABLE (
    depth          integer,
    dependent_type text,
    dependent_name text,
    depends_on     text,
    effect         text,
    certainty      text,
    detail         text
)
LANGUAGE plpgsql
STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    r          record;
    rec        record;
    v          text;
    m          text[];
    rel        oid;
    rowtype    oid;
    rows_out   bigint := 0;
    n_rows     bigint;
    att        integer := 0;
    col        text;
    use_cascade boolean := false;
    is_drop    boolean;
    cur        integer := 0;
    added      integer;
    changed    boolean;
    -- One entry per object: the object as shown (class, object, column; column 0 is the whole
    -- object), the object whose pg_depend rows decide its verdict (a view's _RETURN rule, a generated
    -- column's default), its depth (0 for what the statement itself removes), whether it is shown,
    -- and its status: target, with (goes without CASCADE), blocks, cascade.
    n_cls      oid[]     := ARRAY[]::oid[];
    n_obj      oid[]     := ARRAY[]::oid[];
    n_sub      integer[] := ARRAY[]::integer[];
    n_rcls     oid[]     := ARRAY[]::oid[];
    n_robj     oid[]     := ARRAY[]::oid[];
    n_rsub     integer[] := ARRAY[]::integer[];
    n_depth    integer[] := ARRAY[]::integer[];
    n_shown    boolean[] := ARRAY[]::boolean[];
    n_status   text[]    := ARRAY[]::text[];
    i          integer;
    s          text;
BEGIN
    SELECT * INTO r FROM @extschema@.migration_guard(statement, caller_path) LIMIT 1;

    IF r.form IS NULL OR r.form = 'not recognised' THEN
        RETURN QUERY
        SELECT NULL::integer, NULL::text, r.object_name, NULL::text, 'not checked'::text,
               'not established'::text, coalesce(r.detail, 'the statement is not recognised');
        RETURN;
    END IF;

    IF r.form NOT IN ('drop-table', 'drop-table-cascade', 'drop-column', 'alter-column-type',
                      'drop-index', 'drop-index-concurrently') THEN
        RETURN QUERY
        SELECT NULL::integer, NULL::text, r.object_name, NULL::text, 'not checked'::text,
               'not established'::text,
               format('dependents are listed for DROP TABLE, DROP COLUMN, DROP INDEX and ALTER COLUMN TYPE; %s is not one of them',
                      r.form);
        RETURN;
    END IF;

    -- The same name resolution as migration_guard(), which returned the object as regclass text.
    PERFORM pg_catalog.set_config('search_path', coalesce(caller_path, ''), true);
    rel := pg_catalog.to_regclass(r.object_name);
    PERFORM pg_catalog.set_config('search_path', 'pg_catalog, pg_temp', true);
    is_drop := r.form <> 'alter-column-type';

    v := @extschema@.migration_guard_normalise(statement);
    v := regexp_replace(v, '^ALTER[[:space:]]+TABLE[[:space:]]+IF[[:space:]]+EXISTS[[:space:]]+', 'ALTER TABLE ', 'i');

    IF r.form IN ('drop-column', 'alter-column-type') THEN
        IF r.form = 'drop-column' THEN
            m := regexp_match(v,
                '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?(?:"[^"]+"|[^[:space:]]+)[[:space:]]+DROP[[:space:]]+(?:COLUMN[[:space:]]+)?(?:IF[[:space:]]+EXISTS[[:space:]]+)?([^[:space:];]+)(?:[[:space:]]+(CASCADE|RESTRICT))?$',
                'i');
            use_cascade := upper(coalesce(m[2], '')) = 'CASCADE';
        ELSE
            m := regexp_match(v,
                '^ALTER[[:space:]]+TABLE[[:space:]]+(?:ONLY[[:space:]]+)?(?:"[^"]+"|[^[:space:]]+)[[:space:]]+ALTER[[:space:]]+(?:COLUMN[[:space:]]+)?([^[:space:]]+)[[:space:]]+TYPE[[:space:]]',
                'i');
        END IF;
        col := m[1];
        IF col ~ '^".*"$' THEN
            col := replace(substr(col, 2, length(col) - 2), '""', '"');
        ELSE
            col := lower(col);
        END IF;
        SELECT a.attnum INTO att
          FROM pg_attribute a
         WHERE a.attrelid = rel AND a.attname = col AND a.attnum > 0 AND NOT a.attisdropped;
        IF att IS NULL THEN
            RETURN QUERY
            SELECT NULL::integer, NULL::text, r.object_name, NULL::text, 'not checked'::text,
                   'not established'::text,
                   format('column %s of %s was not found', col, r.object_name);
            RETURN;
        END IF;
    ELSIF r.form = 'drop-table-cascade' THEN
        use_cascade := true;
    ELSIF r.form = 'drop-index' THEN
        use_cascade := v ~* '[[:space:]]CASCADE$';
    END IF;

    -- DROP TABLE on a view, materialized view, foreign table or sequence fails before any
    -- dependency is looked at.
    IF r.form IN ('drop-table', 'drop-table-cascade')
       AND (SELECT c.relkind FROM pg_class c WHERE c.oid = rel) NOT IN ('r', 'p') THEN
        RETURN QUERY
        SELECT 1, (pg_identify_object('pg_class'::regclass, rel, 0)).type, r.object_name,
               NULL::text, 'blocks'::text, 'measured'::text,
               format('the statement fails: %s is not a table; use the DROP command for its kind', r.object_name);
        RETURN;
    END IF;

    -- An index that belongs to a constraint cannot be dropped on its own, CASCADE or not.
    IF r.form IN ('drop-index', 'drop-index-concurrently') THEN
        RETURN QUERY
        SELECT 1, (pg_identify_object(d.refclassid, d.refobjid, 0)).type,
               (pg_identify_object(d.refclassid, d.refobjid, 0)).identity,
               pg_describe_object(d.classid, d.objid, 0),
               'blocks'::text, 'measured'::text,
               'the index belongs to this constraint; DROP INDEX fails even with CASCADE; drop the constraint instead'::text
          FROM pg_depend d
         WHERE d.classid = 'pg_class'::regclass AND d.objid = rel
           AND d.refclassid = 'pg_constraint'::regclass AND d.deptype = 'i';
        GET DIAGNOSTICS n_rows = ROW_COUNT;
        rows_out := rows_out + n_rows;
    END IF;

    -- ALTER COLUMN TYPE is refused while any column of a table, partitioned table or materialized
    -- view stores this table's row type: directly, as an array, through a domain, or inside a
    -- composite type that such a column stores. pg_depend records these on the row type, not on the
    -- column, so they are looked up here.
    IF r.form = 'alter-column-type' THEN
        RETURN QUERY
        WITH RECURSIVE ty(t) AS (
            SELECT c.reltype FROM pg_class c WHERE c.oid = rel AND c.reltype <> 0
            UNION
            SELECT x.t
              FROM ty
             CROSS JOIN LATERAL (
                 SELECT y.typarray AS t FROM pg_type y WHERE y.oid = ty.t AND y.typarray <> 0
                 UNION ALL
                 SELECT y.oid FROM pg_type y WHERE y.typtype = 'd' AND y.typbasetype = ty.t
                 UNION ALL
                 SELECT c.reltype
                   FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
                  WHERE a.atttypid = ty.t AND a.attnum > 0 AND NOT a.attisdropped AND c.relkind = 'c'
             ) x
        )
        SELECT 1, 'table column'::text,
               (pg_identify_object('pg_class'::regclass, a.attrelid, a.attnum)).identity,
               'type ' || format_type(a.atttypid, a.atttypmod),
               'blocks'::text, 'measured'::text,
               'ALTER COLUMN TYPE fails: this column stores the table''s row type, and PostgreSQL refuses any column type change while it exists'::text
          FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
         WHERE a.atttypid IN (SELECT ty.t FROM ty)
           AND a.attnum > 0 AND NOT a.attisdropped AND c.relkind IN ('r', 'p', 'm')
         ORDER BY 3;
        GET DIAGNOSTICS n_rows = ROW_COUNT;
        rows_out := rows_out + n_rows;
    END IF;

    -- The targets: what the statement removes or changes. A whole relation also brings its row type,
    -- through which functions and columns of that type depend on it.
    n_cls := ARRAY['pg_class'::regclass::oid];
    n_obj := ARRAY[rel];
    n_sub := ARRAY[att];
    n_rcls := ARRAY[NULL::oid];
    n_robj := ARRAY[NULL::oid];
    n_rsub := ARRAY[NULL::integer];
    n_depth := ARRAY[0];
    n_shown := ARRAY[false];
    n_status := ARRAY['target'];
    IF att = 0 THEN
        SELECT nullif(c.reltype, 0) INTO rowtype FROM pg_class c WHERE c.oid = rel;
        IF rowtype IS NOT NULL THEN
            n_cls := n_cls || 'pg_type'::regclass::oid;
            n_obj := n_obj || rowtype;
            n_sub := n_sub || 0;
            n_rcls := n_rcls || NULL::oid;
            n_robj := n_robj || NULL::oid;
            n_rsub := n_rsub || NULL::integer;
            n_depth := n_depth || 0;
            n_shown := n_shown || false;
            n_status := n_status || 'target'::text;
            -- and its array type, through which array columns depend on it
            SELECT nullif(y.typarray, 0) INTO rowtype FROM pg_type y WHERE y.oid = rowtype;
            IF rowtype IS NOT NULL THEN
                n_cls := n_cls || 'pg_type'::regclass::oid;
                n_obj := n_obj || rowtype;
                n_sub := n_sub || 0;
                n_rcls := n_rcls || NULL::oid;
                n_robj := n_robj || NULL::oid;
                n_rsub := n_rsub || NULL::integer;
                n_depth := n_depth || 0;
                n_shown := n_shown || false;
                n_status := n_status || 'target'::text;
            END IF;
        END IF;
    END IF;

    -- Walk outwards one level at a time. ALTER COLUMN TYPE needs only the first level: what is
    -- rebuilt or refuses the change is what depends on the column itself.
    LOOP
        added := 0;
        FOR rec IN
            SELECT DISTINCT ON (mp.mc, mp.mo, mp.ms) mp.mc, mp.mo, mp.ms,
                   d.classid AS rc, d.objid AS ro, d.objsubid AS rs
              FROM pg_depend d
              JOIN unnest(n_cls, n_obj, n_sub, n_depth) AS f(c, o, s, dp)
                ON f.dp = cur AND d.refclassid = f.c AND d.refobjid = f.o
               AND (f.s = 0 OR d.refobjsubid = f.s)
              LEFT JOIN pg_rewrite rw
                ON d.classid = 'pg_rewrite'::regclass AND rw.oid = d.objid AND rw.rulename = '_RETURN'
              LEFT JOIN pg_attrdef ad
                ON d.classid = 'pg_attrdef'::regclass AND ad.oid = d.objid
              LEFT JOIN pg_attribute ga
                ON ga.attrelid = ad.adrelid AND ga.attnum = ad.adnum AND ga.attgenerated <> ''
              LEFT JOIN pg_constraint nn
                ON d.classid = 'pg_constraint'::regclass AND nn.oid = d.objid AND nn.contype = 'n'
              LEFT JOIN pg_class dc
                ON d.classid = 'pg_class'::regclass AND dc.oid = d.objid
              CROSS JOIN LATERAL (
                  SELECT CASE WHEN rw.oid IS NOT NULL OR ga.attnum IS NOT NULL
                              THEN 'pg_class'::regclass::oid ELSE d.classid END AS mc,
                         CASE WHEN rw.oid IS NOT NULL THEN rw.ev_class
                              WHEN ga.attnum IS NOT NULL THEN ad.adrelid
                              ELSE d.objid END AS mo,
                         CASE WHEN ga.attnum IS NOT NULL THEN ga.attnum::integer
                              ELSE d.objsubid END AS ms
              ) mp
             WHERE d.deptype IN ('n', 'a', 'i')
               -- a row type or array type is part of its relation or type; a domain is kept
               AND NOT (d.classid = 'pg_type'::regclass AND d.deptype = 'i')
               -- a relation's own columns (a partition key) and its TOAST table are parts of it;
               -- a column on a column of the same table (a generated column up to some majors) is kept
               AND NOT (d.classid = 'pg_class'::regclass AND d.objid = d.refobjid
                        AND (d.objsubid = 0 OR d.refobjsubid = 0))
               AND coalesce(dc.relkind, '') <> 't'
               -- a NOT NULL constraint is part of its column (PostgreSQL 18 catalogs it)
               AND nn.oid IS NULL
               AND NOT EXISTS (
                   SELECT 1 FROM unnest(n_cls, n_obj, n_sub) AS k(c, o, s)
                    WHERE k.c = mp.mc AND k.o = mp.mo AND (k.s = 0 OR k.s = mp.ms))
             ORDER BY mp.mc, mp.mo, mp.ms, d.classid, d.objid
        LOOP
            n_cls := n_cls || rec.mc;
            n_obj := n_obj || rec.mo;
            n_sub := n_sub || rec.ms;
            n_rcls := n_rcls || rec.rc;
            n_robj := n_robj || rec.ro;
            n_rsub := n_rsub || rec.rs;
            n_depth := n_depth || (cur + 1);
            n_shown := n_shown || true;
            n_status := n_status || NULL::text;
            added := added + 1;
            -- a dependent relation (a view, a partition) brings its row type too
            IF is_drop AND rec.mc = 'pg_class'::regclass AND rec.ms = 0 THEN
                SELECT nullif(c.reltype, 0) INTO rowtype FROM pg_class c WHERE c.oid = rec.mo;
                IF rowtype IS NOT NULL THEN
                    n_cls := n_cls || 'pg_type'::regclass::oid;
                    n_obj := n_obj || rowtype;
                    n_sub := n_sub || 0;
                    n_rcls := n_rcls || NULL::oid;
                    n_robj := n_robj || NULL::oid;
                    n_rsub := n_rsub || NULL::integer;
                    n_depth := n_depth || (cur + 1);
                    n_shown := n_shown || false;
                    n_status := n_status || NULL::text;
                END IF;
            END IF;
        END LOOP;
        cur := cur + 1;
        EXIT WHEN added = 0 OR NOT is_drop OR cur >= 32;
    END LOOP;

    IF is_drop THEN
        -- Decide each object against the set that goes without CASCADE (the targets and every
        -- object already decided 'with'), until nothing changes. That set only grows.
        LOOP
            changed := false;
            FOR i IN 1 .. coalesce(array_length(n_cls, 1), 0) LOOP
                CONTINUE WHEN n_status[i] IN ('target', 'with');
                IF n_rcls[i] IS NULL THEN
                    -- a row type: it goes with its relation
                    SELECT CASE WHEN bool_or(n_status[j] IN ('target', 'with')) THEN 'with' ELSE 'cascade' END
                      INTO s
                      FROM generate_series(1, array_length(n_cls, 1)) j
                     WHERE n_cls[j] = 'pg_class'::regclass AND n_sub[j] = 0
                       AND (SELECT c.reltype FROM pg_class c WHERE c.oid = n_obj[j]) = n_obj[i];
                ELSE
                    SELECT CASE
                               WHEN bool_or(d.deptype IN ('a', 'i')) THEN 'with'
                               WHEN bool_or(d.deptype = 'n') THEN 'blocks'
                               ELSE 'cascade'
                           END
                      INTO s
                      FROM pg_depend d
                      JOIN generate_series(1, array_length(n_cls, 1)) j
                        ON n_status[j] IN ('target', 'with')
                       AND d.refclassid = n_cls[j] AND d.refobjid = n_obj[j]
                       AND (n_sub[j] = 0 OR d.refobjsubid = n_sub[j])
                     WHERE d.classid = n_rcls[i] AND d.objid = n_robj[i] AND d.objsubid = n_rsub[i]
                       AND d.deptype IN ('n', 'a', 'i')
                       -- not the dependency of a view's rule on the view, or of a default on its column
                       AND NOT (d.refclassid = n_cls[i] AND d.refobjid = n_obj[i]
                                AND (n_sub[i] = 0 OR d.refobjsubid = n_sub[i]));
                    s := coalesce(s, 'cascade');
                END IF;
                IF s IS DISTINCT FROM n_status[i] THEN
                    IF s = 'with' THEN changed := true; END IF;
                    n_status[i] := s;
                END IF;
            END LOOP;
            EXIT WHEN NOT changed;
        END LOOP;
    END IF;

    RETURN QUERY
    WITH node AS (
        SELECT k.i, k.c, k.o, k.s, k.rc, k.ro, k.rs, k.dp, k.st,
               (k.rc = 'pg_attrdef'::regclass AND k.c = 'pg_class'::regclass)
                   OR (k.rc = 'pg_class'::regclass AND k.rs <> 0
                       AND EXISTS (SELECT 1 FROM pg_attribute x
                                    WHERE x.attrelid = k.ro AND x.attnum = k.rs AND x.attgenerated <> ''))
                   AS generated,
               (pg_identify_object(k.c, k.o, k.s)).type AS otype,
               (pg_identify_object(k.c, k.o, k.s)).identity AS oname,
               -- the table a part belongs to (an index, constraint, trigger, policy, rule, statistics
               -- object or default); NULL for an object of its own
               CASE k.rc
                   WHEN 'pg_class'::regclass THEN (SELECT x.indrelid FROM pg_index x WHERE x.indexrelid = k.ro)
                   WHEN 'pg_constraint'::regclass THEN (SELECT nullif(x.conrelid, 0) FROM pg_constraint x WHERE x.oid = k.ro)
                   WHEN 'pg_trigger'::regclass THEN (SELECT x.tgrelid FROM pg_trigger x WHERE x.oid = k.ro)
                   WHEN 'pg_policy'::regclass THEN (SELECT x.polrelid FROM pg_policy x WHERE x.oid = k.ro)
                   WHEN 'pg_rewrite'::regclass THEN (SELECT x.ev_class FROM pg_rewrite x WHERE x.oid = k.ro AND x.rulename <> '_RETURN')
                   WHEN 'pg_statistic_ext'::regclass THEN (SELECT x.stxrelid FROM pg_statistic_ext x WHERE x.oid = k.ro)
                   WHEN 'pg_attrdef'::regclass THEN (SELECT x.adrelid FROM pg_attrdef x WHERE x.oid = k.ro
                                                        AND k.c = 'pg_attrdef'::regclass)
               END AS part_of,
               (SELECT string_agg(DISTINCT pg_describe_object(d.refclassid, d.refobjid, d.refobjsubid), ', '
                                 ORDER BY pg_describe_object(d.refclassid, d.refobjid, d.refobjsubid))
                  FROM pg_depend d
                  JOIN unnest(n_cls, n_obj, n_sub) AS t(c, o, s)
                    ON d.refclassid = t.c AND d.refobjid = t.o AND (t.s = 0 OR d.refobjsubid = t.s)
                 WHERE d.classid = k.rc AND d.objid = k.ro AND d.objsubid = k.rs
                   AND d.deptype IN ('n', 'a', 'i')
                   AND NOT (d.refclassid = k.c AND d.refobjid = k.o AND (k.s = 0 OR d.refobjsubid = k.s))
               ) AS ref
          FROM unnest(n_cls, n_obj, n_sub, n_rcls, n_robj, n_rsub, n_depth, n_shown, n_status)
               WITH ORDINALITY AS k(c, o, s, rc, ro, rs, dp, shown, st, i)
         WHERE k.shown
    ), judged AS (
        SELECT node.*,
               CASE
                   WHEN NOT is_drop THEN
                       CASE
                           WHEN node.rc = 'pg_rewrite'::regclass THEN 'blocks'
                           WHEN node.rc = 'pg_proc'::regclass THEN 'blocks'
                           WHEN node.rc = 'pg_trigger'::regclass THEN 'blocks'
                           WHEN node.rc = 'pg_policy'::regclass THEN 'blocks'
                           WHEN node.rc = 'pg_publication_rel'::regclass THEN 'blocks'
                           WHEN node.generated THEN 'blocks'
                           WHEN node.rc = 'pg_attrdef'::regclass THEN 'rebuilt'
                           WHEN node.rc = 'pg_class'::regclass AND node.rs = 0
                                AND (SELECT x.relkind FROM pg_class x WHERE x.oid = node.ro) IN ('i', 'I') THEN 'rebuilt'
                           WHEN node.rc = 'pg_class'::regclass
                                AND (SELECT x.relkind FROM pg_class x WHERE x.oid = node.ro) = 'S' THEN 'skip'
                           WHEN node.rc = 'pg_constraint'::regclass THEN 'rebuilt'
                           WHEN node.rc = 'pg_statistic_ext'::regclass THEN 'rebuilt'
                           ELSE 'not established'
                       END
                   WHEN node.st = 'with' THEN 'dropped with it'
                   WHEN node.st = 'blocks' AND NOT use_cascade THEN 'blocks'
                   ELSE 'dropped by CASCADE'
               END AS eff
          FROM node
    )
    SELECT j.dp,
           CASE WHEN j.generated THEN 'generated column'
                WHEN j.c = 'pg_type'::regclass
                     AND (SELECT y.typtype FROM pg_type y WHERE y.oid = j.o) = 'd' THEN 'domain'
                ELSE j.otype END,
           CASE WHEN j.c = 'pg_attrdef'::regclass THEN regexp_replace(j.oname, '^for ', '')
                ELSE j.oname END,
           j.ref,
           j.eff,
           CASE WHEN j.eff = 'not established' THEN 'not established'
                WHEN j.eff = 'rebuilt' THEN 'depends'
                ELSE 'measured' END,
           CASE j.eff
               WHEN 'blocks' THEN
                   CASE WHEN is_drop
                        THEN 'the statement fails without CASCADE; with CASCADE this object is dropped too'
                        WHEN j.rc = 'pg_rewrite'::regclass
                        THEN 'ALTER COLUMN TYPE fails: the column is used by a view or rule; drop it and re-create it around the change'
                        WHEN j.rc = 'pg_proc'::regclass
                        THEN 'ALTER COLUMN TYPE fails: the column is used by a function with a SQL-standard body; drop it and re-create it around the change'
                        WHEN j.rc = 'pg_trigger'::regclass
                        THEN 'ALTER COLUMN TYPE fails: the column is used in the trigger definition; drop the trigger and re-create it around the change'
                        WHEN j.rc = 'pg_policy'::regclass
                        THEN 'ALTER COLUMN TYPE fails: the column is used in the policy definition; drop the policy and re-create it around the change'
                        WHEN j.rc = 'pg_publication_rel'::regclass
                        THEN 'ALTER COLUMN TYPE fails: the column is used by the publication''s row filter or column list'
                        ELSE 'ALTER COLUMN TYPE fails: the column is used by a generated column; drop that column first'
                   END
               WHEN 'dropped with it' THEN 'dropped silently by the statement, without CASCADE'
               WHEN 'dropped by CASCADE' THEN
                   CASE WHEN use_cascade THEN 'CASCADE drops this object too'
                        ELSE 'dropped only if CASCADE is added' END
               WHEN 'rebuilt' THEN
                   CASE WHEN j.rc = 'pg_constraint'::regclass
                             AND (SELECT x.contype FROM pg_constraint x WHERE x.oid = j.ro) = 'f'
                        THEN 're-created by the ALTER; the foreign key''s two columns must stay compatible types, or the ALTER fails'
                        ELSE 're-created by the ALTER under its ACCESS EXCLUSIVE lock; a type change that needs no table rewrite can keep it as it is'
                   END
               ELSE 'this kind of dependent is not measured for ALTER COLUMN TYPE'
           END
      FROM judged j
     WHERE j.eff <> 'skip'
       -- DROP TABLE: a table's own indexes, constraints, triggers and policies go with it and are not
       -- news; its sequences, partitions and anything outside the table are listed.
       AND NOT (r.form IN ('drop-table', 'drop-table-cascade')
                AND j.eff = 'dropped with it' AND coalesce(j.part_of = rel, false))
       -- DROP COLUMN: the column's own default is part of the column
       AND NOT (r.form = 'drop-column' AND j.c = 'pg_attrdef'::regclass
                AND EXISTS (SELECT 1 FROM pg_attrdef x
                             WHERE x.oid = j.o AND x.adrelid = rel AND x.adnum = att))
       -- the triggers that implement a foreign key, and the index behind a constraint, are shown
       -- as that constraint
       AND NOT (j.c = 'pg_trigger'::regclass
                AND EXISTS (SELECT 1 FROM pg_trigger x WHERE x.oid = j.o AND x.tgisinternal))
       AND NOT (j.c = 'pg_class'::regclass
                AND EXISTS (SELECT 1 FROM pg_depend x
                             WHERE x.classid = 'pg_class'::regclass AND x.objid = j.o
                               AND x.refclassid = 'pg_constraint'::regclass AND x.deptype = 'i'))
     ORDER BY j.dp,
              CASE j.eff WHEN 'blocks' THEN 0 WHEN 'not established' THEN 1 WHEN 'rebuilt' THEN 2
                         WHEN 'dropped with it' THEN 3 ELSE 4 END,
              2, 3;
    GET DIAGNOSTICS n_rows = ROW_COUNT;
    rows_out := rows_out + n_rows;

    -- Checked, and nothing found: say so, rather than return no rows.
    IF rows_out = 0 THEN
        RETURN QUERY
        SELECT NULL::integer, NULL::text, r.object_name, NULL::text, 'none found'::text,
               'measured'::text,
               'nothing recorded in pg_depend depends on what this statement removes or changes; a function whose body is a string records no dependency and is not visible'::text;
    END IF;
END
$fn$;

-- The readers as called: each takes the caller's search_path and passes it to the two-argument
-- reader above, which resolves the statement's relation and type names with it, as the statement
-- itself would be resolved, and runs everything else under pg_catalog, pg_temp. These have no SET
-- clause, so current_setting() sees the caller's path, and a SQL-standard body, so every name in
-- them was resolved when the extension was created and nothing is looked up when they run.
CREATE FUNCTION @extschema@.migration_guard(statement text)
RETURNS TABLE (
    action_no         integer,
    object_name       text,
    form              text,
    lock_mode         text,
    blocks_reads      boolean,
    blocks_writes     boolean,
    rewrites          text,
    scans             text,
    size_estimate     text,
    blocking_sessions integer[],
    blocker_count     integer,
    would_wait        boolean,
    certainty         text,
    detail            text
)
LANGUAGE sql
STABLE
BEGIN ATOMIC
    SELECT * FROM @extschema@.migration_guard(statement, pg_catalog.current_setting('search_path'));
END;

CREATE FUNCTION @extschema@.migration_guard_text(statement text)
RETURNS text
LANGUAGE sql
STABLE
BEGIN ATOMIC
    SELECT @extschema@.migration_guard_text(statement, pg_catalog.current_setting('search_path'));
END;

CREATE FUNCTION @extschema@.migration_guard_conflicts(statement text)
RETURNS TABLE (
    action_no        integer,
    object_name      text,
    form             text,
    requested_lock   text,
    pid              integer,
    role             text,
    lock_mode        text,
    granted          boolean,
    state            text,
    xact_age         interval,
    state_age        interval,
    application_name text,
    query            text,
    root_pid         integer,
    root_depth       integer,
    root_longest_wait interval,
    root_application text,
    root_hold        text,
    sibling_state    text,
    sibling_detail   text,
    certainty        text,
    detail           text
)
LANGUAGE sql
STABLE
BEGIN ATOMIC
    SELECT * FROM @extschema@.migration_guard_conflicts(statement, pg_catalog.current_setting('search_path'));
END;

CREATE FUNCTION @extschema@.migration_guard_advice(statement text)
RETURNS TABLE (
    action_no         integer,
    object_name       text,
    form              text,
    lock_mode         text,
    queue_effect      text,
    standby_effect    text,
    standby_evidence  text,
    certainty         text,
    detail            text
)
LANGUAGE sql
STABLE
BEGIN ATOMIC
    SELECT * FROM @extschema@.migration_guard_advice(statement, pg_catalog.current_setting('search_path'));
END;

CREATE FUNCTION @extschema@.migration_guard_command(statement text)
RETURNS TABLE (
    action_no   integer,
    object_name text,
    form        text,
    command     text,
    cost        text,
    certainty   text,
    detail      text
)
LANGUAGE sql
STABLE
BEGIN ATOMIC
    SELECT * FROM @extschema@.migration_guard_command(statement, pg_catalog.current_setting('search_path'));
END;

CREATE FUNCTION @extschema@.migration_guard_script(script text)
RETURNS TABLE (
    statement_no         integer,
    form                 text,
    object_name          text,
    lock_mode            text,
    blocks_reads         boolean,
    blocks_writes        boolean,
    rewrites             text,
    scans                text,
    would_wait           boolean,
    blocker_count        integer,
    dangerous            boolean,
    lock_held_until_commit text,
    certainty            text,
    detail               text
)
LANGUAGE sql
STABLE
BEGIN ATOMIC
    SELECT * FROM @extschema@.migration_guard_script(script, pg_catalog.current_setting('search_path'));
END;

CREATE FUNCTION @extschema@.migration_guard_script_text(script text)
RETURNS text
LANGUAGE sql
STABLE
BEGIN ATOMIC
    SELECT @extschema@.migration_guard_script_text(script, pg_catalog.current_setting('search_path'));
END;

CREATE FUNCTION @extschema@.migration_guard_dependents(statement text)
RETURNS TABLE (
    depth          integer,
    dependent_type text,
    dependent_name text,
    depends_on     text,
    effect         text,
    certainty      text,
    detail         text
)
LANGUAGE sql
STABLE
BEGIN ATOMIC
    SELECT * FROM @extschema@.migration_guard_dependents(statement, pg_catalog.current_setting('search_path'));
END;

REVOKE ALL ON FUNCTION @extschema@.migration_guard_lock_name(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_lock_conflicts(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_lock_strength(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_lock_tree_roots() FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_queue_effect(text, boolean, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_conflicts(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_advice(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_normalise(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_split(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_script(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_script_text(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_blockers(oid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_blockers2(oid, text, oid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_blockers_type(oid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_text(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_command(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_dependents(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_text(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_conflicts(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_advice(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_command(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_script(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_script_text(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.migration_guard_dependents(text, text) FROM PUBLIC;
