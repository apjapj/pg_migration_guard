-- 15_advice.sql: every reviewed lock class has queue advice with the lock_timeout form, every
-- supported major has a standby note, and the wording never says safe.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

CREATE TABLE migration_guard_advice_t (id integer, v integer);

SELECT plan(16);

SELECT is(
    (SELECT count(*) FROM migration_guard_standby WHERE major BETWEEN 14 AND 19),
    6::bigint,
    'there is one standby note for each supported major'
);
SELECT is(
    (SELECT count(*) FROM migration_guard_standby
      WHERE effect NOT LIKE '%cannot run%'
         OR effect NOT LIKE '%AccessExclusiveLock%'
         OR effect ILIKE '%safe%'),
    0::bigint,
    'every standby note names the read-only refusal and the observed replay lock, and none says safe'
);
SELECT ok(
    (SELECT bool_and(queue_effect LIKE '%lock_timeout%')
       FROM migration_guard_advice('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')
      WHERE form <> 'not recognised'),
    'the ADD COLUMN advice carries the lock_timeout form'
);
SELECT ok(
    (SELECT queue_effect LIKE '%blocks reads and writes%'
       FROM migration_guard_advice('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')),
    'the strongest lock says it blocks reads and writes'
);
SELECT ok(
    (SELECT queue_effect LIKE '%waiters queue behind this lock%'
       FROM migration_guard_advice('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')),
    'the strongest lock says waiters queue behind it'
);
SELECT ok(
    (SELECT queue_effect LIKE '%writes wait%'
       FROM migration_guard_advice('CREATE INDEX mg_advice_idx ON migration_guard_advice_t (id)')),
    'SHARE says writes wait'
);
SELECT ok(
    (SELECT queue_effect LIKE '%ordinary reads and writes do not wait%'
       FROM migration_guard_advice('CREATE INDEX CONCURRENTLY mg_advice_conc_idx ON migration_guard_advice_t (id)')),
    'SHARE UPDATE EXCLUSIVE says ordinary reads and writes do not wait'
);
SELECT is(
    (SELECT certainty
       FROM migration_guard_advice('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')),
    'measured',
    'the advice on a proved major is measured'
);
SELECT is(
    (SELECT standby_evidence
       FROM migration_guard_advice('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')),
    format('ci/standby.sh %s',
           (current_setting('server_version_num')::integer / 10000)::text),
    'the advice names the per-major P1 evidence'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_advice('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')
      WHERE queue_effect ILIKE '%safe%'
         OR standby_effect ILIKE '%safe%'),
    0::bigint,
    'the advice never says safe'
);
SELECT is(
    (SELECT form
       FROM migration_guard_advice('SELECT 1')),
    'not recognised',
    'an unrecognised statement has no advice row form'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_advice('SELECT 1')
      WHERE queue_effect IS NOT NULL
         OR standby_effect IS NOT NULL
         OR standby_evidence IS NOT NULL),
    0::bigint,
    'an unrecognised statement has no queue or standby advice'
);
SELECT ok(
    (SELECT migration_guard_text('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')
            LIKE '%queue: %'
        AND migration_guard_text('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')
            LIKE '%standby: %'),
    'the rendered line carries the queue and standby advice'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_forms f
      CROSS JOIN LATERAL migration_guard_queue_effect(
              f.lock_mode, f.blocks_reads, f.blocks_writes) q
      WHERE q LIKE '%lock_timeout%'),
    (SELECT count(*) FROM migration_guard_forms),
    'every reviewed forms row has a lock_timeout queue note'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_standby
      WHERE certainty <> 'measured'),
    0::bigint,
    'every standby row is measured'
);
SELECT is(
    (SELECT count(*)
       FROM migration_guard_advice('ALTER TABLE migration_guard_advice_t ADD COLUMN x integer')),
    1::bigint,
    'the advice returns exactly one row per action'
);

SELECT * FROM finish();
ROLLBACK;
