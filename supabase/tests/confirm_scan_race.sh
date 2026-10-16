#!/usr/bin/env bash
# M2.5: two-session races between detection reviews and confirm_scan.
# LOCAL Supabase only (container supabase_db_aedifica-app). Not run by
# `supabase test db` (pg_prove only picks up .sql files).
#
#   bash supabase/tests/confirm_scan_race.sh
#
# Each scenario creates a throwaway user and a scan with two accepted
# detections (3003, 3001). Session 1 runs its statement inside an open
# transaction held for 3 s; session 2 runs its statement meanwhile. The
# confirmed inventory is then compared with the final reviewed detections.
# All rows created here are deleted at the end of each scenario.
set -u
DB=supabase_db_aedifica-app
FAILURES=0

psql_db() { docker exec -i "$DB" psql -U postgres -d postgres -At -q -v ON_ERROR_STOP=1 "$@"; }
now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }

as_user() {
  printf '%s\n' "set role authenticated;" \
    "select set_config('request.jwt.claims', '{\"sub\":\"$1\",\"role\":\"authenticated\"}', false) \\g /dev/null"
}

setup() { # user scan
  psql_db -c "insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
              values ('00000000-0000-0000-0000-000000000000', '$1', 'authenticated', 'authenticated',
                      'race-$1@example.test', '{}', now(), now());"
  { as_user "$1"; cat <<SQL
select 1 from public.create_scan('$2', (select id from public.detector_models where is_active), 'camera',
  '[{"class_id":0,"raw_class":"3003","confidence":0.9,"bbox_x":0.2,"bbox_y":0.2,"bbox_width":0.1,"bbox_height":0.1},
    {"class_id":1,"raw_class":"3001","confidence":0.8,"bbox_x":0.6,"bbox_y":0.6,"bbox_width":0.1,"bbox_height":0.1}]'::jsonb) \\g /dev/null
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
 where scan_id = '$2';
SQL
  } | psql_db > /dev/null
}

detection_id() { # scan raw_class
  psql_db -c "select id from public.detections where scan_id = '$1' and raw_class = '$2';"
}

sql_for() { # kind scan
  case $1 in
    confirm)
      echo "select 'confirmed ' || total_quantity_added || ' units, already=' || already_confirmed
            from public.confirm_scan('$2');" ;;
    reject_3003 | reject_3001)
      local id; id=$(detection_id "$2" "${1#reject_}")
      echo "update public.detections set review_status = 'rejected', resolved_part_number = null
            where id = '$id' returning 'rejected ${1#reject_}';" ;;
  esac
}

consistent() { # scan → prints t/f
  psql_db -c "with applied as (select part_number, quantity_change as n from public.inventory_transactions
                               where scan_id = '$1'),
                   final as (select resolved_part_number as part_number, count(*)::int as n from public.detections
                             where scan_id = '$1' and review_status in ('accepted', 'corrected') group by 1)
              select (select status from public.scans where id = '$1') <> 'confirmed'
                     or (not exists ((select * from applied except select * from final)
                                     union all (select * from final except select * from applied))
                         and not exists (select 1 from public.detections
                                         where scan_id = '$1' and review_status = 'pending'));"
}

cleanup() { # user
  psql_db -c "delete from public.inventory_transactions where user_id = '$1';
              delete from public.user_inventory where user_id = '$1';
              delete from public.scans where user_id = '$1';
              delete from auth.users where id = '$1';"
}

# scenario name suffix first second expect_second(regex) wait(block|noblock) expect_ledger
scenario() {
  local name=$1 user="d0000000-0000-4000-8000-0000000000$2" scan="e0000000-0000-4000-8000-0000000000$2"
  setup "$user" "$scan"
  local first second
  first=$(sql_for "$3" "$scan"); second=$(sql_for "$4" "$scan")

  { as_user "$user"; echo "begin;"; echo "$first"; echo "select pg_sleep(3) \\g /dev/null"; echo "commit;"; } \
    | psql_db > /tmp/race_s1.out 2>&1 &
  local s1=$!
  sleep 1
  local t0; t0=$(now_ms)
  { as_user "$user"; echo "$second"; } | psql_db > /tmp/race_s2.out 2>&1
  local waited=$(( $(now_ms) - t0 ))
  wait $s1

  local out1 out2 ledger ok
  out1=$(grep -v '^$' /tmp/race_s1.out | sed 's/^psql:<stdin>:[0-9]*: //' | grep -v CONTEXT | tr '\n' ' ')
  out2=$(grep -v '^$' /tmp/race_s2.out | sed 's/^psql:<stdin>:[0-9]*: //' | grep -v CONTEXT | tr '\n' ' ')
  ledger=$(psql_db -c "select coalesce(string_agg(part_number || ' x' || quantity_change, ', ' order by part_number), '(none)')
                       from public.inventory_transactions where scan_id = '$scan';")
  ok=$(consistent "$scan")

  local verdict=PASS
  [ "$ok" = t ] || verdict=FAIL
  echo "$out2" | grep -Eq "$5" || verdict=FAIL
  [ "$ledger" = "$7" ] || verdict=FAIL
  if [ "$6" = block ]; then [ "$waited" -ge 1500 ] || verdict=FAIL; else [ "$waited" -lt 1500 ] || verdict=FAIL; fi
  [ $verdict = PASS ] || FAILURES=$((FAILURES + 1))

  echo "$verdict  $name"
  echo "      session 1: $out1"
  echo "      session 2 (waited ${waited} ms): $out2"
  echo "      ledger: $ledger · consistent with final detections: $ok"
  cleanup "$user"
}

scenario "A: review during a confirmation is refused" 01 confirm reject_3003 \
  'scan is not pending review' block '3001 x1, 3003 x1'
scenario "B: confirmation waits for an open review and applies it" 02 reject_3003 confirm \
  'confirmed 1 units, already=false' block '3001 x1'
scenario "C: two reviews of the same scan do not block each other" 03 reject_3003 reject_3001 \
  'rejected 3001' noblock '(none)'
scenario "D: concurrent confirmations apply once" 04 confirm confirm \
  'confirmed 2 units, already=true' block '3001 x1, 3003 x1'

psql_db -c "select 'leftovers: users=' || (select count(*) from auth.users)
            || ' scans=' || (select count(*) from public.scans)
            || ' inventory=' || (select count(*) from public.user_inventory)
            || ' ledger=' || (select count(*) from public.inventory_transactions);"
rm -f /tmp/race_s1.out /tmp/race_s2.out
echo "failures: $FAILURES"
exit $FAILURES
