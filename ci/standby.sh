#!/usr/bin/env bash
# ci/standby.sh <postgres major>: the P1 physical-standby fixture for the Stage 3 standby note.
#
# One primary and one asynchronous physical standby, built with pg_basebackup -X stream -R on its
# own port in the same container. The script proves, on the major it is given:
#   1. the statement cannot run on the standby (read-only);
#   2. table DDL replay waits with AccessExclusiveLock and cancels a standby reader;
#   3. CREATE INDEX replay takes no conflicting relation lock on the table and does not cancel the
#      same plain reader, so the primary SHARE lock was not replicated;
#   4. the replayed table change is visible on the standby.
#
# The extension must already be installed in this server's sharedir. The script creates and removes
# its own temporary clusters by exact path; it never prunes and never selects containers by pattern.
set -euo pipefail

major=${1:?usage: ci/standby.sh <postgres major>}
major_num=${major%%rc*}
major_num=${major_num%%beta*}
bindir=$(pg_config --bindir)

if [ "$(id -u)" = 0 ]; then
    exec runuser -u postgres -- "$0" "$@"
fi

base=$(mktemp -d "/tmp/pg_migration_guard-standby-${major}.XXXXXX")
PSQL=("$bindir/psql" -X -q -v ON_ERROR_STOP=1 -U postgres -h "$base")
primary="$base/primary"
standby="$base/standby"
pport=$((56000 + major_num))
sport=$((56100 + major_num))
log_primary="$base/primary.log"
log_standby="$base/standby.log"
reader_out="$base/reader.out"
reader_err="$base/reader.err"
primary_started=0
standby_started=0

cleanup() {
    if [ "$standby_started" = 1 ]; then
        "$bindir/pg_ctl" -D "$standby" -m fast -w -t 20 stop >/dev/null 2>&1 || true
    fi
    if [ "$primary_started" = 1 ]; then
        "$bindir/pg_ctl" -D "$primary" -m fast -w -t 20 stop >/dev/null 2>&1 || true
    fi
    rm -rf "$base"
}
trap cleanup EXIT

fail() {
    echo "FAIL  PG $major: $1" >&2
    [ -f "$log_primary" ] && tail -20 "$log_primary" >&2 || true
    [ -f "$log_standby" ] && tail -20 "$log_standby" >&2 || true
    exit 1
}

pass() {
    echo "PASS  PG $major: $1"
}

"$bindir/initdb" -D "$primary" -A trust --no-locale >/dev/null ||
    fail "initdb could not create the primary"
"$bindir/pg_ctl" -D "$primary" -l "$log_primary" -w -t 60 \
    -o "-p $pport -c listen_addresses='' -c unix_socket_directories=$base -c wal_level=replica -c max_wal_senders=5" \
    start >/dev/null || fail "the primary did not start"
primary_started=1

"${PSQL[@]}" -p "$pport" -d postgres -c 'CREATE EXTENSION pg_migration_guard' >/dev/null ||
    fail "pg_migration_guard is not installed in this server"
"${PSQL[@]}" -p "$pport" -d postgres -c \
    'CREATE TABLE t (id integer, v integer); INSERT INTO t VALUES (1, 1), (2, 2);' >/dev/null ||
    fail "the fixture table could not be created"

"$bindir/pg_basebackup" -h "$base" -p "$pport" -U postgres -D "$standby" \
    -X stream -R -c fast >/dev/null || fail "pg_basebackup could not build the standby"
"$bindir/pg_ctl" -D "$standby" -l "$log_standby" -w -t 60 \
    -o "-p $sport -c listen_addresses='' -c unix_socket_directories=$base -c hot_standby=on -c max_standby_streaming_delay=3s -c max_standby_archive_delay=3s" \
    start >/dev/null || fail "the standby did not start"
standby_started=1

ready=0
for _ in $(seq 1 120); do
    if "${PSQL[@]}" -p "$sport" -d postgres -Atc 'SELECT pg_is_in_recovery()' 2>/dev/null | grep -qx t; then
        ready=1
        break
    fi
    sleep 0.5
done
[ "$ready" = 1 ] || fail "the standby did not reach recovery"
pass "the standby is in recovery"

replayed=0
for _ in $(seq 1 120); do
    if [ "$("${PSQL[@]}" -p "$sport" -d postgres -Atc 'SELECT count(*) FROM t' 2>/dev/null)" = 2 ]; then
        replayed=1
        break
    fi
    sleep 0.5
done
[ "$replayed" = 1 ] || fail "the fixture table did not replay to the standby"
pass "reads work on the standby"

