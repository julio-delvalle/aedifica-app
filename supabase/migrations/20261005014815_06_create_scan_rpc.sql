-- M2.4 (part 1): atomic, idempotent creation of a scan and its detections.
--
-- New scans are created only through public.create_scan. It runs as the
-- table owner (SECURITY DEFINER, like the inventory RPCs in part 4), takes
-- the caller exclusively from auth.uid(), and writes the scan plus all of its
-- detections in the caller's single transaction: a malformed payload raises
-- and nothing is kept.
--
-- Idempotency key: the client-chosen p_scan_id, stored as scans.id (the
-- existing primary key, so no new column is needed). A retry with the same
-- id, owner and immutable content returns the existing scan; anything else
-- that reuses the id is rejected.
--
-- predicted_part_number is derived here from public.detector_classes for the
-- given model (class_id and raw_label must both match a supported row). That
-- only checks consistency with the registry: it does not prove the payload
-- came from the detector.
--
-- Registry rows (detector_models/detector_classes) live in seed.sql, not
-- here: classes reference public.parts, which is only populated by the seed.

-- 1. create_scan
create function public.create_scan(
    p_scan_id uuid,
    p_detector_model_id uuid,
    p_source text,
    p_detections jsonb
)
returns table (
    saved_scan_id uuid,
    saved_detection_count integer,
    already_created boolean
)
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := auth.uid();
    v_item jsonb;
    v_index bigint;
    v_scan public.scans%rowtype;
    v_inserted_id uuid;
    v_same_detections boolean;
