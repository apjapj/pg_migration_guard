# Using pg_migration_guard in a migration pipeline

This page shows how a migration pipeline can call the extension before a migration
runner applies a statement or a file. The examples use a scratch table
`orders (id integer primary key, status text not null default 'new')` and were run
on PostgreSQL 14, 18 and 19.0. The guard checks; the pipeline decides what to do
with the answer.

## 1. Grant the pipeline role

Create the migration-pipeline role outside this page, then grant it the objects in
the `INSTALL.md` grants matrix. With the extension installed in `public`, the two
statements are:

```sql
GRANT EXECUTE ON FUNCTION migration_guard(text), migration_guard_text(text), migration_guard_conflicts(text), migration_guard_advice(text), migration_guard_command(text), migration_guard_script(text), migration_guard_script_text(text), migration_guard_lock_name(text), migration_guard_lock_conflicts(text, text), migration_guard_lock_strength(text), migration_guard_lock_tree_roots(), migration_guard_queue_effect(text, boolean, boolean), migration_guard_normalise(text), migration_guard_split(text), migration_guard_blockers(oid, text), migration_guard_blockers2(oid, text, oid, text), migration_guard_blockers_type(oid, text), migration_guard_dependents(text), migration_guard(text, text), migration_guard_text(text, text), migration_guard_conflicts(text, text), migration_guard_advice(text, text), migration_guard_command(text, text), migration_guard_script(text, text), migration_guard_script_text(text, text), migration_guard_dependents(text, text) TO migration_pipeline;
GRANT SELECT ON TABLE migration_guard_forms, migration_guard_standby TO migration_pipeline;
```

Granting `pg_read_all_stats` is optional and only exposes other sessions' names and
queries. Without it, `blocker_count` and `would_wait` still work; session details are
reported as not established.

## 2. Check one statement

Use `migration_guard(statement)` for one statement. Read the columns that describe
the reviewed form separately from the columns that describe live sessions:

```sql
SELECT form, object_name, lock_mode, blocks_reads, blocks_writes,
       would_wait, blocker_count, certainty
FROM migration_guard('ALTER TABLE orders ADD COLUMN note text');
```

```text
         form          | object_name |    lock_mode     | blocks_reads | blocks_writes | would_wait | blocker_count | certainty
-----------------------+-------------+------------------+--------------+---------------+------------+---------------+-----------
 add-column-no-default | orders      | ACCESS EXCLUSIVE | t            | t             | f          |             0 | measured
(1 row)
```

*A non-blocking reviewed statement gives the other side of the distinction:*

```sql
SELECT form, object_name, lock_mode, blocks_reads, blocks_writes,
       would_wait, blocker_count, certainty
FROM migration_guard('CREATE INDEX CONCURRENTLY orders_status_idx ON orders (status)');
```

```text
           form            | object_name |       lock_mode        | blocks_reads | blocks_writes | would_wait | blocker_count | certainty
---------------------------+-------------+------------------------+--------------+---------------+------------+---------------+-----------
 create-index-concurrently | orders      | SHARE UPDATE EXCLUSIVE | f            | f             | f          |             0 | measured
(1 row)
```

The columns to fail on depend on the database:

- `blocks_reads` and `blocks_writes` come from the reviewed form. They describe the
  lock the statement takes, not what is happening now. On an empty CI database
  `would_wait` is `f` even for `ACCESS EXCLUSIVE`, so fail on `blocks_reads OR
  blocks_writes` there as well.
- `would_wait` and `blocker_count` come from `pg_locks` and describe live sessions at
  check time. On a database with traffic, fail or alert on `would_wait` as an
  additional check. With another session holding `LOCK TABLE orders IN ACCESS SHARE
  MODE`, the same query returns `would_wait = t` and `blocker_count = 1`.
- `form = 'not recognised'` or a `certainty` other than `measured` is not a pass. Stop
  and route the statement to a human. The next section shows both cases.

This is a pre-flight snapshot, not a monitor. Sessions that arrive after the check
are not seen; a standby replay lock and a trigger locking another table are outside
what this call measures.

## 3. Check a whole migration file

Pass the file text to `migration_guard_script(script)` for rows and to
`migration_guard_script_text(script)` for the rendered plan. One way to pass a file
in `psql` is a variable:

```sql
-- migration.sql:
BEGIN;
ALTER TABLE orders ADD COLUMN note text;
ALTER TABLE orders ADD COLUMN flag boolean;
COMMIT;
```

