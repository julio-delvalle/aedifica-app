-- M2 · Guardados y colecciones: pgTAP tests for saved_builds, collections,
-- collection_builds and saved_models_snapshot().
-- Run with: supabase test db --local. One rolled-back transaction.
--
-- Every check of what a client can or cannot do runs as the authenticated
-- (or anon) role with real JWT claims, so grants and RLS apply. The table
-- owner (postgres) is used only for fixtures, to stamp created_at and to
-- audit the rows a client cannot see.
--
-- Everything here runs in one transaction, where now() (the default of every
-- created_at) is the same for all rows; ordering checks therefore stamp
-- increasing created_at values as the owner first. Concurrent inserts are
-- covered by saved_collections_race.sh.

begin;

create extension if not exists pgtap with schema extensions;

select plan(84);

-- Fixtures ------------------------------------------------------------------

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values
    ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000e1',
     'authenticated', 'authenticated', 'saved-a@example.test', '{}', now(), now()),
    ('00000000-0000-0000-0000-000000000000', 'bbbbbbbb-0000-4000-8000-0000000000e2',
     'authenticated', 'authenticated', 'saved-b@example.test', '{}', now(), now());

-- Four catalog builds by name (b1..b4), readable by the client roles.
create temp table t_build as
select 'b' || row_number() over (order by legacy_id) as name, id
from (select id, legacy_id from public.builds where legacy_id is not null
      order by legacy_id limit 4) b;
-- Named collection ids, filled in by the client roles.
create temp table t_coll (name text primary key, id uuid);
grant select on t_build to authenticated, anon;
grant select, insert on t_coll to authenticated;

create function pg_temp.build(p_name text) returns uuid
language sql as $$ select id from t_build where name = p_name $$;

-- 1. Wiring -------------------------------------------------------------------

select ok((select bool_and(relrowsecurity) from pg_class
           where oid in ('public.saved_builds'::regclass, 'public.collections'::regclass,
                         'public.collection_builds'::regclass)),
    'RLS is enabled on the three tables');

select ok(not exists (
    select 1 from information_schema.role_table_grants
    where table_schema = 'public'
      and table_name in ('saved_builds', 'collections', 'collection_builds')
      and grantee in ('anon', 'PUBLIC')),
    'anon and PUBLIC hold no table privilege');
select ok(not exists (
    select 1 from information_schema.column_privileges
    where table_schema = 'public'
      and table_name in ('saved_builds', 'collections', 'collection_builds')
      and grantee in ('anon', 'PUBLIC')),
    'anon and PUBLIC hold no column privilege');

select ok(not has_table_privilege('authenticated', 'public.saved_builds', 'update')
      and not has_table_privilege('authenticated', 'public.collections', 'update')
      and not has_table_privilege('authenticated', 'public.collection_builds', 'update')
      and not exists (select 1 from information_schema.column_privileges
                      where table_schema = 'public'
                        and table_name in ('saved_builds', 'collections', 'collection_builds')
                        and grantee = 'authenticated' and privilege_type = 'UPDATE'),
    'authenticated has no UPDATE, on the tables or on any column');
select ok(not has_table_privilege('authenticated', 'public.saved_builds', 'truncate')
      and not has_table_privilege('authenticated', 'public.collections', 'references')
      and not has_table_privilege('authenticated', 'public.collection_builds', 'trigger'),
    'nor TRUNCATE/REFERENCES/TRIGGER');
select ok(not has_column_privilege('authenticated', 'public.collections', 'id', 'insert')
      and not has_column_privilege('authenticated', 'public.collections', 'created_at', 'insert')
      and not has_column_privilege('authenticated', 'public.saved_builds', 'created_at', 'insert')
      and not has_column_privilege('authenticated', 'public.collection_builds', 'created_at', 'insert'),
    'clients cannot choose ids or created_at');
select is((select count(*)::int from pg_policies
           where schemaname = 'public'
             and tablename in ('saved_builds', 'collections', 'collection_builds')
             and cmd in ('UPDATE', 'ALL')),
    0, 'no UPDATE or ALL policy exists');
select is((select count(*)::int from pg_policies
           where schemaname = 'public'
             and tablename in ('saved_builds', 'collections', 'collection_builds')
             and not (roles = '{authenticated}')),
    0, 'every policy is for authenticated only');

select ok(has_function_privilege('authenticated', 'public.saved_models_snapshot()', 'execute'),
    'authenticated can execute saved_models_snapshot');
select ok(not has_function_privilege('anon', 'public.saved_models_snapshot()', 'execute'),
    'anon cannot execute it');
