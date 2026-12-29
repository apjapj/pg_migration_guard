-- Run in each fresh database before CREATE EXTENSION pg_migration_guard by scripts/check-defects.sh:
-- the tests that queue a second session use dblink.
CREATE EXTENSION dblink;
