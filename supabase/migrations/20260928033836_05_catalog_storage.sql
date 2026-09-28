-- M2.1c (part 2): storage bucket for the public catalog assets (part
-- images, build covers, build manuals). Public, read-only from the client;
-- writes are reserved for privileged/service-role tooling, not exposed here.

-- 1. Bucket: idempotent upsert so re-running this migration never duplicates
-- or errors on an existing bucket.
insert into storage.buckets (id, name, public, allowed_mime_types)
values (
    'catalog',
    'catalog',
    true,
    array['image/png', 'image/webp', 'application/pdf']
)
on conflict (id) do update
    set name = excluded.name,
        public = excluded.public,
        allowed_mime_types = excluded.allowed_mime_types;

-- 2. Read-only access: anyone (anon or authenticated) may read catalog
-- objects, matching the public-catalog policy already used for
-- parts/builds/build_parts. No INSERT/UPDATE/DELETE policy is created here,
-- so client-side writes remain rejected by RLS regardless of bucket grants.
create policy catalog_public_read on storage.objects
    for select to anon, authenticated
    using (bucket_id = 'catalog');
