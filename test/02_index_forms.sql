-- 02_index_forms.sql: the Stage 2b index classifier returns the reviewed rows and does not execute
-- the statement. The test rolls back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE migration_guard_idx (id integer, v text);
CREATE INDEX migration_guard_idx_id ON migration_guard_idx (id);

SELECT plan(14);

SELECT is((SELECT form FROM migration_guard('CREATE INDEX idx ON migration_guard_idx (id)')),
          'create-index', 'CREATE INDEX is recognised');
SELECT is((SELECT lock_mode FROM migration_guard('CREATE INDEX idx ON migration_guard_idx (id)')),
          'SHARE', 'CREATE INDEX takes SHARE');
SELECT is((SELECT blocks_writes FROM migration_guard('CREATE INDEX idx ON migration_guard_idx (id)')),
          true, 'CREATE INDEX blocks writes');
SELECT is((SELECT blocks_reads FROM migration_guard('CREATE INDEX idx ON migration_guard_idx (id)')),
          false, 'CREATE INDEX allows reads');
SELECT is((SELECT form FROM migration_guard('CREATE INDEX CONCURRENTLY idx ON migration_guard_idx (id)')),
          'create-index-concurrently', 'CREATE INDEX CONCURRENTLY is recognised');
SELECT is((SELECT lock_mode FROM migration_guard('CREATE INDEX CONCURRENTLY idx ON migration_guard_idx (id)')),
          'SHARE UPDATE EXCLUSIVE', 'CREATE INDEX CONCURRENTLY takes SHARE UPDATE EXCLUSIVE');
SELECT is((SELECT form FROM migration_guard('CREATE UNIQUE INDEX idx2 ON migration_guard_idx (id)')),
          'create-index', 'CREATE UNIQUE INDEX uses the CREATE INDEX form');
SELECT is((SELECT form FROM migration_guard('DROP INDEX migration_guard_idx_id')),
          'drop-index', 'DROP INDEX is recognised');
SELECT is((SELECT lock_mode FROM migration_guard('DROP INDEX migration_guard_idx_id')),
          'ACCESS EXCLUSIVE', 'DROP INDEX takes ACCESS EXCLUSIVE');
SELECT is((SELECT form FROM migration_guard('DROP INDEX CONCURRENTLY migration_guard_idx_id')),
          'drop-index-concurrently', 'DROP INDEX CONCURRENTLY is recognised');
SELECT is((SELECT lock_mode FROM migration_guard('DROP INDEX CONCURRENTLY migration_guard_idx_id')),
          'SHARE UPDATE EXCLUSIVE', 'DROP INDEX CONCURRENTLY takes SHARE UPDATE EXCLUSIVE');
SELECT is((SELECT form FROM migration_guard('CREATE /* comment */ INDEX idx3 ON migration_guard_idx (id)')),
          'create-index', 'comments are normalised');
SELECT is((SELECT blocker_count FROM migration_guard('CREATE INDEX idx ON migration_guard_idx (id)')),
          0, 'no blockers means no wait');
SELECT is((SELECT detail FROM migration_guard('CREATE INDEX idx ON migration_guard_idx (id); DROP TABLE migration_guard_idx')),
          'multiple statements are not parsed', 'a stacked statement is not recognised');

SELECT * FROM finish();
ROLLBACK;
