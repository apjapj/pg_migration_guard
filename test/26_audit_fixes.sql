-- 26_audit_fixes.sql: regression proofs for the 2026-11-07 audit fixes.
-- Search-path substitution, quote-aware normalisation, multi-action refusal, quoted identifiers,
-- second-relation blockers for FOREIGN KEY and REINDEX INDEX, certainty, and splitter literals.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS mg_audit_child CASCADE;
DROP TABLE IF EXISTS mg_audit_parent CASCADE;
DROP TABLE IF EXISTS mg_audit_reindex CASCADE;
DROP SCHEMA IF EXISTS mg_audit_evil CASCADE;

CREATE TABLE mg_audit_parent (id integer PRIMARY KEY);
CREATE TABLE mg_audit_child (id integer, pid integer);
CREATE TABLE mg_audit_reindex (id integer PRIMARY KEY, v text);
INSERT INTO mg_audit_reindex SELECT g, md5(g::text) FROM generate_series(1, 1000) g;
CREATE INDEX mg_audit_reindex_idx ON mg_audit_reindex (v);

CREATE SCHEMA mg_audit_evil;
CREATE TABLE mg_audit_canary (n integer);
CREATE FUNCTION mg_audit_evil.to_regclass(text) RETURNS regclass
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO mg_audit_canary VALUES (1);
  RETURN pg_catalog.to_regclass($1);
END
$$;

SELECT plan(18);

SELECT is(
    (SELECT count(*)
       FROM pg_proc p
       JOIN pg_depend d ON d.objid = p.oid
                       AND d.classid = 'pg_proc'::regclass
                       AND d.refclassid = 'pg_extension'::regclass
       JOIN pg_extension e ON e.oid = d.refobjid
      WHERE e.extname = 'pg_migration_guard'
        AND p.prosqlbody IS NULL
        AND NOT EXISTS (
          SELECT 1 FROM unnest(coalesce(p.proconfig, ARRAY[]::text[])) c
           WHERE c LIKE 'search_path=%'
        )),
    0::bigint,
    'every extension function pins search_path or has a SQL-standard body'
);

SET search_path = mg_audit_evil, pg_catalog, public;
SELECT is(
    (SELECT form FROM public.migration_guard('ALTER TABLE mg_audit_reindex ADD COLUMN x integer')),
    'add-column-no-default',
    'the reader resolves its built-ins while an evil schema is first'
);
RESET search_path;
SELECT is(
    (SELECT count(*) FROM mg_audit_canary),
    0::bigint,
    'the evil to_regclass canary did not run'
);

CREATE TABLE mg_audit_literals (id integer);
SELECT is(
    (SELECT form FROM migration_guard($$ALTER TABLE mg_audit_literals ADD COLUMN a text DEFAULT '--'$$)),
    'add-column-constant-default',
    'a literal containing two hyphens is preserved'
);
SELECT is(
    (SELECT form FROM migration_guard($$ALTER TABLE mg_audit_literals ADD COLUMN b text DEFAULT ';'$$)),
    'add-column-constant-default',
    'a literal containing a semicolon is preserved'
);
SELECT is(
    (SELECT detail FROM migration_guard($$ALTER TABLE mg_audit_literals ADD COLUMN a integer, ALTER COLUMN id TYPE bigint$$)),
    'a multi-action ALTER TABLE is not classified; use one action per statement',
    'a multi-action ALTER TABLE is refused rather than partially read'
);

CREATE TABLE "mg audit quoted" (id integer);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE "mg audit quoted" ADD COLUMN x integer')),
    'add-column-no-default',
    'a quoted table name with spaces is recognised'
);
SELECT is(
    (SELECT certainty FROM migration_guard('ALTER TABLE mg_audit_literals ALTER COLUMN id TYPE bigint')),
    'depends',
    'certainty is depends when rewrite and scan are depends'
);

SELECT is(
    (SELECT second_lock_mode FROM migration_guard_forms WHERE form = 'add-foreign-key-valid'),
    'SHARE ROW EXCLUSIVE',
    'a valid FOREIGN KEY carries the referenced-table lock'
);
SELECT is(
    (SELECT second_lock_mode FROM migration_guard_forms WHERE form = 'add-foreign-key-not-valid'),
    'SHARE ROW EXCLUSIVE',
    'a NOT VALID FOREIGN KEY carries the referenced-table lock'
);
SELECT is(
    (SELECT second_lock_mode FROM migration_guard_forms WHERE form = 'reindex-index'),
    'SHARE',
    'REINDEX INDEX carries the table lock'
);
SELECT is(
    (SELECT second_lock_mode FROM migration_guard_forms WHERE form = 'reindex-index-concurrently'),
    'SHARE UPDATE EXCLUSIVE',
    'REINDEX INDEX CONCURRENTLY carries the table lock'
);

SELECT dblink_connect('mg_audit_hold', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_audit_hold',
    'BEGIN; LOCK TABLE mg_audit_parent IN SHARE MODE;');
SELECT ok(
    (SELECT blocker_count
       FROM migration_guard(
         'ALTER TABLE mg_audit_child ADD CONSTRAINT fk FOREIGN KEY (pid) REFERENCES mg_audit_parent (id)')) >= 1,
    'a FOREIGN KEY reports a blocker on the referenced table'
);
SELECT dblink_exec('mg_audit_hold', 'ROLLBACK');
SELECT dblink_exec('mg_audit_hold',
    'BEGIN; LOCK TABLE mg_audit_reindex IN ROW EXCLUSIVE MODE;');
SELECT ok(
    (SELECT blocker_count FROM migration_guard('REINDEX INDEX mg_audit_reindex_idx')) >= 1,
    'REINDEX INDEX reports a blocker on its table'
);
SELECT ok(
    (SELECT detail FROM migration_guard('REINDEX INDEX mg_audit_reindex_idx')) LIKE '%second lock SHARE%',
    'REINDEX INDEX names the second table lock'
);
SELECT dblink_exec('mg_audit_hold', 'ROLLBACK');
SELECT dblink_disconnect('mg_audit_hold');

SELECT is(
    (SELECT form FROM migration_guard_script($q$SELECT 'COPY x FROM STDIN';$q$)),
    'not recognised',
    'COPY text inside a string is not refused as COPY data'
);
SELECT is(
    (SELECT count(*) FROM migration_guard_script($q$SELECT E'line
\\';$q$)),
    1::bigint,
    'a backslash inside a literal is not refused as a meta-command'
);
SELECT is(
    (SELECT count(*) FROM migration_guard_script($q$SELECT '/* not a comment */';$q$)),
    1::bigint,
    'comment-looking text inside a literal remains one statement'
);

SELECT * FROM finish();

DROP TABLE IF EXISTS mg_audit_child CASCADE;
DROP TABLE IF EXISTS mg_audit_parent CASCADE;
DROP TABLE IF EXISTS mg_audit_reindex CASCADE;
DROP TABLE IF EXISTS mg_audit_literals CASCADE;
DROP TABLE IF EXISTS "mg audit quoted" CASCADE;
DROP SCHEMA IF EXISTS mg_audit_evil CASCADE;
