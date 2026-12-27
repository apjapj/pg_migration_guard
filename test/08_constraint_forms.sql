-- 08_constraint_forms.sql: the Stage 2d constraint classifier, including the pg_constraint lookup
-- for VALIDATE CONSTRAINT and the nullable-column primary-key fixture. The test rolls back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE migration_guard_parent (id integer PRIMARY KEY);
CREATE TABLE migration_guard_child (id integer, pid integer, val integer);
INSERT INTO migration_guard_parent VALUES (1), (2);
INSERT INTO migration_guard_child VALUES (1, 1, 1), (2, 2, 2);
ALTER TABLE migration_guard_child
    ADD CONSTRAINT child_check CHECK (val > 0) NOT VALID;
ALTER TABLE migration_guard_child
    ADD CONSTRAINT child_fk FOREIGN KEY (pid) REFERENCES migration_guard_parent (id) NOT VALID;
ALTER TABLE migration_guard_child ADD CONSTRAINT child_other UNIQUE (val);
CREATE UNIQUE INDEX child_id_uq ON migration_guard_child (id);

CREATE TABLE migration_guard_nullable (id integer);
INSERT INTO migration_guard_nullable VALUES (1);

SELECT plan(14);

SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child ADD CONSTRAINT c1 CHECK (val > 0)')),
    'add-check-valid',
    'ADD CHECK is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child ADD CONSTRAINT c2 CHECK (val > 0) NOT VALID')),
    'add-check-not-valid',
    'ADD CHECK NOT VALID is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child VALIDATE CONSTRAINT child_check')),
    'validate-check',
    'VALIDATE CONSTRAINT finds a CHECK constraint'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child ADD CONSTRAINT c3 FOREIGN KEY (pid) REFERENCES migration_guard_parent (id)')),
    'add-foreign-key-valid',
    'ADD FOREIGN KEY is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child ADD CONSTRAINT c4 FOREIGN KEY (pid) REFERENCES migration_guard_parent (id) NOT VALID')),
    'add-foreign-key-not-valid',
    'ADD FOREIGN KEY NOT VALID is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child VALIDATE CONSTRAINT child_fk')),
    'validate-foreign-key',
    'VALIDATE CONSTRAINT finds a FOREIGN KEY constraint'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child ADD CONSTRAINT c5 PRIMARY KEY (id)')),
    'add-primary-key',
    'ADD PRIMARY KEY is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child ADD CONSTRAINT c6 UNIQUE (id)')),
    'add-unique',
    'ADD UNIQUE is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child ADD CONSTRAINT c7 PRIMARY KEY USING INDEX child_id_uq')),
    'add-primary-key-using-index',
    'ADD PRIMARY KEY USING INDEX is recognised'
);
SELECT is(
    (SELECT form FROM migration_guard('ALTER TABLE migration_guard_child ADD CONSTRAINT c8 UNIQUE USING INDEX child_id_uq')),
    'add-unique-using-index',
    'ADD UNIQUE USING INDEX is recognised'
);
SELECT is(
    (SELECT certainty FROM migration_guard('ALTER TABLE migration_guard_child VALIDATE CONSTRAINT missing_constraint')),
    'not established',
    'VALIDATE CONSTRAINT on an absent constraint is not established'
);
SELECT is(
    (SELECT certainty FROM migration_guard('ALTER TABLE migration_guard_child VALIDATE CONSTRAINT child_other')),
    'not established',
    'VALIDATE CONSTRAINT filters out a non-CHECK/FK constraint'
);
SELECT is(
    (SELECT count(*) FROM pg_constraint
      WHERE conrelid = 'migration_guard_nullable'::regclass
        AND contype = 'p'),
    0::bigint,
    'the nullable-column primary-key fixture starts without a primary key'
);

-- This is the approved nullable-column fixture: PostgreSQL accepts the key only if it can
-- establish uniqueness and no nulls; the test records the actual outcome.
ALTER TABLE migration_guard_nullable ADD PRIMARY KEY (id);
SELECT is(
    (SELECT count(*) FROM pg_constraint
      WHERE conrelid = 'migration_guard_nullable'::regclass
        AND contype = 'p'),
    1::bigint,
    'ADD PRIMARY KEY succeeds on a nullable column with no nulls'
);

SELECT * FROM finish();
ROLLBACK;