select ok(not exists (
    select 1 from pg_proc p, aclexplode(p.proacl) a
    where p.oid = 'public.saved_models_snapshot()'::regprocedure
      and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
    'PUBLIC has no EXECUTE');
select ok((select not prosecdef and provolatile = 's' and proconfig = array['search_path=""']
           from pg_proc where oid = 'public.saved_models_snapshot()'::regprocedure),
    'saved_models_snapshot is SECURITY INVOKER, STABLE, with an empty search_path');

-- 2. anon: no access at all -----------------------------------------------------

set local role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', true);

select throws_ok($$ select * from public.saved_builds $$,
    '42501', 'permission denied for table saved_builds', 'anon cannot read saved_builds');
select throws_ok($$ select * from public.collections $$,
    '42501', 'permission denied for table collections', 'anon cannot read collections');
select throws_ok($$ select * from public.collection_builds $$,
    '42501', 'permission denied for table collection_builds', 'anon cannot read collection_builds');
select throws_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values ('aaaaaaaa-0000-4000-8000-0000000000e1', (select id from t_build where name = 'b1')) $$,
    '42501', 'permission denied for table saved_builds', 'anon cannot save');
select throws_ok(
    $$ insert into public.collections (user_id, name) values ('aaaaaaaa-0000-4000-8000-0000000000e1', 'X') $$,
    '42501', 'permission denied for table collections', 'anon cannot create collections');
select throws_ok($$ delete from public.collections $$,
    '42501', 'permission denied for table collections', 'anon cannot delete collections');
select throws_ok($$ select public.saved_models_snapshot() $$,
    '42501', 'permission denied for function saved_models_snapshot', 'anon cannot read the snapshot');

reset role;

-- 3. A saves models ------------------------------------------------------------

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000e1", "role": "authenticated"}', true);

select lives_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values (auth.uid(), (select id from t_build where name = 'b1')) $$,
    'A saves b1');
select lives_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values (auth.uid(), (select id from t_build where name = 'b2')) $$,
    'A saves b2');

reset role;
update public.saved_builds set created_at = '2026-01-01 00:01+00'
where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1' and build_id = pg_temp.build('b1');
update public.saved_builds set created_at = '2026-01-01 00:02+00'
where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1' and build_id = pg_temp.build('b2');
set local role authenticated;

-- Saving again, the way the app does it (PostgREST ignore-duplicates).
select lives_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values (auth.uid(), (select id from t_build where name = 'b1'))
       on conflict (user_id, build_id) do nothing $$,
    'saving b1 again succeeds');
select results_eq(
    $$ select count(*)::int, min(created_at) from public.saved_builds
       where build_id = (select id from t_build where name = 'b1') $$,
    $$ values (1, '2026-01-01 00:01+00'::timestamptz) $$,
    'still one b1 row, with its original created_at');
select throws_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values (auth.uid(), (select id from t_build where name = 'b1')) $$,
    '23505', 'duplicate key value violates unique constraint "saved_builds_pkey"',
    'a plain duplicate insert is rejected');
select throws_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values ('bbbbbbbb-0000-4000-8000-0000000000e2', (select id from t_build where name = 'b1')) $$,
    '42501', 'new row violates row-level security policy for table "saved_builds"',
    'A cannot save on behalf of B (forged user_id)');
select throws_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values (auth.uid(), '00000000-0000-4000-8000-00000000dead') $$,
    '23503', 'insert or update on table "saved_builds" violates foreign key constraint "saved_builds_build_id_fkey"',
    'a model that does not exist cannot be saved');
select throws_ok(
    $$ insert into public.saved_builds (user_id, build_id, created_at)
       values (auth.uid(), (select id from t_build where name = 'b3'), '2000-01-01') $$,
    '42501', 'permission denied for table saved_builds',
    'A cannot forge created_at');

-- 4. A creates collections -------------------------------------------------------

select lives_ok(
    $$ with c as (insert into public.collections (user_id, name) values (auth.uid(), 'Casa') returning id)
       insert into t_coll select 'casa', id from c $$,
    'A creates «Casa»');
select throws_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), 'CASA') $$,
    '23505', 'duplicate key value violates unique constraint "collections_user_name_ci_key"',
    'names are unique per user ignoring case');
select lives_ok(
    $$ with c as (insert into public.collections (user_id, name) values (auth.uid(), 'Ñandú') returning id)
       insert into t_coll select 'nandu', id from c $$,
    'A creates «Ñandú»');
select throws_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), 'ñANDÚ') $$,
    '23505', 'duplicate key value violates unique constraint "collections_user_name_ci_key"',
    'case folding also covers accented letters');
