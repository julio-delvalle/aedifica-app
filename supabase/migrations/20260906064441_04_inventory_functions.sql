-- M2.1b (part 4): inventory-mutating RPCs. Both functions are SECURITY
-- DEFINER, owned by the migration/table owner, so they bypass RLS the same
-- way the profile/updated_at triggers do (see part 3's comment on why FORCE
-- ROW LEVEL SECURITY is not used). auth.uid() is the only source of caller
-- identity; no function accepts a user_id parameter.

-- 1. adjust_inventory: manual, single-part inventory adjustment for the
-- calling user. Positive and negative changes are each applied with a single
-- atomic statement (upsert / conditional update) so there is no read-then-
-- write race between checking the balance and applying the change.
create function public.adjust_inventory(
    p_part_number text,
    p_quantity_change integer
)
returns table (transaction_id uuid, new_quantity integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := auth.uid();
    v_part_number text;
begin
    if v_user_id is null then
        raise exception 'authentication required';
    end if;

    if p_part_number is null or btrim(p_part_number) = '' then
        raise exception 'part_number is required';
    end if;

    if p_quantity_change is null or p_quantity_change = 0 then
        raise exception 'quantity_change must be a non-zero integer';
    end if;

    select p.part_number into v_part_number
    from public.parts p
    where p.part_number = p_part_number;

    if v_part_number is null then
        raise exception 'unknown part_number';
    end if;

    if p_quantity_change > 0 then
        insert into public.user_inventory as ui (user_id, part_number, quantity)
        values (v_user_id, v_part_number, p_quantity_change)
        on conflict (user_id, part_number)
        do update set quantity = ui.quantity + excluded.quantity
        returning ui.quantity into new_quantity;
    else
        -- Balance check and update happen in one statement: no window for a
        -- concurrent adjustment to slip the balance negative between them.
        update public.user_inventory
        set quantity = quantity + p_quantity_change
        where user_id = v_user_id
          and part_number = v_part_number
          and quantity + p_quantity_change >= 0
        returning quantity into new_quantity;

        if not found then
            raise exception 'insufficient inventory for this part';
        end if;
    end if;

    insert into public.inventory_transactions (user_id, part_number, quantity_change, source, scan_id, reversal_of)
    values (v_user_id, v_part_number, p_quantity_change, 'manual', null, null)
    returning id into transaction_id;

    return next;
end;
$$;

revoke execute on function public.adjust_inventory(text, integer) from public;
revoke execute on function public.adjust_inventory(text, integer) from anon;
grant execute on function public.adjust_inventory(text, integer) to authenticated;

-- 2. Idempotency guard for scan confirmation: at most one scan/sorter-sourced
-- ledger row per part per scan. Reversal transactions (source = 'reversal')
-- are deliberately excluded from this predicate so a future reversal RPC can
-- still insert a second row for the same (scan_id, part_number) pair.
create unique index inventory_transactions_scan_part_confirm_unique_idx
    on public.inventory_transactions (scan_id, part_number)
    where scan_id is not null and source in ('scan', 'sorter');

-- 3. confirm_scan: applies a pending scan's reviewed detections to inventory
-- and marks the scan confirmed. SELECT ... FOR UPDATE on the scan row
-- serializes concurrent confirmation attempts for the same scan; combined
-- with the unique index above, a second concurrent call either blocks until
-- the first commits (then sees already_confirmed = true) or, in the
-- unexpected case both reach the insert, fails on the unique index instead
-- of double-applying inventory.
create function public.confirm_scan(p_scan_id uuid)
returns table (
    confirmed_scan_id uuid,
    applied_transaction_count integer,
    total_quantity_added integer,
    already_confirmed boolean
)
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := auth.uid();
    v_scan public.scans%rowtype;
    v_source text;
    v_pending_count integer;
    v_part record;
begin
    if v_user_id is null then
        raise exception 'authentication required';
    end if;

    if p_scan_id is null then
        raise exception 'scan_id is required';
    end if;

    select * into v_scan
    from public.scans
    where id = p_scan_id
      and user_id = v_user_id
    for update;

    if not found then
        raise exception 'scan not found';
    end if;

    if v_scan.status = 'confirmed' then
        select count(*)::integer, coalesce(sum(quantity_change), 0)::integer
        into applied_transaction_count, total_quantity_added
        from public.inventory_transactions
        where scan_id = v_scan.id
          and source in ('scan', 'sorter');

        confirmed_scan_id := v_scan.id;
        already_confirmed := true;
        return next;
        return;
    end if;

    if v_scan.status <> 'pending_review' then
        raise exception 'scan cannot be confirmed from its current status';
    end if;

    select count(*) into v_pending_count
    from public.detections
    where scan_id = v_scan.id
      and review_status = 'pending';

    if v_pending_count > 0 then
        raise exception 'scan has unreviewed detections';
    end if;

    v_source := case when v_scan.source = 'sorter' then 'sorter' else 'scan' end;
    applied_transaction_count := 0;
    total_quantity_added := 0;

    for v_part in
        select resolved_part_number as part_number, count(*)::integer as piece_count
        from public.detections
        where scan_id = v_scan.id
          and review_status in ('accepted', 'corrected')
        group by resolved_part_number
    loop
        insert into public.user_inventory as ui (user_id, part_number, quantity)
        values (v_user_id, v_part.part_number, v_part.piece_count)
        on conflict (user_id, part_number)
        do update set quantity = ui.quantity + excluded.quantity;

        insert into public.inventory_transactions (
            user_id, part_number, quantity_change, source, scan_id, reversal_of
        )
        values (
            v_user_id, v_part.part_number, v_part.piece_count, v_source, v_scan.id, null
        );

        applied_transaction_count := applied_transaction_count + 1;
        total_quantity_added := total_quantity_added + v_part.piece_count;
    end loop;

    update public.scans
    set status = 'confirmed',
        confirmed_at = now()
    where id = v_scan.id;

    confirmed_scan_id := v_scan.id;
    already_confirmed := false;
    return next;
end;
$$;

revoke execute on function public.confirm_scan(uuid) from public;
revoke execute on function public.confirm_scan(uuid) from anon;
grant execute on function public.confirm_scan(uuid) to authenticated;
