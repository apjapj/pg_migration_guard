#!/usr/bin/env bash
# ci/repo-hooks.sh: pg_migration_guard's repository-owned CI steps.
#
# setup installs the pg_lock_tree test stand-in (test/fixtures/pg_lock_tree_stub) into the server's
# extension directory, so test/29_sibling_measured.sql exercises the sibling expansion. It never
# replaces a real pg_lock_tree, and where the directory is not writable (the runner jobs run setup as
# postgres) it says so and the test skips. ci/job.sh copies only the default version's script into
# its container, so setup also copies the older script and the update script there; the runner and
# in-container modes get them from make install.
#
# checks proves the release state: the update path from 0.1.0 and the uninstall.
set -uo pipefail
phase=${1:?usage: repo-hooks.sh setup|checks}
mode=${PGREG_MODE:-runner}
cc=${PGREG_CONTAINER:-}
stub=test/fixtures/pg_lock_tree_stub
case "$phase" in
setup)
    if [ "$mode" = host ]; then
        dir=$(docker exec "$cc" pg_config --sharedir)/extension
        for f in pg_migration_guard--*.sql; do
            docker cp "$f" "$cc:$dir/$f" >/dev/null || exit 1
        done
        if docker exec "$cc" test -e "$dir/pg_lock_tree.control"; then
            echo "repo-hooks: a pg_lock_tree is already installed; the stand-in is not used"
        else
            for f in "$stub"/*; do docker cp "$f" "$cc:$dir/" >/dev/null || exit 1; done
            echo "repo-hooks: installed the pg_lock_tree test stand-in"
        fi
    else
        dir=$(pg_config --sharedir)/extension
        if [ -e "$dir/pg_lock_tree.control" ]; then
            echo "repo-hooks: a pg_lock_tree is already installed; the stand-in is not used"
        elif [ -w "$dir" ]; then
            cp "$stub"/* "$dir/" || exit 1
            echo "repo-hooks: installed the pg_lock_tree test stand-in"
        else
            echo "repo-hooks: $dir is not writable here; the sibling test skips"
        fi
    fi
    ;;
checks)
    fail=0
    if [ "$mode" = host ]; then
        docker exec "$cc" mkdir -p /tmp/pg_migration_guard-release/scripts >/dev/null
        docker cp scripts/. "$cc:/tmp/pg_migration_guard-release/scripts" >/dev/null
        for check in check-upgrade.sh check-uninstall.sh; do
            docker exec -u postgres -e PGDATABASE=postgres "$cc" \
                sh -c "cd /tmp/pg_migration_guard-release && bash scripts/$check" || fail=1
        done
    else
        ./scripts/check-upgrade.sh || fail=1
        ./scripts/check-uninstall.sh || fail=1
    fi
    [ "$fail" -eq 0 ] || exit 1
    ;;
*) echo "usage: repo-hooks.sh setup|checks" >&2; exit 2 ;;
esac
