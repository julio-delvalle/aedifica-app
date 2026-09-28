-- M2.1c (part 1): local seed for the legacy brickit.app catalog extract.
-- Idempotent: safe to run on every `supabase db reset`. Parts and builds are
-- upserted by their natural keys (part_number, legacy_id); build_parts for
-- the 13 legacy builds is fully replaced (delete + insert) rather than
-- upserted, since the extract provides no stable natural key for a
-- build_parts row. created_at is set only on first insert and is
-- deliberately left out of each ON CONFLICT DO UPDATE so replays don't
-- rewrite it; updated_at is refreshed automatically by the existing
-- set_updated_at trigger. detector_models/detector_classes are out of scope
-- here (detector integration lands separately).

begin;

-- 1. parts: upsert by part_number.
insert into public.parts (part_number, name, image_path, created_at)
values
    ('3001', 'Brick 2 x 4',        'parts/3001.png', '2024-10-21 07:38:35.559012+00'),
    ('3003', 'Brick 2 x 2',        'parts/3003.png', '2024-10-21 07:40:15.144825+00'),
    ('3004', 'Brick 1 x 2',        'parts/3004.png', '2024-10-21 07:40:15.144825+00'),
    ('3005', 'Brick 1 x 1',        'parts/3005.png', '2024-10-21 07:40:15.144825+00'),
    ('3010', 'Brick 1 x 4',        'parts/3010.png', '2024-10-21 07:40:15.144825+00'),
    ('6111', 'Brick 1 x 10',       'parts/6111.png', '2024-10-21 07:40:15.144825+00'),
    ('3040', 'Slope Brick 2 x 1',  'parts/3040.png', '2024-10-25 07:40:32.32107+00'),
    ('3023', 'Plate 1 x 2',        'parts/3023.png', '2024-10-25 07:46:54.730443+00')
on conflict (part_number) do update
    set name = excluded.name,
        image_path = excluded.image_path;

-- 2. builds: upsert by legacy_id. id stays a server-generated uuid on first
-- insert and is untouched on conflict. Only legacy builds 1, 2, 3 and 5 ship
-- a manual in the extract; every build gets a cover image path.
insert into public.builds (legacy_id, name, description, cover_image_path, manual_path, source_url, created_at)
values
    (1,  'Tree',           '', 'builds/covers/1.webp',  'builds/manuals/1.pdf', 'https://brickit.app/ideas/253574', '2024-10-21 08:18:25.085207+00'),
    (2,  'Number Five',    '', 'builds/covers/2.webp',  'builds/manuals/2.pdf', 'https://brickit.app/ideas/255900', '2024-10-21 08:18:25.085207+00'),
    (3,  'T',              '', 'builds/covers/3.webp',  'builds/manuals/3.pdf', 'https://brickit.app/ideas/256149', '2024-10-21 08:18:25.085207+00'),
    (4,  'House',          '', 'builds/covers/4.webp',  null,                   'https://brickit.app/ideas/255508', '2024-10-21 08:18:25.085207+00'),
    (5,  'Dogiphant',      '', 'builds/covers/5.webp',  'builds/manuals/5.pdf', 'https://brickit.app/ideas/171775', '2024-10-21 08:18:25.085207+00'),
    (6,  'Bench',          '', 'builds/covers/6.webp',  null,                   'https://brickit.app/ideas/171721', '2024-10-21 08:18:25.085207+00'),
    (7,  'Penguin',        '', 'builds/covers/7.webp',  null,                   'https://brickit.app/ideas/254591', '2024-10-21 08:18:25.085207+00'),
    (8,  'Duck',           '', 'builds/covers/8.webp',  null,                   'https://brickit.app/ideas/255507', '2024-10-21 08:18:25.085207+00'),
    (9,  'Duck 2',         '', 'builds/covers/9.webp',  null,                   'https://brickit.app/ideas/255910', '2024-10-21 08:18:25.085207+00'),
    (10, 'E',              '', 'builds/covers/10.webp', null,                   'https://brickit.app/ideas/253405', '2024-10-21 08:18:25.085207+00'),
    (11, 'Tiny Camera',    '', 'builds/covers/11.webp', null,                   'https://brickit.app/ideas/254241', '2024-10-21 08:18:25.085207+00'),
    (12, 'Cactus In Pot',  '', 'builds/covers/12.webp', null,                   'https://brickit.app/ideas/255174', '2024-10-21 08:18:25.085207+00'),
    (13, 'Mushroom',       '', 'builds/covers/13.webp', null,                   'https://brickit.app/ideas/255506', '2024-10-21 08:18:25.085207+00')
on conflict (legacy_id) do update
    set name = excluded.name,
        description = excluded.description,
        cover_image_path = excluded.cover_image_path,
        manual_path = excluded.manual_path,
        source_url = excluded.source_url;

-- 3. build_parts: full replace, scoped to the 13 legacy builds only. Legacy
-- builds 6 and 11 have no BOM in the extract and are deliberately absent
-- from the values list below, so they end up with zero requirements.
delete from public.build_parts
where build_id in (
    select id from public.builds where legacy_id between 1 and 13
);

insert into public.build_parts (build_id, part_number, quantity_required)
select b.id, v.part_number, v.quantity_required
from (
    values
        (1,  '3001', 2),
        (1,  '3003', 5),
        (2,  '3001', 3),
        (2,  '3003', 2),
        (3,  '3001', 2),
        (3,  '3003', 4),
        (4,  '3004', 1),
        (4,  '3040', 2),
        (5,  '3001', 4),
        (5,  '3003', 2),
        (7,  '3003', 3),
        (7,  '3004', 4),
        (7,  '3001', 1),
        (8,  '3005', 1),
        (8,  '3004', 1),
        (8,  '3023', 1),
        (9,  '3001', 4),
        (9,  '3003', 3),
        (9,  '3004', 2),
        (10, '3001', 3),
        (10, '3003', 2),
        (12, '3001', 3),
        (12, '3003', 3),
        (12, '3010', 8),
        (13, '3005', 1),
        (13, '3003', 1)
) as v(legacy_id, part_number, quantity_required)
join public.builds b on b.legacy_id = v.legacy_id;

commit;
