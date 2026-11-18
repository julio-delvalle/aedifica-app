-- M2 · Guardados: restore client access after
-- saved_collections_revoke_access.sql. Grants exactly what migration 11
-- grants (sections 4 and 6), and nothing else; it creates or recreates no
-- table, index, policy or function, so it can be run more than once.
--
-- Run as the table owner, in one transaction, e.g.
--   psql "$DB_URL" --single-transaction -v ON_ERROR_STOP=1 \
--        -f supabase/ops/saved_collections_restore_access.sql
-- Tested by supabase/tests/saved_collections_access.sh.

-- Start from zero so the result does not depend on what is left over.
revoke all on public.saved_builds, public.collections, public.collection_builds
    from public, anon, authenticated;

-- authenticated: read and delete its rows (RLS), insert only the columns the
-- client supplies. No UPDATE. anon and PUBLIC: nothing.
grant select, delete on public.saved_builds to authenticated;
grant insert (user_id, build_id) on public.saved_builds to authenticated;

grant select, delete on public.collections to authenticated;
grant insert (user_id, name) on public.collections to authenticated;

grant select, delete on public.collection_builds to authenticated;
grant insert (user_id, collection_id, build_id) on public.collection_builds to authenticated;

revoke all on function public.saved_models_snapshot() from public, anon, authenticated;
grant execute on function public.saved_models_snapshot() to authenticated;
