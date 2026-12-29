# pg_migration_guard changes

## 0.2.0 - 2026-12-29

- Security fix: in 0.1.0 every function listed the extension's schema ahead of `pg_catalog` in its
  `search_path`. Where ordinary roles can create objects in that schema (`public` before
  PostgreSQL 15, or any schema with such a grant), a function, operator or view created there
  under a catalog name could run inside a reader with the caller's rights, including a
  superuser's. Every function body now runs with `search_path = pg_catalog, pg_temp`; the
  one-argument readers have no `SET` clause but a SQL-standard body, so nothing in them is looked
  up at run time. `ALTER EXTENSION pg_migration_guard UPDATE` replaces every 0.1.0 function, so
  existing installs are fixed by the update. `test/31_search_path_plants.sql` plants functions,
  operators, views and types as an ordinary role, in the extension's schema and in a schema the
  caller lists first, and checks that none runs; recorded defect `search-path-schema-first`.
  Upgrade from 0.1.0 is recommended.
- Fix: the statement's unqualified table, index and type names were resolved in the extension's
  schema, not with the caller's `search_path` (0.1.0 did the same). With the same table name in two
  schemas of the caller's path, a reader could describe the wrong table: the dependents reader
  answered `none found` for a DROP COLUMN that PostgreSQL then refused because of a view. Names
  now resolve, and are rendered back, as the statement itself would be. Each reader has a
  two-argument form, `migration_guard(statement, search_path)` and so on, which the one-argument
  reader calls with the caller's path, and which a pipeline can call with an explicit path. A role
  needs `EXECUTE` on both forms (`INSTALL.md`). **After `ALTER EXTENSION pg_migration_guard UPDATE`,
  run the `GRANT` that the update prints as a WARNING for each role that could run the 0.1.0
  readers; until then those roles are refused.** The update does not grant it itself, because a
  grant made inside an extension script is left out by `pg_dump` and lost on restore. Recorded
  defect `names-extension-path`.
- What else a statement breaks: `migration_guard_dependents(statement)` lists, for `DROP TABLE`,
  `DROP COLUMN`, `DROP INDEX` and `ALTER COLUMN TYPE`, the objects that depend on what the statement
  removes or changes, read from `pg_depend`: views and materialized views, functions with a
  SQL-standard body, functions taking the table's row type, constraints (foreign keys from other
  tables included), indexes, triggers, policies, generated columns, owned sequences, partitions,
  inheritance children, statistics objects, publications, domains over the row type and columns
  that store it. Each row has a depth (a view on a view
  is depth 2), what it depends on, and an effect: `blocks`, `dropped with it` (silently, without
  CASCADE), `dropped by CASCADE` or, for ALTER COLUMN TYPE, `rebuilt`. DROP follows PostgreSQL's
  normal/automatic dependency rule; ALTER COLUMN TYPE verdicts are per kind of dependent (views,
  rules, SQL-body functions, triggers, policies, publication row filters and generated columns
  refuse the change, as does any table column storing the table's row type directly, as an array or
  through a domain; indexes, constraints, defaults and statistics objects are re-created). An index
  that belongs to a constraint is reported as blocked even with CASCADE, and DROP TABLE naming a view
  as failing. Nothing found gives one `none found` row; other forms return one `not checked` row. Blind spot, stated in the function and the README: a function whose body is a
  string (PL/pgSQL, or SQL without BEGIN ATOMIC) records no dependency and is not listed.
- `test/30_dependents.sql` runs each statement for real inside a rolled-back subtransaction and
  compares PostgreSQL's refusal or dropped set with the function's rows, on PostgreSQL 14 to 19.0.
  It recorded one difference between majors: on PostgreSQL 14 a generated column is dropped
  silently with the column it reads, from 15 on the DROP is refused; the function reads that from
  `pg_depend`, not from a version check.
- No table or form changes: `ALTER EXTENSION pg_migration_guard UPDATE` adds the dependents reader
  and the two-argument readers, and replaces the others with the two fixes above. `scripts/check-upgrade.sh` proves 0.1.0 plus the update and a fresh 0.2.0 have
  identical members, definitions, ACLs and comments; it and `scripts/check-uninstall.sh` now run in
  CI. The standby probe calls the new reader.
- Six new recorded defects (`dependents-auto-blocks`, `dependents-view-rebuilt`,
  `dependents-column-whole-table`, `dependents-row-type-column`, `search-path-schema-first`,
  `names-extension-path`); the existing defects now patch the 0.2.0 script. The template
  re-sync brings the defect runner that counts a test which stops on an ERROR as caught.

## 0.1.0 - 2026-12-27

The first public release.

- pg_lock_tree expansion, 2026-12-27: with pg_lock_tree installed, `migration_guard_conflicts()`
  reported "not established" on every call ("too few arguments for format()": the sibling query's
  inner `format()` left `%s` unescaped). Fixed; `test/29_sibling_measured.sql` asserts the measured
  root fields against a CI stand-in of pg_lock_tree, and `defects/lock-tree-format` puts the bug
  back. The same run showed `test/14` expected `root_depth = 0`; the column carries pg_lock_tree's
  `max_depth`, the deepest chain below the root, so one waiter is depth 1. Test 14 now expects 1
  and test 29 asserts it. Checked with pg_lock_tree 1.6.0 on PostgreSQL 19.0.
