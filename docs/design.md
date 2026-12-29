# pg_migration_guard: design note

**Status: approved; v0.1 Stage 3 implemented and proved on PostgreSQL 14, 15, 16, 17, 18 and 19.0 (2026-11-04).**
**No lock level or rewrite is claimed in this note. The forms table starts empty and gains a row only when a test proves it on that major.**

## The question

**Will this change lock production?**

A developer or migration pipeline hands it one DDL statement. Before anything is run, it answers: what
lock the statement takes, whether it rewrites or scans the table, which live sessions it would queue
behind, and what safer form exists. It never runs the statement.

The product is a reviewed **forms table**, not a SQL parser. Pure SQL cannot parse DDL, so the
classifier normalises whitespace and comments, recognises a fixed set of forms, and answers **"not
recognised"** for everything else. A wrong row is worse than no row. It never says "safe". Pure SQL,
PostgreSQL 14 and later, no restart, no `shared_preload_libraries`.

## Diagnose and Act

| Step | What it does |
|---|---|
| **Diagnose** | `migration_guard(statement)` returns one row per recognised action: object, form, lock, whether it blocks reads or writes, rewrite, scan, size estimate, blocking sessions, a blocker count, and a boolean `would_wait` a pipeline can fail on. `migration_guard_conflicts(statement)` names each live holder and waiter, with the `pg_lock_tree` root fields when that sibling is 1.3.0 or later. `migration_guard_advice(statement)` adds the queue-effect note and the per-major standby note. `migration_guard_text()` renders the same, strongest lock first. `migration_guard_dependents(statement)` (0.2.0) lists what else a `DROP TABLE`, `DROP COLUMN`, `DROP INDEX` or `ALTER COLUMN TYPE` hits, from `pg_depend`: each dependent object with its depth and whether it blocks the statement, goes with it silently, goes only with CASCADE, or is rebuilt. |
| **Act** | `migration_guard_command(statement)` returns the safer statement or staged sequence and its cost: a longer concurrent build, a validation scan, extra disk, a second lock, or no single safer form. It prints; it never runs a statement. |

`would_wait` and the blocker count come from `pg_locks`; sessions are named where `pg_stat_activity` is
readable. This is a pre-flight snapshot, not a monitor. It is the information the old Detect idea would
have forwarded, kept in the answer the caller already receives.

## The forms table, and what v0.1 ships

The table has one row per `(form, PostgreSQL major range)`: `form`, `majors`, `lock`, `rewrite`, `scan`,
`safer`, and `evidence` (the test that proves the row on every major in the range). A row is present
only where the proof passes; a form absent for a major is not recognised there. The classifier is a
lookup over the table, not an inference.

**The starting set is a roadmap, not a v0.1 promise:** `ADD COLUMN` (no, constant and volatile default),
`ALTER COLUMN TYPE`, `SET NOT NULL`, `ADD CHECK` and `NOT VALID` then `VALIDATE`, `ADD FOREIGN KEY` and
its `NOT VALID` route, `CREATE INDEX` and `CONCURRENTLY`, `DROP INDEX` and `CONCURRENTLY`, `ADD PRIMARY
KEY` or `UNIQUE` with `USING INDEX`, `DROP COLUMN`, `RENAME`, `TRUNCATE`, `REINDEX` and `CONCURRENTLY`,
`VACUUM FULL` and `CLUSTER`, `ATTACH` and `DETACH PARTITION`, `REFRESH MATERIALIZED VIEW` and
`CONCURRENTLY`, and `CREATE TRIGGER`.

**Done for v0.1** means only proved rows are in the table, and at least these **eight form families**
are proved on every major in their range before a tag:

1. `CREATE INDEX` and `CREATE INDEX CONCURRENTLY`
2. `DROP INDEX` and `DROP INDEX CONCURRENTLY`
3. `ADD COLUMN`, with no, constant and volatile default
4. `ALTER COLUMN TYPE`
5. `SET NOT NULL`
6. `ADD CHECK`, with `NOT VALID` then `VALIDATE`
7. `ADD FOREIGN KEY`, with `NOT VALID` then `VALIDATE`
8. `ADD PRIMARY KEY` or `UNIQUE`, with `USING INDEX`

They are the common migration operations and cover both failure modes the tool exists for: a long
`ACCESS EXCLUSIVE` queue and a rewrite. Each has a safer route or an honest "none". If one of the eight
cannot be proved on a major, the tag waits; no unproved row is substituted. Every other form answers
**not recognised** in v0.1.

A multi-action `ALTER TABLE` is refused with `not established` and the reason; the reader reports one action per statement rather than guessing which action is strongest. A form whose lock
or rewrite depends on a condition the tool cannot decide from the statement and the catalog says
**depends** or **not established**, naming the condition. It does not guess.

