#!/usr/bin/env bash
# M2 · Guardados: tests supabase/ops/saved_collections_revoke_access.sql and
# saved_collections_restore_access.sql, the exact files, inside ONE
# transaction that is rolled back: fixtures, access as users, cut, checks,
# restore (twice), checks. LOCAL Supabase only; nothing is committed.
#
#   AEDIFICA_DB_CONTAINER=supabase_db_<project_id> bash supabase/tests/saved_collections_access.sh
#
# No default container on purpose: the local stack may be shared.
set -u
DB=${AEDIFICA_DB_CONTAINER:?set AEDIFICA_DB_CONTAINER to the local db container}
OPS="$(cd "$(dirname "$0")/../ops" && pwd)"
OUT=$(mktemp)

A=aaaaaaaa-0000-4000-8000-0000000000f1
B=bbbbbbbb-0000-4000-8000-0000000000f2
as_a="set local role authenticated; select set_config('request.jwt.claims', '{\"sub\": \"$A\", \"role\": \"authenticated\"}', true) \\g /dev/null"
as_anon="set local role anon; select set_config('request.jwt.claims', '{\"role\": \"anon\"}', true) \\g /dev/null"
tables="'public.saved_builds'::regclass, 'public.collections'::regclass, 'public.collection_builds'::regclass"

# Every privilege on the three tables (table and column level) and the
# function, as sorted text: compared before the cut and after the restore.
acl_query="
select 'rel ' || c.oid::regclass || ' ' || coalesce(array(select a::text from unnest(c.relacl) a order by 1)::text, '-')
from pg_class c where c.oid in ($tables)
union all
select 'col ' || a.attrelid::regclass || '.' || a.attname || ' '
       || coalesce(array(select x::text from unnest(a.attacl) x order by 1)::text, '-')
from pg_attribute a where a.attrelid in ($tables) and a.attnum > 0 and not a.attisdropped
union all
select 'fn ' || coalesce(array(select x::text from unnest(p.proacl) x order by 1)::text, '-')
from pg_proc p where p.oid = 'public.saved_models_snapshot()'::regprocedure"

# Checks that the client roles have no access at all.
no_access() { # label
cat <<SQL
select ok(not exists (
    select 1 from information_schema.role_table_grants
    where table_schema = 'public' and table_name in ('saved_builds', 'collections', 'collection_builds')
      and grantee in ('anon', 'authenticated', 'PUBLIC'))
  and not exists (
    select 1 from information_schema.column_privileges
    where table_schema = 'public' and table_name in ('saved_builds', 'collections', 'collection_builds')
      and grantee in ('anon', 'authenticated', 'PUBLIC')),
  '$1: no table or column privilege for anon, authenticated or PUBLIC');
select ok(not has_function_privilege('authenticated', 'public.saved_models_snapshot()', 'execute')
      and not has_function_privilege('anon', 'public.saved_models_snapshot()', 'execute'),
  '$1: nobody but the owner can execute saved_models_snapshot');
$as_a
select throws_ok(\$\$ select * from public.saved_builds \$\$, '42501',
  'permission denied for table saved_builds', '$1: A cannot read its saved models');
select throws_ok(\$\$ select public.saved_models_snapshot() \$\$, '42501',
  'permission denied for function saved_models_snapshot', '$1: nor its snapshot');
select throws_ok(\$\$ insert into public.collections (user_id, name) values (auth.uid(), 'Nueva') \$\$,
  '42501', 'permission denied for table collections', '$1: nor create a collection');
select throws_ok(\$\$ delete from public.collections \$\$, '42501',
  'permission denied for table collections', '$1: nor delete one');
reset role;
$as_anon
select throws_ok(\$\$ select * from public.collections \$\$, '42501',
  'permission denied for table collections', '$1: anon cannot read collections');
reset role;
SQL
}

