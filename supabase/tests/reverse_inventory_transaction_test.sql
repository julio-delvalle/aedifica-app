-- M2.6: pgTAP tests for public.reverse_inventory_transaction.
-- Run with: supabase test db --local. One rolled-back transaction.
--
-- Everything here runs in a single transaction, where now() (the default of
-- inventory_transactions.created_at) is the same for every row. So that
-- "latest addition" is well defined, each new movement gets an increasing
-- created_at, set as the table owner right after it is made. (In real use
-- every RPC call is its own transaction with its own now().)
-- Two-session races are covered by reverse_inventory_race.sh.

begin;

create extension if not exists pgtap with schema extensions;

select plan(53);

-- Fixtures ------------------------------------------------------------------

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values
    ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000d1',
     'authenticated', 'authenticated', 'reverse-a@example.test', '{}', now(), now()),
    ('00000000-0000-0000-0000-000000000000', 'bbbbbbbb-0000-4000-8000-0000000000d2',
     'authenticated', 'authenticated', 'reverse-b@example.test', '{}', now(), now());

-- Named movement ids and results, readable/writable by the client roles.
create temp table t_tx (name text primary key, id uuid);
create temp table t_res (name text primary key, reversal_id uuid, qty integer, already boolean);
grant select, insert on t_tx, t_res to authenticated, anon;

create temp table t_model as
select id from public.detector_models
where provider = 'roboflow' and model_name = 'aedifica' and model_version = '11';
grant select on t_model to authenticated;

-- Gives movement [name] an increasing created_at (see header).
create function pg_temp.stamp(p_name text, p_minute integer) returns void
language sql as $$
    update public.inventory_transactions
    set created_at = timestamptz '2026-01-01 00:00:00+00' + make_interval(mins => p_minute)
    where id = (select id from t_tx where name = p_name);
$$;

create function pg_temp.balance(p_part text) returns integer
language sql as $$
    select coalesce((select quantity from public.user_inventory
                     where user_id = 'aaaaaaaa-0000-4000-8000-0000000000d1'
                       and part_number = p_part), 0);
$$;

create function pg_temp.ledger_rows() returns bigint
language sql as $$
    select count(*) from public.inventory_transactions
    where user_id = 'aaaaaaaa-0000-4000-8000-0000000000d1';
$$;

-- 1. Wiring ------------------------------------------------------------------

select ok(has_function_privilege('authenticated',
    'public.reverse_inventory_transaction(uuid)', 'execute'),
    'authenticated can execute reverse_inventory_transaction');
select ok(not has_function_privilege('anon',
    'public.reverse_inventory_transaction(uuid)', 'execute'),
    'anon cannot execute it');
