-- M4: pgTAP tests for the aedifica/14 registration (migration 12 + seed),
-- for the preserved aedifica/11, /12 and /13 rows (class 15 keeps meaning
-- 3040 for /12 only; /13 and /14 share 0/3003, 1/3001 and 2/3040) and for
-- scans that were pending under /13 when /14 became active. Run with: supabase test db --local
-- One rolled-back transaction; the seeded catalog and registry are untouched.

begin;

create extension if not exists pgtap with schema extensions;

select plan(20);

-- Fixtures ------------------------------------------------------------------

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values
    ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000e1',
     'authenticated', 'authenticated', 'registry-a@example.test', '{}', now(), now());

create temp table t_models as
select model_version, id from public.detector_models
where provider = 'roboflow' and model_name = 'aedifica';
grant select on t_models to authenticated, anon;

-- A /13 scan: one 3003 and one 3040 with /13's id 2.
create temp table t_old (body jsonb);
insert into t_old values ('[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2, "raw_class": "3040", "confidence": 0.8, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1}
]');
grant select on t_old to authenticated, anon;

-- A /14 scan: the three registered pairs, /12's 15/3040 and two mismatches.
create temp table t_new (body jsonb);
insert into t_new values ('[
  {"class_id": 0,  "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1,  "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.4, "bbox_y": 0.4, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 0,  "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.6, "bbox_y": 0.6, "bbox_width": 0.1, "bbox_height": 0.1}
]');
grant select on t_new to authenticated, anon;

-- 1. Registry ------------------------------------------------------------------

select results_eq(
    $$ select provider, model_name, model_version, architecture, is_active
       from public.detector_models order by model_version $$,
    $$ values ('roboflow'::text, 'aedifica'::text, '11'::text, null::text, false),
              ('roboflow'::text, 'aedifica'::text, '12'::text, null::text, false),
              ('roboflow'::text, 'aedifica'::text, '13'::text, null::text, false),
              ('roboflow'::text, 'aedifica'::text, '14'::text, null::text, true) $$,
    'aedifica/11, /12 and /13 stay registered but inactive; aedifica/14 is the only active model'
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
    'the aedifica/12 classes are kept unchanged: 15 still means 3040 for /12'
);

select results_eq(
    $$ select dc.class_id, dc.raw_label, dc.part_number, dc.is_supported
       from public.detector_classes dc
       where dc.detector_model_id = (select id from t_models where model_version = '13')
       order by dc.class_id $$,
    $$ values (0, '3003'::text, '3003'::text, true),
              (1, '3001'::text, '3001'::text, true),
              (2, '3040'::text, '3040'::text, true) $$,
    'the aedifica/13 classes are kept unchanged'
);

select results_eq(
    $$ select dc.class_id, dc.raw_label, dc.part_number, dc.is_supported
       from public.detector_classes dc
       where dc.detector_model_id = (select id from t_models where model_version = '14')
       order by dc.class_id $$,
    $$ values (0, '3003'::text, '3003'::text, true),
              (1, '3001'::text, '3001'::text, true),
              (2, '3040'::text, '3040'::text, true) $$,
    'aedifica/14 registers exactly 0/3003, 1/3001 and 2/3040'
);

-- 2. A scan created while aedifica/13 was still active ---------------------------
-- (Owner switches the active model back to /13 only for this fixture.)

update public.detector_models set is_active = false where id = (select id from t_models where model_version = '14');
update public.detector_models set is_active = true  where id = (select id from t_models where model_version = '13');

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000e1", "role": "authenticated"}', true);

select results_eq(
    $$ select * from public.create_scan(
         'e0000000-0000-4000-8000-000000000013', (select id from t_models where model_version = '13'),
         'camera', (select body from t_old)) $$,
    $$ values ('e0000000-0000-4000-8000-000000000013'::uuid, 2, false) $$,
    'fixture: a pending scan exists under aedifica/13'
);

select results_eq(
    $$ select class_id, raw_class, predicted_part_number
       from public.detections where scan_id = 'e0000000-0000-4000-8000-000000000013'
       order by class_id $$,
    $$ values (0, '3003'::text, '3003'::text), (2, '3040'::text, '3040'::text) $$,
    'under /13, 2/3040 maps to 3040'
);

reset role;
update public.detector_models set is_active = false where id = (select id from t_models where model_version = '13');
update public.detector_models set is_active = true  where id = (select id from t_models where model_version = '14');

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000e1", "role": "authenticated"}', true);

select throws_ok(
    $$ select * from public.create_scan(
         'e0000000-0000-4000-8000-000000000014', (select id from t_models where model_version = '13'),
         'camera', (select body from t_old)) $$,
    'P0001', 'detector model is not available',
    'no new scan can be created with aedifica/13'
);

select results_eq(
    $$ select * from public.create_scan(
         'e0000000-0000-4000-8000-000000000013', (select id from t_models where model_version = '13'),
         'camera', (select body from t_old)) $$,
    $$ values ('e0000000-0000-4000-8000-000000000013'::uuid, 2, true) $$,
    'a retry of the existing /13 scan is still recognised'
);

select results_eq(
    $$ select status, detector_model_id = (select id from t_models where model_version = '13')
       from public.scans where id = 'e0000000-0000-4000-8000-000000000013' $$,
    $$ values ('pending_review'::text, true) $$,
    'the /13 scan keeps its model and stays pending'
);

update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'e0000000-0000-4000-8000-000000000013';

select is(
    (select count(*)::integer from public.detections
     where scan_id = 'e0000000-0000-4000-8000-000000000013' and review_status = 'accepted'),
    2, 'the /13 scan is still reviewable');

select results_eq(
    $$ select confirmed_scan_id, applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('e0000000-0000-4000-8000-000000000013') $$,
    $$ values ('e0000000-0000-4000-8000-000000000013'::uuid, 2, 2, false) $$,
    'the /13 scan is still confirmable, once'
);

select results_eq(
    $$ select confirmed_scan_id, applied_transaction_count, total_quantity_added, already_confirmed
       from public.confirm_scan('e0000000-0000-4000-8000-000000000013') $$,
    $$ values ('e0000000-0000-4000-8000-000000000013'::uuid, 2, 2, true) $$,
    'confirming it again adds nothing'
);

-- 3. A new scan under aedifica/14 --------------------------------------------------

select results_eq(
    $$ select * from public.create_scan(
         'e0000000-0000-4000-8000-000000000021', (select id from t_models where model_version = '14'),
         'camera', (select body from t_new)) $$,
    $$ values ('e0000000-0000-4000-8000-000000000021'::uuid, 6, false) $$,
    'a new scan is created with aedifica/14 and keeps all six boxes'
);

select results_eq(
    $$ select class_id, raw_class, predicted_part_number
       from public.detections where scan_id = 'e0000000-0000-4000-8000-000000000021'
       order by class_id, raw_class $$,
    $$ values
         (0,  '3003'::text, '3003'::text),
         (0,  '3040'::text, null::text),
         (1,  '3001'::text, '3001'::text),
         (2,  '3003'::text, null::text),
         (2,  '3040'::text, '3040'::text),
         (15, '3040'::text, null::text) $$,
    'under /14, 2/3040 maps to 3040; /12''s 15/3040 and mismatched pairs stay null'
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
    $$ values ('3001'::text, 1), ('3003'::text, 2), ('3040'::text, 2) $$,
    'inventory: one unit per confirmed box of each scan, 3040 from both models'
);

-- 4. History untouched ---------------------------------------------------------------

reset role;

select is(
    (select count(*)::integer from public.detections d
     join public.scans s on s.id = d.scan_id
     where s.id = 'e0000000-0000-4000-8000-000000000013'
       and s.detector_model_id = (select id from t_models where model_version = '13')),
    2, 'the /13 scan and its detections were not moved to aedifica/14');

select is(
    (select count(*)::integer from public.detector_models where is_active),
    1, 'exactly one active model at the end');

select * from finish();

rollback;