- Coverage pass, 2026-12-16: added a 124-statement real-migration corpus (`test/27_real_corpus.sql`)
  and a second-relation, pg_locks and relfilenode check on PostgreSQL 19.0 and 14.25. Fixed stable
  vs volatile ADD COLUMN defaults, identity/serial/stored generated columns (rewrite yes), virtual
  generated columns (PG 18+, no rewrite), unnamed primary-key/unique/check/foreign-key constraints,
  `ALTER TABLE IF EXISTS`, `NULLS NOT DISTINCT` before PG 15, TRUNCATE's relfilenode rewrite, and
  `DROP INDEX`/`CLUSTER` blocker coverage. Added `DROP CONSTRAINT` (14-19), PG 18 NOT NULL
  constraints (`add-not-null-valid`, `add-not-null-not-valid`, `validate-not-null`) and PG 19
  `REPACK` / `REPACK (CONCURRENTLY)`; 59 forms, 683 assertions. The corpus results and remaining
  ranked gaps are in `docs/coverage-2026-12-16.md`.
- Audit fixes, 2026-11-07: every extension function now pins `search_path`; the single-statement
  and script readers are quote-aware for comments and semicolons; multi-action `ALTER TABLE` is
  refused; `ADD FOREIGN KEY` and `REINDEX INDEX` carry the referenced table's lock and blockers;
  `certainty = depends` is returned when rewrite/scan are conditional; quoted identifiers with
  spaces are accepted; and the splitter no longer rejects COPY or backslash text inside literals.
 
- Stage 1: added `migration_guard_script(script)` and `migration_guard_script_text(script)`. The
  reader splits only what it can prove, returns one row per top-level statement, uses the reviewed
  form rows, flags the first dangerous statement and warns when locks are held until commit. The
  conservative splitter handles line and nested block comments, single and double quotes, dollar
  quotes and `E''` strings, and returns one `not established` row for procedural blocks, psql
  meta-commands, `COPY ... FROM STDIN`, unbalanced quoting and other uncertain input. No statement
  form is added in this stage and nothing is executed.
- Stage 2, first part: added `DROP COLUMN`, `RENAME COLUMN` and `RENAME TABLE`. Each was measured
  as `ACCESS EXCLUSIVE`, no rewrite and no scan, with a second session holding a conflicting lock,
  `pg_locks`, `relfilenode` before and after, blocker count and `would_wait` on PostgreSQL 14 to
  19rc1. Dependent view, index and trigger fixtures are in `test/19_drop_rename.sql`. The command
  reader returns `none` with the operational reason for all three. TRUNCATE, DROP TABLE, REINDEX and
  CREATE TRIGGER are not in this part.
- Stage 2, second part: added `TRUNCATE`, `DROP TABLE`, `REINDEX`, `REINDEX CONCURRENTLY` and
  `CREATE TRIGGER`. `REINDEX TABLE` measured as `SHARE`, `REINDEX CONCURRENTLY` as `SHARE UPDATE
  EXCLUSIVE`, `CREATE TRIGGER` as `SHARE ROW EXCLUSIVE`, and the two destructive forms as `ACCESS
  EXCLUSIVE`, on PostgreSQL 14 to 19rc1. `REINDEX TABLE` prints the concurrent safe form; the others
  return `none` with the operational reason. The fixture is
  `test/20_truncate_drop_reindex_trigger.sql`.
- Stage 2, third part: added `ATTACH PARTITION`, `DETACH PARTITION`, `DETACH PARTITION
  CONCURRENTLY`, `VACUUM FULL` and `CLUSTER`. The partition forms measure both relations and count
  blockers on both; `DETACH PARTITION` prints the concurrent form. `VACUUM FULL` and `CLUSTER`
  rewrite the table, and both have no single safer SQL. The fixture is
  `test/21_partition_maintenance.sql`.
- Stage 2, fourth part: added `ALTER TYPE ... ADD VALUE`, `ALTER TABLE ... SET TABLESPACE`,
  `ALTER TABLE ... SET LOGGED` and `ALTER TABLE ... SET UNLOGGED`. The enum form measures the
  `EXCLUSIVE` lock on the type, same-transaction use and rollback; the other three measure
  `ACCESS EXCLUSIVE`, relfilenode, rewrite and tablespace/persistence. None has a single safer SQL.
  The fixture is `test/22_enum_tablespace_logged.sql`.
- Materialized views: added `REFRESH MATERIALIZED VIEW` and `REFRESH MATERIALIZED VIEW
  CONCURRENTLY`. The plain form measures `ACCESS EXCLUSIVE` and a relfilenode change; the concurrent form
  measures `EXCLUSIVE`, allows reads, requires a unique index and keeps the relfilenode. The fixture is
  `test/23_refresh_matview.sql`.