select throws_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), ' Casa nueva') $$,
    '23514', 'new row for relation "collections" violates check constraint "collections_name_trimmed"',
    'a leading space is rejected');
select throws_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), E'Casa nueva\t') $$,
    '23514', 'new row for relation "collections" violates check constraint "collections_name_trimmed"',
    'a trailing tab is rejected');
select throws_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), '') $$,
    '23514', 'new row for relation "collections" violates check constraint "collections_name_length"',
    'an empty name is rejected');
select throws_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), ' ') $$,
    '23514', null, 'a blank name is rejected');
select lives_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), repeat('á', 60)) $$,
    'a 60-character name is accepted (characters, not bytes)');
select throws_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), repeat('b', 61)) $$,
    '23514', 'new row for relation "collections" violates check constraint "collections_name_length"',
    'a 61-character name is rejected');
select lives_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), 'Casa  de  campo') $$,
    'inner spaces are kept as typed');
select throws_ok(
    $$ insert into public.collections (user_id, name)
       values ('bbbbbbbb-0000-4000-8000-0000000000e2', 'De B') $$,
    '42501', 'new row violates row-level security policy for table "collections"',
    'A cannot create a collection for B');
select throws_ok(
    $$ insert into public.collections (id, user_id, name)
       values (gen_random_uuid(), auth.uid(), 'Con id') $$,
    '42501', 'permission denied for table collections', 'A cannot choose the collection id');

-- 5. Memberships -------------------------------------------------------------

select lives_ok(
    $$ insert into public.collection_builds (user_id, collection_id, build_id)
       values (auth.uid(), (select id from t_coll where name = 'casa'),
               (select id from t_build where name = 'b1')) $$,
    'A adds saved b1 to «Casa»');
select lives_ok(
    $$ insert into public.collection_builds (user_id, collection_id, build_id)
       values (auth.uid(), (select id from t_coll where name = 'nandu'),
               (select id from t_build where name = 'b1')) $$,
    'and to «Ñandú»: a model can be in several collections');
select lives_ok(
    $$ insert into public.collection_builds (user_id, collection_id, build_id)
       values (auth.uid(), (select id from t_coll where name = 'casa'),
               (select id from t_build where name = 'b1'))
       on conflict (user_id, collection_id, build_id) do nothing $$,
    'adding it again succeeds');
select is((select count(*)::int from public.collection_builds
           where collection_id = (select id from t_coll where name = 'casa')),
    1, 'without a duplicate membership');
select is((select count(*)::int from public.saved_builds
           where build_id = (select id from t_build where name = 'b1')),
    1, 'and without a duplicate in «Todos los guardados»');
select throws_ok(
    $$ insert into public.collection_builds (user_id, collection_id, build_id)
       values (auth.uid(), (select id from t_coll where name = 'casa'),
               (select id from t_build where name = 'b3')) $$,
    '23503', 'insert or update on table "collection_builds" violates foreign key constraint "collection_builds_saved_build_fkey"',
    'a model that is not saved cannot be organised');

-- 6. B: isolation ------------------------------------------------------------

select set_config('request.jwt.claims',
    '{"sub": "bbbbbbbb-0000-4000-8000-0000000000e2", "role": "authenticated"}', true);

select is((select count(*)::int from public.saved_builds), 0, 'B sees none of A''s saved models');
select is((select count(*)::int from public.collections), 0, 'nor A''s collections');
select is((select count(*)::int from public.collection_builds), 0, 'nor A''s memberships');
select is(public.saved_models_snapshot(),
    '{"user_id": "bbbbbbbb-0000-4000-8000-0000000000e2", "saved": [], "collections": []}'::jsonb,
    'B''s snapshot is empty and names B');

select lives_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values (auth.uid(), (select id from t_build where name = 'b1')) $$,
    'B saves b1 too (per-user uniqueness)');
select lives_ok(
    $$ with c as (insert into public.collections (user_id, name) values (auth.uid(), 'Casa') returning id)
       insert into t_coll select 'b_casa', id from c $$,
    'B can use the name «Casa»: uniqueness is per user');

-- B knows the UUID of A's «Casa».
select throws_ok(
    $$ insert into public.collection_builds (user_id, collection_id, build_id)
       values (auth.uid(), (select id from t_coll where name = 'casa'),
               (select id from t_build where name = 'b1')) $$,
    '23503', 'insert or update on table "collection_builds" violates foreign key constraint "collection_builds_collection_fkey"',
    'B cannot add its saved model to A''s collection, even knowing its id');
