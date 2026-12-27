#!/usr/bin/env bash
# bench-overhead.sh: what one pre-flight read costs, beside a hand-written catalog lookup.
#
# Why this exists. Stage 5 needs a benchmark with a stated fixture and a self-check, not a number
# asserted in a document. The fixture is created inside one transaction and rolled back, so it
# leaves no table or index behind.
#
# What is measured. The median of N calls to migration_guard() and migration_guard_text(), plus a
# hand-written pg_class count over the same table. The baseline answers a smaller question and is a
# floor, not an equal. Each timed statement returns one integer.
#
# The fixture. One table with 20 columns and five indexes. The statement is ADD COLUMN without a
# default, which is a reviewed form; the self-check requires that form and a blocker count of zero
# before anything is timed.
#
# Usage:
#   ./scripts/bench-overhead.sh                 # median of 20 calls
#   ./scripts/bench-overhead.sh --repeat=10
#   ./scripts/bench-overhead.sh --force         # required: it creates and drops its own fixture
set -uo pipefail
cd "$(dirname "$0")/.."

PSQL=${PSQL:-psql}
PGDATABASE=${PGDATABASE:-postgres}
export PGDATABASE
repeat=20
force=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --repeat=*) repeat="${1#*=}" ;;
        --force)    force=1 ;;
        -h|--help)  sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
    esac
    shift
done
case "$repeat" in ''|*[!0-9]*) echo "repeat must be a positive integer" >&2; exit 2 ;; esac
[ "$repeat" -gt 0 ] || { echo "repeat must be a positive integer" >&2; exit 2; }
if [ "$force" -ne 1 ]; then
    cat >&2 <<'MSG'
  This script creates a fixture table and five indexes inside a transaction and rolls them back.
  Pass --force to confirm.
MSG
    exit 2
fi

q() { "$PSQL" -X -q -v ON_ERROR_STOP=1 -At -d "$PGDATABASE" -c "$1"; }
if [ "$(q "SELECT count(*) FROM pg_extension WHERE extname='pg_migration_guard'")" != 1 ]; then
    echo "  pg_migration_guard is not installed in $PGDATABASE" >&2
    exit 1
fi
version=$(q "SELECT current_setting('server_version')")
printf '\n  \033[1mpg_migration_guard pre-flight benchmark\033[0m\n'
printf '  server %s, database %s, median of %s calls\n' "$version" "$PGDATABASE" "$repeat"
printf '  fixture: one 20-column table, five indexes, ADD COLUMN without a default; rolled back\n\n'

sql=$(mktemp); out=$(mktemp)
cleanup() { rm -f "$sql" "$out" "$out.times"; }
trap cleanup EXIT
{
    printf 'BEGIN;\n'
    printf 'CREATE TABLE mg_bench_fixture ('
    for i in $(seq 1 20); do [ "$i" -gt 1 ] && printf ', '; printf 'c%s integer' "$i"; done
    printf ');\n'
    for i in $(seq 1 5); do printf 'CREATE INDEX mg_bench_fixture_%s ON mg_bench_fixture (c%s);\n' "$i" "$i"; done
    printf "DO \$check\$\nDECLARE r record;\nBEGIN\n  SELECT form, blocker_count INTO r FROM public.migration_guard('ALTER TABLE mg_bench_fixture ADD COLUMN x integer');\n  IF r.form IS DISTINCT FROM 'add-column-no-default' OR r.blocker_count IS DISTINCT FROM 0 THEN\n    RAISE EXCEPTION 'fixture wrong: form=%% blockers=%%', r.form, r.blocker_count;\n  END IF;\nEND\n\$check\$;\n"
    printf '\\timing on\n'
    for _ in $(seq 1 "$repeat"); do printf "SELECT count(*) FROM public.migration_guard('ALTER TABLE mg_bench_fixture ADD COLUMN x integer');\n"; done
    for _ in $(seq 1 "$repeat"); do printf "SELECT count(*) FROM public.migration_guard_text('ALTER TABLE mg_bench_fixture ADD COLUMN x integer');\n"; done
    for _ in $(seq 1 "$repeat"); do printf "SELECT count(*) FROM pg_class WHERE relname = 'mg_bench_fixture';\n"; done
    printf '\\timing off\nROLLBACK;\n'
} > "$sql"

if ! "$PSQL" -X -q -A -t -v ON_ERROR_STOP=1 -d "$PGDATABASE" -f "$sql" > "$out" 2>&1; then
    cat "$out" >&2
    echo "  the benchmark fixture or read failed; no timing is reported" >&2
    exit 1
fi
grep '^Time:' "$out" | sed 's/^Time: //; s/ ms$//' > "$out.times" || true
n=$(wc -l < "$out.times")
if [ "$n" -ne $((3 * repeat)) ]; then
    echo "  expected $((3 * repeat)) timings, got $n; refusing to report a median" >&2
    sed -n '1,40p' "$out" >&2; exit 1
fi
median_ms() { sort -n | awk '{a[NR]=$1} END {if(NR==0){print "?";exit} if(NR%2)printf "%.2f",a[(NR+1)/2]; else printf "%.2f",(a[NR/2]+a[NR/2+1])/2}'; }
one=$(sed -n "1,${repeat}p" "$out.times" | median_ms)
two=$(sed -n "$((repeat+1)),$((2*repeat))p" "$out.times" | median_ms)
base=$(sed -n "$((2*repeat+1)),$((3*repeat))p" "$out.times" | median_ms)
printf '  %-26s %-26s %s\n' 'migration_guard()' 'migration_guard_text()' 'baseline: pg_class count'
printf '  %s\n' '------------------------------------------------------------------------------------------'
printf '  %-26s %-26s %s\n' "$one" "$two" "$base"
printf '\n  all times in milliseconds. The fixture stayed inside a rolled-back transaction.\n\n'
