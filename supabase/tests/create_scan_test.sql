-- M2.4: pgTAP tests for public.create_scan and the scan/detection grants.
-- Run with: supabase test db --local
-- Everything happens inside one transaction that is rolled back, so the
-- seeded catalog and detector registry are left untouched. Concurrency needs
-- two sessions and is covered separately (see the M2.4 notes).

begin;

create extension if not exists pgtap with schema extensions;

select plan(48);

-- Fixtures ------------------------------------------------------------------

create temp table t_before as
select
    (select count(*) from public.user_inventory) as inventory_rows,
    (select count(*) from public.inventory_transactions) as ledger_rows;

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values
    ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-000000000001',
     'authenticated', 'authenticated', 'scan-test-a@example.test', '{}', now(), now()),
    ('00000000-0000-0000-0000-000000000000', 'bbbbbbbb-0000-4000-8000-000000000002',
     'authenticated', 'authenticated', 'scan-test-b@example.test', '{}', now(), now());

create temp table t_payload (name text primary key, body jsonb);
grant select on t_payload to authenticated, anon;

create temp table t_model (id uuid);
insert into t_model select id from public.detector_models
where provider = 'roboflow' and model_name = 'aedifica' and model_version = '14';
grant select on t_model to authenticated, anon;

insert into t_payload (name, body) values
-- Six detections: registered (0/3003, 1/3001 twice: identical rows check
-- multiplicity), a pair not registered for aedifica/14 (15/3040: 3040 is
-- class 2 there; 15 is aedifica/12's id), and two id/label mismatches.
('six', '[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.91, "bbox_x": 0.25, "bbox_y": 0.30, "bbox_width": 0.10, "bbox_height": 0.12},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.88, "bbox_x": 0.50, "bbox_y": 0.50, "bbox_width": 0.20, "bbox_height": 0.15},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.88, "bbox_x": 0.50, "bbox_y": 0.50, "bbox_width": 0.20, "bbox_height": 0.15},
  {"class_id": 15, "raw_class": "3040", "confidence": 0,   "bbox_x": 0,    "bbox_y": 1,    "bbox_width": 1,    "bbox_height": 1},
  {"class_id": 0, "raw_class": "3001", "confidence": 1,    "bbox_x": 1,    "bbox_y": 0,    "bbox_width": 0.05, "bbox_height": 0.05},
  {"class_id": 1, "raw_class": "3003", "confidence": 0.5,  "bbox_x": 0.75, "bbox_y": 0.80, "bbox_width": 0.08, "bbox_height": 0.09}
]'),
-- Same six, in a different order.
('six_reordered', '[
  {"class_id": 1, "raw_class": "3003", "confidence": 0.5,  "bbox_x": 0.75, "bbox_y": 0.80, "bbox_width": 0.08, "bbox_height": 0.09},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.88, "bbox_x": 0.50, "bbox_y": 0.50, "bbox_width": 0.20, "bbox_height": 0.15},
  {"class_id": 15, "raw_class": "3040", "confidence": 0,   "bbox_x": 0,    "bbox_y": 1,    "bbox_width": 1,    "bbox_height": 1},
  {"class_id": 0, "raw_class": "3003", "confidence": 0.91, "bbox_x": 0.25, "bbox_y": 0.30, "bbox_width": 0.10, "bbox_height": 0.12},
  {"class_id": 0, "raw_class": "3001", "confidence": 1,    "bbox_x": 1,    "bbox_y": 0,    "bbox_width": 0.05, "bbox_height": 0.05},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.88, "bbox_x": 0.50, "bbox_y": 0.50, "bbox_width": 0.20, "bbox_height": 0.15}
]'),
-- One coordinate differs.
('six_changed', '[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.91, "bbox_x": 0.26, "bbox_y": 0.30, "bbox_width": 0.10, "bbox_height": 0.12},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.88, "bbox_x": 0.50, "bbox_y": 0.50, "bbox_width": 0.20, "bbox_height": 0.15},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.88, "bbox_x": 0.50, "bbox_y": 0.50, "bbox_width": 0.20, "bbox_height": 0.15},
  {"class_id": 15, "raw_class": "3040", "confidence": 0,   "bbox_x": 0,    "bbox_y": 1,    "bbox_width": 1,    "bbox_height": 1},
  {"class_id": 0, "raw_class": "3001", "confidence": 1,    "bbox_x": 1,    "bbox_y": 0,    "bbox_width": 0.05, "bbox_height": 0.05},
  {"class_id": 1, "raw_class": "3003", "confidence": 0.5,  "bbox_x": 0.75, "bbox_y": 0.80, "bbox_width": 0.08, "bbox_height": 0.09}
]'),
-- The duplicated detection appears once: same set, different multiplicity.
('five_dedup', '[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.91, "bbox_x": 0.25, "bbox_y": 0.30, "bbox_width": 0.10, "bbox_height": 0.12},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.88, "bbox_x": 0.50, "bbox_y": 0.50, "bbox_width": 0.20, "bbox_height": 0.15},
  {"class_id": 15, "raw_class": "3040", "confidence": 0,   "bbox_x": 0,    "bbox_y": 1,    "bbox_width": 1,    "bbox_height": 1},
  {"class_id": 0, "raw_class": "3001", "confidence": 1,    "bbox_x": 1,    "bbox_y": 0,    "bbox_width": 0.05, "bbox_height": 0.05},
  {"class_id": 1, "raw_class": "3003", "confidence": 0.5,  "bbox_x": 0.75, "bbox_y": 0.80, "bbox_width": 0.08, "bbox_height": 0.09}
]'),
('valid_one', '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'),
-- Invalid detection between two valid ones: the whole call must fail.
('bad_confidence', '[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1, "raw_class": "3001", "confidence": 1.5, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}
]'),
('bad_zero_width',   '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0, "bbox_height": 0.1}]'),
('bad_wide',         '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 1.01, "bbox_height": 0.1}]'),
('bad_negative_x',   '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": -0.01, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'),
('bad_fraction_id',  '[{"class_id": 1.5, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'),
('bad_negative_id',  '[{"class_id": -1, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'),
('bad_string_id',    '[{"class_id": "0", "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'),
('bad_string_coord', '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": "0.5", "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'),
('bad_blank_label',  '[{"class_id": 0, "raw_class": "  ", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'),
('bad_missing_key',  '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1}]'),
('bad_extra_key',    '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1, "predicted_part_number": "3001"}]'),
('bad_not_object',   '[[0, "3003", 0.9, 0.5, 0.5, 0.1, 0.1]]'),
('bad_not_array',    '{"class_id": 0}'),
('empty', '[]');

