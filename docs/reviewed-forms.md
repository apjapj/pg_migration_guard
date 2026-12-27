# Reviewed statement forms

**Exported from `migration_guard_forms` on PostgreSQL 19.0, 2026-12-16.**

This is the reviewed product table, not a parser. Each row is present only for the PostgreSQL
majors in its range; a form outside its range answers `not recognised`. The evidence pointer is
the fixture that proves the row on every major in that range.

| Form | Lock mode | Rewrite | Scan | Evidence | Majors |
| :-- | :-- | :-- | :-- | :-- | :-- |
| `add-check-not-valid` | `ACCESS EXCLUSIVE` | no | no | `test/08_constraint_forms.sql` | 14-19 |
| `add-check-valid` | `ACCESS EXCLUSIVE` | no | yes | `test/08_constraint_forms.sql` | 14-19 |
| `add-column-constant-default` | `ACCESS EXCLUSIVE` | no | no | `test/04_column_forms.sql` | 14-19 |
| `add-column-generated` | `ACCESS EXCLUSIVE` | yes | yes | `test/27_real_corpus.sql` | 14-19 |
| `add-column-no-default` | `ACCESS EXCLUSIVE` | no | no | `test/04_column_forms.sql` | 14-19 |
| `add-column-stable-default` | `ACCESS EXCLUSIVE` | no | no | `test/27_real_corpus.sql` | 14-19 |
| `add-column-virtual-generated` | `ACCESS EXCLUSIVE` | no | no | `test/27_real_corpus.sql` | 18-19 |
| `add-column-volatile-default` | `ACCESS EXCLUSIVE` | yes | yes | `test/04_column_forms.sql` | 14-19 |
| `add-foreign-key-not-valid` | `SHARE ROW EXCLUSIVE` | no | no | `test/08_constraint_forms.sql` | 14-19 |
| `add-foreign-key-valid` | `SHARE ROW EXCLUSIVE` | no | yes | `test/08_constraint_forms.sql` | 14-19 |
| `add-not-null-not-valid` | `ACCESS EXCLUSIVE` | no | no | `test/28_coverage_families.sql` | 18-19 |
| `add-not-null-valid` | `ACCESS EXCLUSIVE` | no | yes | `test/28_coverage_families.sql` | 18-19 |
| `add-primary-key` | `ACCESS EXCLUSIVE` | no | yes | `test/08_constraint_forms.sql` | 14-19 |
| `add-primary-key-using-index` | `ACCESS EXCLUSIVE` | no | no | `test/08_constraint_forms.sql` | 14-19 |
| `add-unique` | `ACCESS EXCLUSIVE` | no | yes | `test/08_constraint_forms.sql` | 14-19 |
| `add-unique-using-index` | `ACCESS EXCLUSIVE` | no | no | `test/08_constraint_forms.sql` | 14-19 |
| `alter-column-type` | `ACCESS EXCLUSIVE` | depends | depends | `test/04_column_forms.sql` | 14-19 |
| `alter-type-add-value` | `EXCLUSIVE` | no | no | `test/22_enum_tablespace_logged.sql` | 14-19 |
| `alter-type-add-value-if-not-exists` | `EXCLUSIVE` | no | no | `test/25_form_variants.sql` | 14-19 |
| `alter-type-add-value-ordered` | `EXCLUSIVE` | no | no | `test/25_form_variants.sql` | 14-19 |
| `attach-partition` | `SHARE UPDATE EXCLUSIVE` | no | depends | `test/21_partition_maintenance.sql` | 14-19 |
| `attach-partition-default` | `SHARE UPDATE EXCLUSIVE` | no | no | `test/25_form_variants.sql` | 14-19 |
| `cluster` | `ACCESS EXCLUSIVE` | yes | yes | `test/21_partition_maintenance.sql` | 14-19 |
| `cluster-all` | `ACCESS EXCLUSIVE` | yes | yes | `test/25_form_variants.sql` | 14-19 |
| `create-index` | `SHARE` | no | yes | `test/02_index_forms.sql` | 14-19 |
| `create-index-concurrently` | `SHARE UPDATE EXCLUSIVE` | no | yes | `test/02_index_forms.sql` | 14-19 |
| `create-trigger` | `SHARE ROW EXCLUSIVE` | no | no | `test/20_truncate_drop_reindex_trigger.sql` | 14-19 |
| `detach-partition` | `ACCESS EXCLUSIVE` | no | no | `test/21_partition_maintenance.sql` | 14-19 |
| `detach-partition-concurrently` | `SHARE UPDATE EXCLUSIVE` | no | no | `test/21_partition_maintenance.sql` | 14-19 |
| `drop-column` | `ACCESS EXCLUSIVE` | no | no | `test/19_drop_rename.sql` | 14-19 |
| `drop-constraint` | `ACCESS EXCLUSIVE` | no | no | `test/28_coverage_families.sql` | 14-19 |
| `drop-index` | `ACCESS EXCLUSIVE` | no | no | `test/02_index_forms.sql` | 14-19 |
| `drop-index-concurrently` | `SHARE UPDATE EXCLUSIVE` | no | no | `test/02_index_forms.sql` | 14-19 |
| `drop-table` | `ACCESS EXCLUSIVE` | no | no | `test/20_truncate_drop_reindex_trigger.sql` | 14-19 |
| `drop-table-cascade` | `ACCESS EXCLUSIVE` | no | no | `test/25_form_variants.sql` | 14-19 |
| `refresh-materialized-view` | `ACCESS EXCLUSIVE` | yes | yes | `test/23_refresh_matview.sql` | 14-19 |
| `refresh-materialized-view-concurrently` | `EXCLUSIVE` | no | yes | `test/23_refresh_matview.sql` | 14-19 |
| `reindex` | `SHARE` | no | yes | `test/20_truncate_drop_reindex_trigger.sql` | 14-19 |
| `reindex-concurrently` | `SHARE UPDATE EXCLUSIVE` | no | yes | `test/20_truncate_drop_reindex_trigger.sql` | 14-19 |
| `reindex-index` | `ACCESS EXCLUSIVE` | yes | yes | `test/24_reindex_index.sql` | 14-19 |
| `reindex-index-concurrently` | `SHARE UPDATE EXCLUSIVE` | yes | yes | `test/24_reindex_index.sql` | 14-19 |
| `reindex-verbose-index` | `ACCESS EXCLUSIVE` | yes | yes | `test/25_form_variants.sql` | 14-19 |
| `reindex-verbose-table` | `SHARE` | no | yes | `test/25_form_variants.sql` | 14-19 |
| `rename-column` | `ACCESS EXCLUSIVE` | no | no | `test/19_drop_rename.sql` | 14-19 |
| `rename-table` | `ACCESS EXCLUSIVE` | no | no | `test/19_drop_rename.sql` | 14-19 |
| `repack` | `ACCESS EXCLUSIVE` | yes | yes | `test/28_coverage_families.sql` | 19-19 |
| `repack-concurrently` | `SHARE UPDATE EXCLUSIVE` | yes | yes | `test/28_coverage_families.sql` | 19-19 |
| `set-logged` | `ACCESS EXCLUSIVE` | yes | yes | `test/22_enum_tablespace_logged.sql` | 14-19 |
| `set-not-null` | `ACCESS EXCLUSIVE` | no | yes | `test/04_column_forms.sql` | 14-19 |
| `set-tablespace` | `ACCESS EXCLUSIVE` | yes | yes | `test/22_enum_tablespace_logged.sql` | 14-19 |
| `set-unlogged` | `ACCESS EXCLUSIVE` | yes | yes | `test/22_enum_tablespace_logged.sql` | 14-19 |
| `truncate` | `ACCESS EXCLUSIVE` | yes | no | `test/20_truncate_drop_reindex_trigger.sql` | 14-19 |
| `truncate-cascade` | `ACCESS EXCLUSIVE` | yes | no | `test/25_form_variants.sql` | 14-19 |
| `truncate-restart-identity` | `ACCESS EXCLUSIVE` | yes | no | `test/25_form_variants.sql` | 14-19 |
| `vacuum-full` | `ACCESS EXCLUSIVE` | yes | yes | `test/21_partition_maintenance.sql` | 14-19 |
| `vacuum-full-options` | `ACCESS EXCLUSIVE` | yes | yes | `test/25_form_variants.sql` | 14-19 |
| `validate-check` | `SHARE UPDATE EXCLUSIVE` | no | yes | `test/08_constraint_forms.sql` | 14-19 |
| `validate-foreign-key` | `SHARE UPDATE EXCLUSIVE` | no | yes | `test/08_constraint_forms.sql` | 14-19 |
| `validate-not-null` | `SHARE UPDATE EXCLUSIVE` | no | yes | `test/28_coverage_families.sql` | 18-19 |

`depends` means the reviewed row names a condition the catalog could not resolve from the statement;
the reader says `depends` or `not established` rather than guessing. `yes` and `no` are the
observed result on every major in the range.

For index forms, `Rewrite` describes the index named in the form: `yes` means the index is rebuilt;
the table relfilenode is unchanged. This is why `reindex-index` can say `yes` while the README says
the table is not rewritten.

For `truncate`, `truncate-restart-identity` and `truncate-cascade`, `Rewrite = yes` records the
new relfilenode observed for the replacement empty storage, not a row-by-row copy.

The second-relation lock is stored in `migration_guard_forms.second_lock_mode` for the partition,
`ADD FOREIGN KEY`, `REINDEX INDEX`, `DROP INDEX` and `DROP INDEX CONCURRENTLY` forms; the reader
names it in `detail` and counts blockers on both relations.
