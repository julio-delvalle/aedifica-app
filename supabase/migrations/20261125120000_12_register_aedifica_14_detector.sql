-- M4: register Roboflow aedifica/14 (the YOLO26l v14 candidate, served as
-- jdelvallegalileo/aedifica-14-yolo26l-t1) and make it the active detector.
--
-- Classes: aedifica/14 keeps /13's taxonomy, 0 = 3003, 1 = 3001 and
-- 2 = 3040, registered for this model only (detector_classes is keyed by
-- (detector_model_id, class_id)). No existing row changes meaning: /12 keeps
-- 15 = 3040 and /13 keeps its own 0, 1 and 2.
--
-- History is kept: the aedifica/11, /12 and /13 rows, their classes and
-- every scan and detection referencing them are left as they are; only the
-- active model's is_active flag is cleared. Nothing is reassigned to /14.
--
-- Pending /13 scans stay reviewable and confirmable: as with migrations 09
-- and 10, only create_scan reads detector_models.is_active, and only for a
-- scan id that does not exist yet (a retry of an existing scan is still
-- recognised). Review UPDATEs, the detections_require_pending_scan trigger
-- and confirm_scan never look at the model.
--
-- Active model: detector_models_single_active_idx allows at most one active
-- row and is not deferrable, so the previous model is deactivated before /14
-- is activated. If a model other than aedifica/11, /12, /13 or /14 is
-- active, this migration stops instead of silently replacing it.
--
-- Fresh installs: migrations run before seed.sql, and detector_classes
-- references public.parts, which only the seed fills. When none of the three
-- parts exists yet, this migration changes nothing and seed.sql performs the
-- same registration. Some but not all of them existing is an inconsistent
-- catalog and stops the migration.
--
-- Everything runs in one DO block, so the registration is all-or-nothing.

do $$
declare
    v_parts integer;
    v_model_id uuid;
begin
    -- Serialize with any concurrent change of the registry.
    lock table public.detector_models in share row exclusive mode;

    select count(*) into v_parts
    from public.parts
    where part_number in ('3001', '3003', '3040');

    if v_parts = 0 then
        raise notice 'catalog parts not seeded yet; seed.sql registers roboflow/aedifica/14';
        return;
    end if;
    if v_parts < 3 then
        raise exception 'parts 3001, 3003 and 3040 must all exist to register roboflow/aedifica/14';
    end if;

    if exists (
        select 1
        from public.detector_models
        where is_active
          and (provider, model_name, model_version) not in
              (('roboflow', 'aedifica', '11'), ('roboflow', 'aedifica', '12'),
               ('roboflow', 'aedifica', '13'), ('roboflow', 'aedifica', '14'))
    ) then
        raise exception 'another detector model is already active; resolve it before activating roboflow/aedifica/14';
    end if;

    -- Natural key; an existing /14 row keeps its uuid. architecture stays
    -- null, as for /11, /12 and /13: it is not verified from this repository.
    insert into public.detector_models (provider, model_name, model_version, architecture, is_active)
    values ('roboflow', 'aedifica', '14', null, false)
    on conflict (provider, model_name, model_version) do nothing;

    select id into v_model_id
    from public.detector_models
    where provider = 'roboflow' and model_name = 'aedifica' and model_version = '14';

    insert into public.detector_classes (detector_model_id, class_id, raw_label, part_number, is_supported)
    values
        (v_model_id, 0, '3003', '3003', true),
        (v_model_id, 1, '3001', '3001', true),
        (v_model_id, 2, '3040', '3040', true)
    on conflict (detector_model_id, class_id) do update
        set raw_label = excluded.raw_label,
            part_number = excluded.part_number,
            is_supported = excluded.is_supported;

    -- No other supported class may exist for /14 (e.g. one added by hand).
    if exists (
        select 1
        from public.detector_classes
        where detector_model_id = v_model_id
          and is_supported
          and class_id not in (0, 1, 2)
    ) then
        raise exception 'roboflow/aedifica/14 has supported classes other than 0, 1 and 2';
    end if;

    update public.detector_models
    set is_active = false
    where is_active and id <> v_model_id;

    update public.detector_models
    set is_active = true
    where id = v_model_id and not is_active;
end;
$$;