The 2026-12-16 coverage pass measured a 124-statement real-migration corpus on PostgreSQL 19.0
and 14 and closed the wrong answers it found (stable vs volatile defaults, generated/identity/serial
columns, unnamed constraints, IF EXISTS forms, TRUNCATE relfilenode and second-relation blockers).
It added three reviewed families with their own fixtures and major ranges: `DROP CONSTRAINT`
(14-19), PG 18+ NOT NULL constraints (18-19) and PG 19 REPACK (19). The current 59-row export is
[docs/reviewed-forms.md](reviewed-forms.md) and the corpus evidence, ranked remaining gaps and
output-text cautions are in [docs/coverage-2026-12-16.md](coverage-2026-12-16.md).

## What it reads, and what it cannot see

The statement is **data only**: never executed, never concatenated into dynamic SQL, never given to
`EXECUTE`. The target is resolved with `to_regclass()`. It reads `pg_class` and `pg_namespace` for the
object and size estimate; `pg_locks` and `pg_stat_activity` for live holders and waiters; and the
extension's forms table. The dependents reader also reads `pg_depend`, `pg_rewrite`, `pg_attrdef`,
`pg_attribute`, `pg_constraint`, `pg_index`, `pg_trigger`, `pg_policy` and `pg_statistic_ext`, all
readable by any role. If `pg_lock_tree` is installed and the caller has access it may use its
ranking, but it has no dependency on it. The statement input is not stored; v0.1 keeps no review history.

**Not established, and said so:**

- **An unrecognised or multiple statement, procedural DDL, dynamic SQL or ORM text.** Not recognised,
  never a guess.
- **The exact lock and rewrite.** They come from the reviewed row, not from running the statement. A
  "depends" condition the catalog cannot resolve is named.
- **A trigger or rule that locks another table.** Only the target relation's locks are read.
- **Sessions that arrive after the check.** A snapshot, not a prediction.
- **Session details without `pg_read_all_stats`.** `pg_locks` still gives the blocker count and
  `would_wait`; names and query are hidden and said to be not established, never zero.
- **A standby, beyond the one measured shape.** The statement cannot run on a standby; its WAL
  replay can take a different lock from the primary statement. The P1 fixture proves, per major,
  that table DDL replay waits with AccessExclusiveLock and cancels a standby reader, while a
  CREATE INDEX replay takes no conflicting table lock. It does not claim a per-form replay lock
  where it did not observe one. This links to `pg_lag_cause` without its data.
- **Exact duration and size.** `pg_class` is an estimate; no statement is timed and a validation scan
  on a large table is not a number the tool can promise.
- **Already-applied changes, permissions, `IF NOT EXISTS` and object comparisons.** It resolves the
  target, not the intended change.
- **The `lock_timeout` value and retry policy.** The command prints a fixed starting wrapper and says it
  is policy, not a measurement.
- **A major without a proof.** The form is not recognised there.
- **Dependents that `pg_depend` does not record.** A function whose body is a string (PL/pgSQL, or SQL
  without `BEGIN ATOMIC`) records no dependency on what it reads, so the dependents reader cannot list
  it; it breaks only when it next runs. Objects in other databases and the application's own queries
  are invisible too. Each of these is a stated blind spot, tested as one in `test/30_dependents.sql`.

## Grants

Static classification needs no special catalog privilege. The forms table is readable by a role granted
`SELECT`; the readers and `migration_guard_command()` are closed to `PUBLIC` and granted `EXECUTE`.
`pg_read_all_stats` is optional and only fills in other sessions' state and query. Nothing is
`SECURITY DEFINER`; the tool never writes a user table and never runs DDL. v0.1 has no sampler, history,
pruner or sender, so it needs no write grant and stores no review.

## The fixture

One scratch instance per major, 14 to 18 and 19.0 when listed, with a unique name and a label, removed
by exact name; no shared cluster, no prune. For every table row, on every major in its range: build a
fixture table, open a second session holding a conflicting lock, assert `would_wait` and the blocker
count, run the statement in a transaction where the form allows it and outside one for `CONCURRENTLY`,
read `pg_locks` while the lock is held, compare `relfilenode` for rewrite, read the scan evidence, and
check the safer form takes the lower lock or avoids the rewrite. A row without that evidence is not
shipped. Stage 3 adds the P1 physical-standby fixture (`ci/standby.sh`) to prove the standby note.

The hostile-input corpus lands first in stage 2, before any row: comments, semicolons, dollar quotes,
quoted identifiers, multiple statements and `; DROP TABLE` must end in "not recognised" and execute
nothing. A grants leg runs with and without `pg_read_all_stats` and with and without `pg_lock_tree`.