select throws_ok(
    $$ insert into public.collection_builds (user_id, collection_id, build_id)
       values ('aaaaaaaa-0000-4000-8000-0000000000e1', (select id from t_coll where name = 'casa'),
               (select id from t_build where name = 'b1')) $$,
    '42501', 'new row violates row-level security policy for table "collection_builds"',
    'nor by forging A''s user_id');
select throws_ok(
    $$ insert into public.collection_builds (user_id, collection_id, build_id)
       values (auth.uid(), (select id from t_coll where name = 'casa'),
               (select id from t_build where name = 'b1'))
       on conflict (user_id, collection_id, build_id) do nothing $$,
    '23503', 'insert or update on table "collection_builds" violates foreign key constraint "collection_builds_collection_fkey"',
    'ignore-duplicates cannot hide that either (no conflict with A''s row)');
select throws_ok(
    $$ insert into public.collection_builds (user_id, collection_id, build_id)
       values (auth.uid(), (select id from t_coll where name = 'b_casa'),
               (select id from t_build where name = 'b2')) $$,
    '23503', 'insert or update on table "collection_builds" violates foreign key constraint "collection_builds_saved_build_fkey"',
    'B cannot organise b2, which only A saved');

-- UPDATE is denied outright, so a membership cannot be moved to another
-- owner's collection nor a row handed to another user.
select throws_ok(
    $$ update public.collection_builds set collection_id = (select id from t_coll where name = 'casa') $$,
    '42501', 'permission denied for table collection_builds',
    'B cannot UPDATE memberships (e.g. towards A''s collection)');
select throws_ok(
    $$ update public.collections set user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1' $$,
    '42501', 'permission denied for table collections', 'B cannot UPDATE collections');
select throws_ok(
    $$ update public.saved_builds set created_at = now() $$,
    '42501', 'permission denied for table saved_builds', 'B cannot UPDATE saved models');

