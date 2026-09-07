-- M2.1b (part 1): core normalized schema for profiles, parts catalog,
-- builds/BOM, detector models/classes, scans/detections, and inventory.
-- No RLS, grants, policies, triggers, or RPCs are added in this migration.

-- 1. profiles: one row per auth user. No credentials/passwords are stored here.
create table public.profiles (
    id uuid primary key references auth.users (id) on delete cascade,
    display_name text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- 2. parts: catalog of physical parts identified by manufacturer part number.
create table public.parts (
    part_number text primary key,
    name text not null,
    image_path text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint parts_part_number_not_blank check (btrim(part_number) <> ''),
    constraint parts_name_not_blank check (btrim(name) <> '')
);

-- 3. builds: buildable models/sets. legacy_id tracks the id from the prior system.
create table public.builds (
    id uuid primary key default gen_random_uuid(),
    legacy_id bigint,
    name text not null,
    description text not null default '',
    cover_image_path text,
    manual_path text,
    source_url text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint builds_legacy_id_unique unique (legacy_id),
    constraint builds_legacy_id_positive check (legacy_id is null or legacy_id > 0),
    constraint builds_name_not_blank check (btrim(name) <> '')
);

-- 4. build_parts: bill of materials linking builds to required parts and quantities.
create table public.build_parts (
    build_id uuid not null references public.builds (id) on delete cascade,
    part_number text not null references public.parts (part_number) on delete restrict,
    quantity_required integer not null,
    constraint build_parts_pkey primary key (build_id, part_number),
    constraint build_parts_quantity_required_positive check (quantity_required > 0)
);

-- 5. detector_models: versions of the ML detector that can be active in production.
create table public.detector_models (
    id uuid primary key default gen_random_uuid(),
    provider text not null,
    model_name text not null,
    model_version text not null,
    architecture text,
    is_active boolean not null default false,
    created_at timestamptz not null default now(),
    constraint detector_models_provider_not_blank check (btrim(provider) <> ''),
    constraint detector_models_model_name_not_blank check (btrim(model_name) <> ''),
    constraint detector_models_model_version_not_blank check (btrim(model_version) <> ''),
    constraint detector_models_provider_name_version_unique unique (provider, model_name, model_version)
);

-- Partial unique index: at most one detector model may be active at a time.
create unique index detector_models_single_active_idx
    on public.detector_models (is_active)
    where is_active;

-- 6. detector_classes: maps a detector model's output classes to catalog parts.
create table public.detector_classes (
    detector_model_id uuid not null references public.detector_models (id) on delete cascade,
    class_id integer not null,
    raw_label text not null,
    part_number text references public.parts (part_number),
    is_supported boolean not null default false,
    constraint detector_classes_pkey primary key (detector_model_id, class_id),
    constraint detector_classes_class_id_nonnegative check (class_id >= 0),
    constraint detector_classes_raw_label_not_blank check (btrim(raw_label) <> ''),
    constraint detector_classes_supported_requires_part check (not is_supported or part_number is not null)
);

create index detector_classes_part_number_idx on public.detector_classes (part_number);

-- 7. scans: a single detection run (camera/gallery/sorter capture) awaiting review.
create table public.scans (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.profiles (id) on delete cascade,
    detector_model_id uuid references public.detector_models (id),
    source text not null,
    status text not null default 'pending_review',
    image_path text,
    error_message text,
    created_at timestamptz not null default now(),
    confirmed_at timestamptz,
    constraint scans_source_check check (source in ('camera', 'gallery', 'sorter')),
    constraint scans_status_check check (status in ('pending_review', 'confirmed', 'cancelled', 'failed')),
    constraint scans_confirmed_at_matches_status check (
        (status = 'confirmed' and confirmed_at is not null)
        or (status <> 'confirmed' and confirmed_at is null)
    )
);

create index scans_user_id_created_at_idx on public.scans (user_id, created_at desc);
create index scans_detector_model_id_idx on public.scans (detector_model_id);

-- 8. detections: individual bounding-box predictions belonging to a scan.
create table public.detections (
    id uuid primary key default gen_random_uuid(),
    scan_id uuid not null references public.scans (id) on delete cascade,
    class_id integer not null,
    raw_class text not null,
    confidence double precision not null,
    -- bbox_x/bbox_y are normalized center coordinates, matching the detector's output format.
    bbox_x double precision not null,
    bbox_y double precision not null,
    bbox_width double precision not null,
    bbox_height double precision not null,
    predicted_part_number text references public.parts (part_number),
    resolved_part_number text references public.parts (part_number),
    review_status text not null default 'pending',
    created_at timestamptz not null default now(),
    constraint detections_class_id_nonnegative check (class_id >= 0),
    constraint detections_raw_class_not_blank check (btrim(raw_class) <> ''),
    constraint detections_confidence_range check (confidence >= 0 and confidence <= 1),
    constraint detections_bbox_x_range check (bbox_x >= 0 and bbox_x <= 1),
    constraint detections_bbox_y_range check (bbox_y >= 0 and bbox_y <= 1),
    constraint detections_bbox_width_range check (bbox_width > 0 and bbox_width <= 1),
    constraint detections_bbox_height_range check (bbox_height > 0 and bbox_height <= 1),
    constraint detections_review_status_check check (review_status in ('pending', 'accepted', 'rejected', 'corrected')),
    constraint detections_resolved_part_matches_status check (
        (review_status in ('accepted', 'corrected') and resolved_part_number is not null)
        or (review_status in ('pending', 'rejected') and resolved_part_number is null)
    )
);

create index detections_scan_id_idx on public.detections (scan_id);
create index detections_predicted_part_number_idx on public.detections (predicted_part_number);
create index detections_resolved_part_number_idx on public.detections (resolved_part_number);

-- 9. user_inventory: current on-hand quantity per user per part.
create table public.user_inventory (
    user_id uuid not null references public.profiles (id) on delete cascade,
    part_number text not null references public.parts (part_number) on delete restrict,
    quantity integer not null default 0,
    updated_at timestamptz not null default now(),
    constraint user_inventory_pkey primary key (user_id, part_number),
    constraint user_inventory_quantity_nonnegative check (quantity >= 0)
);

create index user_inventory_part_number_idx on public.user_inventory (part_number);

-- 10. inventory_transactions: append-only ledger of inventory quantity changes.
create table public.inventory_transactions (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references public.profiles (id) on delete cascade,
    scan_id uuid references public.scans (id) on delete restrict,
    part_number text not null references public.parts (part_number) on delete restrict,
    quantity_change integer not null,
    source text not null,
    reversal_of uuid references public.inventory_transactions (id) on delete restrict,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    constraint inventory_transactions_quantity_change_nonzero check (quantity_change <> 0),
    constraint inventory_transactions_source_check check (source in ('manual', 'scan', 'sorter', 'reversal', 'system')),
    constraint inventory_transactions_reversal_of_matches_source check (
        (source = 'reversal' and reversal_of is not null)
        or (source <> 'reversal' and reversal_of is null)
    )
);

create index inventory_transactions_user_id_created_at_idx on public.inventory_transactions (user_id, created_at desc);
create index inventory_transactions_scan_id_part_number_idx on public.inventory_transactions (scan_id, part_number);

-- Partial unique index: a transaction can be reversed at most once.
create unique index inventory_transactions_reversal_of_unique_idx
    on public.inventory_transactions (reversal_of)
    where reversal_of is not null;
