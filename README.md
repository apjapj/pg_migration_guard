# pg_migration_guard

**Will this change lock production?**

![Terminal output of pg_migration_guard on PostgreSQL 18: ALTER TABLE orders ADD UNIQUE (email) needs ACCESS EXCLUSIVE, blocks reads and writes and would wait behind two idle-in-transaction sessions; the safer CREATE UNIQUE INDEX CONCURRENTLY sequence is printed.](https://github.com/apjapj/pg_incident_watch/raw/main/images/pg_migration_guard.png)

Part of the pg_incident_watch family. Pure SQL, PostgreSQL 14 and later. Status: **0.2.0** (0.1.0
was the first public release).

## What it does

The extension takes one DDL statement and returns the lock it takes, whether it rewrites or scans
the table, which live sessions it would queue behind, and what safer form exists. It never runs the
statement. The product is a reviewed forms table, not a parser: an unrecognised statement answers
"not recognised", never a guess.

The basic report is complete without any sibling. `pg_lock_tree` may expand the blocker fields, but
it is never required. The design is in [docs/design.md](docs/design.md). A worked pipeline guide
with tested command examples is in [docs/pipeline-use.md](docs/pipeline-use.md).

The readers recognise the reviewed index, column and constraint forms.
`migration_guard_conflicts(statement)` returns, one row per live session holding or waiting for a
conflicting lock, with the root blocker and hold from `pg_lock_tree` when 1.3.0 or later is
installed. `migration_guard_advice(statement)` adds the queue-effect note and the per-major standby
note. `migration_guard_command(statement)` prints a proved safer sequence for the supported rows,
including staged SET NOT NULL, ADD PRIMARY KEY and ADD UNIQUE sequences. It never executes the
input or the command. Unrecognised statements and forms without a proved safer sequence return
`command = NULL`; the grants matrix is in [INSTALL.md](INSTALL.md). A small install and uninstall
script pair is in `scripts/sql/`.

`scripts/bench-overhead.sh` is the pre-flight overhead benchmark, and `ci/standby.sh <major>` is the
physical-standby fixture that proves the standby note.

## Quick start

```sql
CREATE EXTENSION pg_migration_guard;
-- What would this statement lock, and is there a safer form? Nothing is executed.
SELECT * FROM migration_guard_text('ALTER TABLE orders ADD COLUMN note text DEFAULT now()');
-- Which live sessions would it queue behind right now?
SELECT * FROM migration_guard_conflicts('ALTER TABLE orders ADD COLUMN note text DEFAULT now()');
-- The safer sequence, where one is proved; NULL otherwise.
SELECT * FROM migration_guard_command('ALTER TABLE orders ALTER COLUMN customer_id SET NOT NULL');
-- A whole migration script, statement by statement.
SELECT * FROM migration_guard_script_text($$ALTER TABLE orders ADD COLUMN note text; CREATE INDEX ON orders (note);$$);
-- What else would this break? Views, functions, constraints and more, from pg_depend.
SELECT * FROM migration_guard_dependents('ALTER TABLE orders DROP COLUMN customer_id');
```

Installing it is below; using it in CI is [docs/pipeline-use.md](docs/pipeline-use.md).

## What else a statement breaks

`migration_guard_dependents(statement)` answers the question after the lock: what else does this
statement hit? For `DROP TABLE`, `DROP COLUMN`, `DROP INDEX` and `ALTER COLUMN TYPE` it reads
`pg_depend` and returns one row per dependent object, with its type and name, what it depends on,
its depth (a view on a view is depth 2) and its effect:

- `blocks`: the statement fails because of it. For a DROP, adding CASCADE drops it instead.
- `dropped with it`: it goes silently, without CASCADE, such as a two-column index, a CHECK or a
  sequence owned by a dropped column, or the partitions of a dropped table.
- `dropped by CASCADE`: it goes only with CASCADE, or because CASCADE was given.
- `rebuilt`: ALTER COLUMN TYPE re-creates it, such as an index, a constraint, a default or a
  statistics object. Whether that rescans depends on whether the table is rewritten, so these rows
  say `depends`.

For a DROP the verdicts follow PostgreSQL's own rule for normal and automatic dependencies. For
ALTER COLUMN TYPE, views, rules, functions with a SQL-standard body, triggers, policies, publication
row filters and generated columns refuse the change, and so does any table column that stores the
table's row type (as a value, an array or through a domain). An index that belongs to a constraint
cannot be dropped even with CASCADE, and DROP TABLE naming a view fails outright; both are reported
that way. When nothing depends on the object, one `none found` row says so. Any other form gets one
`not checked` row, and a table's own indexes and constraints are not listed for DROP TABLE, because
they obviously go with it.

```sql
SELECT depth, dependent_type, dependent_name, effect
  FROM migration_guard_dependents('ALTER TABLE orders DROP COLUMN customer_id');
```

`test/30_dependents.sql` runs every statement for real in a rolled-back subtransaction and compares
what PostgreSQL refused or dropped with what the function said, on PostgreSQL 14 to 19.0. One
difference between majors showed up: on PostgreSQL 14 a generated column goes silently with the
column it reads, and from 15 on the DROP is refused. The function reads this from the catalogs, so
it follows the server it runs on.

What it cannot see: a function whose body is a string (PL/pgSQL, or SQL without `BEGIN ATOMIC`)
records no dependency, so it is not listed and breaks only when it next runs. Objects in other
databases and the application's own queries are not visible either.

## Script reader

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

## Reviewed forms beyond indexes, columns and constraints

Each group below was measured on PostgreSQL 14 to 19.0 with a second session and the relfilenode
before and after.

`DROP COLUMN`, `RENAME COLUMN` and `RENAME TABLE`: All three were
measured as `ACCESS EXCLUSIVE`, with no rewrite and no scan, on PostgreSQL 14 to 19.0. The dependent
view, index and trigger fixtures are in `test/19_drop_rename.sql`; each form has no single safer SQL,
so the command reader says `none` with the operational reason.

`TRUNCATE`, `DROP TABLE`, `REINDEX`, `REINDEX CONCURRENTLY` and `CREATE TRIGGER`.
`REINDEX TABLE` was measured as `SHARE` on the table (reads allowed, writes blocked, index rebuild),
and `REINDEX CONCURRENTLY` as `SHARE UPDATE EXCLUSIVE`; `CREATE TRIGGER` took `SHARE ROW EXCLUSIVE`.
`TRUNCATE` and `DROP TABLE` took `ACCESS EXCLUSIVE`. The fixture is
`test/20_truncate_drop_reindex_trigger.sql`. `REINDEX TABLE` prints the concurrent safe form; the
others have no single safer DDL and say so with their operational reason.

`ATTACH PARTITION`, `DETACH PARTITION`, `DETACH PARTITION CONCURRENTLY`,
`VACUUM FULL` and `CLUSTER`. The partition forms report both relation locks in their detail and
count blockers on both; `DETACH PARTITION` prints the concurrent form. `VACUUM FULL` and `CLUSTER`
rewrite the table and have no single safer SQL. The fixture is
`test/21_partition_maintenance.sql`.

`ALTER TYPE ... ADD VALUE`, `ALTER TABLE ... SET TABLESPACE`,
`ALTER TABLE ... SET LOGGED` and `ALTER TABLE ... SET UNLOGGED`. The enum form reports the type lock,
not a table lock; the other three report `ACCESS EXCLUSIVE` and a rewrite. None has a single safer
SQL. The fixture is `test/22_enum_tablespace_logged.sql`.

`REFRESH MATERIALIZED VIEW` and its concurrent form: The plain form
takes `ACCESS EXCLUSIVE` and changes the relfilenode; the concurrent form takes `EXCLUSIVE`, allows
reads, requires a unique index and changes the data without changing the relfilenode. It is the
printed safe form only when that index exists. The fixture is
`test/23_refresh_matview.sql`.

`REINDEX INDEX` and `REINDEX INDEX CONCURRENTLY`: The plain form takes
`ACCESS EXCLUSIVE` on the index and `SHARE` on its table; the concurrent form takes
`SHARE UPDATE EXCLUSIVE` on both, allows reads and writes, and refuses an explicit transaction. Both
rebuild the index and scan the table; neither changes the table relfilenode. The `rewrites` field for an index form refers to the index, which is rebuilt. The fixture is
`test/24_reindex_index.sql`.

Explicit variants: `ATTACH PARTITION ... DEFAULT`,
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
advice, the safer-command reader, the live-conflict reader and the dependents reader on a server in
recovery, and it does not create or write a user table.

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
git clone https://github.com/apjapj/pg_migration_guard
cd pg_migration_guard
sudo make install
```

```sql
CREATE EXTENSION pg_migration_guard;
```

<!-- BEGIN family section: generated from scripts/family.toml by scripts/family-section.py; edit the list, not this text -->
## The family

pg_migration_guard is one of a family of small, pure-SQL PostgreSQL extensions. Each one answers one question and installs on its own. Any combination can share a database. The family at the time of this release:

| Extension | Question it answers |
|---|---|
| [pg_lock_tree](https://github.com/apjapj/pg_lock_tree) | What is stuck right now? |
| [pg_bloat_cause](https://github.com/apjapj/pg_bloat_cause) | What is keeping dead rows from being cleaned up? |
| [pg_limit_runway](https://github.com/apjapj/pg_limit_runway) | Which hard limit will we hit next, and when? |
| **pg_migration_guard** (this extension) | Will this change lock production? |
| [pg_config_risk](https://github.com/apjapj/pg_config_risk) | Which setting is putting my data at risk? |
| [pg_query_regress](https://github.com/apjapj/pg_query_regress) | What got slower since yesterday? |
| [pg_index_waste](https://github.com/apjapj/pg_index_waste) | Which indexes cost more than they give? |
| [pg_slow_cause](https://github.com/apjapj/pg_slow_cause) | What in this plan is making the query slow? |
| [pg_wal_pressure](https://github.com/apjapj/pg_wal_pressure) | Why is WAL piling up? |
| [pg_lag_cause](https://github.com/apjapj/pg_lag_cause) | Why is the standby behind? |

The current list, the shared alert format and the reference listener are in [pg_incident_watch](https://github.com/apjapj/pg_incident_watch). That repository also has the script that installs the extensions together in one database and runs their tests.
<!-- END family section -->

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

The local Docker matrix in `ci/job.sh` covers 14 to 18 and 19.0 when available.
