-- M2.6: undo the latest unreversed addition of one part with an auditable
-- inverse movement.
--
-- public.reverse_inventory_transaction(p_transaction_id) reverses one
-- positive manual/scan/sorter movement of the caller: it subtracts exactly
-- the original quantity from user_inventory and appends a source='reversal'
-- row pointing at it (reversal_of). History is never updated or deleted, the
-- original movement is kept, and a confirmed scan stays confirmed with its
-- detections untouched. confirm_scan cannot re-add the units afterwards: for
-- a confirmed scan it only reports totals, and its (scan_id, part_number)
-- idempotency index ignores reversal rows.
--
-- Eligibility: the movement must be the caller's latest positive
-- manual/scan/sorter movement of that part that has not been reversed,
-- ordered by created_at DESC, id DESC. Decrements, 'system' and 'reversal'
-- rows are never reversible. Reversing it must not make the balance negative.
--
-- Locks actually taken, in this order (new reversal):
--   1. The original inventory_transactions row: SELECT ... FOR UPDATE with
--      the owner filter inside that same query (a foreign or unknown id is
--      not found and gets the generic error).
--   2. The caller's user_inventory row for that part: SELECT ... FOR UPDATE.
--   3. Only then: is it already reversed, is it the latest eligible
--      addition, is the balance enough (each a new statement, so they see
--      everything committed before the locks were granted).
--   4. UPDATE of that user_inventory row (lock already held) and INSERT of
--      the reversal row; its reversal_of foreign key takes FOR KEY SHARE on
--      the original row, which this transaction already holds FOR UPDATE.
--
-- How races are avoided:
--   * Same movement reversed twice at once: both lock the original row
--     (step 1). The second waits, then step 3 sees the committed reversal
--     and returns it with already_reversed = true. The partial unique index
--     on reversal_of is the last line of defence.
--   * Manual adjustments and scan confirmations of the same part:
--     adjust_inventory (INSERT ... ON CONFLICT DO UPDATE or UPDATE) and
--     confirm_scan (after locking its scan row, the same upsert per part)
--     lock that user_inventory row before inserting their ledger row. Step 2
--     therefore waits for any in-flight addition or decrement of the part to
--     commit, and while the reversal holds the row they wait for it. The
--     "latest addition" and balance checks always run under that lock.
--   * Neither adjust_inventory nor confirm_scan locks existing ledger rows,
--     so step 1 cannot form a cycle with them; two reversals of different
--     movements of the same part serialize on step 2.
--
-- A repeated call for an already reversed movement only needs step 1: it
-- returns the existing reversal and the current balance, without any
-- change, even if newer additions of the part exist.

create function public.reverse_inventory_transaction(p_transaction_id uuid)
returns table (
    reversal_transaction_id uuid,
    current_quantity integer,
    already_reversed boolean
)
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := auth.uid();
    v_original public.inventory_transactions%rowtype;
    v_existing_reversal uuid;
    v_balance integer;
    v_latest_id uuid;
begin
    if v_user_id is null then
        raise exception 'authentication required';
    end if;

    if p_transaction_id is null then
        raise exception 'transaction_id is required';
    end if;

    -- Step 1: lock the caller's original movement.
    select * into v_original
    from public.inventory_transactions as t
    where t.id = p_transaction_id
      and t.user_id = v_user_id
    for update;

    if not found then
        raise exception 'transaction not found';
    end if;

    if v_original.source not in ('manual', 'scan', 'sorter')
        or v_original.quantity_change <= 0
        or v_original.reversal_of is not null
    then
        raise exception 'transaction cannot be reversed';
    end if;

    -- Idempotent repeat: already reversed (possibly by a call that held the
    -- lock before us). No change, whatever happened to the part since.
    select r.id into v_existing_reversal
    from public.inventory_transactions as r
    where r.reversal_of = v_original.id;

    if v_existing_reversal is not null then
        select ui.quantity into v_balance
        from public.user_inventory as ui
        where ui.user_id = v_user_id
          and ui.part_number = v_original.part_number;

        reversal_transaction_id := v_existing_reversal;
        current_quantity := coalesce(v_balance, 0);
        already_reversed := true;
        return next;
        return;
    end if;

    -- Step 2: serialize with every other writer of this balance.
    select ui.quantity into v_balance
    from public.user_inventory as ui
    where ui.user_id = v_user_id
      and ui.part_number = v_original.part_number
    for update;

    if not found then
        raise exception 'insufficient inventory to reverse this addition';
    end if;

    -- Step 3: the latest unreversed addition of this part, under the lock.
    select t.id into v_latest_id
    from public.inventory_transactions as t
    where t.user_id = v_user_id
      and t.part_number = v_original.part_number
      and t.source in ('manual', 'scan', 'sorter')
      and t.quantity_change > 0
      and not exists (
          select 1
          from public.inventory_transactions as r
          where r.reversal_of = t.id
      )
    order by t.created_at desc, t.id desc
    limit 1;

    if v_latest_id is distinct from v_original.id then
        raise exception 'a newer addition of this part must be undone first';
    end if;

    if v_balance - v_original.quantity_change < 0 then
        raise exception 'insufficient inventory to reverse this addition';
    end if;

    -- Step 4: apply and record, in the caller's single transaction.
    update public.user_inventory as ui
    set quantity = ui.quantity - v_original.quantity_change
    where ui.user_id = v_user_id
      and ui.part_number = v_original.part_number
    returning ui.quantity into current_quantity;

    insert into public.inventory_transactions (
        user_id, scan_id, part_number, quantity_change, source, reversal_of
    )
    values (
        v_user_id,
        v_original.scan_id,
        v_original.part_number,
        -v_original.quantity_change,
        'reversal',
        v_original.id
    )
    returning id into reversal_transaction_id;

    already_reversed := false;
    return next;
end;
$$;

revoke execute on function public.reverse_inventory_transaction(uuid) from public;
revoke execute on function public.reverse_inventory_transaction(uuid) from anon;
grant execute on function public.reverse_inventory_transaction(uuid) to authenticated;
