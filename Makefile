EXTENSION = pg_migration_guard
DATA      = pg_migration_guard--0.1.0.sql pg_migration_guard--0.1.0--0.2.0.sql pg_migration_guard--0.2.0.sql
PGFILEDESC = "pg_migration_guard - will this change lock production?"

PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)

TESTDB ?= postgres
PG ?= 18

prove:
	pg_prove --dbname $(TESTDB) test/*.sql

lint:
	./scripts/lint.sh

check-contract:
	./scripts/check-contract.sh

check-upgrade:
	./scripts/check-upgrade.sh

check-uninstall:
	./scripts/check-uninstall.sh

# The pre-flight overhead benchmark: one migration_guard() and migration_guard_text() call beside a
# hand-written catalog count, median of N calls over a stated rolled-back fixture.
bench-overhead:
	./scripts/bench-overhead.sh --force $(if $(N),--repeat=$(N),)

defects:
	./scripts/check-defects.sh $(PG)

.PHONY: prove lint check-contract check-upgrade check-uninstall bench-overhead defects
