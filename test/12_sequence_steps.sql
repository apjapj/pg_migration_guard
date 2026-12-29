-- 12_sequence_steps.sql: step-level lock, rewrite and catalog observations for the three
-- newly proved command sequences. The printed steps are executed in a dblink session.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;


DROP TABLE IF EXISTS migration_guard_step_seq CASCADE;
DROP INDEX IF EXISTS migration_guard_pk_idx;
DROP INDEX IF EXISTS migration_guard_unique_idx;
CREATE TABLE migration_guard_step_seq (id integer, val integer);
INSERT INTO migration_guard_step_seq VALUES (1, 1), (2, 2);

SELECT plan(13);

CREATE TEMP TABLE migration_guard_step_rel AS
SELECT relfilenode FROM pg_class WHERE oid = 'migration_guard_step_seq'::regclass;

-- SET NOT NULL: each step is committed separately so the next step starts cleanly.
SELECT dblink_connect('mg_step_exec', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_step_exec', 'BEGIN; ' ||
       split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_step_seq ALTER COLUMN id SET NOT NULL')), '; ', 1));
SELECT ok((SELECT count(*) FROM pg_locks
           WHERE relation='migration_guard_step_seq'::regclass
             AND pid <> pg_backend_pid()
             AND migration_guard_lock_name(mode)='ACCESS EXCLUSIVE') > 0,
          'SET NOT NULL step 1 takes ACCESS EXCLUSIVE');
SELECT dblink_exec('mg_step_exec', 'COMMIT');
SELECT dblink_exec('mg_step_exec', 'BEGIN; ' ||
       split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_step_seq ALTER COLUMN id SET NOT NULL')), '; ', 2));
SELECT ok((SELECT count(*) FROM pg_locks
           WHERE relation='migration_guard_step_seq'::regclass
             AND pid <> pg_backend_pid()
             AND migration_guard_lock_name(mode)='SHARE UPDATE EXCLUSIVE') > 0,
          'SET NOT NULL step 2 takes SHARE UPDATE EXCLUSIVE');
SELECT dblink_exec('mg_step_exec', 'COMMIT');
SELECT is((SELECT convalidated FROM pg_constraint
           WHERE conrelid='migration_guard_step_seq'::regclass
             AND conname='migration_guard_nn_check'), true,
          'SET NOT NULL step 2 validated the check');
SELECT dblink_exec('mg_step_exec', 'BEGIN; ' ||
       split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_step_seq ALTER COLUMN id SET NOT NULL')), '; ', 3));
SELECT ok((SELECT count(*) FROM pg_locks
           WHERE relation='migration_guard_step_seq'::regclass
             AND pid <> pg_backend_pid()
             AND migration_guard_lock_name(mode)='ACCESS EXCLUSIVE') > 0,
          'SET NOT NULL step 3 takes ACCESS EXCLUSIVE');
SELECT dblink_exec('mg_step_exec', 'COMMIT');
SELECT is((SELECT attnotnull FROM pg_attribute
           WHERE attrelid='migration_guard_step_seq'::regclass AND attname='id'), true,
          'SET NOT NULL step 3 set the column not null');
SELECT dblink_exec('mg_step_exec',
       split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_step_seq ALTER COLUMN id SET NOT NULL')), '; ', 4));
SELECT is((SELECT count(*) FROM pg_constraint
           WHERE conrelid='migration_guard_step_seq'::regclass
             AND conname='migration_guard_nn_check'), 0::bigint,
          'SET NOT NULL step 4 removed the helper check');
SELECT dblink_disconnect('mg_step_exec');
SELECT is((SELECT relfilenode FROM pg_class WHERE oid='migration_guard_step_seq'::regclass),
          (SELECT relfilenode FROM migration_guard_step_rel),
          'SET NOT NULL did not rewrite the table');

-- PRIMARY KEY: concurrent index, then USING INDEX.
SELECT dblink_connect('mg_step_blocker', format('dbname=%s', current_database()));
SELECT dblink_connect('mg_step_pk_exec', format('dbname=%s application_name=mg_build', current_database()));
SELECT dblink_exec('mg_step_blocker', 'BEGIN; LOCK TABLE migration_guard_step_seq IN SHARE UPDATE EXCLUSIVE MODE;');
SELECT dblink_send_query('mg_step_pk_exec',
       split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_step_seq ADD CONSTRAINT step_pk PRIMARY KEY (id)')), '; ', 1));
SELECT pg_sleep(0.5);
SELECT ok((SELECT count(*) FROM pg_locks
           WHERE relation='migration_guard_step_seq'::regclass
             AND pid <> pg_backend_pid() AND NOT granted
             AND migration_guard_lock_name(mode)='SHARE UPDATE EXCLUSIVE') > 0,
          'PRIMARY KEY step 1 waits with SHARE UPDATE EXCLUSIVE');
SELECT dblink_exec('mg_step_blocker', 'ROLLBACK');
\set wait_conn 'mg_step_pk_exec'
\set wait_app 'mg_build'
\set wait_idx 'migration_guard_pk_idx'
\set wait_want 1
\set wait_count 0
\ir wait_concurrent.psql
SELECT dblink_disconnect('mg_step_pk_exec');
SELECT dblink_disconnect('mg_step_blocker');
SELECT dblink_connect('mg_step_pk_add', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_step_pk_add', 'BEGIN; ' ||
       split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_step_seq ADD CONSTRAINT step_pk PRIMARY KEY (id)')), '; ', 2));
SELECT ok((SELECT count(*) FROM pg_locks
           WHERE relation='migration_guard_step_seq'::regclass
             AND pid <> pg_backend_pid()
             AND migration_guard_lock_name(mode)='ACCESS EXCLUSIVE') > 0,
          'PRIMARY KEY step 2 takes ACCESS EXCLUSIVE');
SELECT dblink_exec('mg_step_pk_add', 'COMMIT');
SELECT is((SELECT count(*) FROM pg_constraint
           WHERE conrelid='migration_guard_step_seq'::regclass
             AND conname='step_pk' AND contype='p' AND convalidated), 1::bigint,
          'PRIMARY KEY step 2 created the key');
SELECT dblink_disconnect('mg_step_pk_add');
SELECT is((SELECT relfilenode FROM pg_class WHERE oid='migration_guard_step_seq'::regclass),
          (SELECT relfilenode FROM migration_guard_step_rel),
          'PRIMARY KEY did not rewrite the table');

-- UNIQUE: same two-step shape on a non-null column, with a blocker for the first step.
SELECT dblink_connect('mg_step_uq_blocker', format('dbname=%s', current_database()));
SELECT dblink_connect('mg_step_uq_exec', format('dbname=%s application_name=mg_build', current_database()));
SELECT dblink_exec('mg_step_uq_blocker', 'BEGIN; LOCK TABLE migration_guard_step_seq IN SHARE UPDATE EXCLUSIVE MODE;');
SELECT dblink_send_query('mg_step_uq_exec',
       split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_step_seq ADD CONSTRAINT step_uq UNIQUE (val)')), '; ', 1));
SELECT pg_sleep(0.5);
SELECT ok((SELECT count(*) FROM pg_locks
           WHERE relation='migration_guard_step_seq'::regclass
             AND pid <> pg_backend_pid() AND NOT granted
             AND migration_guard_lock_name(mode)='SHARE UPDATE EXCLUSIVE') > 0,
          'UNIQUE step 1 waits with SHARE UPDATE EXCLUSIVE');
SELECT dblink_exec('mg_step_uq_blocker', 'ROLLBACK');
\set wait_conn 'mg_step_uq_exec'
\set wait_app 'mg_build'
\set wait_idx 'migration_guard_unique_idx'
\set wait_want 1
\set wait_count 0
\ir wait_concurrent.psql
SELECT dblink_disconnect('mg_step_uq_exec');
SELECT dblink_disconnect('mg_step_uq_blocker');
SELECT dblink_connect('mg_step_uq_add', format('dbname=%s', current_database()));
SELECT dblink_exec('mg_step_uq_add', 'BEGIN; ' ||
       split_part((SELECT command FROM migration_guard_command('ALTER TABLE migration_guard_step_seq ADD CONSTRAINT step_uq UNIQUE (val)')), '; ', 2));
SELECT dblink_exec('mg_step_uq_add', 'COMMIT');
SELECT is((SELECT count(*) FROM pg_constraint
           WHERE conrelid='migration_guard_step_seq'::regclass
             AND conname='step_uq' AND contype='u' AND convalidated), 1::bigint,
          'UNIQUE step 2 created the key');
SELECT dblink_disconnect('mg_step_uq_add');

SELECT * FROM finish();
DROP TABLE IF EXISTS migration_guard_step_seq CASCADE;