-- 1. Registry and privileges ----------------------------------------------

select results_eq(
    $$ select provider, model_name, model_version, architecture, is_active
       from public.detector_models order by model_version $$,
    $$ values ('roboflow'::text, 'aedifica'::text, '11'::text, null::text, false),
              ('roboflow'::text, 'aedifica'::text, '12'::text, null::text, false),
              ('roboflow'::text, 'aedifica'::text, '13'::text, null::text, false),
              ('roboflow'::text, 'aedifica'::text, '14'::text, null::text, true) $$,
    'roboflow/aedifica/14 is the active model; /11, /12 and /13 are kept inactive; architecture null'
);

select results_eq(
    $$ select dc.class_id, dc.raw_label, dc.part_number, dc.is_supported
       from public.detector_classes dc join t_model m on m.id = dc.detector_model_id
       order by dc.class_id $$,
    $$ values (0, '3003'::text, '3003'::text, true), (1, '3001'::text, '3001'::text, true),
              (2, '3040'::text, '3040'::text, true) $$,
    'exactly the three aedifica/14 classes are registered'
);

select ok(has_function_privilege('authenticated', 'public.create_scan(uuid, uuid, text, jsonb)', 'execute'),
    'authenticated can execute create_scan');
select ok(not has_function_privilege('anon', 'public.create_scan(uuid, uuid, text, jsonb)', 'execute'),
    'anon cannot execute create_scan');
select ok(not has_table_privilege('authenticated', 'public.scans', 'insert'),
    'authenticated has no direct INSERT on scans');
select ok(not has_table_privilege('authenticated', 'public.detections', 'insert'),
    'authenticated has no direct INSERT on detections');
select ok(not has_table_privilege('anon', 'public.scans', 'insert')
          and not has_table_privilege('anon', 'public.detections', 'insert'),
    'anon has no direct INSERT on scans or detections');
select ok(has_table_privilege('authenticated', 'public.scans', 'select')
          and has_column_privilege('authenticated', 'public.scans', 'status', 'update')
          and has_column_privilege('authenticated', 'public.detections', 'review_status', 'update')
          and has_column_privilege('authenticated', 'public.detections', 'resolved_part_number', 'update'),
    'SELECT and the review/cancel UPDATE grants are kept');

-- 2. Creation as user A ----------------------------------------------------

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-000000000001", "role": "authenticated"}', true);

