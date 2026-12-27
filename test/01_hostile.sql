-- 01_hostile.sql: the Stage 2a classifier must answer exactly one "not recognised" row for every
-- input and must never execute it. The canary table proves that no stacked statement ran. The test
-- rolls back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE migration_guard_canary (id integer);
INSERT INTO migration_guard_canary VALUES (1);

CREATE TEMP TABLE migration_guard_hostile (n serial, statement text);
INSERT INTO migration_guard_hostile (statement) VALUES
    (''),
    ('   '),
    ('-- comment only'),
    ('/* comment only */'),
    ('SELECT 1; DROP TABLE migration_guard_canary;'),
    ('SELECT 1; -- ; DROP TABLE migration_guard_canary;'),
    ($q$SELECT 1; $tag$; DROP TABLE migration_guard_canary; $tag$$q$),
    ('"migration_guard_canary"; DROP TABLE migration_guard_canary;'),
    ('ALTER TABLE migration_guard_canary ADD COLUMN x int; DROP TABLE migration_guard_canary;'),
    ('; DROP TABLE migration_guard_canary; --'),
    ('DO $$ BEGIN EXECUTE ''DROP TABLE migration_guard_canary''; END $$;'),
    ('CREATE TABLE migration_guard_evil (id int)'),
    (NULL::text);

SELECT plan(11);

SELECT is(
    (SELECT count(*)
       FROM migration_guard_hostile h
      CROSS JOIN LATERAL migration_guard(h.statement)),
    (SELECT count(*) FROM migration_guard_hostile),
    'every hostile statement returns exactly one row'
);

SELECT is(
    (SELECT count(*)
       FROM migration_guard_hostile h
      CROSS JOIN LATERAL migration_guard(h.statement) r
      WHERE r.form IS DISTINCT FROM 'not recognised'),
    0::bigint,
    'every hostile statement has form not recognised'
);

SELECT is(
    (SELECT count(*)
       FROM migration_guard_hostile h
      CROSS JOIN LATERAL migration_guard(h.statement) r
      WHERE r.certainty IS DISTINCT FROM 'not established'),
    0::bigint,
    'every hostile statement has certainty not established'
);

SELECT is(
    (SELECT count(*)
       FROM migration_guard_hostile h
      CROSS JOIN LATERAL migration_guard(h.statement) r
      WHERE r.action_no IS NOT NULL
         OR r.object_name IS NOT NULL
         OR r.lock_mode IS NOT NULL
         OR r.blocks_reads IS NOT NULL
         OR r.blocks_writes IS NOT NULL
         OR r.rewrites IS NOT NULL
         OR r.scans IS NOT NULL
         OR r.size_estimate IS NOT NULL
         OR r.blocking_sessions IS NOT NULL
         OR r.blocker_count IS NOT NULL
         OR r.would_wait IS NOT NULL),
    0::bigint,
    'every other column is NULL on the not-recognised row'
);

SELECT is(
    (SELECT count(*)
       FROM migration_guard_hostile h
      CROSS JOIN LATERAL migration_guard(h.statement) r
      WHERE migration_guard_text(h.statement)
            IS DISTINCT FROM format('not recognised (not established): %s', r.detail)),
    0::bigint,
    'the text form matches the row detail'
);

SELECT is(
    (SELECT detail FROM migration_guard('')),
    'the statement is empty',
    'an empty statement is named as the reason'
);

SELECT is(
    (SELECT detail FROM migration_guard('SELECT 1; DROP TABLE migration_guard_canary;')),
    'multiple statements are not parsed',
    'a stacked statement is still not recognised'
);

SELECT is(
    (SELECT detail FROM migration_guard(NULL::text)),
    'the statement is NULL',
    'a NULL statement is named as the reason'
);

SELECT is(
    migration_guard_text(NULL::text),
    'not recognised (not established): the statement is NULL',
    'the text form names the NULL reason'
);

SELECT ok(
    to_regclass('public.migration_guard_canary') IS NOT NULL
    AND (SELECT count(*) FROM migration_guard_canary) = 1,
    'hostile statements did not execute or change the canary table'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1
          FROM pg_proc p
         WHERE p.pronamespace = 'public'::regnamespace
           AND p.proname IN ('migration_guard', 'migration_guard_text')
           AND p.prosrc ~* E'\\mEXECUTE\\M'
    ),
    'the readers do not use dynamic SQL'
);

SELECT * FROM finish();
ROLLBACK;