# Checks that access is exactly the one of migration 11 and works.
normal_access() { # label
cat <<SQL
select set_eq(
  \$\$ select table_name::text, privilege_type::text from information_schema.role_table_grants
     where table_schema = 'public' and table_name in ('saved_builds', 'collections', 'collection_builds')
       and grantee = 'authenticated' \$\$,
  \$\$ values ('saved_builds', 'SELECT'), ('saved_builds', 'DELETE'),
            ('collections', 'SELECT'), ('collections', 'DELETE'),
            ('collection_builds', 'SELECT'), ('collection_builds', 'DELETE') \$\$,
  '$1: authenticated has table SELECT and DELETE only');
select set_eq(
  \$\$ select table_name::text, column_name::text from information_schema.column_privileges
     where table_schema = 'public' and table_name in ('saved_builds', 'collections', 'collection_builds')
       and grantee = 'authenticated' and privilege_type = 'INSERT' \$\$,
  \$\$ values ('saved_builds', 'user_id'), ('saved_builds', 'build_id'),
            ('collections', 'user_id'), ('collections', 'name'),
            ('collection_builds', 'user_id'), ('collection_builds', 'collection_id'),
            ('collection_builds', 'build_id') \$\$,
  '$1: INSERT only on the client columns');
select ok(not exists (
    select 1 from information_schema.column_privileges
    where table_schema = 'public' and table_name in ('saved_builds', 'collections', 'collection_builds')
      and grantee = 'authenticated' and privilege_type = 'UPDATE'),
  '$1: no UPDATE');
select ok(not exists (
    select 1 from information_schema.role_table_grants
    where table_schema = 'public' and table_name in ('saved_builds', 'collections', 'collection_builds')
      and grantee in ('anon', 'PUBLIC'))
  and not exists (
    select 1 from information_schema.column_privileges
    where table_schema = 'public' and table_name in ('saved_builds', 'collections', 'collection_builds')
      and grantee in ('anon', 'PUBLIC')),
  '$1: anon and PUBLIC have nothing');
select ok(has_function_privilege('authenticated', 'public.saved_models_snapshot()', 'execute')
      and not has_function_privilege('anon', 'public.saved_models_snapshot()', 'execute')
      and not exists (select 1 from pg_proc p, aclexplode(p.proacl) a
                      where p.oid = 'public.saved_models_snapshot()'::regprocedure
                        and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  '$1: EXECUTE for authenticated only');
$as_a
select is(jsonb_array_length(public.saved_models_snapshot() -> 'saved'), 1,
  '$1: A reads its saved model through the snapshot');
select is((select count(*)::int from public.collection_builds), 1, '$1: and its membership');
select throws_ok(\$\$ update public.collections set name = 'X' \$\$, '42501',
  'permission denied for table collections', '$1: UPDATE stays denied');
select throws_ok(\$\$ insert into public.collections (id, user_id, name) values (gen_random_uuid(), auth.uid(), 'X') \$\$,
  '42501', 'permission denied for table collections', '$1: ids still cannot be chosen');
reset role;
$as_anon
select throws_ok(\$\$ select * from public.saved_builds \$\$, '42501',
  'permission denied for table saved_builds', '$1: anon still cannot read');
reset role;
SQL
}

rows_kept() { # label
cat <<SQL
select results_eq(
  \$\$ select (select count(*)::int from public.saved_builds where user_id in ('$A', '$B')),
            (select count(*)::int from public.collections where user_id in ('$A', '$B')),
            (select count(*)::int from public.collection_builds where user_id in ('$A', '$B')) \$\$,
  \$\$ values (2, 2, 1) \$\$, '$1: every fixture row is still there');
SQL
}

{
cat <<SQL
begin;
create extension if not exists pgtap with schema extensions;
select plan(31);

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', '$A', 'authenticated', 'authenticated', 'access-a@example.test', '{}', now(), now()),
       ('00000000-0000-0000-0000-000000000000', '$B', 'authenticated', 'authenticated', 'access-b@example.test', '{}', now(), now());

-- Fixtures created through the client role, as the app would.
create temp table t_build as select id from public.builds where legacy_id is not null order by legacy_id limit 1;
grant select on t_build to authenticated;
$as_a
insert into public.saved_builds (user_id, build_id) select auth.uid(), id from t_build;
with c as (insert into public.collections (user_id, name) values (auth.uid(), 'Casa') returning id)
insert into public.collection_builds (user_id, collection_id, build_id) select auth.uid(), c.id, t_build.id from c, t_build;
reset role;
select set_config('request.jwt.claims', '{"sub": "$B", "role": "authenticated"}', true) \\g /dev/null
set local role authenticated;
insert into public.saved_builds (user_id, build_id) select auth.uid(), id from t_build;
insert into public.collections (user_id, name) values (auth.uid(), 'Casa');
reset role;

create temp table t_acl_before as $acl_query;
SQL
normal_access "before"
rows_kept "before"
echo "-- revoke: supabase/ops/saved_collections_revoke_access.sql"
cat "$OPS/saved_collections_revoke_access.sql"
no_access "after the cut"
rows_kept "after the cut"
echo "-- restore (twice: it must be repeatable): supabase/ops/saved_collections_restore_access.sql"
cat "$OPS/saved_collections_restore_access.sql"
cat "$OPS/saved_collections_restore_access.sql"
normal_access "after the restore"
rows_kept "after the restore"
cat <<SQL
select set_eq(\$\$ $acl_query \$\$, \$\$ select * from t_acl_before \$\$,
  'after the restore every table, column and function ACL equals the migration''s');
select * from finish();
rollback;
SQL
} | docker exec -i "$DB" psql -U postgres -d postgres -At -q -v ON_ERROR_STOP=1 > "$OUT" 2>&1
status=$?
grep -E '^(not ok|ok|#|1\.\.)' "$OUT" | grep -vE '^# *$'
grep -E 'ERROR' "$OUT"
failed=$(grep -c '^not ok' "$OUT")
passed=$(grep -c '^ok' "$OUT")
rm -f "$OUT"
if [ $status -ne 0 ]; then echo "psql failed ($status)"; exit 1; fi
if [ "$failed" -ne 0 ] || [ "$passed" -ne 31 ]; then echo "$failed failed, $passed passed of 31"; exit 1; fi
echo "All 31 access checks passed (transaction rolled back)."
