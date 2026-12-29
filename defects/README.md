# defects: re-injecting the bugs the tests already caught

Each pair here is one defect: `<id>.patch` reverses the fix against the default version's script,
`pg_migration_guard--0.2.0.sql`, and `<id>.meta` names the test that must fail while the patch is
applied. `scripts/check-defects.sh` runs the named test on the pristine tree (the control, which must
pass) and on the patched tree (which must fail), then reports how many recorded defects are still
caught.

```
make defects PG=14
make defects PG=18
```

A defect the suite no longer catches is a regression: the command exits non-zero. A defect that
cannot run is reported and never counted as caught.

| id | found | test |
|---|---|---|
| `oid-object-name` | Stage 3 live-conflict review, 2026-11-04 | `test/13_live_conflicts.sql` |
| `search-path` | 2026-11-07 audit fix | `test/26_audit_fixes.sql` |
| `normalise-literal` | 2026-11-07 audit fix | `test/26_audit_fixes.sql` |
| `multi-action` | 2026-11-07 audit fix | `test/26_audit_fixes.sql` |
| `foreign-key-parent` | 2026-11-07 audit fix | `test/26_audit_fixes.sql` |
| `reindex-index-table` | 2026-11-07 audit fix | `test/26_audit_fixes.sql` |
| `script-copy-raw` | 2026-11-07 audit fix | `test/26_audit_fixes.sql` |
| `variant-attach-default` | 2026-11-07 audit fix | `test/25_form_variants.sql` |
| `dependents-auto-blocks` | 0.2.0 dependents design check | `test/30_dependents.sql` |
| `dependents-view-rebuilt` | 0.2.0 ALTER COLUMN TYPE measurement | `test/30_dependents.sql` |
| `dependents-column-whole-table` | 0.2.0 dependents design check | `test/30_dependents.sql` |
| `dependents-row-type-column` | 0.2.0 release audit (MG-1) | `test/30_dependents.sql` |
| `search-path-schema-first` | 0.2.0 release audit (FAM-2), security | `test/31_search_path_plants.sql` |
| `names-extension-path` | 0.2.0 release audit (MG-5) | `test/31_search_path_plants.sql` |
