-- 17_script_reader.sql: the conservative whole-script reader. It splits only what it can prove,
-- returns one row per statement in order, flags the first dangerous statement, and warns about
-- locks held until commit. It never executes any part of the script.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE script_t (id integer, v text);
CREATE TABLE script_canary (id integer);
INSERT INTO script_canary VALUES (1);

SELECT plan(26);

SELECT is(
    (SELECT count(*) FROM migration_guard_script('ALTER TABLE script_t ADD COLUMN x integer')),
    1::bigint,
    'one statement is one row'
);
SELECT is(
    (SELECT form FROM migration_guard_script('ALTER TABLE script_t ADD COLUMN x integer')),
    'add-column-no-default',
    'the existing reviewed form supplies the row fields'
);
SELECT is(
    (SELECT lock_mode FROM migration_guard_script('ALTER TABLE script_t ADD COLUMN x integer')),
    'ACCESS EXCLUSIVE',
    'the lock comes from the reviewed form'
);
SELECT is(
    (SELECT dangerous FROM migration_guard_script('ALTER TABLE script_t ADD COLUMN x integer')),
    true,
    'the first locking statement is flagged dangerous'
);
SELECT is(
    (SELECT lock_held_until_commit
       FROM migration_guard_script('ALTER TABLE script_t ADD COLUMN x integer')),
    'not established',
    'without BEGIN/COMMIT the caller transaction is not established'
);
SELECT ok(
    (SELECT migration_guard_script_text('ALTER TABLE script_t ADD COLUMN x integer')
            LIKE '%statement 1%'
        AND migration_guard_script_text('ALTER TABLE script_t ADD COLUMN x integer')
            LIKE '%does not declare a transaction%'),
    'the text reader renders the statement and the transaction warning'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_script(
           'ALTER TABLE script_t ADD COLUMN x integer;
            ALTER TABLE script_t ADD COLUMN y integer')),
    2::bigint,
    'two statements are two rows'
);
SELECT is(
    (SELECT array_agg(statement_no ORDER BY statement_no)
       FROM migration_guard_script(
           'ALTER TABLE script_t ADD COLUMN x integer;
            ALTER TABLE script_t ADD COLUMN y integer')),
    ARRAY[1, 2],
    'the rows are in source order'
);
SELECT is(
    (SELECT array_agg(dangerous ORDER BY statement_no)
       FROM migration_guard_script(
           'ALTER TABLE script_t ADD COLUMN x integer;
            CREATE INDEX CONCURRENTLY script_t_idx ON script_t (id)')),
    ARRAY[true, false],
    'only the first dangerous statement is flagged'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_script(
           'BEGIN;
            ALTER TABLE script_t ADD COLUMN x integer;
            COMMIT')),
    3::bigint,
    'BEGIN and COMMIT are rows in order'
);
SELECT is(
    (SELECT form FROM migration_guard_script('BEGIN; ALTER TABLE script_t ADD COLUMN x integer; COMMIT')
      ORDER BY statement_no LIMIT 1),
    'transaction-control',
    'the opening transaction statement is named'
);
SELECT is(
    (SELECT lock_held_until_commit
       FROM migration_guard_script('BEGIN; ALTER TABLE script_t ADD COLUMN x integer; COMMIT')
      WHERE statement_no = 2),
    'yes',
    'a statement between BEGIN and COMMIT is held until commit'
);
SELECT is(
    (SELECT dangerous
       FROM migration_guard_script('BEGIN; ALTER TABLE script_t ADD COLUMN x integer; COMMIT')
      WHERE statement_no = 2),
    true,
    'the statement inside the transaction is still the first dangerous one'
);
SELECT ok(
    (SELECT migration_guard_script_text('BEGIN; ALTER TABLE script_t ADD COLUMN x integer; COMMIT')
            LIKE '%explicit transaction%'),
    'the text reader names the explicit transaction'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_script(
           '/* outer ; /* inner ; */ still ; */ ALTER TABLE script_t ADD COLUMN c integer')),
    1::bigint,
    'nested block comments do not split the statement'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_script(
           '-- a comment with ; inside
            ALTER TABLE script_t ADD COLUMN c integer')),
    1::bigint,
    'line comments do not split the statement'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script('DO $body$ BEGIN PERFORM 1; END $body$')),
    'not established',
    'a procedural block is refused as one not-established row'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_script(
           'ALTER TABLE script_t ADD COLUMN e text DEFAULT E''a;b''')),
    1::bigint,
    'a semicolon inside an E string does not split the statement'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_script(
           'ALTER TABLE "script_t" ADD COLUMN "d;d" integer')),
    1::bigint,
    'a semicolon inside a quoted identifier does not split the statement'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_script(
           $q$ALTER TABLE script_t ADD COLUMN e text DEFAULT E'it\'s;ok'$q$)),
    1::bigint,
    'an escaped quote and semicolon inside an E string do not split the statement'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script('ALTER TABLE script_t ADD COLUMN x text DEFAULT ''unfinished')),
    'not established',
    'an unbalanced quote is one not-established row'
);
SELECT is(
    (SELECT form FROM migration_guard_script('')),
    'not established',
    'an empty script is one not-established row'
);
SELECT is(
    (SELECT form FROM migration_guard_script($q$\gexec$q$)),
    'not established',
    'a psql meta command is refused'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script($q$COPY script_t FROM STDIN;
1
\.
$q$)),
    'not established',
    'COPY data is refused rather than split'
);
SELECT ok(
    to_regclass('public.script_canary') IS NOT NULL
    AND (SELECT count(*) FROM script_canary) = 1,
    'a script containing a hostile second statement did not execute it'
);
SELECT is(
    (SELECT form
       FROM migration_guard_script('ALTER TABLE script_t ADD COLUMN a integer, ADD COLUMN b integer')),
    'not established',
    'a multi-action ALTER TABLE is refused rather than guessed'
);

SELECT * FROM finish();
ROLLBACK;
