#!/usr/bin/env bash
# M2.6: two-session races around reverse_inventory_transaction.
# LOCAL Supabase only (container supabase_db_aedifica-app). Not run by
# `supabase test db` (pg_prove only picks up .sql files).
#
#   bash supabase/tests/reverse_inventory_race.sh
#
# Each scenario creates a throwaway user with two committed manual additions
# of part 3001 (+5, then +3: the latest eligible, balance 8). Session 1 runs
# its statement inside a transaction held open for 3 s; session 2 runs its
# statement meanwhile and must wait (>= 1.5 s proves the two overlapped).
# Afterwards the balance must equal the sum of its movements, never be
# negative, and no movement may be reversed twice. Only the rows of each
# scenario's own user are deleted at the end.
set -u
DB=supabase_db_aedifica-app
FAILURES=0

psql_db() { docker exec -i "$DB" psql -U postgres -d postgres -At -q -v ON_ERROR_STOP=1 "$@"; }
now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }

as_user() {
  printf '%s\n' "set role authenticated;" \
    "select set_config('request.jwt.claims', '{\"sub\":\"$1\",\"role\":\"authenticated\"}', false) \\g /dev/null"
}

# Runs one statement as the user in its own transaction; prints its output.
as_user_run() { { as_user "$1"; echo "$2"; } | psql_db; }

setup() { # user scan
  psql_db -c "insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
              values ('00000000-0000-0000-0000-000000000000', '$1', 'authenticated', 'authenticated',
                      'reverse-race-$1@example.test', '{}', now(), now());"
  # Separate transactions, so each movement has its own created_at.
  as_user_run "$1" "select 1 from public.adjust_inventory('3001', 5) \\g /dev/null" > /dev/null
  as_user_run "$1" "select 1 from public.adjust_inventory('3001', 3) \\g /dev/null" > /dev/null
  # A reviewed scan with one 3001 detection, ready to confirm (used by I, J).
  { as_user "$1"; cat <<SQL
select 1 from public.create_scan('$2', (select id from public.detector_models where is_active), 'camera',
  '[{"class_id":1,"raw_class":"3001","confidence":0.9,"bbox_x":0.5,"bbox_y":0.5,"bbox_width":0.1,"bbox_height":0.1}]'::jsonb) \\g /dev/null
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
 where scan_id = '$2';
SQL
  } | psql_db > /dev/null
}

latest_addition() { # user
  psql_db -c "select id from public.inventory_transactions
              where user_id = '$1' and part_number = '3001' and source = 'manual' and quantity_change = 3;"
}

sql_for() { # kind user scan target
  case $1 in
    reverse) echo "select 'reversed, balance ' || current_quantity || ', already=' || already_reversed
                   from public.reverse_inventory_transaction('$4');" ;;
    add1)    echo "select 'added, balance ' || new_quantity from public.adjust_inventory('3001', 1);" ;;
    sub6)    echo "select 'subtracted, balance ' || new_quantity from public.adjust_inventory('3001', -6);" ;;
    confirm) echo "select 'confirmed +' || total_quantity_added from public.confirm_scan('$3');" ;;
  esac
}

state() { # user → "balance|ledger_sum|dup_reversals|reversals"
  psql_db -c "select coalesce((select quantity from public.user_inventory where user_id = '$1' and part_number = '3001'), 0)
              || '|' || coalesce((select sum(quantity_change) from public.inventory_transactions
                                  where user_id = '$1' and part_number = '3001'), 0)
              || '|' || (select count(*) from (select reversal_of from public.inventory_transactions
                                               where user_id = '$1' and reversal_of is not null
                                               group by reversal_of having count(*) > 1) d)
              || '|' || (select count(*) from public.inventory_transactions
                         where user_id = '$1' and source = 'reversal');"
}

cleanup() { # user
  psql_db -c "delete from public.inventory_transactions where user_id = '$1' and reversal_of is not null;
              delete from public.inventory_transactions where user_id = '$1';
              delete from public.user_inventory where user_id = '$1';
              delete from public.scans where user_id = '$1';
              delete from auth.users where id = '$1';"
}

# scenario name suffix first second expect_second(regex) expect_balance expect_reversals
scenario() {
  local name=$1 user="d0000000-0000-4000-8000-0000000001$2" scan="e0000000-0000-4000-8000-0000000001$2"
  setup "$user" "$scan"
  local target; target=$(latest_addition "$user")
  local first second
  first=$(sql_for "$3" "$user" "$scan" "$target"); second=$(sql_for "$4" "$user" "$scan" "$target")

  { as_user "$user"; echo "begin;"; echo "$first"; echo "select pg_sleep(3) \\g /dev/null"; echo "commit;"; } \
    | psql_db > /tmp/rev_s1.out 2>&1 &
  local s1=$!
  sleep 1
  local t0; t0=$(now_ms)
  { as_user "$user"; echo "$second"; } | psql_db > /tmp/rev_s2.out 2>&1
  local waited=$(( $(now_ms) - t0 ))
  wait $s1

  local out1 out2 st balance sum dups reversals
  out1=$(grep -v '^$' /tmp/rev_s1.out | sed 's/^psql:<stdin>:[0-9]*: //' | grep -v CONTEXT | tr '\n' ' ')
  out2=$(grep -v '^$' /tmp/rev_s2.out | sed 's/^psql:<stdin>:[0-9]*: //' | grep -v CONTEXT | tr '\n' ' ')
  st=$(state "$user")
  IFS='|' read -r balance sum dups reversals <<< "$st"

  local verdict=PASS
  [ "$waited" -ge 1500 ] || verdict=FAIL            # the two really overlapped
  echo "$out2" | grep -Eq "$5" || verdict=FAIL
  [ "$balance" = "$6" ] || verdict=FAIL
  [ "$balance" = "$sum" ] || verdict=FAIL           # balance matches its history
  [ "$balance" -ge 0 ] || verdict=FAIL
  [ "$dups" = 0 ] || verdict=FAIL
  [ "$reversals" = "$7" ] || verdict=FAIL
  [ $verdict = PASS ] || FAILURES=$((FAILURES + 1))

  echo "$verdict  $name"
  echo "      session 1: $out1"
  echo "      session 2 (waited ${waited} ms): $out2"
  echo "      balance $balance · sum of movements $sum · reversals $reversals · reversed twice $dups"
  cleanup "$user"
}

scenario "E: the same movement reversed by two sessions applies once" 01 reverse reverse \
  'reversed, balance 5, already=true' 5 1
scenario "F: an addition waits for an open reversal, then applies" 02 reverse add1 \
  'added, balance 6' 6 1
scenario "G: a reversal waits for an open addition and is refused (newer addition)" 03 add1 reverse \
  'a newer addition of this part must be undone first' 9 0
scenario "H: a reversal waits for an open decrement and is refused (insufficient)" 04 sub6 reverse \
  'insufficient inventory to reverse this addition' 2 0
scenario "I: a reversal waits for an open scan confirmation and is refused (newer addition)" 05 confirm reverse \
  'a newer addition of this part must be undone first' 9 0
scenario "J: a scan confirmation waits for an open reversal, then applies" 06 reverse confirm \
  'confirmed \+1' 6 1

psql_db -c "select 'leftovers: users=' || (select count(*) from auth.users)
            || ' scans=' || (select count(*) from public.scans)
            || ' inventory=' || (select count(*) from public.user_inventory)
            || ' ledger=' || (select count(*) from public.inventory_transactions);"
rm -f /tmp/rev_s1.out /tmp/rev_s2.out
echo "failures: $FAILURES"
exit $FAILURES