set +e
readonly_err=$("${PSQL[@]}" -p "$sport" -d postgres -c \
    'ALTER TABLE t ADD COLUMN readonly_probe integer' 2>&1)
readonly_rc=$?
set -e
[ "$readonly_rc" -ne 0 ] || fail "the standby accepted a DDL statement"
printf '%s' "$readonly_err" | grep -Eq 'read-only transaction|cannot execute' ||
    fail "the standby refused the DDL for an unexpected reason: $readonly_err"
pass "the statement cannot run on the standby"

# A standby reader holds ACCESS SHARE; replay of table DDL must wait with AccessExclusiveLock and
# then cancel the reader after max_standby_streaming_delay.
"${PSQL[@]}" -p "$sport" -d postgres -c \
    'BEGIN; SELECT count(*) FROM t; SELECT pg_sleep(30);' >"$reader_out" 2>"$reader_err" &
reader=$!
sleep 1
"${PSQL[@]}" -p "$pport" -d postgres -c 'ALTER TABLE t ADD COLUMN c integer' >/dev/null ||
    fail "the primary refused the table DDL"

replay_mode=""
for _ in $(seq 1 60); do
    replay_mode=$("${PSQL[@]}" -p "$sport" -d postgres -Atc \
        "SELECT mode FROM pg_locks WHERE relation = 't'::regclass AND NOT granted
            AND pid = (SELECT pid FROM pg_stat_activity WHERE backend_type = 'startup')" 2>/dev/null || true)
    [ -n "$replay_mode" ] && break
    sleep 0.1
done
[ "$replay_mode" = "AccessExclusiveLock" ] ||
    fail "replay did not wait with AccessExclusiveLock (saw: ${replay_mode:-none})"
pass "table DDL replay waited with AccessExclusiveLock"

wait "$reader" 2>/dev/null || true
grep -q 'canceling statement due to conflict with recovery' "$reader_err" ||
    fail "replay did not cancel the standby reader: $(tail -3 "$reader_err")"
pass "table DDL replay cancelled the standby reader"

replayed_column=0
for _ in $(seq 1 120); do
    if [ "$("${PSQL[@]}" -p "$sport" -d postgres -Atc \
            "SELECT count(*) FROM information_schema.columns
              WHERE table_name = 't' AND column_name = 'c'" 2>/dev/null)" = 1 ]; then
        replayed_column=1
        break
    fi
    sleep 0.5
done
[ "$replayed_column" = 1 ] || fail "the replayed column did not appear on the standby"
pass "the replayed table change reached the standby"

# The contrast: CREATE INDEX took SHARE on the primary, but its replay took no conflicting relation
# lock on the table and did not cancel the plain reader.
"${PSQL[@]}" -p "$sport" -d postgres -c \
    'BEGIN; SELECT count(*) FROM t; SELECT pg_sleep(30);' >"$reader_out" 2>"$reader_err" &
reader=$!
sleep 1
"${PSQL[@]}" -p "$pport" -d postgres -c 'CREATE INDEX t_idx ON t (v)' >/dev/null ||
    fail "the primary refused CREATE INDEX"

index_replayed=0
conflicting=""
for _ in $(seq 1 120); do
    lock=$("${PSQL[@]}" -p "$sport" -d postgres -Atc \
        "SELECT mode FROM pg_locks WHERE relation = 't'::regclass AND NOT granted
            AND pid = (SELECT pid FROM pg_stat_activity WHERE backend_type = 'startup')" 2>/dev/null || true)
    [ -n "$lock" ] && conflicting="$lock"
    if [ "$("${PSQL[@]}" -p "$sport" -d postgres -Atc \
            "SELECT count(*) FROM pg_class WHERE relname = 't_idx' AND relkind = 'i'" 2>/dev/null)" = 1 ]; then
        index_replayed=1
        break
    fi
    sleep 0.1
done
[ "$index_replayed" = 1 ] || fail "the index did not replay to the standby"
[ -z "$conflicting" ] ||
    fail "CREATE INDEX replay took a conflicting relation lock: $conflicting"
if grep -q 'canceling statement due to conflict with recovery' "$reader_err"; then
    fail "CREATE INDEX replay cancelled the plain reader"
fi
pass "CREATE INDEX replay took no conflicting table lock and did not cancel the reader"

"${PSQL[@]}" -p "$sport" -d postgres -Atc \
    "SELECT pg_cancel_backend(pid) FROM pg_stat_activity
      WHERE pid <> pg_backend_pid() AND query LIKE 'BEGIN; SELECT count(*) FROM t%'" >/dev/null 2>&1 || true
wait "$reader" 2>/dev/null || true

echo "standby evidence: PG $major passed the P1 read-only, replay-lock and index-contrast checks"
