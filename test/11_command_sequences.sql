-- 11_command_sequences.sql: execute the printed safer sequences in a second session and prove the
-- basic outcome claimed by the command row. Nothing is executed from migration_guard_command().
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;


DROP TABLE IF EXISTS migration_guard_command_seq CASCADE;
DROP TABLE IF EXISTS migration_guard_command_parent CASCADE;
CREATE TABLE migration_guard_command_parent (id integer PRIMARY KEY);
CREATE TABLE migration_guard_command_seq (id integer, pid integer, val integer);
INSERT INTO migration_guard_command_parent VALUES (1), (2);
INSERT INTO migration_guard_command_seq VALUES (1, 1, 1), (2, 2, 2);
CREATE INDEX migration_guard_command_seq_idx ON migration_guard_command_seq (id);
ALTER TABLE migration_guard_command_seq
    ADD CONSTRAINT command_check CHECK (val > 0) NOT VALID;
ALTER TABLE migration_guard_command_seq
    ADD CONSTRAINT command_fk FOREIGN KEY (pid) REFERENCES migration_guard_command_parent (id) NOT VALID;

SELECT plan(9);
SELECT dblink_connect('mg_cmd_exec', format('dbname=%s application_name=mg_build', current_database()));

SELECT dblink_send_query('mg_cmd_exec',
                         (SELECT command FROM migration_guard_command('CREATE INDEX command_concurrent_idx ON migration_guard_command_seq (val)')));
\set wait_conn 'mg_cmd_exec'
\set wait_app 'mg_build'
\set wait_idx 'command_concurrent_idx'
\set wait_want 1
\set wait_count 0
\ir wait_concurrent.psql
SELECT dblink_disconnect('mg_cmd_exec');
SELECT ok(
    to_regclass('command_concurrent_idx') IS NOT NULL,
    'the printed CREATE INDEX CONCURRENTLY command completed'
);

SELECT dblink_connect('mg_cmd_drop', format('dbname=%s application_name=mg_build', current_database()));
SELECT dblink_send_query('mg_cmd_drop',
                         (SELECT command FROM migration_guard_command('DROP INDEX migration_guard_command_seq_idx')));
\set wait_conn 'mg_cmd_drop'
\set wait_app 'mg_build'
\set wait_idx 'migration_guard_command_seq_idx'
\set wait_want 0
\set wait_count 0
\ir wait_concurrent.psql
SELECT dblink_disconnect('mg_cmd_drop');
SELECT ok(
    to_regclass('migration_guard_command_seq_idx') IS NULL,
    'the printed DROP INDEX CONCURRENTLY command completed'
);

SELECT dblink_connect('mg_cmd_exec', format('dbname=%s application_name=mg_build', current_database()));

SELECT dblink_exec('mg_cmd_exec',
                   (SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ADD CONSTRAINT command_check2 CHECK (val > 0)')));
SELECT ok(
    (SELECT convalidated FROM pg_constraint
      WHERE conrelid = 'migration_guard_command_seq'::regclass
        AND conname = 'command_check2'),
    'the printed CHECK staged sequence validated the constraint'
);

SELECT dblink_exec('mg_cmd_exec',
                   (SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ADD CONSTRAINT command_check2 CHECK (val > 0) NOT VALID')));
SELECT ok(
    (SELECT convalidated FROM pg_constraint
      WHERE conrelid = 'migration_guard_command_seq'::regclass
        AND conname = 'command_check2'),
    'the printed CHECK validation command completed'
);

SELECT dblink_exec('mg_cmd_exec',
                   (SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ADD CONSTRAINT command_fk2 FOREIGN KEY (pid) REFERENCES migration_guard_command_parent (id)')));
SELECT ok(
    (SELECT convalidated FROM pg_constraint
      WHERE conrelid = 'migration_guard_command_seq'::regclass
        AND conname = 'command_fk2'),
    'the printed FOREIGN KEY staged sequence validated the constraint'
);

SELECT dblink_exec('mg_cmd_exec',
                   (SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ADD CONSTRAINT command_fk2 FOREIGN KEY (pid) REFERENCES migration_guard_command_parent (id) NOT VALID')));
SELECT ok(
    (SELECT convalidated FROM pg_constraint
      WHERE conrelid = 'migration_guard_command_seq'::regclass
        AND conname = 'command_fk2'),
    'the printed FOREIGN KEY validation command completed'
);

SELECT dblink_exec('mg_cmd_exec',
                   (SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ALTER COLUMN id SET NOT NULL')));
SELECT ok(
    (SELECT attnotnull FROM pg_attribute
      WHERE attrelid = 'migration_guard_command_seq'::regclass AND attname = 'id'),
    'the printed SET NOT NULL sequence set the column not null'
);

SELECT dblink_connect('mg_cmd_pk', format('dbname=%s application_name=mg_build', current_database()));
SELECT dblink_send_query('mg_cmd_pk',
                         split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ADD CONSTRAINT command_pk PRIMARY KEY (id)')), '; ', 1));
\set wait_conn 'mg_cmd_pk'
\set wait_app 'mg_build'
\set wait_idx 'migration_guard_pk_idx'
\set wait_want 1
\set wait_count 0
\ir wait_concurrent.psql
SELECT dblink_disconnect('mg_cmd_pk');
SELECT dblink_connect('mg_cmd_pk2', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_cmd_pk2',
                   split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ADD CONSTRAINT command_pk PRIMARY KEY (id)')), '; ', 2));
SELECT dblink_disconnect('mg_cmd_pk2');
SELECT is(
    (SELECT count(*) FROM pg_constraint
      WHERE conrelid = 'migration_guard_command_seq'::regclass
        AND conname = 'command_pk' AND contype = 'p' AND convalidated),
    1::bigint,
    'the printed PRIMARY KEY sequence created the key'
);

SELECT dblink_connect('mg_cmd_uq', format('dbname=%s application_name=mg_build', current_database()));
SELECT dblink_send_query('mg_cmd_uq',
                         split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ADD CONSTRAINT command_uq UNIQUE (val)')), '; ', 1));
\set wait_conn 'mg_cmd_uq'
\set wait_app 'mg_build'
\set wait_idx 'migration_guard_unique_idx'
\set wait_want 1
\set wait_count 0
\ir wait_concurrent.psql
SELECT dblink_disconnect('mg_cmd_uq');
SELECT dblink_connect('mg_cmd_uq2', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_cmd_uq2',
                   split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_command_seq ADD CONSTRAINT command_uq UNIQUE (val)')), '; ', 2));
SELECT dblink_disconnect('mg_cmd_uq2');
SELECT is(
    (SELECT count(*) FROM pg_constraint
      WHERE conrelid = 'migration_guard_command_seq'::regclass
        AND conname = 'command_uq' AND contype = 'u' AND convalidated),
    1::bigint,
    'the printed UNIQUE sequence created the key'
);

SELECT dblink_disconnect('mg_cmd_exec');
SELECT * FROM finish();

DROP TABLE IF EXISTS migration_guard_command_seq CASCADE;
DROP TABLE IF EXISTS migration_guard_command_parent CASCADE;
