-- M2 · Guardados y colecciones privadas (Todoist 6hw2F93mcj4JphQf).
-- Additive: three new tables, their grants/RLS and one read-only snapshot
-- function. No existing table, policy or row is changed.
--
-- Contract: docs/ui-backend-handoff.md §2.
--   * «Todos los guardados» is the set of saved_builds rows; it is not a
--     collection row.
--   * Ownership is enforced by composite foreign keys, not only by RLS: in
--     PostgreSQL referential checks are not subject to RLS, so a plain FK on
--     collection_id would accept another user's collection id.
--   * Clients may SELECT/INSERT/DELETE their own rows. UPDATE is not granted
--     on any of the three tables: nothing in the app renames or moves rows,
--     and without UPDATE the owner, the ids and created_at cannot change.

-- 1. saved_builds: one row per user/model. Saving again is a no-op
-- (INSERT ... ON CONFLICT DO NOTHING keeps the original created_at).
create table public.saved_builds (
    user_id uuid not null references auth.users (id) on delete cascade,
    build_id uuid not null references public.builds (id) on delete cascade,
    created_at timestamptz not null default now(),
    constraint saved_builds_pkey primary key (user_id, build_id)
);

-- Newest first, as the app lists «Todos los guardados».
create index saved_builds_user_created_idx
    on public.saved_builds (user_id, created_at desc, build_id desc);
-- For the ON DELETE CASCADE from public.builds.
create index saved_builds_build_id_idx on public.saved_builds (build_id);

-- 2. collections: private, per user. The name is stored already trimmed
-- (no leading/trailing whitespace, as Dart's String.trim removes it), 1–60
-- characters, unique per user ignoring case. Uniqueness is a unique index,
-- so it also holds for concurrent inserts.
create table public.collections (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users (id) on delete cascade,
    name text not null,
    created_at timestamptz not null default now(),
    constraint collections_name_trimmed
        check (name !~ '^[[:space:]]' and name !~ '[[:space:]]$'),
    constraint collections_name_length check (char_length(name) between 1 and 60),
    -- Target of collection_builds' composite FK.
    constraint collections_id_user_id_key unique (id, user_id)
);

create unique index collections_user_name_ci_key
    on public.collections (user_id, lower(name));

-- 3. collection_builds: a saved model in one of its owner's collections.
-- user_id is part of the primary key so an insert can only ever conflict
-- with the caller's own rows (no existence oracle on other users' data).
create table public.collection_builds (
    user_id uuid not null,
    collection_id uuid not null,
    build_id uuid not null,
    created_at timestamptz not null default now(),
    constraint collection_builds_pkey primary key (user_id, collection_id, build_id),
    -- The collection belongs to the same user; deleting it removes its
    -- memberships and keeps saved_builds.
    constraint collection_builds_collection_fkey
        foreign key (collection_id, user_id)
        references public.collections (id, user_id) on delete cascade,
    -- The model is saved by the same user; unsaving it removes its
    -- memberships in the same statement.
    constraint collection_builds_saved_build_fkey
        foreign key (user_id, build_id)
        references public.saved_builds (user_id, build_id) on delete cascade
);

-- For the cascade from saved_builds and for listing a collection.
create index collection_builds_user_build_idx
    on public.collection_builds (user_id, build_id);
create index collection_builds_collection_idx
    on public.collection_builds (collection_id, created_at desc, build_id desc);

-- 4. Grants. Supabase's default privileges give anon/authenticated every
-- privilege on new public tables, so start from zero. INSERT is limited to
-- the columns the client supplies: ids and created_at come from defaults.
alter table public.saved_builds enable row level security;
alter table public.collections enable row level security;
alter table public.collection_builds enable row level security;

revoke all on public.saved_builds, public.collections, public.collection_builds
    from public, anon, authenticated;

grant select, delete on public.saved_builds to authenticated;
grant insert (user_id, build_id) on public.saved_builds to authenticated;

grant select, delete on public.collections to authenticated;
grant insert (user_id, name) on public.collections to authenticated;

grant select, delete on public.collection_builds to authenticated;
grant insert (user_id, collection_id, build_id) on public.collection_builds to authenticated;

-- 5. RLS: every operation is limited to the caller's own rows. There is
-- no UPDATE grant and no UPDATE policy, so UPDATE is denied.
create policy saved_builds_select_own on public.saved_builds
    for select to authenticated
    using (user_id = auth.uid());

create policy saved_builds_insert_own on public.saved_builds
    for insert to authenticated
    with check (user_id = auth.uid());

create policy saved_builds_delete_own on public.saved_builds
    for delete to authenticated
    using (user_id = auth.uid());

create policy collections_select_own on public.collections
    for select to authenticated
    using (user_id = auth.uid());

create policy collections_insert_own on public.collections
    for insert to authenticated
    with check (user_id = auth.uid());

create policy collections_delete_own on public.collections
    for delete to authenticated
    using (user_id = auth.uid());

create policy collection_builds_select_own on public.collection_builds
    for select to authenticated
    using (user_id = auth.uid());

create policy collection_builds_insert_own on public.collection_builds
    for insert to authenticated
    with check (user_id = auth.uid());

create policy collection_builds_delete_own on public.collection_builds
    for delete to authenticated
    using (user_id = auth.uid());

-- 6. saved_models_snapshot: everything the caller has saved, read in one
-- statement (one consistent snapshot) and returned as a single jsonb value,
-- so PostgREST's max_rows cannot truncate it. SECURITY INVOKER: the RLS
-- policies above still apply; the explicit user filter only states intent.
--   user_id      the caller (lets the client check whose snapshot it got)
--   saved        build ids, newest first
--   collections  [{id, name, build_ids}] oldest first; build_ids newest first
create function public.saved_models_snapshot()
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
    v_user_id uuid := auth.uid();
    v_result jsonb;
begin
    if v_user_id is null then
        raise exception 'authentication required' using errcode = '42501';
    end if;

    select jsonb_build_object(
        'user_id', v_user_id,
        'saved', coalesce((
            select jsonb_agg(s.build_id order by s.created_at desc, s.build_id desc)
            from public.saved_builds s
            where s.user_id = v_user_id
        ), '[]'::jsonb),
        'collections', coalesce((
            select jsonb_agg(
                jsonb_build_object(
                    'id', c.id,
                    'name', c.name,
                    'build_ids', coalesce((
                        select jsonb_agg(cb.build_id order by cb.created_at desc, cb.build_id desc)
                        from public.collection_builds cb
                        where cb.collection_id = c.id and cb.user_id = v_user_id
                    ), '[]'::jsonb)
                )
                order by c.created_at, c.id
            )
            from public.collections c
            where c.user_id = v_user_id
        ), '[]'::jsonb)
    )
    into v_result;

    return v_result;
end;
$$;

revoke all on function public.saved_models_snapshot() from public, anon, authenticated;
grant execute on function public.saved_models_snapshot() to authenticated;
