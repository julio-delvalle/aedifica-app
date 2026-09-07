-- M2.1b (part 3): least-privilege grants and Row Level Security for the
-- ten core-schema tables. No new tables, columns, triggers, RPCs, or seed
-- data are added in this migration.

-- 0. Schema-level access: usage only, never create. CREATE is revoked from
-- PUBLIC (not just anon/authenticated) so no future role inherits it either;
-- table/migration owners are unaffected since ownership privileges bypass
-- the PUBLIC pseudo-role entirely.
revoke create on schema public from public;
revoke all on schema public from anon, authenticated;
grant usage on schema public to anon, authenticated;

-- 1. Enable RLS on every core table. FORCE ROW LEVEL SECURITY is deliberately
-- not used: the table owner (migrations, SECURITY DEFINER triggers/RPCs)
-- must keep bypassing RLS.
alter table public.profiles enable row level security;
alter table public.parts enable row level security;
alter table public.builds enable row level security;
alter table public.build_parts enable row level security;
alter table public.detector_models enable row level security;
alter table public.detector_classes enable row level security;
alter table public.scans enable row level security;
alter table public.detections enable row level security;
alter table public.user_inventory enable row level security;
alter table public.inventory_transactions enable row level security;

-- 2. Start from zero: strip whatever default privileges anon/authenticated
-- may already hold on these tables, then grant back only what is needed.
revoke all on all tables in schema public from anon, authenticated;

-- 3. Catalog tables: readable by everyone, mutable by no one from the client.
grant select on public.parts to anon, authenticated;
create policy parts_select_all on public.parts
    for select to anon, authenticated
    using (true);

grant select on public.builds to anon, authenticated;
create policy builds_select_all on public.builds
    for select to anon, authenticated
    using (true);

grant select on public.build_parts to anon, authenticated;
create policy build_parts_select_all on public.build_parts
    for select to anon, authenticated
    using (true);

grant select on public.detector_models to anon, authenticated;
create policy detector_models_select_all on public.detector_models
    for select to anon, authenticated
    using (true);

grant select on public.detector_classes to anon, authenticated;
create policy detector_classes_select_all on public.detector_classes
    for select to anon, authenticated
    using (true);

-- 4. profiles: a user sees and edits only their own row. Creation stays
-- trigger-controlled (public.handle_new_user runs as table owner and bypasses
-- RLS), so no INSERT/DELETE grant is given here. id/created_at/updated_at are
-- protected by omitting them from the UPDATE column grant, not by policy.
grant select on public.profiles to authenticated;
grant update (display_name) on public.profiles to authenticated;

create policy profiles_select_own on public.profiles
    for select to authenticated
    using (id = auth.uid());

create policy profiles_update_own_display_name on public.profiles
    for update to authenticated
    using (id = auth.uid())
    with check (id = auth.uid());

-- 5. scans: a user manages only their own scans, and only while pending.
-- Direct client writes can never reach status = 'confirmed'; that transition
-- is reserved for a future confirmation RPC.
grant select on public.scans to authenticated;
grant insert on public.scans to authenticated;
grant update (image_path, status, error_message) on public.scans to authenticated;

create policy scans_select_own on public.scans
    for select to authenticated
    using (user_id = auth.uid());

create policy scans_insert_own_pending on public.scans
    for insert to authenticated
    with check (
        user_id = auth.uid()
        and status = 'pending_review'
        and confirmed_at is null
    );

create policy scans_update_own_while_pending on public.scans
    for update to authenticated
    using (
        user_id = auth.uid()
        and status = 'pending_review'
    )
    with check (
        user_id = auth.uid()
        and status in ('pending_review', 'cancelled', 'failed')
    );

-- 6. detections: ownership flows through the parent scan, not a direct
-- user_id column, so every policy checks public.scans via EXISTS. Only
-- review_status and resolved_part_number are ever client-writable, and only
-- while the parent scan is still pending_review.
grant select on public.detections to authenticated;
grant insert on public.detections to authenticated;
grant update (review_status, resolved_part_number) on public.detections to authenticated;

create policy detections_select_via_own_scan on public.detections
    for select to authenticated
    using (
        exists (
            select 1
            from public.scans s
            where s.id = scan_id
              and s.user_id = auth.uid()
        )
    );

create policy detections_insert_into_own_pending_scan on public.detections
    for insert to authenticated
    with check (
        review_status = 'pending'
        and resolved_part_number is null
        and exists (
            select 1
            from public.scans s
            where s.id = scan_id
              and s.user_id = auth.uid()
              and s.status = 'pending_review'
        )
    );

create policy detections_update_review_via_own_pending_scan on public.detections
    for update to authenticated
    using (
        exists (
            select 1
            from public.scans s
            where s.id = scan_id
              and s.user_id = auth.uid()
              and s.status = 'pending_review'
        )
    )
    with check (
        exists (
            select 1
            from public.scans s
            where s.id = scan_id
              and s.user_id = auth.uid()
              and s.status = 'pending_review'
        )
    );

-- 7. user_inventory: read-only for its owner. Balances are only ever changed
-- through inventory RPCs (SECURITY DEFINER, bypassing RLS as table owner).
grant select on public.user_inventory to authenticated;

create policy user_inventory_select_own on public.user_inventory
    for select to authenticated
    using (user_id = auth.uid());

-- 8. inventory_transactions: read-only, client-immutable ledger.
grant select on public.inventory_transactions to authenticated;

create policy inventory_transactions_select_own on public.inventory_transactions
    for select to authenticated
    using (user_id = auth.uid());
