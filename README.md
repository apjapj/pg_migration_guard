# pg_migration_guard

**Will this change lock production?**

Part of the pg_incident_watch family. Pure SQL, PostgreSQL 14 and later. Status: **0.1.0**, the first
public release.

## What it does

The extension takes one DDL statement and returns the lock it takes, whether it rewrites or scans
the table, which live sessions it would queue behind, and what safer form exists. It never runs the
statement. The product is a reviewed forms table, not a parser: an unrecognised statement answers
"not recognised", never a guess.

The basic report is complete without any sibling. `pg_lock_tree` may expand the blocker fields, but
it is never required. The design is in [docs/design.md](docs/design.md). A worked pipeline guide
with tested command examples is in [docs/pipeline-use.md](docs/pipeline-use.md).

The Stage 2 readers recognise the reviewed index, column and constraint forms. Stage 3 adds
`migration_guard_conflicts(statement)`, one row per live session holding or waiting for a
conflicting lock, with the root blocker and hold from `pg_lock_tree` when 1.3.0 or later is
installed. `migration_guard_advice(statement)` adds the queue-effect note and the per-major standby
note. `migration_guard_command(statement)` prints a proved safer sequence for the supported rows,
including staged SET NOT NULL, ADD PRIMARY KEY and ADD UNIQUE sequences. It never executes the
input or the command. Unrecognised statements and forms without a proved safer sequence return
`command = NULL`; the grants matrix is in [INSTALL.md](INSTALL.md). A small install and uninstall
script pair is in `scripts/sql/`.

`scripts/bench-overhead.sh` is the pre-flight overhead benchmark, and `ci/standby.sh <major>` is the
physical-standby fixture that proves the standby note.

## Script reader (Stage 1 of 0.2)

`migration_guard_script(script)` returns one row per top-level statement in order, using the
reviewed forms for the lock, rewrite and scan fields. It flags the first statement whose reviewed
lock blocks reads or writes, and it warns when the locks are held until commit. A statement that
follows a short one inside the same transaction keeps the first lock queue open.

`migration_guard_script_text(script)` renders the same plan as text. The splitter is deliberately
conservative: it handles line and nested block comments, single and double quotes, dollar quotes and
`E''` strings, and returns one `not established` row with the reason when it cannot split with
certainty. It refuses procedural blocks, function bodies, `COPY ... FROM STDIN`, psql meta-commands
and unbalanced quoting. It never executes any part of the script, and forms that are not yet proved
still answer `not recognised` or `not established`.

The first part of Stage 2 adds `DROP COLUMN`, `RENAME COLUMN` and `RENAME TABLE`. All three were
measured as `ACCESS EXCLUSIVE`, with no rewrite and no scan, on PostgreSQL 14 to 19.0. The dependent
view, index and trigger fixtures are in `test/19_drop_rename.sql`; each form has no single safer SQL,
so the command reader says `none` with the operational reason.

The second part adds `TRUNCATE`, `DROP TABLE`, `REINDEX`, `REINDEX CONCURRENTLY` and `CREATE TRIGGER`.
`REINDEX TABLE` was measured as `SHARE` on the table (reads allowed, writes blocked, index rebuild),
and `REINDEX CONCURRENTLY` as `SHARE UPDATE EXCLUSIVE`; `CREATE TRIGGER` took `SHARE ROW EXCLUSIVE`.
`TRUNCATE` and `DROP TABLE` took `ACCESS EXCLUSIVE`. The fixture is
`test/20_truncate_drop_reindex_trigger.sql`. `REINDEX TABLE` prints the concurrent safe form; the
others have no single safer DDL and say so with their operational reason.

The third part adds `ATTACH PARTITION`, `DETACH PARTITION`, `DETACH PARTITION CONCURRENTLY`,
`VACUUM FULL` and `CLUSTER`. The partition forms report both relation locks in their detail and
count blockers on both; `DETACH PARTITION` prints the concurrent form. `VACUUM FULL` and `CLUSTER`
rewrite the table and have no single safer SQL. The fixture is
`test/21_partition_maintenance.sql`.

The fourth part adds `ALTER TYPE ... ADD VALUE`, `ALTER TABLE ... SET TABLESPACE`,
`ALTER TABLE ... SET LOGGED` and `ALTER TABLE ... SET UNLOGGED`. The enum form reports the type lock,
not a table lock; the other three report `ACCESS EXCLUSIVE` and a rewrite. None has a single safer
SQL. The fixture is `test/22_enum_tablespace_logged.sql`.

