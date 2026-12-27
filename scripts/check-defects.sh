#!/usr/bin/env bash
# check-defects.sh [--local|--container] <postgres major>: re-inject each recorded defect and
# require the test that first caught it to fail again.
#
# A bug fixed today can be reintroduced tomorrow, and nothing notices unless something puts it back.
# Each defects/<id>.patch reverts one fix, and its .meta names the test that must fail while the
# patch is applied. Every cell runs the test on the pristine tree first (the control, which must
# pass) and then on the patched tree (which must fail).
#
# Container mode builds ci/Dockerfile and uses a throwaway server. Local mode uses the server the
# caller points libpq at, with the extension installed by `make install`; it swaps the release
# script in the sharedir and restores it on exit.
set -uo pipefail

mode=auto
case "${1:-}" in
    --local)     mode=local; shift ;;
    --container) mode=container; shift ;;
esac
v=${1:-}
case "$mode" in
    container) [ -n "$v" ] || { echo "usage: check-defects.sh [--local|--container] <postgres major>" >&2; exit 2; } ;;
esac
cd "$(dirname "$0")/.."

if [ "$mode" = auto ]; then
    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then mode=container; else mode=local; fi
fi

ext=pg_migration_guard
default_version=$(sed -n "s/^default_version[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" "$ext.control" | head -1)
script="$ext--${default_version}.sql"
[ -f "$script" ] || { echo "check-defects.sh: $script is missing" >&2; exit 1; }

container=""; extdir=""; psql_cmd=(); cleanup_server=0; backup=""
if [ "$mode" = container ]; then
    command -v docker >/dev/null 2>&1 || { echo "check-defects.sh --container: docker is not on PATH" >&2; exit 1; }
    docker info >/dev/null 2>&1 || { echo "check-defects.sh --container: the docker daemon is not answering" >&2; exit 1; }
    image="mg-defects:$v"
    container="mg-defects-$v-$$"
    docker build -q --build-arg PG_MAJOR="$v" --build-arg APT_MAJOR="${v%%rc*}" -t "$image" ci/ >/dev/null || exit 1
    docker rm -f -v "$container" >/dev/null 2>&1 || true
    docker run -d --rm --name "$container" -e POSTGRES_PASSWORD=test "$image" >/dev/null || exit 1
    trap 'docker rm -f -v "$container" >/dev/null 2>&1' EXIT
    for _ in $(seq 1 90); do docker exec "$container" pg_isready -U postgres -q && break; sleep 1; done
    sleep 2
    sharedir=$(docker exec "$container" pg_config --sharedir)
    extdir="$sharedir/extension"
    docker exec "$container" psql -X -U postgres -v ON_ERROR_STOP=1 -c 'CREATE EXTENSION pgtap; CREATE EXTENSION dblink' >/dev/null
    docker cp "$ext.control" "$container:/tmp/mg-defect-control" >/dev/null
    docker exec "$container" sh -c "cp /tmp/mg-defect-control '$extdir/$ext.control'"
    docker cp test "$container:/tmp/mg-defects-test" >/dev/null
    psql_cmd=(docker exec -i -u postgres "$container" psql -X -q -v ON_ERROR_STOP=1 -U postgres)
    put() {
        docker cp "$1" "$container:/tmp/mg-defect-script" >/dev/null
        docker exec "$container" sh -c "cp /tmp/mg-defect-script '$extdir/$script'"
    }
else
    command -v pg_config >/dev/null 2>&1 || { echo "check-defects.sh --local: pg_config is not on PATH" >&2; exit 1; }
    extdir=$(pg_config --sharedir)/extension
    [ -w "$extdir/$script" ] || { echo "check-defects.sh --local: $extdir/$script is not writable; run make install as the owner" >&2; exit 1; }
    psql_cmd=(psql -X -q -v ON_ERROR_STOP=1)
    backup=$(mktemp)
    cp "$extdir/$script" "$backup"
    trap 'cp "$backup" "$extdir/$script" >/dev/null 2>&1; rm -f "$backup"' EXIT
    put() { cp "$1" "$extdir/$script"; }
fi

db="mg_defect_$$"
drop_db() { "${psql_cmd[@]}" -d postgres -c "DROP DATABASE IF EXISTS $db WITH (FORCE)" >/dev/null 2>&1 || true; }
make_db_with() {
    local source=$1
    drop_db
    "${psql_cmd[@]}" -d postgres -c "CREATE DATABASE $db" >/dev/null || return 1
    "${psql_cmd[@]}" -d "$db" -c 'CREATE EXTENSION pgtap; CREATE EXTENSION dblink' >/dev/null || return 1
    put "$source"
    "${psql_cmd[@]}" -d "$db" -c "CREATE EXTENSION $ext" >/dev/null || return 1
}
make_db() { make_db_with "$script"; }
make_db_from() { make_db_with "$1"; }
run_test() {
    local body
    body=$("${psql_cmd[@]}" -d "$db" -v ON_ERROR_STOP=1 -f "$1" 2>&1)
    printf '%s\n' "$body"
    case "$body" in *"not ok"*|*"Looks like you planned"*) return 1;; esac
    return 0
}

total=0; caught=0; missed=0; norun=0; hard_fail=0
for patch in defects/*.patch; do
    [ -e "$patch" ] || continue
    id=$(basename "$patch" .patch)
    meta="defects/$id.meta"
    test_file=$(sed -n 's/^test=//p' "$meta" 2>/dev/null | head -1)
    if [ -z "$test_file" ]; then
        echo "  $id: COULD-NOT-RUN (no test= in $meta)"
        total=$((total+1)); norun=$((norun+1)); continue
    fi
    if [ "$mode" = container ]; then
        test_path="/tmp/mg-defects-test/$(basename "$test_file")"
    else
        test_path="$test_file"
    fi
    total=$((total+1))

    if ! make_db; then
        echo "  $id: COULD-NOT-RUN (the pristine extension could not be installed)"
        norun=$((norun+1)); hard_fail=$((hard_fail+1)); continue
    fi
    if ! run_test "$test_path" >/tmp/mg-defect-control.out 2>&1; then
        echo "  $id: COULD-NOT-RUN (the control failed on the clean tree)"
        grep -E 'not ok|ERROR' /tmp/mg-defect-control.out | tail -3 | sed 's/^/        /'
        norun=$((norun+1)); continue
    fi

    tmp=$(mktemp -d)
    cp "$script" "$tmp/$script"
    if ! patch -s -p1 -d "$tmp" < "$patch"; then
        echo "  $id: COULD-NOT-RUN (the patch does not apply)"
        norun=$((norun+1)); hard_fail=$((hard_fail+1)); rm -rf "$tmp"; continue
    fi
    if ! make_db_from "$tmp/$script"; then
        echo "  $id: COULD-NOT-RUN (the patched extension could not be installed)"
        norun=$((norun+1)); hard_fail=$((hard_fail+1)); rm -rf "$tmp"; continue
    fi
    rm -rf "$tmp"

    if run_test "$test_path" >/tmp/mg-defect-patched.out 2>&1; then
        echo "  $id: MISSED (the defect does not make $test_file fail)"
        missed=$((missed+1))
    else
        echo "  $id: caught (the defect makes $test_file fail)"
        caught=$((caught+1))
    fi
done

drop_db
den=$((caught+missed))
echo
echo "defects ($mode): $caught of $den caught, $missed missed, $norun could-not-run"
[ "$missed" -eq 0 ] && [ "$hard_fail" -eq 0 ] || exit 1
exit 0