select ok(not exists (
    select 1
    from pg_proc p, aclexplode(p.proacl) a
    where p.oid = 'public.reverse_inventory_transaction(uuid)'::regprocedure
      and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
    'PUBLIC has no EXECUTE');
select ok(
    not has_table_privilege('authenticated', 'public.inventory_transactions', 'insert')
    and not has_table_privilege('authenticated', 'public.inventory_transactions', 'update')
    and not has_table_privilege('authenticated', 'public.inventory_transactions', 'delete')
    and not has_table_privilege('authenticated', 'public.user_inventory', 'insert')
    and not has_table_privilege('authenticated', 'public.user_inventory', 'update')
    and not has_table_privilege('authenticated', 'public.user_inventory', 'delete'),
    'clients still cannot write the ledger or balances directly');

-- 2. Manual addition -----------------------------------------------------------

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000d1", "role": "authenticated"}', true);
insert into t_tx select 'm1', transaction_id from public.adjust_inventory('3001', 5);
reset role;
select pg_temp.stamp('m1', 1);
set local role authenticated;

insert into t_res select 'r1', * from public.reverse_inventory_transaction((select id from t_tx where name = 'm1'));
select results_eq(
    $$ select reversal_id is not null, qty, already from t_res where name = 'r1' $$,
    $$ values (true, 0, false) $$,
    'reversing a manual addition subtracts it (5 → 0)');

select results_eq(
    $$ select user_id, part_number, quantity_change, source, reversal_of, scan_id
       from public.inventory_transactions
       where id = (select reversal_id from t_res where name = 'r1') $$,
    $$ values ('aaaaaaaa-0000-4000-8000-0000000000d1'::uuid, '3001'::text, -5, 'reversal'::text,
               (select id from t_tx where name = 'm1'), null::uuid) $$,
    'the reversal row mirrors the original and points at it');
select results_eq(
    $$ select quantity_change, source, reversal_of from public.inventory_transactions
       where id = (select id from t_tx where name = 'm1') $$,
    $$ values (5, 'manual'::text, null::uuid) $$,
    'the original movement is kept unchanged');
select is(pg_temp.balance('3001'), 0, 'balance is 0');
select is(pg_temp.ledger_rows(), 2::bigint, 'original + reversal in the ledger');

-- 3. Idempotent repeat ---------------------------------------------------------

insert into t_res select 'r1-again', * from public.reverse_inventory_transaction((select id from t_tx where name = 'm1'));
select results_eq(
    $$ select reversal_id = (select reversal_id from t_res where name = 'r1'), qty, already
       from t_res where name = 'r1-again' $$,
    $$ values (true, 0, true) $$,
    'a repeat returns the same reversal as already reversed');
select is(pg_temp.ledger_rows(), 2::bigint, 'the repeat adds no movement');

insert into t_tx select 'm2', transaction_id from public.adjust_inventory('3001', 2);
reset role;
select pg_temp.stamp('m2', 2);
set local role authenticated;

insert into t_res select 'r1-later', * from public.reverse_inventory_transaction((select id from t_tx where name = 'm1'));
select results_eq(
    $$ select reversal_id = (select reversal_id from t_res where name = 'r1'), qty, already
       from t_res where name = 'r1-later' $$,
    $$ values (true, 2, true) $$,
    'still idempotent after a newer addition, reporting the current balance');
select is(pg_temp.balance('3001'), 2, 'the repeat did not change the balance');
select is(pg_temp.ledger_rows(), 3::bigint, 'and added no movement');

-- 4. Only the latest unreversed addition ------------------------------------------

insert into t_tx select 'm3', transaction_id from public.adjust_inventory('3001', 3);
reset role;
select pg_temp.stamp('m3', 3);
set local role authenticated;
select is(pg_temp.balance('3001'), 5, 'balance 2 + 3');

select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select id from t_tx where name = 'm2')) $$,
    'P0001', 'a newer addition of this part must be undone first',
    'an older addition cannot be reversed while a newer one is eligible');
select is(pg_temp.balance('3001'), 5, 'the refused call changed nothing');
select is(pg_temp.ledger_rows(), 4::bigint, 'and wrote nothing');

insert into t_res select 'r3', * from public.reverse_inventory_transaction((select id from t_tx where name = 'm3'));
select results_eq($$ select qty, already from t_res where name = 'r3' $$,
    $$ values (2, false) $$, 'the newest addition is reversed (5 → 2)');

insert into t_res select 'r2', * from public.reverse_inventory_transaction((select id from t_tx where name = 'm2'));
select results_eq($$ select qty, already from t_res where name = 'r2' $$,
    $$ values (0, false) $$, 'then the previous one becomes eligible (2 → 0)');

-- 5. Not reversible ------------------------------------------------------------------

insert into t_tx select 'm4', transaction_id from public.adjust_inventory('3001', 4);
reset role;
select pg_temp.stamp('m4', 4);
set local role authenticated;
insert into t_tx select 'd1', transaction_id from public.adjust_inventory('3001', -1);
reset role;
select pg_temp.stamp('d1', 5);
set local role authenticated;
select is(pg_temp.balance('3001'), 3, 'balance 4 - 1');

select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select id from t_tx where name = 'd1')) $$,
    'P0001', 'transaction cannot be reversed', 'a decrement cannot be reversed');