## The one risk

**A wrong row is worse than no row.** A developer trusts the answer before running a migration; a row
that understates the lock or rewrite can cause the outage it was meant to prevent. The row carries its
major range and evidence pointer, is absent until proved, and the classifier says not recognised rather
than extrapolating. The tool never says "safe".

## v0.2: what else a statement breaks

0.2.0 adds the dependents reader, the most-asked migration question after locks. For a DROP its
verdicts follow PostgreSQL's own rule: an object with an automatic or internal dependency on what is
dropped goes silently; an object with only normal dependencies makes the DROP fail unless CASCADE is
given. A view's `_RETURN` rule is shown as the view, and a generated column's default as the column.
For ALTER COLUMN TYPE the verdict is per kind of dependent. Every verdict is measured: the test runs
each statement in a rolled-back subtransaction on every major and compares PostgreSQL's refusal or
dropped set with the rows. It adds no table and changes no existing function.

## Deferred: Detect and Review

Detect and Review are **not in v0.1 or v0.2**, although the 21 October draft proposed them. A
pre-flight review is a one-shot call by a pipeline that already has the answer, including the blocker list. A sampler,
history, pruner, two notifiers and alert state are more code than the forms table and prove no lock
level. A record of every reviewed production migration is an audit trail of schema changes and needs
its own privacy decision. A DDL already waiting belongs to `pg_lock_tree`.

A later version may add `migration_guard_notify()`, `migration_guard_notify_resolved()`,
`migration_guard_sample()`, `migration_guard_history` and `migration_guard_prune()`, with the family
payload, subject and grants designed then; the family plan of 2026-12-28 does not recommend it yet.
`would_wait` and the blocker count already let a pipeline fail on a waiting statement.

## Stages

**v0.1**

1. Skeleton: control file, 0.1.0, install and uninstall scripts, grants matrix, lint, `pgxn.toml`, CI on
   14 to 18 (and 19.0 when listed), and the contract check. With no sender in v0.1, that check asserts
   no `NOTIFY` and no claimed channel; the family payload check moves to v0.2.
2. Diagnose in several PRs: **2a** hostile-input corpus and classifier harness, no rows; **2b** index
   forms; **2c** column forms; **2d** constraint forms; **2e** the roadmap forms after v0.1. Each PR has
   its own fixtures and evidence, and each row is proved on every major in its range.
3. Act: `migration_guard_command()`, the safer forms for the proved rows, printed and never run.
4. Benchmark script with a stated fixture and a self-check; upgrade check; uninstall check; tag v0.1.

**v0.2**

5. What else a statement breaks: `migration_guard_dependents()`, its measured test on every major,
   recorded defects, the update script and the upgrade check in CI.

**Later**

6. Detect and Review, only after the history privacy decision is made.

## Out of scope

Alerts, samplers, history and pruning are out of v0.1 and deferred to v0.2, not rejected. Also out of
scope: DML, query plans and planner advice; logical replication effects of DDL; extension scripts;
other databases; migration-tool integration; JSON; background polling or a second lock-tree monitor;
per-form standby replay claims the P1 fixture did not observe; automatic DDL; exact duration; parsing
arbitrary SQL; multiple statements in one call;
and configurable thresholds or `lock_timeout`. The answer is rows and text a pipeline can read; the
pipeline still decides.

## Family contract

All objects are prefixed `migration_guard_*`. There is no custom setting; if one is added it is
`migration_guard.<setting>`.

**Optional sibling.** `pg_lock_tree` may expand the report. The documented reader is
`lock_tree_roots()`; it adds the root blocker, depth, longest wait, application and root hold to the
basic blocker count and pids. The expanded fields are `not installed` when `pg_lock_tree` is absent,
`not supported` when it is older than 1.3.0, `not established` when the reader's data or the caller's
privilege cannot support the claim, and a measured value otherwise; zero is a measured value, never
"absent" or "cannot tell". The basic pre-flight report is complete and identical without the sibling.

Detection is through `pg_extension` by `extname`; the namespace is read from
`pg_extension.extnamespace` joined to `pg_namespace`; the version is `pg_extension.extversion` compared
with 1.3.0. The documented function is called read-only with the caller's rights; no sibling table is
read, nothing is written, and no sibling setting is changed.

The suite runs with `pg_lock_tree` installed and absent; the basic rows are identical, and the expanded
fields differ only by state or value. An older-sibling fixture expects `not supported`. A pair stack
entry for `pg_migration_guard + pg_lock_tree` is added to the family stack manifest and the coexist run
when both are released.