with d as (delete from public.collections where id = (select id from t_coll where name = 'casa') returning 1)
select is(count(*)::int, 0, 'B deleting A''s collection by id affects nothing') from d;
with d as (delete from public.saved_builds where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1' returning 1)
select is(count(*)::int, 0, 'B deleting A''s saved models affects nothing') from d;

reset role;
select is((select count(*)::int from public.collections
           where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1'),
    4, 'audit: A still has its four collections');
select is((select count(*)::int from public.collection_builds
           where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1'),
    2, 'audit: and its two memberships');

-- 7. A's snapshot: content and order -------------------------------------------

-- Stamp creation times: collections Casa < Ñandú < 60×á < «Casa  de  campo»;
-- in «Casa», b2 is added after b1.
update public.collections set created_at = timestamptz '2026-01-02 00:00+00' + (
    case name when 'Casa' then 1 when 'Ñandú' then 2 when 'Casa  de  campo' then 4 else 3 end
    * interval '1 minute')
where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1';
update public.collection_builds set created_at = '2026-01-03 00:00+00'
where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1';

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000e1", "role": "authenticated"}', true);
insert into public.collection_builds (user_id, collection_id, build_id)
values (auth.uid(), (select id from t_coll where name = 'casa'), (select id from t_build where name = 'b2'));
reset role;
update public.collection_builds set created_at = '2026-01-03 00:05+00'
where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1' and build_id = pg_temp.build('b2');
set local role authenticated;

select is(public.saved_models_snapshot(),
    jsonb_build_object(
        'user_id', 'aaaaaaaa-0000-4000-8000-0000000000e1',
        'saved', jsonb_build_array((select id from t_build where name = 'b2'),
                                   (select id from t_build where name = 'b1')),
        'collections', jsonb_build_array(
            jsonb_build_object('id', (select id from t_coll where name = 'casa'), 'name', 'Casa',
                'build_ids', jsonb_build_array((select id from t_build where name = 'b2'),
                                               (select id from t_build where name = 'b1'))),
            jsonb_build_object('id', (select id from t_coll where name = 'nandu'), 'name', 'Ñandú',
                'build_ids', jsonb_build_array((select id from t_build where name = 'b1'))),
            jsonb_build_object('id', (select id from public.collections where name = repeat('á', 60)),
                'name', repeat('á', 60), 'build_ids', '[]'::jsonb),
            jsonb_build_object('id', (select id from public.collections where name = 'Casa  de  campo'),
                'name', 'Casa  de  campo', 'build_ids', '[]'::jsonb))),
    'A''s snapshot: saved newest first, collections oldest first, members newest first');

-- 8. Removing ------------------------------------------------------------------

with d as (delete from public.saved_builds where user_id = auth.uid() and build_id = (select id from t_build where name = 'b1') returning 1)
select is(count(*)::int, 1, 'A unsaves b1') from d;
select is((select count(*)::int from public.collection_builds
           where build_id = (select id from t_build where name = 'b1')),
    0, 'which removed b1 from «Casa» and «Ñandú» in the same statement');
select is((select count(*)::int from public.collections), 4, 'the collections themselves stay');
select is((select count(*)::int from public.collection_builds
           where build_id = (select id from t_build where name = 'b2')),
    1, 'and b2 stays in «Casa»');

with d as (delete from public.collections where id = (select id from t_coll where name = 'casa') returning 1)
select is(count(*)::int, 1, 'A deletes «Casa»') from d;
select is((select count(*)::int from public.collection_builds), 0, 'its memberships are gone');
select ok(exists (select 1 from public.saved_builds
                  where build_id = (select id from t_build where name = 'b2')),
    'b2 is still in «Todos los guardados»');
with d as (delete from public.collections where id = (select id from t_coll where name = 'casa') returning 1)
select is(count(*)::int, 0, 'deleting it again affects nothing') from d;
select lives_ok(
    $$ insert into public.collections (user_id, name) values (auth.uid(), 'casa') $$,
    'after deleting «Casa» the name can be used again');

reset role;
select ok(exists (select 1 from public.saved_builds
                  where user_id = 'bbbbbbbb-0000-4000-8000-0000000000e2'
                    and build_id = pg_temp.build('b1')),
    'audit: A unsaving b1 left B''s b1 untouched');
select ok(exists (select 1 from public.collections
                  where user_id = 'bbbbbbbb-0000-4000-8000-0000000000e2' and name = 'Casa'),
    'audit: A deleting «Casa» left B''s «Casa» untouched');

-- 9. Sessions without a user ---------------------------------------------------

set local role authenticated;
select set_config('request.jwt.claims', '{"role": "authenticated"}', true);
select throws_ok($$ select public.saved_models_snapshot() $$,
    '42501', 'authentication required', 'the snapshot needs a user id in the JWT');
select is((select count(*)::int from public.saved_builds), 0,
    'without a user id no saved row is visible');
select throws_ok(
    $$ insert into public.saved_builds (user_id, build_id)
       values ('aaaaaaaa-0000-4000-8000-0000000000e1', (select id from t_build where name = 'b4')) $$,
    '42501', 'new row violates row-level security policy for table "saved_builds"',
    'nor can anything be written');
reset role;

-- 10. A large snapshot is complete (no row limit) --------------------------------

insert into public.builds (name)
select 'saved-test-' || g from generate_series(1, 1500) g;
insert into public.saved_builds (user_id, build_id, created_at)
select 'aaaaaaaa-0000-4000-8000-0000000000e1', id, '2026-02-01'::timestamptz + make_interval(secs => row_number() over (order by name))
from public.builds where name like 'saved-test-%';
insert into public.collection_builds (user_id, collection_id, build_id)
select 'aaaaaaaa-0000-4000-8000-0000000000e1', c.id, b.id
from public.collections c, public.builds b
where c.user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1' and c.name = 'Ñandú'
  and b.name like 'saved-test-%';

set local role authenticated;
select set_config('request.jwt.claims',
    '{"sub": "aaaaaaaa-0000-4000-8000-0000000000e1", "role": "authenticated"}', true);
select is(jsonb_array_length(public.saved_models_snapshot() -> 'saved'), 1501,
    'all 1501 saved models are in the snapshot');
select is(jsonb_array_length(public.saved_models_snapshot() #> '{collections,0,build_ids}'), 1500,
    'and all 1500 members of «Ñandú»');
select is(public.saved_models_snapshot() #>> '{saved,0}',
    (select id::text from public.builds where name = 'saved-test-999'),
    'newest first holds for a large list (saved-test-999 sorts last by name)');
reset role;

-- 11. Deleting the account or the model cascades -------------------------------

delete from public.builds where name like 'saved-test-%';
select is((select count(*)::int from public.saved_builds
           where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1'),
    1, 'removing models from the catalog removes them from «Guardados»');
delete from auth.users where id = 'aaaaaaaa-0000-4000-8000-0000000000e1';
select is((select count(*)::int from public.saved_builds where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1')
        + (select count(*)::int from public.collections where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1')
        + (select count(*)::int from public.collection_builds where user_id = 'aaaaaaaa-0000-4000-8000-0000000000e1'),
    0, 'deleting the account removes all of its rows');
select ok(exists (select 1 from public.collections
                  where user_id = 'bbbbbbbb-0000-4000-8000-0000000000e2'),
    'and nothing of B');

select * from finish();

rollback;