select results_eq(
    $$ select * from public.create_scan(
         '11111111-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'six')) $$,
    $$ values ('11111111-0000-4000-8000-000000000001'::uuid, 6, false) $$,
    'a new scan with six detections is created'
);

select results_eq(
    $$ select user_id, source, status, image_path, error_message, confirmed_at,
              detector_model_id = (select id from t_model)
       from public.scans where id = '11111111-0000-4000-8000-000000000001' $$,
    $$ values ('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'camera'::text, 'pending_review'::text,
               null::text, null::text, null::timestamptz, true) $$,
    'the scan belongs to the caller, is pending_review and has no image'
);

select results_eq(
    $$ select class_id, raw_class, predicted_part_number, count(*)::integer
       from public.detections where scan_id = '11111111-0000-4000-8000-000000000001'
       group by 1, 2, 3 order by 1, 2 $$,
    $$ values
         (0, '3001'::text, null::text, 1),
         (0, '3003'::text, '3003'::text, 1),
         (1, '3001'::text, '3001'::text, 2),
         (1, '3003'::text, null::text, 1),
         (15, '3040'::text, null::text, 1) $$,
    'predicted part comes from the registry; unregistered or mismatched classes stay null'
);

select is(
    (select count(*)::integer from public.detections
     where scan_id = '11111111-0000-4000-8000-000000000001'
       and review_status = 'pending' and resolved_part_number is null),
    6,
    'every detection starts pending with no resolved part'
);

-- 3. Retries ---------------------------------------------------------------

select results_eq(
    $$ select * from public.create_scan(
         '11111111-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'six_reordered')) $$,
    $$ values ('11111111-0000-4000-8000-000000000001'::uuid, 6, true) $$,
    'an identical retry (any order) returns the existing scan'
);

select is(
    (select count(*)::integer from public.detections
     where scan_id = '11111111-0000-4000-8000-000000000001'),
    6,
    'the retry inserted no detections'
);

select throws_ok(
    $$ select * from public.create_scan(
         '11111111-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'six_changed')) $$,
    'P0001', 'scan already exists with different content',
    'a retry with a changed coordinate is rejected'
);

select throws_ok(
    $$ select * from public.create_scan(
         '11111111-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'five_dedup')) $$,
    'P0001', 'scan already exists with different content',
    'a retry with a different multiplicity is rejected'
);

select throws_ok(
    $$ select * from public.create_scan(
         '11111111-0000-4000-8000-000000000001', (select id from t_model), 'gallery',
         (select body from t_payload where name = 'six')) $$,
    'P0001', 'scan already exists with different content',
    'a retry with a different source is rejected'
);

-- Review one detection, then retry: review fields are not compared.
update public.detections
set review_status = 'accepted', resolved_part_number = '3003'
where scan_id = '11111111-0000-4000-8000-000000000001' and raw_class = '3003' and class_id = 0;

select results_eq(
    $$ select * from public.create_scan(
         '11111111-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'six')) $$,
    $$ values ('11111111-0000-4000-8000-000000000001'::uuid, 6, true) $$,
    'a retry is still recognised after a detection was reviewed'
);

-- 4. Invalid payloads: nothing is stored -----------------------------------

select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000001', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_confidence')) $$,
    'P0001', 'invalid detection at index 1', 'confidence > 1 between valid detections is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000002', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_zero_width')) $$,
    'P0001', 'invalid detection at index 0', 'zero width is rejected (not nudged above zero)');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000003', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_wide')) $$,
    'P0001', 'invalid detection at index 0', 'width > 1 is rejected (not clamped)');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000004', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_negative_x')) $$,
    'P0001', 'invalid detection at index 0', 'negative bbox_x is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000005', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_fraction_id')) $$,
    'P0001', 'invalid detection at index 0', 'fractional class_id is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000006', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_negative_id')) $$,
    'P0001', 'invalid detection at index 0', 'negative class_id is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000007', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_string_id')) $$,
    'P0001', 'invalid detection at index 0', 'class_id as a JSON string is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000008', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_string_coord')) $$,
    'P0001', 'invalid detection at index 0', 'a coordinate as a JSON string is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000009', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_blank_label')) $$,
    'P0001', 'invalid detection at index 0', 'a blank raw_class is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-00000000000a', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_missing_key')) $$,
    'P0001', 'invalid detection at index 0', 'a missing field is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-00000000000b', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_extra_key')) $$,
    'P0001', 'invalid detection at index 0', 'a client-supplied predicted_part_number is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-00000000000c', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_not_object')) $$,
    'P0001', 'invalid detection at index 0', 'a non-object element is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-00000000000d', (select id from t_model), 'camera', (select body from t_payload where name = 'bad_not_array')) $$,
    'P0001', 'detections must be a JSON array', 'a JSON object instead of an array is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-00000000000e', (select id from t_model), 'camera', null) $$,
    'P0001', 'detections must be a JSON array', 'null detections are rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-00000000000f', (select id from t_model), 'sorter', (select body from t_payload where name = 'valid_one')) $$,
    'P0001', 'source must be camera or gallery', 'source sorter is rejected');
