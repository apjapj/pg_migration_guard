# Installing pg_migration_guard

**For: whoever installs it and whoever grants a migration pipeline access to it.**

## Requirements

| | |
|---|---|
| PostgreSQL | **14 or later.** |
| Preloaded libraries | None. Pure SQL, no restart. |
| Privileges to install | A superuser, for `CREATE EXTENSION`. |
| Reads | `pg_class`, `pg_namespace`, `pg_locks`, `pg_stat_activity`, and the extension's forms table. `pg_read_all_stats` is optional for other sessions' names and queries. |

## Install

```bash
git clone <this repository>
cd pg_migration_guard
sudo make install
```

```sql
CREATE EXTENSION pg_migration_guard;
```

The extension files must be on the server. Managed services that do not allow this are not promised.

## Alternative script pair

After `make install`, the same extension can be created or removed with:

```bash
psql -f scripts/sql/install.sql
psql -f scripts/sql/uninstall.sql
```

## Grants matrix

**v0.1.0 plus Stages 1 and 2 of 0.2** creates the readers, the live-conflict and advice readers, the
command reader, the script readers and the fifty-nine reviewed index, column, constraint, drop,
rename, truncate, drop-table, reindex, trigger, partition, maintenance, enum, tablespace,
materialized-view, index-reindex, form-variant, stable/generated-column, DROP CONSTRAINT, PG 18
NOT NULL constraint and PG 19 REPACK rows; the command reader covers the proved safer sequences. The 0.2 stage is in the tree, not released. Unrecognised statements return one `not recognised` / `not established` row; unproved
safer sequences return no command. The matrix is the shape for later forms. A worked example of the
pipeline-role grant and a non-interactive check is in [docs/pipeline-use.md](docs/pipeline-use.md).

| Object | Grant | Why | Without it |
|---|---|---|---|
| `CREATE EXTENSION` | superuser | installs the extension files | refused |
| `migration_guard(statement)`, `migration_guard_text(statement)` | `EXECUTE` to the migration-pipeline role | the per-action findings and rendered text | refused |
| `migration_guard_conflicts(statement)` | `EXECUTE` to the migration-pipeline role | one row per live holder or waiter that conflicts with the statement | refused |
| `migration_guard_advice(statement)` | `EXECUTE` to the migration-pipeline role | the queue-effect note and the per-major standby note | refused |
| `migration_guard_command(statement)` | `EXECUTE` to the migration-pipeline role | the safer statement or staged sequence | refused |
| `migration_guard_script(script)`, `migration_guard_script_text(script)` | `EXECUTE` to the migration-pipeline role | the whole-script rows and the rendered script plan | refused |
| `migration_guard_lock_name(text)`, `migration_guard_lock_conflicts(text, text)`, `migration_guard_lock_strength(text)`, `migration_guard_lock_tree_roots()`, `migration_guard_queue_effect(text, boolean, boolean)`, `migration_guard_normalise(text)`, `migration_guard_split(text)`, `migration_guard_blockers(oid, text)`, `migration_guard_blockers2(oid, text, oid, text)`, `migration_guard_blockers_type(oid, text)` | `EXECUTE` to the migration-pipeline role | the helpers the readers call with the caller's rights | the reader is refused |
| `migration_guard_forms`, `migration_guard_standby` | `SELECT` to the migration-pipeline role | the reviewed forms and the proved per-major standby note | no recognised form or no standby note |
| `pg_read_all_stats` | migration-pipeline role, optional | names and queries of other sessions | the blocker count and `would_wait` remain; session details are not established |
| `pg_lock_tree` 1.3.0 or later | optional sibling | root blocker, depth, longest wait and root hold | the basic conflict rows are complete and say `not installed` |

No extension-owned table or function may be readable or writable by `PUBLIC`. The stage 1 grant test
asserts that default in the installed catalogs. Everything runs with the caller's rights and nothing
is `SECURITY DEFINER`. The tool never writes a user table and never runs DDL.

## Uninstall

```sql
DROP EXTENSION pg_migration_guard;
```

There is no sampled history or alert table to lose.

## What it never does

It never runs the statement, stores the statement, changes a setting, or says "safe". It may print a
safer statement for a human or pipeline to run; it does not execute it.