select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select reversal_id from t_res where name = 'r1')) $$,
    'P0001', 'transaction cannot be reversed', 'a reversal cannot be reversed');

-- Insufficient balance: reversing +4 would leave 3 - 4 < 0.
select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select id from t_tx where name = 'm4')) $$,
    'P0001', 'insufficient inventory to reverse this addition',
    'a reversal that would make the balance negative is refused');
select is(pg_temp.balance('3001'), 3, 'no partial change to the balance');
select is(
    (select count(*) from public.inventory_transactions
     where reversal_of = (select id from t_tx where name = 'm4')),
    0::bigint, 'and no reversal row');

-- A 'system' movement (only the owner can write one).
reset role;
with inserted as (
    insert into public.inventory_transactions (user_id, part_number, quantity_change, source)
    values ('aaaaaaaa-0000-4000-8000-0000000000d1', '3003', 1, 'system')
    returning id
)
insert into t_tx select 's1', id from inserted;
select pg_temp.stamp('s1', 6);
set local role authenticated;
select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select id from t_tx where name = 's1')) $$,
    'P0001', 'transaction cannot be reversed', 'a system movement cannot be reversed');

select throws_ok(
    $$ select * from public.reverse_inventory_transaction('99999999-0000-4000-8000-000000000000') $$,
    'P0001', 'transaction not found', 'an unknown id gets the generic error');
select throws_ok(
    $$ select * from public.reverse_inventory_transaction(null) $$,
    'P0001', 'transaction_id is required', 'a null id is refused');

-- 6. Other user and anon ---------------------------------------------------------

select set_config('request.jwt.claims',
    '{"sub": "bbbbbbbb-0000-4000-8000-0000000000d2", "role": "authenticated"}', true);
select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select id from t_tx where name = 'm4')) $$,
    'P0001', 'transaction not found', 'another user gets the same generic error');

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', true);
select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select id from t_tx where name = 'm4')) $$,
    '42501', null, 'anon cannot call it');
reset role;
select is(pg_temp.balance('3001'), 3, 'neither changed the balance');

