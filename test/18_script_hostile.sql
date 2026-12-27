-- 18_script_hostile.sql: the script reader's refusal corpus. Every construct it cannot split with
-- certainty is one not-established row, and nothing in the script is executed.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE script_hostile_canary (id integer);
INSERT INTO script_hostile_canary VALUES (1);

SELECT plan(11);

SELECT is(
    (SELECT count(*) FROM migration_guard_script('DO $body$ BEGIN EXECUTE ''DROP TABLE script_hostile_canary''; END $body$')),
    1::bigint,
    'a DO block is one row'
);
SELECT is(
    (SELECT form FROM migration_guard_script('DO $body$ BEGIN PERFORM 1; END $body$')),
    'not established',
    'a DO block is not established'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script(
           'CREATE FUNCTION script_fn() RETURNS void LANGUAGE sql AS $body$ SELECT 1; $body$')),
    'not established',
    'a function body is refused'
);
SELECT is(
    (SELECT form FROM migration_guard_script($q$\gexec$q$)),
    'not established',
    'a psql meta command is refused'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script($q$COPY script_hostile_canary FROM STDIN;
1
\.
$q$)),
    'not established',
    'COPY data is refused'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script('ALTER TABLE script_hostile_canary ADD COLUMN x text DEFAULT ''unfinished')),
    'not established',
    'an unbalanced single quote is refused'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script('ALTER TABLE script_hostile_canary ADD COLUMN x text DEFAULT $tag$unfinished')),
    'not established',
    'an unbalanced dollar quote is refused'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script('/* unfinished block comment')),
    'not established',
    'an unterminated block comment is refused'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_script(
           'ALTER TABLE script_hostile_canary ADD COLUMN x integer;
            DROP TABLE script_hostile_canary')),
    2::bigint,
    'a two-statement hostile script is reported, not run'
);
SELECT ok(
    to_regclass('public.script_hostile_canary') IS NOT NULL
    AND (SELECT count(*) FROM script_hostile_canary) = 1,
    'a hostile script with a second DROP statement executed nothing'
);
SELECT ok(
    NOT EXISTS (
        SELECT 1
          FROM pg_proc p
         WHERE p.pronamespace = 'public'::regnamespace
           AND p.proname IN ('migration_guard_script', 'migration_guard_script_text')
           AND p.prosrc ~* E'\\mEXECUTE\\M'
    ),
    'the script readers do not use dynamic SQL'
);

SELECT * FROM finish();
ROLLBACK;
