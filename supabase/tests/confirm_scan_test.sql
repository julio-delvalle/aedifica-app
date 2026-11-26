-- M2.5: pgTAP tests for public.confirm_scan and the review/confirm
-- serialization trigger (migration 07). Run with: supabase test db --local
-- One rolled-back transaction; the seeded catalog and registry are untouched.
-- The two-session races are covered by confirm_scan_race.sh.

begin;

create extension if not exists pgtap with schema extensions;

select plan(33);

-- Fixtures ------------------------------------------------------------------

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values
    ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000c1',
     'authenticated', 'authenticated', 'confirm-a@example.test', '{}', now(), now()),
    ('00000000-0000-0000-0000-000000000000', 'bbbbbbbb-0000-4000-8000-0000000000c2',
     'authenticated', 'authenticated', 'confirm-b@example.test', '{}', now(), now());

create temp table t_model as
select id from public.detector_models
where provider = 'roboflow' and model_name = 'aedifica' and model_version = '14';
grant select on t_model to authenticated, anon;

create temp table t_before as
select
    (select count(*) from public.user_inventory) as inventory_rows,
    (select count(*) from public.inventory_transactions) as ledger_rows;

-- Six detections: 3003, 3001, 3001, a 3040 unregistered for /14 (15/3040), two mismatches.
create temp table t_six (body jsonb);
insert into t_six values ('[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.4, "bbox_y": 0.4, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 0, "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.6, "bbox_y": 0.6, "bbox_width": 0.1, "bbox_height": 0.1}
]');
grant select on t_six to authenticated, anon;

-- 1. Wiring ------------------------------------------------------------------

select has_trigger('public', 'detections', 'detections_require_pending_scan',
    'detections has the review/confirm serialization trigger');
select ok(not has_function_privilege('authenticated',
    'public.detections_require_pending_scan()', 'execute'),
    'the trigger function is not callable by clients');
select ok(has_function_privilege('authenticated', 'public.confirm_scan(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.confirm_scan(uuid)', 'execute'),
    'confirm_scan is executable by authenticated only');

-- 2. Scan of user A ------------------------------------------------------------

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000c1", "role": "authenticated"}', true);

select is(
    (select saved_detection_count from public.create_scan(
        'c0000000-0000-4000-8000-000000000001', (select id from t_model), 'camera',
        (select body from t_six))),
    6, 'scan with six detections created');

select throws_ok(
    $$ select * from public.confirm_scan('c0000000-0000-4000-8000-000000000001') $$,
    'P0001', 'scan has unreviewed detections',
    'pending detections block confirmation');

-- Review: 3003 accepted, both 3001 accepted, 3040 corrected → 3023,
-- mismatch "3001" corrected → 3001, mismatch "3003" rejected.
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'c0000000-0000-4000-8000-000000000001' and predicted_part_number is not null;
update public.detections set review_status = 'corrected', resolved_part_number = '3023'
where scan_id = 'c0000000-0000-4000-8000-000000000001' and raw_class = '3040';
update public.detections set review_status = 'corrected', resolved_part_number = '3001'
where scan_id = 'c0000000-0000-4000-8000-000000000001' and class_id = 0 and raw_class = '3001';
update public.detections set review_status = 'rejected', resolved_part_number = null
where scan_id = 'c0000000-0000-4000-8000-000000000001' and class_id = 1 and raw_class = '3003';

select is(
    (select count(*)::integer from public.detections
     where scan_id = 'c0000000-0000-4000-8000-000000000001' and review_status = 'pending'),
    0, 'reviews on a pending scan pass the trigger');

-- 3. User B cannot confirm A's scan --------------------------------------------

select set_config('request.jwt.claims',
    '{"sub": "bbbbbbbb-0000-4000-8000-0000000000c2", "role": "authenticated"}', true);
select throws_ok(
    $$ select * from public.confirm_scan('c0000000-0000-4000-8000-000000000001') $$,
    'P0001', 'scan not found', 'another user cannot confirm the scan');

-- 4. Confirmation --------------------------------------------------------------

select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000c1", "role": "authenticated"}', true);

select results_eq(
    $$ select confirmed_scan_id, applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('c0000000-0000-4000-8000-000000000001') $$,
    $$ values ('c0000000-0000-4000-8000-000000000001'::uuid, 3, 5, false) $$,
    'accepted/corrected grouped by resolved part: 3 movements, 5 units; rejected excluded'
);

select results_eq(
    $$ select part_number, quantity from public.user_inventory
       where user_id = 'aaaaaaaa-0000-4000-8000-0000000000c1' order by part_number $$,
    $$ values ('3001'::text, 3), ('3003'::text, 1), ('3023'::text, 1) $$,
    'inventory gained 3001 x3, 3003 x1, 3023 x1'
);

select results_eq(
    $$ select part_number, quantity_change, source from public.inventory_transactions
       where scan_id = 'c0000000-0000-4000-8000-000000000001' order by part_number $$,
    $$ values ('3001'::text, 3, 'scan'::text), ('3003'::text, 1, 'scan'::text),
              ('3023'::text, 1, 'scan'::text) $$,
    'one scan movement per resolved part'
);

select results_eq(
    $$ select status, confirmed_at is not null from public.scans
       where id = 'c0000000-0000-4000-8000-000000000001' $$,
    $$ values ('confirmed'::text, true) $$,
    'the scan is confirmed'
);

-- 5. Idempotency -----------------------------------------------------------------

