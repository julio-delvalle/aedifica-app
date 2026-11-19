-- M2 · Guardados: cut client access to saved models and collections
-- WITHOUT deleting anything. Only privileges change: tables, rows, indexes,
-- RLS policies and public.saved_models_snapshot() all stay.
--
-- Run as the table owner, in one transaction, e.g.
--   psql "$DB_URL" --single-transaction -v ON_ERROR_STOP=1 \
--        -f supabase/ops/saved_collections_revoke_access.sql
-- Undo with saved_collections_restore_access.sql.
-- Tested by supabase/tests/saved_collections_access.sh.

-- Table-level REVOKE ALL also removes the column-level INSERT grants.
revoke all on public.saved_builds, public.collections, public.collection_builds
    from public, anon, authenticated;

revoke all on function public.saved_models_snapshot()
    from public, anon, authenticated;
