-- M4: pgTAP tests for the aedifica/12 registration (migration 09 + seed) and
-- for scans that were pending under aedifica/11 when it was deactivated.
-- Run with: supabase test db --local
-- One rolled-back transaction; the seeded catalog and registry are untouched.

begin;

create extension if not exists pgtap with schema extensions;

select plan(17);

-- Fixtures ------------------------------------------------------------------

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values
    ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000e1',
     'authenticated', 'authenticated', 'registry-a@example.test', '{}', now(), now());

create temp table t_models as
select model_version, id from public.detector_models
where provider = 'roboflow' and model_name = 'aedifica';
grant select on t_models to authenticated, anon;

create temp table t_old (body jsonb);
insert into t_old values ('[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1}
]');
grant select on t_old to authenticated, anon;

-- Supported pairs, residual outputs and inconsistent id/label pairs.
create temp table t_new (body jsonb);
insert into t_new values ('[
  {"class_id": 0,  "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1,  "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "cat",  "confidence": 0.9, "bbox_x": 0.4, "bbox_y": 0.4, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.6, "bbox_y": 0.6, "bbox_width": 0.1, "bbox_height": 0.1}
]');
grant select on t_new to authenticated, anon;

-- 1. Registry ------------------------------------------------------------------

select results_eq(
    $$ select provider, model_name, model_version, architecture, is_active
       from public.detector_models order by model_version $$,
    $$ values ('roboflow'::text, 'aedifica'::text, '11'::text, null::text, false),
              ('roboflow'::text, 'aedifica'::text, '12'::text, null::text, true) $$,
    'aedifica/11 stays registered but inactive; aedifica/12 is the only active model'
);

select results_eq(
    $$ select dc.class_id, dc.raw_label, dc.part_number, dc.is_supported
       from public.detector_classes dc
       where dc.detector_model_id = (select id from t_models where model_version = '11')
       order by dc.class_id $$,
    $$ values (0, '3003'::text, '3003'::text, true), (1, '3001'::text, '3001'::text, true) $$,
    'the aedifica/11 classes are kept unchanged'
);

select results_eq(
    $$ select dc.class_id, dc.raw_label, dc.part_number, dc.is_supported
       from public.detector_classes dc
       where dc.detector_model_id = (select id from t_models where model_version = '12')
       order by dc.class_id $$,
    $$ values (0, '3003'::text, '3003'::text, true),
              (1, '3001'::text, '3001'::text, true),
              (15, '3040'::text, '3040'::text, true) $$,
    'aedifica/12 registers exactly 0/3003, 1/3001 and 15/3040; residual 2-14 are absent'
);

-- 2. A scan created while aedifica/11 was still active ---------------------------
-- (Owner switches the active model back to /11 only for this fixture.)

update public.detector_models set is_active = false where id = (select id from t_models where model_version = '12');
update public.detector_models set is_active = true  where id = (select id from t_models where model_version = '11');

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000e1", "role": "authenticated"}', true);

select results_eq(
    $$ select * from public.create_scan(
         'e0000000-0000-4000-8000-000000000011', (select id from t_models where model_version = '11'),
         'camera', (select body from t_old)) $$,
    $$ values ('e0000000-0000-4000-8000-000000000011'::uuid, 2, false) $$,
    'fixture: a pending scan exists under aedifica/11'
);

reset role;
update public.detector_models set is_active = false where id = (select id from t_models where model_version = '11');
update public.detector_models set is_active = true  where id = (select id from t_models where model_version = '12');

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000e1", "role": "authenticated"}', true);

select throws_ok(
    $$ select * from public.create_scan(
         'e0000000-0000-4000-8000-000000000012', (select id from t_models where model_version = '11'),
         'camera', (select body from t_old)) $$,
    'P0001', 'detector model is not available',
    'no new scan can be created with aedifica/11'
);