select results_eq(
    $$ select confirmed_scan_id, applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('c0000000-0000-4000-8000-000000000001') $$,
    $$ values ('c0000000-0000-4000-8000-000000000001'::uuid, 3, 5, true) $$,
    'a repeated confirmation reports the same totals as already confirmed'
);
select is(
    (select count(*)::integer from public.inventory_transactions
     where scan_id = 'c0000000-0000-4000-8000-000000000001'),
    3, 'no duplicate movements');
select is(
    (select sum(quantity)::integer from public.user_inventory
     where user_id = 'aaaaaaaa-0000-4000-8000-0000000000c1'),
    5, 'no duplicate units');

-- 6. A confirmed scan is frozen --------------------------------------------------

select results_eq(
    $$ with changed as (
         update public.detections set review_status = 'rejected', resolved_part_number = null
         where scan_id = 'c0000000-0000-4000-8000-000000000001'
         returning 1)
       select count(*)::integer from changed $$,
    $$ values (0) $$,
    'the owner cannot review a confirmed scan (RLS: zero rows)');

reset role;
select throws_ok(
    $$ update public.detections set review_status = 'rejected', resolved_part_number = null
       where scan_id = 'c0000000-0000-4000-8000-000000000001' $$,
    'P0001', 'scan is not pending review',
    'even the table owner cannot change detections of a confirmed scan');

-- 7. All rejected → confirmed with nothing added ---------------------------------

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000c1", "role": "authenticated"}', true);

select is(
    (select saved_detection_count from public.create_scan(
        'c0000000-0000-4000-8000-000000000002', (select id from t_model), 'gallery',
        (select body from t_six))),
    6, 'second scan created');
update public.detections set review_status = 'rejected', resolved_part_number = null
where scan_id = 'c0000000-0000-4000-8000-000000000002';

select results_eq(
    $$ select applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('c0000000-0000-4000-8000-000000000002') $$,
    $$ values (0, 0, false) $$,
    'an all-rejected scan confirms with zero movements and units'
);
select is(
    (select status from public.scans where id = 'c0000000-0000-4000-8000-000000000002'),
    'confirmed', 'the all-rejected scan is closed as confirmed');
select is(
    (select sum(quantity)::integer from public.user_inventory
     where user_id = 'aaaaaaaa-0000-4000-8000-0000000000c1'),
    5, 'inventory unchanged by the all-rejected scan');

-- 8. Cancelled and empty scans -----------------------------------------------------

select is(
    (select saved_detection_count from public.create_scan(
        'c0000000-0000-4000-8000-000000000003', (select id from t_model), 'camera',
        (select body from t_six))),
    6, 'third scan created');
update public.scans set status = 'cancelled' where id = 'c0000000-0000-4000-8000-000000000003';
select throws_ok(
    $$ select * from public.confirm_scan('c0000000-0000-4000-8000-000000000003') $$,
    'P0001', 'scan cannot be confirmed from its current status',
    'a cancelled scan cannot be confirmed');
select results_eq(
    $$ with changed as (
         update public.detections set review_status = 'rejected', resolved_part_number = null
         where scan_id = 'c0000000-0000-4000-8000-000000000003'
         returning 1)
       select count(*)::integer from changed $$,
    $$ values (0) $$,
    'a cancelled scan cannot be reviewed');

select is(
    (select saved_detection_count from public.create_scan(
        'c0000000-0000-4000-8000-000000000004', (select id from t_model), 'camera', '[]')),
    0, 'empty scan created');
select results_eq(
    $$ select applied_transaction_count, total_quantity_added
       from public.confirm_scan('c0000000-0000-4000-8000-000000000004') $$,
    $$ values (0, 0) $$,
    'an empty scan confirms with nothing added'
);

-- 9. Failed confirmations leave nothing behind ------------------------------------

select is(
    (select saved_detection_count from public.create_scan(
        'c0000000-0000-4000-8000-000000000005', (select id from t_model), 'camera',
        (select body from t_six))),
    6, 'fifth scan created');
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'c0000000-0000-4000-8000-000000000005' and predicted_part_number is not null;
select throws_ok(
    $$ select * from public.confirm_scan('c0000000-0000-4000-8000-000000000005') $$,
    'P0001', 'scan has unreviewed detections',
    'partly reviewed scan is rejected');
select is(
    (select count(*)::integer from public.inventory_transactions
     where scan_id = 'c0000000-0000-4000-8000-000000000005'),
    0, 'the rejected confirmation wrote no movements');
select is(
    (select status from public.scans where id = 'c0000000-0000-4000-8000-000000000005'),
    'pending_review', 'and left the scan pending');

-- 10. Anonymous and direct writes ------------------------------------------------

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', true);
select throws_ok(
    $$ select * from public.confirm_scan('c0000000-0000-4000-8000-000000000005') $$,
    '42501', null, 'anon cannot confirm');

reset role;
select ok(not has_table_privilege('authenticated', 'public.user_inventory', 'insert')
          and not has_table_privilege('authenticated', 'public.user_inventory', 'update')
          and not has_table_privilege('authenticated', 'public.inventory_transactions', 'insert'),
    'clients cannot write inventory or the ledger directly');
select ok(not has_column_privilege('authenticated', 'public.scans', 'confirmed_at', 'update'),
    'clients cannot set confirmed_at directly');

select is((select count(*) from public.inventory_transactions)
          - (select ledger_rows from t_before), 3::bigint,
    'only the first confirmation added ledger rows');

select * from finish();

rollback;
