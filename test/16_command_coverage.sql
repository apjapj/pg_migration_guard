-- 16_command_coverage.sql: every safer form with a proved command prints one; every form that
-- deliberately has no safer form says so. The test runs on every major.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE migration_guard_cmd_contract (id integer, pid integer, val integer);
CREATE INDEX migration_guard_cmd_contract_id_idx ON migration_guard_cmd_contract (id);

SELECT plan(13);

SELECT ok((SELECT command LIKE 'CREATE INDEX CONCURRENTLY%'
             FROM migration_guard_command('CREATE INDEX c ON migration_guard_cmd_contract (id)')),
          'CREATE INDEX has a proved concurrent command');
SELECT ok((SELECT command LIKE 'DROP INDEX CONCURRENTLY%'
             FROM migration_guard_command('DROP INDEX migration_guard_cmd_contract_id_idx')),
          'DROP INDEX has a proved concurrent command');
SELECT ok((SELECT command LIKE '%NOT VALID%VALIDATE CONSTRAINT%'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ADD CONSTRAINT c CHECK (val > 0)')),
          'ADD CHECK has a proved staged command');
SELECT ok((SELECT command LIKE 'ALTER TABLE migration_guard_cmd_contract VALIDATE CONSTRAINT c'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ADD CONSTRAINT c CHECK (val > 0) NOT VALID')),
          'ADD CHECK NOT VALID has a proved validation command');
SELECT ok((SELECT command LIKE '%NOT VALID%VALIDATE CONSTRAINT%'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ADD CONSTRAINT f FOREIGN KEY (pid) REFERENCES migration_guard_cmd_contract (id)')),
          'ADD FOREIGN KEY has a proved staged command');
SELECT ok((SELECT command LIKE 'ALTER TABLE migration_guard_cmd_contract VALIDATE CONSTRAINT f'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ADD CONSTRAINT f FOREIGN KEY (pid) REFERENCES migration_guard_cmd_contract (id) NOT VALID')),
          'ADD FOREIGN KEY NOT VALID has a proved validation command');
SELECT ok((SELECT command LIKE '%migration_guard_nn_check%'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ALTER COLUMN id SET NOT NULL')),
          'SET NOT NULL has a proved staged command');
SELECT ok((SELECT command LIKE 'CREATE UNIQUE INDEX CONCURRENTLY%'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ADD CONSTRAINT p PRIMARY KEY (id)')),
          'ADD PRIMARY KEY has a proved concurrent command');
SELECT ok((SELECT command LIKE 'CREATE UNIQUE INDEX CONCURRENTLY%'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ADD CONSTRAINT u UNIQUE (id)')),
          'ADD UNIQUE has a proved concurrent command');
SELECT ok((SELECT command IS NULL AND certainty = 'measured'
             FROM migration_guard_command('CREATE INDEX CONCURRENTLY c ON migration_guard_cmd_contract (id)')),
          'a form with no safer form says no command and stays measured');
SELECT ok((SELECT command IS NULL AND certainty = 'not established'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ADD COLUMN x float8 DEFAULT random()')),
          'a volatile ADD COLUMN is not established');
SELECT ok((SELECT command IS NULL AND certainty = 'not established'
             FROM migration_guard_command('ALTER TABLE migration_guard_cmd_contract ALTER COLUMN id TYPE bigint')),
          'ALTER COLUMN TYPE is not established');
SELECT ok((SELECT command IS NULL AND certainty = 'not established'
             FROM migration_guard_command('SELECT 1')),
          'an unrecognised statement has no command');

SELECT * FROM finish();
ROLLBACK;
