# defects: re-injecting the bugs the tests already caught

Each pair here is one defect: `<id>.patch` reverses the fix against
`pg_migration_guard--0.1.0.sql`, and `<id>.meta` names the test that must fail while the patch is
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