select results_eq(
    $$ select * from public.create_scan(
         'e0000000-0000-4000-8000-000000000011', (select id from t_models where model_version = '11'),
         'camera', (select body from t_old)) $$,
    $$ values ('e0000000-0000-4000-8000-000000000011'::uuid, 2, true) $$,
    'a retry of the existing /11 scan is still recognised'
);

select results_eq(
    $$ select status, detector_model_id = (select id from t_models where model_version = '11')
       from public.scans where id = 'e0000000-0000-4000-8000-000000000011' $$,
    $$ values ('pending_review'::text, true) $$,
    'the /11 scan keeps its model and stays pending'
);

update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'e0000000-0000-4000-8000-000000000011';

select is(
    (select count(*)::integer from public.detections
     where scan_id = 'e0000000-0000-4000-8000-000000000011' and review_status = 'accepted'),
    2, 'the /11 scan is still reviewable');

select results_eq(
    $$ select confirmed_scan_id, applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('e0000000-0000-4000-8000-000000000011') $$,
    $$ values ('e0000000-0000-4000-8000-000000000011'::uuid, 2, 2, false) $$,
    'the /11 scan is still confirmable, once'
);

select results_eq(
    $$ select confirmed_scan_id, applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('e0000000-0000-4000-8000-000000000011') $$,
    $$ values ('e0000000-0000-4000-8000-000000000011'::uuid, 2, 2, true) $$,
    'confirming it again adds nothing'
);

-- 3. A new scan under aedifica/12 --------------------------------------------------

select results_eq(
    $$ select * from public.create_scan(
         'e0000000-0000-4000-8000-000000000021', (select id from t_models where model_version = '12'),
         'camera', (select body from t_new)) $$,
    $$ values ('e0000000-0000-4000-8000-000000000021'::uuid, 6, false) $$,
    'a new scan is created with aedifica/12 and keeps all six boxes'
);

select results_eq(
    $$ select class_id, raw_class, predicted_part_number
       from public.detections where scan_id = 'e0000000-0000-4000-8000-000000000021'
       order by class_id, raw_class $$,
    $$ values
         (0,  '3003'::text, '3003'::text),
         (1,  '3001'::text, '3001'::text),
         (2,  '3040'::text, null::text),
         (2,  'cat'::text,  null::text),
         (15, '3001'::text, null::text),
         (15, '3040'::text, '3040'::text) $$,
    '15/3040 maps to 3040; residual and mismatched pairs keep a null prediction'
);

select throws_ok(
    $$ select * from public.confirm_scan('e0000000-0000-4000-8000-000000000021') $$,
    'P0001', 'scan has unreviewed detections',
    'unrecognised boxes block confirmation until reviewed'
);

-- Recognised boxes accepted; the unrecognised ones reviewed by hand.
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'e0000000-0000-4000-8000-000000000021' and predicted_part_number is not null;
update public.detections set review_status = 'rejected', resolved_part_number = null
where scan_id = 'e0000000-0000-4000-8000-000000000021' and predicted_part_number is null;

select results_eq(
    $$ select confirmed_scan_id, applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('e0000000-0000-4000-8000-000000000021') $$,
    $$ values ('e0000000-0000-4000-8000-000000000021'::uuid, 3, 3, false) $$,
    'only the reviewed, accepted parts are applied'
);

select results_eq(
    $$ select part_number, quantity from public.user_inventory
       where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1' order by part_number $$,
    $$ values ('3001'::text, 2), ('3003'::text, 2), ('3040'::text, 1) $$,
    'inventory: one unit per confirmed box of each scan, 3040 included'
);

-- 4. History untouched ---------------------------------------------------------------

reset role;

select is(
    (select count(*)::integer from public.detections d
     join public.scans s on s.id = d.scan_id
     where s.id = 'e0000000-0000-4000-8000-000000000011'
       and s.detector_model_id = (select id from t_models where model_version = '11')),
    2, 'the /11 scan and its detections were not moved to aedifica/12');

select is(
    (select count(*)::integer from public.detector_models where is_active),
    1, 'exactly one active model at the end');

select * from finish();

rollback;