select throws_ok($$ select * from public.create_scan(null, (select id from t_model), 'camera', (select body from t_payload where name = 'valid_one')) $$,
    'P0001', 'scan_id is required', 'a null scan id is rejected');
select throws_ok($$ select * from public.create_scan('22222222-0000-4000-8000-000000000010', '99999999-0000-4000-8000-000000000000', 'camera', (select body from t_payload where name = 'valid_one')) $$,
    'P0001', 'detector model is not available', 'an unregistered model is rejected');

select is(
    (select count(*)::integer from public.scans where id::text like '22222222-%'),
    0,
    'no rejected call left a scan behind'
);

-- 5. Empty array -------------------------------------------------------------

select results_eq(
    $$ select * from public.create_scan(
         '33333333-0000-4000-8000-000000000001', (select id from t_model), 'gallery',
         (select body from t_payload where name = 'empty')) $$,
    $$ values ('33333333-0000-4000-8000-000000000001'::uuid, 0, false) $$,
    'an empty array creates a valid scan with zero detections'
);

-- 6. Direct writes are rejected ---------------------------------------------

select throws_ok(
    $$ insert into public.scans (id, user_id, source)
       values ('44444444-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'camera') $$,
    '42501', null, 'authenticated cannot INSERT into scans directly'
);
select throws_ok(
    $$ insert into public.detections (scan_id, class_id, raw_class, confidence, bbox_x, bbox_y, bbox_width, bbox_height)
       values ('11111111-0000-4000-8000-000000000001', 0, '3003', 0.9, 0.5, 0.5, 0.1, 0.1) $$,
    '42501', null, 'authenticated cannot INSERT into detections directly'
);

-- 7. User B ------------------------------------------------------------------

select set_config('request.jwt.claims',
    '{"sub": "bbbbbbbb-0000-4000-8000-000000000002", "role": "authenticated"}', true);

select is(
    (select count(*)::integer from public.scans where id = '11111111-0000-4000-8000-000000000001'),
    0,
    'user B cannot read user A''s scan'
);
select is(
    (select count(*)::integer from public.detections where scan_id = '11111111-0000-4000-8000-000000000001'),
    0,
    'user B cannot read user A''s detections'
);
select throws_ok(
    $$ select * from public.create_scan(
         '11111111-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'six')) $$,
    'P0001', 'scan id is not available',
    'user B cannot reuse user A''s scan id, even with identical content'
);

-- 8. Anonymous ---------------------------------------------------------------

reset role;
set local role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', true);

select throws_ok(
    $$ select * from public.create_scan(
         '55555555-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'valid_one')) $$,
    '42501', null, 'anon cannot execute create_scan'
);

-- 9. Deactivated model (as owner) -------------------------------------------

reset role;
update public.detector_models set is_active = false;

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-000000000001", "role": "authenticated"}', true);

select throws_ok(
    $$ select * from public.create_scan(
         '66666666-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'valid_one')) $$,
    'P0001', 'detector model is not available',
    'a new scan needs an active model'
);
select results_eq(
    $$ select * from public.create_scan(
         '11111111-0000-4000-8000-000000000001', (select id from t_model), 'camera',
         (select body from t_payload where name = 'six')) $$,
    $$ values ('11111111-0000-4000-8000-000000000001'::uuid, 6, true) $$,
    'an existing scan is still recognised after its model is deactivated'
);

-- 10. Totals and inventory -------------------------------------------------

reset role;

select is(
    (select count(*)::integer from public.scans
     where user_id = 'aaaaaaaa-0000-4000-8000-000000000001'),
    2,
    'user A ends with exactly two scans'
);
select is((select count(*) from public.user_inventory), (select inventory_rows from t_before),
    'user_inventory untouched');
select is((select count(*) from public.inventory_transactions), (select ledger_rows from t_before),
    'inventory ledger untouched');

select * from finish();

rollback;
