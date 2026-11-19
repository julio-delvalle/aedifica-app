#!/usr/bin/env bash
# M2 · Guardados y colecciones: two-session races on saved_builds,
# collections and collection_builds. LOCAL Supabase only. Not run by
# `supabase test db` (pg_prove only picks up .sql files).
#
#   AEDIFICA_DB_CONTAINER=supabase_db_<project_id> bash supabase/tests/saved_collections_race.sh
#
# The container has no default on purpose: the local stack may be shared
# with other sessions, so it must be named explicitly.
#
# Both sessions run as the authenticated role with the user's JWT claims, so
# grants and RLS apply. Session 1 runs its statement inside a transaction
# held open for 3 s; session 2 runs its statement meanwhile and must wait
# (>= 1.5 s proves the two overlapped). The invariants are then checked as
# the table owner. Each scenario uses its own throwaway user, deleted at the
# end (its rows go with it by ON DELETE CASCADE).
set -u
DB=${AEDIFICA_DB_CONTAINER:?set AEDIFICA_DB_CONTAINER to the local db container}
FAILURES=0

psql_db() { docker exec -i "$DB" psql -U postgres -d postgres -At -q -v ON_ERROR_STOP=1 "$@"; }
now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }

as_user() {
  printf '%s\n' "set role authenticated;" \
    "select set_config('request.jwt.claims', '{\"sub\":\"$1\",\"role\":\"authenticated\"}', false) \\g /dev/null"
}

as_user_run() { { as_user "$1"; echo "$2"; } | psql_db; }

new_user() {
  local id
  id=$(python3 -c 'import uuid; print(uuid.uuid4())')
  psql_db -c "insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
              values ('00000000-0000-0000-0000-000000000000', '$id', 'authenticated', 'authenticated',
                      'saved-race-$id@example.test', '{}', now(), now());"
  echo "$id"
}

drop_user() { psql_db -c "delete from auth.users where id = '$1';"; }

BUILD=$(psql_db -c "select id from public.builds where legacy_id is not null order by legacy_id limit 1;")

# Runs [sql1] in session 1 (held open 3 s) and [sql2] in session 2; records
# each session's output and how long session 2 waited.
race() { # user sql1 sql2
  local out1 out2 t0 t1
  out1=$(mktemp); out2=$(mktemp)
  { as_user "$1"; echo "begin;"; echo "$2"; echo "select pg_sleep(3) \\g /dev/null"; echo "commit;"; } \
    | psql_db > "$out1" 2>&1 &
  local pid=$!
  sleep 0.5
  t0=$(now_ms)
  { as_user "$1"; echo "$3"; } | psql_db > "$out2" 2>&1
  t1=$(now_ms)
  wait $pid
  R1=$(tr '\n' ' ' < "$out1"); R2=$(tr '\n' ' ' < "$out2"); WAITED=$((t1 - t0))
  rm -f "$out1" "$out2"
}

check() { # description condition
  if eval "$2"; then echo "ok - $1"; else echo "NOT OK - $1"; FAILURES=$((FAILURES + 1)); fi
}

# A. Two collections with names that differ only in case, created at once.
U=$(new_user)
race "$U" "insert into public.collections (user_id, name) values (auth.uid(), 'Taller');" \
          "insert into public.collections (user_id, name) values (auth.uid(), 'TALLER');"
echo "A: s1=[$R1] s2=[$R2] waited=${WAITED}ms"
check "A: session 2 waited for session 1" "[ $WAITED -ge 1500 ]"
check "A: session 2 got the unique violation" "[[ \"$R2\" == *collections_user_name_ci_key* ]]"
check "A: exactly one collection exists" \
  "[ \"\$(psql_db -c \"select count(*) from public.collections where user_id = '$U'\")\" = 1 ]"
drop_user "$U"

# B. The same model saved twice at once (the app's ignore-duplicates insert).
U=$(new_user)
SAVE="insert into public.saved_builds (user_id, build_id) values (auth.uid(), '$BUILD') on conflict (user_id, build_id) do nothing;"
race "$U" "$SAVE" "$SAVE"
echo "B: s1=[$R1] s2=[$R2] waited=${WAITED}ms"
check "B: session 2 waited for session 1" "[ $WAITED -ge 1500 ]"
check "B: neither session failed" "[[ \"$R1$R2\" != *ERROR* ]]"
check "B: exactly one saved row" \
  "[ \"\$(psql_db -c \"select count(*) from public.saved_builds where user_id = '$U'\")\" = 1 ]"
drop_user "$U"

# C. Unsave while a membership for that model is being added (and the reverse).
for order in add-first unsave-first; do
  U=$(new_user)
  as_user_run "$U" "$SAVE" > /dev/null
  C=$(as_user_run "$U" "insert into public.collections (user_id, name) values (auth.uid(), 'C') returning id;")
  ADD="insert into public.collection_builds (user_id, collection_id, build_id) values (auth.uid(), '$C', '$BUILD');"
  UNSAVE="delete from public.saved_builds where user_id = auth.uid() and build_id = '$BUILD';"
  if [ $order = add-first ]; then race "$U" "$ADD" "$UNSAVE"; else race "$U" "$UNSAVE" "$ADD"; fi
  echo "C/$order: s1=[$R1] s2=[$R2] waited=${WAITED}ms"
  check "C/$order: session 2 waited for session 1" "[ $WAITED -ge 1500 ]"
  check "C/$order: the model ends up unsaved" \
    "[ \"\$(psql_db -c \"select count(*) from public.saved_builds where user_id = '$U'\")\" = 0 ]"
  check "C/$order: and no membership is left without its saved model" \
    "[ \"\$(psql_db -c \"select count(*) from public.collection_builds where user_id = '$U'\")\" = 0 ]"
  if [ $order = unsave-first ]; then
    check "C/$order: the late membership was refused" "[[ \"$R2\" == *collection_builds_saved_build_fkey* ]]"
  fi
  drop_user "$U"
done

# D. Delete a collection while a model is being added to it (and the reverse).
for order in add-first delete-first; do
  U=$(new_user)
  as_user_run "$U" "$SAVE" > /dev/null
  C=$(as_user_run "$U" "insert into public.collections (user_id, name) values (auth.uid(), 'D') returning id;")
  ADD="insert into public.collection_builds (user_id, collection_id, build_id) values (auth.uid(), '$C', '$BUILD');"
  DELETE="delete from public.collections where id = '$C';"
  if [ $order = add-first ]; then race "$U" "$ADD" "$DELETE"; else race "$U" "$DELETE" "$ADD"; fi
  echo "D/$order: s1=[$R1] s2=[$R2] waited=${WAITED}ms"
  check "D/$order: session 2 waited for session 1" "[ $WAITED -ge 1500 ]"
  check "D/$order: the collection is gone and so are its memberships" \
    "[ \"\$(psql_db -c \"select (select count(*) from public.collections where user_id = '$U')
                              + (select count(*) from public.collection_builds where user_id = '$U')\")\" = 0 ]"
  check "D/$order: the model stays saved" \
    "[ \"\$(psql_db -c \"select count(*) from public.saved_builds where user_id = '$U'\")\" = 1 ]"
  if [ $order = delete-first ]; then
    check "D/$order: the late membership was refused" "[[ \"$R2\" == *collection_builds_collection_fkey* ]]"
  fi
  drop_user "$U"
done

if [ $FAILURES -eq 0 ]; then echo "All saved-collections races passed."; else echo "$FAILURES check(s) failed."; fi
exit $FAILURES