-- 7. Addition from a confirmed scan ------------------------------------------------

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000d1", "role": "authenticated"}', true);
select is(
    (select saved_detection_count from public.create_scan(
        'f0000000-0000-4000-8000-000000000001', (select id from t_model), 'camera',
        '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
          {"class_id": 0, "raw_class": "3003", "confidence": 0.8, "bbox_x": 0.6, "bbox_y": 0.6, "bbox_width": 0.1, "bbox_height": 0.1}]')),
    2, 'scan with two 3003 detections');
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'f0000000-0000-4000-8000-000000000001';
select results_eq(
    $$ select applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('f0000000-0000-4000-8000-000000000001') $$,
    $$ values (1, 2, false) $$, 'scan confirmed: +2 of 3003');
insert into t_tx
select 'sc1', id from public.inventory_transactions
where scan_id = 'f0000000-0000-4000-8000-000000000001' and source = 'scan';
reset role;
select pg_temp.stamp('sc1', 7);
set local role authenticated;
select is(pg_temp.balance('3003'), 2, '3003 balance is 2');

insert into t_res select 'rsc1', * from public.reverse_inventory_transaction((select id from t_tx where name = 'sc1'));
select results_eq($$ select qty, already from t_res where name = 'rsc1' $$,
    $$ values (0, false) $$, 'the scan addition is reversed (2 → 0)');
select results_eq(
    $$ select quantity_change, source, reversal_of, scan_id from public.inventory_transactions
       where id = (select reversal_id from t_res where name = 'rsc1') $$,
    $$ values (-2, 'reversal'::text, (select id from t_tx where name = 'sc1'),
               'f0000000-0000-4000-8000-000000000001'::uuid) $$,
    'the reversal keeps the original scan_id');
select results_eq(
    $$ select status from public.scans where id = 'f0000000-0000-4000-8000-000000000001' $$,
    $$ values ('confirmed'::text) $$, 'the scan stays confirmed');
select results_eq(
    $$ select count(*)::integer from public.detections
       where scan_id = 'f0000000-0000-4000-8000-000000000001'
         and review_status = 'accepted' and resolved_part_number = '3003' $$,
    $$ values (2) $$, 'its detections are untouched');

select results_eq(
    $$ select applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('f0000000-0000-4000-8000-000000000001') $$,
    $$ values (1, 2, true) $$,
    'confirming again only reports the original totals');
select is(pg_temp.balance('3003'), 0, 'and does not add the reversed units back');
select is(
    (select count(*) from public.inventory_transactions
     where scan_id = 'f0000000-0000-4000-8000-000000000001'),
    2::bigint, 'scan movement + its reversal only');

-- 8. History and balances stay consistent -------------------------------------------

reset role;
select is(
    (select count(*) from public.inventory_transactions
     where user_id = 'aaaaaaaa-0000-4000-8000-0000000000d1' and source = 'reversal'),
    4::bigint, 'four reversals in total (m1, m3, m2, scan)');
select is(
    (select count(*) from (
        select reversal_of from public.inventory_transactions
        where reversal_of is not null group by reversal_of having count(*) > 1) as dup),
    0::bigint, 'no movement reversed twice');
select results_eq(
    $$ select ui.part_number, ui.quantity
       from public.user_inventory as ui
       where ui.user_id = 'aaaaaaaa-0000-4000-8000-0000000000d1'
       order by ui.part_number $$,
    $$ select t.part_number, sum(t.quantity_change)::integer
       from public.inventory_transactions as t
       where t.user_id = 'aaaaaaaa-0000-4000-8000-0000000000d1'
         and t.source <> 'system'
       group by t.part_number
       order by t.part_number $$,
    'each balance equals the sum of its movements (system row excluded: written to the ledger only by this test)');
select is(
    (select count(*) from public.inventory_transactions
     where id in (select id from t_tx) and reversal_of is null
       and source in ('manual', 'scan', 'system')),
    (select count(*) from t_tx)::bigint,
    'every original movement still exists, unmodified in kind');

-- 9. Reversing the last addition of a part brought back to eligibility -------------

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000d1", "role": "authenticated"}', true);
-- m4 (+4) is still the latest 3001 addition; add +2 so reversing m4 fits.
insert into t_tx select 'm5', transaction_id from public.adjust_inventory('3001', 2);
reset role;
select pg_temp.stamp('m5', 8);
set local role authenticated;
select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select id from t_tx where name = 'm4')) $$,
    'P0001', 'a newer addition of this part must be undone first',
    'm5 is now the latest addition');
insert into t_res select 'r5', * from public.reverse_inventory_transaction((select id from t_tx where name = 'm5'));
select results_eq($$ select qty, already from t_res where name = 'r5' $$,
    $$ values (3, false) $$, 'm5 reversed (5 → 3)');
select throws_ok(
    $$ select * from public.reverse_inventory_transaction((select id from t_tx where name = 'm4')) $$,
    'P0001', 'insufficient inventory to reverse this addition',
    'm4 is eligible again but the decrement left only 3 of its 4 units');

reset role;
select is(pg_temp.balance('3001'), 3, 'final 3001 balance is 3');
select is(
    (select count(*) from public.inventory_transactions as t
     where t.user_id = 'aaaaaaaa-0000-4000-8000-0000000000d1' and t.source = 'reversal'
       and exists (select 1 from public.inventory_transactions as o
                   where o.id = t.reversal_of
                     and (o.part_number <> t.part_number
                          or o.quantity_change <> -t.quantity_change
                          or o.user_id <> t.user_id
                          or o.scan_id is distinct from t.scan_id))),
    0::bigint, 'every reversal mirrors its original exactly');
select is(
    (select count(*) from public.user_inventory where quantity < 0),
    0::bigint, 'no negative balance anywhere');
select ok(
    (select count(*) from t_res) = 7,
    'seven successful reversal calls (r1, two repeats of r1, r3, r2, rsc1, r5)');

select * from finish();

rollback;