```bash
psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" \
  -v script="$(cat migration.sql)" <<'SQL'
SELECT statement_no, form, object_name, lock_mode, blocks_reads,
       blocks_writes, dangerous, lock_held_until_commit, certainty
FROM migration_guard_script(:'script')
ORDER BY statement_no;

SELECT migration_guard_script_text(:'script');
SQL
```

The rows for this file are:

```text
 statement_no |         form          | object_name |    lock_mode     | blocks_reads | blocks_writes | dangerous | lock_held_until_commit | certainty
--------------+-----------------------+-------------+------------------+--------------+---------------+-----------+------------------------+-----------
            1 | transaction-control   |             |                  | f            | f             | f         | not applicable         | measured
            2 | add-column-no-default | orders      | ACCESS EXCLUSIVE | t            | t             | t         | yes                    | measured
            3 | add-column-no-default | orders      | ACCESS EXCLUSIVE | t            | t             | f         | yes                    | measured
            4 | transaction-control   |             |                  | f            | f             | f         | not applicable         | measured
(4 rows)
```

The text reader renders the same rows and the transactions notes:

```text
statement 1: transaction-control; lock=-; blocks reads=false, writes=false; dangerous=false; held until commit=not applicable; opens an explicit transaction; locks after it are held until COMMIT
statement 2: add-column-no-default on orders; lock=ACCESS EXCLUSIVE; blocks reads=true, writes=true; dangerous=true; held until commit=yes; add-column-no-default on note; ; safer: none; evidence: test/04_column_forms.sql; blockers: 0; inside an explicit transaction: this lock is held until COMMIT; a short statement followed by a long one keeps this lock queue open
statement 3: add-column-no-default on orders; lock=ACCESS EXCLUSIVE; blocks reads=true, writes=true; dangerous=false; held until commit=yes; add-column-no-default on flag; ; safer: none; evidence: test/04_column_forms.sql; blockers: 0; inside an explicit transaction: this lock is held until COMMIT; a short statement followed by a long one keeps this lock queue open
statement 4: transaction-control; lock=-; blocks reads=false, writes=false; dangerous=false; held until commit=not applicable; closes the explicit transaction; locks from the statements before it are released
```

What the flags mean:

- `dangerous` marks the first statement whose reviewed lock blocks reads or writes.
  In the example statement 2 is marked `t`; statement 3 also blocks both, but is
  marked `f` because it is not the first. A later statement in the same file is still
  in the rows and must still be judged by the pipeline.
- `lock_held_until_commit = yes` means the statement is inside an explicit `BEGIN`
  and `COMMIT` in the file. Its lock is held until that commit, and a short statement
  followed by a long one keeps the first lock queue open. A script with no transaction
  control reports `not established`:

```sql
SELECT statement_no, form, object_name, dangerous, lock_held_until_commit, certainty
FROM migration_guard_script('ALTER TABLE orders ADD COLUMN note text; ALTER TABLE orders ADD COLUMN flag boolean;')
ORDER BY statement_no;
```

```text
 statement_no |         form          | object_name | dangerous | lock_held_until_commit | certainty
--------------+-----------------------+-------------+-----------+------------------------+-----------
            1 | add-column-no-default | orders      | t         | not established        | measured
            2 | add-column-no-default | orders      | f         | not established        | measured
(2 rows)
```

In that case the warning says that if the caller wraps the script in one transaction,
every lock is held until commit. The caller's transaction is not assumed.

The splitter is conservative. Procedural blocks, function bodies, `COPY ... FROM
STDIN`, psql meta-commands and uncertain quoting answer `not established` rather than
guessing. Forms outside the reviewed table answer `not recognised`.

## 4. Turn the answer into a non-zero exit status

A non-interactive `psql` step can stop on the first blocking, unrecognised or
not-measured answer. Save the following as a here-document, or run it directly with a
statement in `stmt`:

```bash
psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" \
  -v stmt='ALTER TABLE orders ADD COLUMN note text' <<'SQL'
SELECT form, object_name, lock_mode, blocks_reads, blocks_writes, would_wait, certainty
FROM migration_guard(:'stmt');

SELECT coalesce(bool_and(
         form <> 'not recognised'
         AND certainty = 'measured'
         AND NOT coalesce(blocks_reads, false)
         AND NOT coalesce(blocks_writes, false)
         AND NOT coalesce(would_wait, false)), false)::int AS allowed
FROM migration_guard(:'stmt') \gset
\if :allowed
  \echo 'guard: proceed to the migration runner'
\else
  \echo 'guard: stop and route this statement to a human'
  SELECT 1 / 0;
\endif
SQL
```

