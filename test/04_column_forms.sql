-- 04_column_forms.sql: the Stage 2c column classifier returns the reviewed rows and does not execute
-- the statement. The test rolls back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE migration_guard_col (id integer, v text);

SELECT plan(13);

SELECT is((SELECT form FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x integer')),
          'add-column-no-default', 'ADD COLUMN without a default is recognised');
SELECT is((SELECT lock_mode FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x integer')),
          'ACCESS EXCLUSIVE', 'ADD COLUMN takes ACCESS EXCLUSIVE');
SELECT is((SELECT form FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x integer DEFAULT 0')),
          'add-column-constant-default', 'ADD COLUMN with a constant default is recognised');
SELECT is((SELECT rewrites FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x integer DEFAULT 0')),
          'no', 'a constant default does not rewrite');
SELECT is((SELECT form FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x float8 DEFAULT random()')),
          'add-column-volatile-default', 'ADD COLUMN with a volatile default is recognised');
SELECT is((SELECT rewrites FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x float8 DEFAULT random()')),
          'yes', 'a volatile default rewrites');
SELECT is((SELECT form FROM migration_guard('ALTER TABLE migration_guard_col ALTER COLUMN id TYPE bigint')),
          'alter-column-type', 'ALTER COLUMN TYPE is recognised');
SELECT is((SELECT rewrites FROM migration_guard('ALTER TABLE migration_guard_col ALTER COLUMN id TYPE bigint')),
          'depends', 'ALTER COLUMN TYPE rewrite is not guessed');
SELECT is((SELECT form FROM migration_guard('ALTER TABLE migration_guard_col ALTER COLUMN id SET NOT NULL')),
          'set-not-null', 'SET NOT NULL is recognised');
SELECT is((SELECT scans FROM migration_guard('ALTER TABLE migration_guard_col ALTER COLUMN id SET NOT NULL')),
          'yes', 'SET NOT NULL scans');
SELECT is((SELECT form FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x integer DEFAULT lower(''X'')')),
          'not recognised', 'an unclassified default is not guessed');
SELECT is((SELECT detail FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x integer; DROP TABLE migration_guard_col')),
          'multiple statements are not parsed', 'a stacked statement is not recognised');
SELECT is((SELECT blocker_count FROM migration_guard('ALTER TABLE migration_guard_col ADD COLUMN x integer')),
          0, 'no blockers means no wait');

SELECT * FROM finish();
ROLLBACK;