- Index reindex: added `REINDEX INDEX` and `REINDEX INDEX CONCURRENTLY`. The plain form measures
  `ACCESS EXCLUSIVE` on the index and `SHARE` on the table; the concurrent form measures
  `SHARE UPDATE EXCLUSIVE` on the index, allows reads and writes, and refuses an explicit
  transaction. Both rebuild the index and scan the table; neither rewrites the table. The fixture is
  `test/24_reindex_index.sql`.
- Form variants: added explicit rows for `ATTACH PARTITION ... DEFAULT`, ordered and
  `IF NOT EXISTS` enum values, `TRUNCATE ... RESTART IDENTITY`, `TRUNCATE ... CASCADE`,
  `DROP TABLE ... CASCADE`, verbose table/index reindex, `VACUUM FULL` option lists and bare
  `CLUSTER`. The test measures each lock, rewrite and scan field; bare `CLUSTER` has no single
  target object. The fixture is `test/25_form_variants.sql`.

### Earlier development, 2026-10-26 (not released on its own)

- Skeleton only: control file, empty extension script, install and uninstall script pair, planned
  grants matrix, no-`PUBLIC` grant test, lint, PGXN metadata, CI and the negative contract check.
- Stage 2a: added `migration_guard(statement)`, `migration_guard_text(statement)` and the empty
  `migration_guard_forms` table. Every statement returns exactly one `not recognised` /
  `not established` row; no statement is executed. Added the hostile-input corpus and the
  no-`PUBLIC` grants assertions.
- Stage 2b: added the four index forms and the reviewed `CREATE INDEX`, `CREATE INDEX CONCURRENTLY`,
  `DROP INDEX` and `DROP INDEX CONCURRENTLY` rows. The readers report live blockers from `pg_locks`;
  no statement is executed. Added per-form lock-mode evidence over dblink and the
  with/without-`pg_read_all_stats` grants test.
- Stage 2c: added the five column forms for ADD COLUMN (none, constant and volatile default),
  ALTER COLUMN TYPE and SET NOT NULL. The readers report the reviewed lock, rewrite and scan fields;
  no statement is executed. Added per-form column lock-mode evidence over dblink.
- Stage 2d: added the ten constraint forms for CHECK, FOREIGN KEY, VALIDATE CONSTRAINT, PRIMARY KEY
  and UNIQUE, including `NOT VALID` and `USING INDEX`. `VALIDATE CONSTRAINT` resolves the type through
  `pg_constraint` and filters to CHECK/FK, so PG18 NOT NULL constraints are not confused. Added
  per-form lock-mode evidence, the nullable-column primary-key fixture and the constraint grants
  coverage.
- Stage 3 Act: added `migration_guard_command(statement)` for the proved safer forms, with exact
  rows, refusals, grants and no-execution canaries. The printed sequences were exercised in scratch
  sessions. Forms without a proved safer sequence on the major return `command = NULL` and
  `not established`.
- Stage 3 sequence evidence: proved the SET NOT NULL, ADD PRIMARY KEY and ADD UNIQUE sequences on
  PG 14 to 18. ADD COLUMN with a volatile default and ALTER COLUMN TYPE remain `command = NULL`,
  `not established` because their backfill/dual-write steps are application-specific.
- Stage 3 live conflicts: added `migration_guard_conflicts(statement)`, one row per session holding
  or waiting for a conflicting lock. The optional `pg_lock_tree` 1.3.0 sibling expands the rows
  with the root blocker, depth, longest wait and root hold from its documented readers; absent,
  older and unreadable states are named. The size estimate now reads `pg_class.relpages` instead of
  opening the relation, so the pre-flight check does not queue behind the waiter it reports.
- Stage 3 standby note and queue advice: added `migration_guard_advice(statement)` and
  `migration_guard_standby`, with one proved note per major and the `lock_timeout` form on every
  reviewed lock class. `migration_guard_text()` renders both. `ci/standby.sh` is the P1 physical
  standby fixture; it proves the read-only refusal, the AccessExclusiveLock replay conflict and the
  CREATE INDEX contrast on every major.
- Stage 4 command acceptance: added `test/16_command_coverage.sql` and the per-major acceptance record for the nine proved safer forms. The two application-specific forms remain `command = NULL`, `not established`.
- Stage 5 release checks: added `scripts/bench-overhead.sh` with a stated 20-column table and five-index fixture, a self-check, and the median of repeated `migration_guard()` and `migration_guard_text()` calls. The benchmark runs in `ci/job.sh` and both native CI install jobs. The existing upgrade and uninstall checks remain.
- Replication CI: added the physical-async (P1) executor and a read-only standby probe. The probe checks the reviewed forms, the per-major standby note, queue advice, the safer-command reader and the live-conflict reader on PostgreSQL 14 to 19rc1. The existing CI runner labels were not changed or migrated.
- No history or alert table; those arrive with later stages.

Security contact: security@slonik.vip.