For the blocking statement the first query prints the row, then the check prints the
stop message and deliberately fails:

```text
guard: stop and route this statement to a human
ERROR:  division by zero
```

The exit statuses observed on PostgreSQL 14, 18 and 19.0 were:

| Statement | Result | Exit status |
| :-- | :-- | :-- |
| `ALTER TABLE orders ADD COLUMN note text` | `blocks_reads = t`, `blocks_writes = t`; check stops | `3` |
| `CREATE INDEX CONCURRENTLY orders_status_idx ON orders (status)` | `blocks_reads = f`, `blocks_writes = f`, `would_wait = f`; check passes | `0` |
| `UPDATE orders SET status = 'closed'` | `form = not recognised`, `certainty = not established`; check stops | `3` |

`psql` exits `3` when a script error is reached with `ON_ERROR_STOP=1`. The status is
the pipeline's contract with the runner: nonzero stops the runner, zero lets it
continue. Add `would_wait` when the target database has live traffic; on an empty CI
database it is `f` even for a blocking form.

## 5. Not recognised and not established are stops

They are not passes. Show the detection in the output and route the statement to a
human instead of retrying or ignoring it:

```sql
SELECT form, certainty, detail
FROM migration_guard('UPDATE orders SET status = ''closed''');
```

```text
      form      |    certainty    |                detail
----------------+-----------------+---------------------------------------
 not recognised | not established | no proved form matches this statement
(1 row)
```

A script the splitter cannot prove returns one `not established` row with the reason:

```sql
SELECT statement_no, form, certainty, detail
FROM migration_guard_script('DO $$ BEGIN PERFORM 1; END $$;');
```

```text
 statement_no |      form       |    certainty    |                             detail
--------------+-----------------+-----------------+-----------------------------------------------------------------
            1 | not established | not established | a procedural block or function body is not split with certainty
(1 row)
```

Both cases fail the `allowed` check in section 4 with exit status `3`. A human then
decides whether the statement is a reviewed form that needs a separate pipeline step
or a change that should not go through this pre-flight check.

## 6. The guard does not run the statement or the file

`migration_guard` and `migration_guard_script` only read catalogs and return rows;
they never execute the supplied SQL. Prove it with a canary table and a file that
would drop it and alter `orders`:

```sql
CREATE TABLE guard_canary (id integer);
```

```sql
-- migration.sql:
DROP TABLE guard_canary;
ALTER TABLE orders ADD COLUMN note text;
```

```bash
psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" \
  -v script="$(cat migration.sql)" <<'SQL'
SELECT statement_no, form, object_name, dangerous, lock_held_until_commit
FROM migration_guard_script(:'script') ORDER BY statement_no;
SELECT to_regclass('guard_canary') IS NOT NULL AS canary_still_there,
       EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_name = 'orders' AND column_name = 'note') AS note_added;
SQL
```

```text
 statement_no |         form          |  object_name  | dangerous | lock_held_until_commit
--------------+-----------------------+---------------+-----------+------------------------
            1 | drop-table            | guard_canary  | t         | not established
            2 | add-column-no-default | orders        | f         | not established
(2 rows)

 canary_still_there | note_added
--------------------+------------
 t                  | f
(1 row)
```

The canary still exists and the column was not added. The migration runner still runs
the file afterwards. With `psql` standing in for the runner in this test:

```bash
psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" -f migration.sql
```

```text
DROP TABLE
ALTER TABLE
```

A final check now shows `to_regclass('guard_canary') IS NULL` and `note_added = t`.
The guard is a pre-flight answer; it is not the migration runner and it does not
replace the runner's apply step.

## 7. Calling the guard from migration runners

The extension has no runner plugin and does not parse runner migration files. Each
recipe below uses a pre-migration hook documented by that runner and supplies SQL
text to the guard function. These are documentation-based recipes, not run here; the
SQL functions they call were tested above.

### Flyway