begin
    if v_user_id is null then
        raise exception 'authentication required';
    end if;

    if p_scan_id is null then
        raise exception 'scan_id is required';
    end if;

    if p_detector_model_id is null then
        raise exception 'detector_model_id is required';
    end if;

    if p_source is null or p_source not in ('camera', 'gallery') then
        raise exception 'source must be camera or gallery';
    end if;

    -- An empty array is a valid scan with no detections; null or any other
    -- JSON type is not.
    if p_detections is null or jsonb_typeof(p_detections) <> 'array' then
        raise exception 'detections must be a JSON array';
    end if;

    -- Validate every element before writing anything. Values are checked as
    -- they arrive and never clamped or defaulted. JSON numbers are always
    -- finite (jsonb has no NaN/Infinity), so type + range checks suffice.
    for v_item, v_index in
        select e.value, e.ordinality - 1
        from jsonb_array_elements(p_detections) with ordinality as e(value, ordinality)
    loop
        -- Each check that guards a later one is its own statement: SQL does
        -- not promise short-circuit evaluation of OR.
        if jsonb_typeof(v_item) <> 'object' then
            raise exception 'invalid detection at index %', v_index;
        end if;

        if exists (
                select 1
                from jsonb_object_keys(v_item) as k(key)
                where k.key not in (
                    'class_id', 'raw_class', 'confidence',
                    'bbox_x', 'bbox_y', 'bbox_width', 'bbox_height'
                )
            )
            or jsonb_typeof(v_item -> 'class_id') is distinct from 'number'
            or jsonb_typeof(v_item -> 'raw_class') is distinct from 'string'
            or jsonb_typeof(v_item -> 'confidence') is distinct from 'number'
            or jsonb_typeof(v_item -> 'bbox_x') is distinct from 'number'
            or jsonb_typeof(v_item -> 'bbox_y') is distinct from 'number'
            or jsonb_typeof(v_item -> 'bbox_width') is distinct from 'number'
            or jsonb_typeof(v_item -> 'bbox_height') is distinct from 'number'
        then
            raise exception 'invalid detection at index %', v_index;
        end if;

        -- The casts below only run once the types above are known to be JSON
        -- numbers/strings.
        if (v_item ->> 'class_id')::numeric <> trunc((v_item ->> 'class_id')::numeric)
            or (v_item ->> 'class_id')::numeric < 0
            or (v_item ->> 'class_id')::numeric > 2147483647
            or btrim(v_item ->> 'raw_class') = ''
            or (v_item ->> 'confidence')::numeric not between 0 and 1
            or (v_item ->> 'bbox_x')::numeric not between 0 and 1
            or (v_item ->> 'bbox_y')::numeric not between 0 and 1
            or (v_item ->> 'bbox_width')::numeric <= 0
            or (v_item ->> 'bbox_width')::numeric > 1
            or (v_item ->> 'bbox_height')::numeric <= 0
            or (v_item ->> 'bbox_height')::numeric > 1
        then
            raise exception 'invalid detection at index %', v_index;
        end if;
    end loop;

    select * into v_scan
    from public.scans as s
    where s.id = p_scan_id;

    if not found then
        -- New scans need a registered, active detector model. (A retry of an
        -- existing scan is still recognised after the model is deactivated.)
        if not exists (
            select 1
            from public.detector_models as m
            where m.id = p_detector_model_id
              and m.is_active
        ) then
            raise exception 'detector model is not available';
        end if;

        -- ON CONFLICT DO NOTHING: if an identical concurrent call inserted
        -- this id first, this waits for it to commit and then skips, falling
        -- through to the comparison below instead of failing on 23505.
        insert into public.scans (
            id, user_id, detector_model_id, source,
            status, image_path, error_message, confirmed_at
        )
        values (
            p_scan_id, v_user_id, p_detector_model_id, p_source,
            'pending_review', null, null, null
        )
        on conflict (id) do nothing
        returning id into v_inserted_id;

        if v_inserted_id is not null then
            insert into public.detections (
                scan_id, class_id, raw_class, confidence,
                bbox_x, bbox_y, bbox_width, bbox_height,
                predicted_part_number, resolved_part_number, review_status
            )
            select
                p_scan_id,
                (e.value ->> 'class_id')::numeric::integer,
                e.value ->> 'raw_class',
                (e.value ->> 'confidence')::double precision,
                (e.value ->> 'bbox_x')::double precision,
                (e.value ->> 'bbox_y')::double precision,
                (e.value ->> 'bbox_width')::double precision,
                (e.value ->> 'bbox_height')::double precision,
                dc.part_number,
                null,
                'pending'
            from jsonb_array_elements(p_detections) as e(value)
            -- (detector_model_id, class_id) is the primary key: at most one
            -- match, so no detection is duplicated by the join.
            left join public.detector_classes as dc
                on dc.detector_model_id = p_detector_model_id
               and dc.class_id = (e.value ->> 'class_id')::numeric::integer
               and dc.raw_label = e.value ->> 'raw_class'
               and dc.is_supported;

            get diagnostics saved_detection_count = row_count;
            saved_scan_id := p_scan_id;
            already_created := false;
            return next;
            return;
        end if;

        select * into v_scan
        from public.scans as s
        where s.id = p_scan_id;

        if not found then
            raise exception 'scan could not be created';
        end if;
    end if;

    -- The id already exists. Only the owner's identical retry succeeds; the
    -- message for another owner reveals nothing about that scan.
    if v_scan.user_id <> v_user_id then
        raise exception 'scan id is not available';
    end if;

    if v_scan.detector_model_id is distinct from p_detector_model_id
        or v_scan.source <> p_source
    then
        raise exception 'scan already exists with different content';
    end if;

    -- Compare the immutable prediction fields as multisets (order-free,
    -- duplicates counted). Review fields can change after creation and are
    -- deliberately left out.
    with incoming as (
        select
            (e.value ->> 'class_id')::numeric::integer as class_id,
            e.value ->> 'raw_class' as raw_class,
            (e.value ->> 'confidence')::double precision as confidence,
            (e.value ->> 'bbox_x')::double precision as bbox_x,
            (e.value ->> 'bbox_y')::double precision as bbox_y,
            (e.value ->> 'bbox_width')::double precision as bbox_width,
            (e.value ->> 'bbox_height')::double precision as bbox_height
        from jsonb_array_elements(p_detections) as e(value)
    ),
    stored as (
        select
            d.class_id, d.raw_class, d.confidence,
            d.bbox_x, d.bbox_y, d.bbox_width, d.bbox_height
        from public.detections as d
        where d.scan_id = p_scan_id
    )
    select not exists (
        (select * from incoming except all select * from stored)
        union all
        (select * from stored except all select * from incoming)
    )
    into v_same_detections;

    if not v_same_detections then
        raise exception 'scan already exists with different content';
    end if;

    select count(*)::integer into saved_detection_count
    from public.detections as d
    where d.scan_id = p_scan_id;

    saved_scan_id := p_scan_id;
    already_created := true;
    return next;
end;
$$;

revoke execute on function public.create_scan(uuid, uuid, text, jsonb) from public;
revoke execute on function public.create_scan(uuid, uuid, text, jsonb) from anon;
grant execute on function public.create_scan(uuid, uuid, text, jsonb) to authenticated;

-- 2. Route all scan creation through create_scan. Direct INSERT is revoked
-- and the now-unreachable insert policies are dropped, so a future grant
-- would not silently re-enable client-side inserts. SELECT and the existing
-- review/cancel UPDATE grants and policies are unchanged.
revoke insert on public.scans from public, anon, authenticated;
revoke insert on public.detections from public, anon, authenticated;

drop policy scans_insert_own_pending on public.scans;
drop policy detections_insert_into_own_pending_scan on public.detections;
