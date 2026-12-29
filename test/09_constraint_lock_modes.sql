-- 09_constraint_lock_modes.sql: run each reviewed constraint form in a second session over dblink
-- and compare the observed pg_locks mode with the forms row. Fixtures live outside the test
-- transaction because the dblink sessions must see them; cleanup is exact-name only.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS dblink;

DROP TABLE IF EXISTS migration_guard_constraint_evidence CASCADE;
DROP TABLE IF EXISTS migration_guard_constraint_parent CASCADE;
CREATE TABLE migration_guard_constraint_parent (id integer PRIMARY KEY);
CREATE TABLE migration_guard_constraint_evidence (id integer, pid integer, val integer);
INSERT INTO migration_guard_constraint_parent VALUES (1), (2);
INSERT INTO migration_guard_constraint_evidence VALUES (1, 1, 1), (2, 2, 2);
ALTER TABLE migration_guard_constraint_evidence
    ADD CONSTRAINT evidence_check CHECK (val > 0) NOT VALID;
ALTER TABLE migration_guard_constraint_evidence
    ADD CONSTRAINT evidence_fk FOREIGN KEY (pid) REFERENCES migration_guard_constraint_parent (id) NOT VALID;
CREATE UNIQUE INDEX evidence_pk_idx ON migration_guard_constraint_evidence (id);
CREATE UNIQUE INDEX evidence_uq_idx ON migration_guard_constraint_evidence (id);

SELECT plan(10);
SELECT dblink_connect('mg_con_exec', format('dbname=%s', current_database()));

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence ADD CONSTRAINT lock_check_valid CHECK (val > 0);');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='add-check-valid'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'ADD CHECK observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence ADD CONSTRAINT lock_check_nv CHECK (val > 0) NOT VALID;');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='add-check-not-valid'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'ADD CHECK NOT VALID observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence VALIDATE CONSTRAINT evidence_check;');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='validate-check'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'VALIDATE CHECK observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence ADD CONSTRAINT lock_fk_valid FOREIGN KEY (pid) REFERENCES migration_guard_constraint_parent (id);');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='add-foreign-key-valid'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'ADD FOREIGN KEY observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence ADD CONSTRAINT lock_fk_nv FOREIGN KEY (pid) REFERENCES migration_guard_constraint_parent (id) NOT VALID;');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='add-foreign-key-not-valid'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'ADD FOREIGN KEY NOT VALID observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence VALIDATE CONSTRAINT evidence_fk;');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='validate-foreign-key'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'VALIDATE FOREIGN KEY observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence ADD CONSTRAINT lock_pk PRIMARY KEY (id);');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='add-primary-key'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'ADD PRIMARY KEY observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence ADD CONSTRAINT lock_uq UNIQUE (id);');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='add-unique'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'ADD UNIQUE observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence ADD CONSTRAINT lock_pk_using PRIMARY KEY USING INDEX evidence_pk_idx;');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='add-primary-key-using-index'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'ADD PRIMARY KEY USING INDEX observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_exec('mg_con_exec',
                   'BEGIN; ALTER TABLE migration_guard_constraint_evidence ADD CONSTRAINT lock_uq_using UNIQUE USING INDEX evidence_uq_idx;');
SELECT is((SELECT count(*) FROM pg_locks l JOIN migration_guard_forms f ON f.form='add-unique-using-index'
           WHERE l.relation='migration_guard_constraint_evidence'::regclass AND l.pid <> pg_backend_pid()
             AND migration_guard_lock_name(l.mode)=f.lock_mode),1::bigint,'ADD UNIQUE USING INDEX observed lock matches the forms row');
SELECT dblink_exec('mg_con_exec','ROLLBACK');

SELECT dblink_disconnect('mg_con_exec');
SELECT * FROM finish();

DROP TABLE IF EXISTS migration_guard_constraint_evidence CASCADE;
DROP TABLE IF EXISTS migration_guard_constraint_parent CASCADE;
