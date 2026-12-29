-- A test stand-in for pg_lock_tree: lock_tree_roots() and lock_tree_root_holds() with the column
-- lists of pg_lock_tree 1.6.0, computed from pg_blocking_pids() rather than the real tree. A root
-- is a session that blocks another and is not blocked itself. The family run checks the real
-- pg_lock_tree; this file only lets pg_migration_guard's sibling path run in its own CI.
CREATE FUNCTION @extschema@.lock_tree_roots()
RETURNS TABLE (
  root_pid          int,
  root_object       text,
  state             text,
  usename           text,
  datname           text,
  application_name  text,
  xact_age          interval,
  state_age         interval,
  blocked_sessions  bigint,
  max_depth         int,
  longest_wait      interval,
  query             text,
  suggested_action  text
)
LANGUAGE sql STABLE
AS $$
  SELECT b.pid, NULL::text, b.state, b.usename::text, b.datname::text, b.application_name,
         now() - b.xact_start, now() - b.state_change, count(DISTINCT w.pid), 1,
         max(now() - w.query_start), b.query, NULL::text
    FROM pg_stat_activity w
   CROSS JOIN LATERAL unnest(pg_blocking_pids(w.pid)) AS bp(pid)
    JOIN pg_stat_activity b ON b.pid = bp.pid
   WHERE cardinality(pg_blocking_pids(b.pid)) = 0
   GROUP BY b.pid, b.state, b.usename, b.datname, b.application_name, b.xact_start,
            b.state_change, b.query
$$;

CREATE FUNCTION @extschema@.lock_tree_root_holds()
RETURNS TABLE (
  root_pid         int,
  root_object      text,
  locktype         text,
  object           text,
  held_mode        text,
  waiting_mode     text,
  waiting_sessions bigint
)
LANGUAGE sql STABLE
AS $$
  SELECT b.pid, NULL::text, h.locktype, h.relation::regclass::text, h.mode, w.mode,
         count(DISTINCT w.pid)
    FROM pg_locks w
   CROSS JOIN LATERAL unnest(pg_blocking_pids(w.pid)) AS bp(pid)
    JOIN pg_stat_activity b ON b.pid = bp.pid
    JOIN pg_locks h ON h.pid = b.pid AND h.granted AND h.relation = w.relation
   WHERE NOT w.granted AND w.relation IS NOT NULL
     AND cardinality(pg_blocking_pids(b.pid)) = 0
   GROUP BY b.pid, h.locktype, h.relation, h.mode, w.mode
$$;