The materialized-view work adds `REFRESH MATERIALIZED VIEW` and its concurrent form. The plain form
takes `ACCESS EXCLUSIVE` and changes the relfilenode; the concurrent form takes `EXCLUSIVE`, allows
reads, requires a unique index and changes the data without changing the relfilenode. It is the
printed safe form only when that index exists. The fixture is
`test/23_refresh_matview.sql`.

The index work adds `REINDEX INDEX` and `REINDEX INDEX CONCURRENTLY`. The plain form takes
`ACCESS EXCLUSIVE` on the index and `SHARE` on its table; the concurrent form takes
`SHARE UPDATE EXCLUSIVE` on both, allows reads and writes, and refuses an explicit transaction. Both
rebuild the index and scan the table; neither changes the table relfilenode. The `rewrites` field for an index form refers to the index, which is rebuilt. The fixture is
`test/24_reindex_index.sql`.

The form-variant work makes these additional forms explicit: `ATTACH PARTITION ... DEFAULT`,
`ALTER TYPE ... ADD VALUE BEFORE/AFTER`, `ALTER TYPE ... ADD VALUE IF NOT EXISTS`,
`TRUNCATE ... RESTART IDENTITY`, `TRUNCATE ... CASCADE`, `DROP TABLE ... CASCADE`,
`REINDEX (VERBOSE) TABLE` and `INDEX`, `VACUUM FULL` with `VERBOSE`/`ANALYZE` options, and bare
`CLUSTER`. Bare `CLUSTER` has no single target object; its per-table locks are not enumerated. The
fixture is `test/25_form_variants.sql`.

## Real-migration corpus and coverage (2026-12-16)

A 124-statement corpus of real ORM and migration-tool shapes is in `test/27_real_corpus.sql`.
Every recognised answer was checked against a real server with a second session and relfilenode
before and after. The pass fixed wrong answers for stable-versus-volatile ADD COLUMN defaults,
identity/serial/stored generated columns, unnamed table constraints, `ALTER TABLE IF EXISTS`,
`DROP INDEX` blockers on the table, `TRUNCATE`'s replaced relfilenode and bare `CLUSTER` blockers.
It added three reviewed families (details and before/after table in
[docs/coverage-2026-12-16.md](docs/coverage-2026-12-16.md)): `DROP CONSTRAINT` (14-19), PG 18
`NOT NULL` constraints (`add-not-null-valid`, `add-not-null-not-valid`, `validate-not-null`;
18-19), and PG 19 `REPACK` / `REPACK (CONCURRENTLY)` (19 only). The forms table has 59 rows. The
fixtures are in `test/28_coverage_families.sql`; unrecognised shapes remain explicit refusals.

## Tested on a standby

Every release is tested on a physical streaming standby on PostgreSQL 14, 15, 16, 17, 18 and 19.0.
The standby check is read-only: it covers the reviewed forms, the per-major standby note, the queue
advice, the safer-command reader and the live-conflict reader on a server in recovery, and it does
not create or write a user table.

## PostgreSQL 13 and older

PostgreSQL 13 and older are not supported. On PostgreSQL 13.23 (2026-10-29), `CREATE EXTENSION
pg_migration_guard` fails with:

```text
PostgreSQL 13 and older: needs PostgreSQL 14 or later; this is 13.x
```

## Install

From PGXN:

```bash
pgxn install pg_migration_guard
```

Or from a clone of this repository:

```bash
git clone <this repository>
cd pg_migration_guard
sudo make install
```

```sql
CREATE EXTENSION pg_migration_guard;
```

## Development

```bash
make lint              # database-free checks and the negative contract check
make prove             # pgTAP, against a database with the extension installed
make defects PG=18     # re-inject each recorded defect and require its test to fail
make bench-overhead    # the stated pre-flight fixture and self-check
./ci/job.sh 14         # a scratch server in Docker, on PostgreSQL 14
./ci/job.sh 18         # a scratch server in Docker, on PostgreSQL 18
./ci/standby.sh 18     # the P1 physical-standby fixture, with the extension installed
```

The CI workflow keeps PostgreSQL 14 and 18 on the registered runners. PostgreSQL 15, 16, 17 and
19.0 run in the CI matrix container, and one native failure-status job sits outside them. The local
Docker matrix in `ci/job.sh` covers 14 to 18 and 19.0 when available.