*From the runner's documentation, not run here.* Flyway's `beforeMigrate` callback
runs before `migrate`, and SQL callbacks can be discovered through
`callbackLocations`. Put a check in `callbacks/beforeMigrate.sql` (with
`callbackLocations` containing `filesystem:callbacks`). Replace the guarded SQL with
the SQL for the release:

```sql
SELECT 1 / CASE WHEN count(*) = 0 THEN 1 ELSE 0 END AS guard_ok
FROM migration_guard_script($sql$
  ALTER TABLE orders ADD COLUMN note text;
$sql$) AS r
WHERE r.form = 'not recognised'
   OR r.certainty <> 'measured'
   OR coalesce(r.blocks_reads, false)
   OR coalesce(r.blocks_writes, false)
   OR coalesce(r.would_wait, false);
```

The callback returns `1` when every row is reviewed, measured and non-blocking, and
fails with division by zero when one row needs a human. Flyway aborts the migrate
operation on the callback error.

### Liquibase

*From the runner's documentation, not run here.* A changelog-level `preConditions`
block is evaluated before changesets run, and `onFail: HALT` is the default. This
YAML recipe uses `sqlCheck`, which requires a single row and single value, with
`expectedResult: 0`:

```yaml
databaseChangeLog:
  - preConditions:
      - onFail: HALT
      - sqlCheck:
          expectedResult: 0
          sql: >-
            SELECT count(*)
            FROM migration_guard_script($sql$
              ALTER TABLE orders ADD COLUMN note text;
            $sql$) AS r
            WHERE r.form = 'not recognised'
               OR r.certainty <> 'measured'
               OR coalesce(r.blocks_reads, false)
               OR coalesce(r.blocks_writes, false)
               OR coalesce(r.would_wait, false)
  - changeSet:
      id: 1
      author: example
      changes:
        - sql:
            sql: ALTER TABLE orders ADD COLUMN note text;
```

A count of `0` passes validation; any violation makes the count nonzero and halts the
changelog before the changesets run.

### Alembic

*From the runner's documentation, not run here.* Alembic's generated `env.py` is
customizable, and `run_migrations_online()` calls `context.run_migrations()` after
opening the connection. Insert this guard before `context.run_migrations()` and pass
the SQL text you are about to apply:

```python
from sqlalchemy import text

pending_sql = """
ALTER TABLE orders ADD COLUMN note text;
"""

rows = connection.execute(
    text("""
        SELECT form, certainty, blocks_reads, blocks_writes, would_wait
        FROM migration_guard_script(:sql)
    """),
    {"sql": pending_sql},
).mappings().all()

if any(
    r["form"] == "not recognised"
    or r["certainty"] != "measured"
    or r["blocks_reads"]
    or r["blocks_writes"]
    or r["would_wait"]
    for r in rows
):
    raise RuntimeError("migration guard stopped this SQL; route it to a human")
```

Raising stops `env.py` before `context.run_migrations()` applies the migration. This
checks SQL text you supply; Alembic Python operations are not parsed.

### Django

*From the runner's documentation, not run here.* Django sends the `pre_migrate`
signal from the `migrate` command before it starts to install an application. Connect
a receiver in `AppConfig.ready()` and raise from the receiver to abort `migrate`:

```python
from django.apps import AppConfig
from django.db import connections
from django.db.models.signals import pre_migrate

PENDING_SQL = """
ALTER TABLE orders ADD COLUMN note text;
"""


def guard_before_migrate(sender, using="default", **kwargs):
    with connections[using].cursor() as cursor:
        cursor.execute(
            """
            SELECT form, certainty, blocks_reads, blocks_writes, would_wait
            FROM migration_guard_script(%s)
            """,
            [PENDING_SQL],
        )
        rows = cursor.fetchall()
    if any(
        row[0] == "not recognised"
        or row[1] != "measured"
        or row[2]
        or row[3]
        or row[4]
        for row in rows
    ):
        raise RuntimeError("migration guard stopped this SQL; route it to a human")


class MyAppConfig(AppConfig):
    name = "myapp"

    def ready(self):
        pre_migrate.connect(guard_before_migrate)
```

The receiver runs once for each application in the migrate plan; raising aborts the
`migrate` command before the application's migrations are installed. Django's ORM
migration operations are not SQL text, so this checks the SQL string supplied to the
guard.

Not every runner documents a pre-migration hook; only hooks confirmed by the runner's
own documentation are shown here. For any runner, the guard remains a pre-flight
reader that never executes the migration.
