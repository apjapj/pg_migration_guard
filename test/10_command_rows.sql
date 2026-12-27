-- 10_command_rows.sql: exact command rows, refusals, no-execution canary and the safer/none split.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE migration_guard_command_table (id integer, pid integer, val integer);
CREATE INDEX migration_guard_command_idx ON migration_guard_command_table (id);
CREATE TABLE migration_guard_command_canary (id integer);
INSERT INTO migration_guard_command_canary VALUES (1);

SELECT plan(24);

SELECT ok(
    (SELECT command LIKE 'CREATE INDEX CONCURRENTLY%'
       FROM migration_guard_command('CREATE INDEX c ON migration_guard_command_table (id)')),
    'CREATE INDEX prints a concurrent command'
);
SELECT ok(
    (SELECT command LIKE 'DROP INDEX CONCURRENTLY%'
       FROM migration_guard_command('DROP INDEX migration_guard_command_idx')),
    'DROP INDEX prints a concurrent command'
);
SELECT ok(
    (SELECT command LIKE '%NOT VALID%VALIDATE CONSTRAINT%'
       FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT c CHECK (val > 0)')),
    'ADD CHECK prints a staged NOT VALID then VALIDATE command'
);
SELECT ok(
    (SELECT command LIKE 'ALTER TABLE migration_guard_command_table VALIDATE CONSTRAINT c'
       FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT c CHECK (val > 0) NOT VALID')),
    'ADD CHECK NOT VALID prints the validation command'
);
SELECT ok(
    (SELECT command LIKE '%NOT VALID%VALIDATE CONSTRAINT%'
       FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT f FOREIGN KEY (pid) REFERENCES migration_guard_command_table (id)')),
    'ADD FOREIGN KEY prints a staged NOT VALID then VALIDATE command'
);
SELECT ok(
    (SELECT command LIKE 'ALTER TABLE migration_guard_command_table VALIDATE CONSTRAINT f'
       FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT f FOREIGN KEY (pid) REFERENCES migration_guard_command_table (id) NOT VALID')),
    'ADD FOREIGN KEY NOT VALID prints the validation command'
);
SELECT ok(
    (SELECT command LIKE 'CREATE UNIQUE INDEX CONCURRENTLY%'
       FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT p PRIMARY KEY (id)')),
    'ADD PRIMARY KEY prints a concurrent index then USING INDEX'
);
SELECT ok(
    (SELECT command LIKE 'CREATE UNIQUE INDEX CONCURRENTLY%'
       FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT u UNIQUE (id)')),
    'ADD UNIQUE prints a concurrent index then USING INDEX'
);
SELECT ok(
    (SELECT command LIKE '%migration_guard_nn_check%'
       FROM migration_guard_command('ALTER TABLE migration_guard_command_table ALTER COLUMN id SET NOT NULL')),
    'SET NOT NULL prints the staged check and validate sequence'
);
SELECT is(
    (SELECT command FROM migration_guard_command('CREATE INDEX CONCURRENTLY c ON migration_guard_command_table (id)')),
    NULL::text,
    'a form with no safer form has no command'
);
SELECT is(
    (SELECT certainty FROM migration_guard_command('CREATE INDEX CONCURRENTLY c ON migration_guard_command_table (id)')),
    'measured',
    'the no-safer row is measured'
);
SELECT is((SELECT command FROM migration_guard_command('DROP INDEX CONCURRENTLY migration_guard_command_idx')), NULL::text, 'DROP INDEX CONCURRENTLY has no command');
SELECT is((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD COLUMN x integer')), NULL::text, 'ADD COLUMN without default has no command');
SELECT is((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD COLUMN x integer DEFAULT 0')), NULL::text, 'ADD COLUMN with constant default has no command');
SELECT is((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_table VALIDATE CONSTRAINT missing')), NULL::text, 'an absent validation target has no command');
SELECT is((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_table VALIDATE CONSTRAINT command_check')), NULL::text, 'a CHECK validation target without a constraint is refused');
SELECT is((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT p PRIMARY KEY USING INDEX migration_guard_command_idx')), NULL::text, 'PRIMARY KEY USING INDEX has no command');
SELECT is((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT u UNIQUE USING INDEX migration_guard_command_idx')), NULL::text, 'UNIQUE USING INDEX has no command');
SELECT is((SELECT certainty FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD COLUMN x float8 DEFAULT random()')), 'not established', 'volatile ADD COLUMN falls back');
SELECT is((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_table ALTER COLUMN id TYPE bigint')), NULL::text, 'ALTER COLUMN TYPE falls back');
SELECT is((SELECT certainty FROM migration_guard_command('ALTER TABLE migration_guard_command_table ALTER COLUMN id SET NOT NULL')), 'measured', 'SET NOT NULL is proved');
SELECT is((SELECT certainty FROM migration_guard_command('ALTER TABLE migration_guard_command_table ADD CONSTRAINT u UNIQUE (id)')), 'measured', 'ADD UNIQUE is proved');
SELECT is(
    (SELECT command FROM migration_guard_command('CREATE TABLE x (id int); DROP TABLE migration_guard_command_canary')),
    NULL::text,
    'a stacked statement prints no command'
);
SELECT ok(
    to_regclass('public.migration_guard_command_canary') IS NOT NULL
    AND (SELECT count(*) FROM migration_guard_command_canary) = 1,
    'command rendering never executed the hostile input'
);

SELECT * FROM finish();
ROLLBACK;
