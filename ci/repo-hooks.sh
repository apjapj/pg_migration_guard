#!/usr/bin/env bash
# ci/repo-hooks.sh: pg_migration_guard's repository-owned CI steps.
#
# setup installs the pg_lock_tree test stand-in (test/fixtures/pg_lock_tree_stub) into the server's
# extension directory, so test/29_sibling_measured.sql exercises the sibling expansion. It never
# replaces a real pg_lock_tree, and where the directory is not writable (the runner jobs run setup as
# postgres) it says so and the test skips.
set -uo pipefail
phase=${1:?usage: repo-hooks.sh setup|checks}
mode=${PGREG_MODE:-runner}
cc=${PGREG_CONTAINER:-}
stub=test/fixtures/pg_lock_tree_stub
case "$phase" in
setup)
    if [ "$mode" = host ]; then
        dir=$(docker exec "$cc" pg_config --sharedir)/extension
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
checks) : ;;
*) echo "usage: repo-hooks.sh setup|checks" >&2; exit 2 ;;
esac
