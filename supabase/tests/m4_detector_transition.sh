#!/usr/bin/env bash
# M4: transition, fresh-install and guard tests for migration 09
# (roboflow/aedifica/12) and seed.sql. Not run by `supabase test db`
# (pg_prove only picks up .sql files).
#
#   bash supabase/tests/m4_detector_transition.sh
#
# Runs ONLY against a throwaway Supabase stack that this script creates:
# its own directory outside the repository, project_id aedifica-m4-sqltest
# and ports 55320-55329 / 9083. It never touches the repository's own stack
# (aedifica-app, 54320-54329), never links a project and never calls a remote
# backend. The stack is stopped and its volumes dropped at the end (KEEP=1
# keeps it for inspection).
#
# Phase A (transition): migrations 01-08 and seed.sql taken from BASE with
# `git show` (/11 active), a pending /11 scan, then the REAL migration 09
# file, the old scan's review/confirmation/retry, a new /12 scan with 15/3040
# and a second run of migration 09.
# Phase B (fresh install): migrations, seed and pgTAP files of PIN
# (a5f2d40, where /12 is the newest model) via `supabase db reset`, the pgTAP
# suite, migration and seed replays, and the guards (extra supported /12
# class, another active model, partial catalog).
#
# Every check prints PASS/FAIL; the exit code is the number of failures.

set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BASE="${BASE:-7e215ec3574b2d819a08a89e64c28c35dbfafa68}"
# Phase B uses the migrations, seed and pgTAP files of this commit (the one
# that introduced migration 09), so the script keeps validating 09 after later
# migrations were added. Migration 10 (aedifica/13) has its own script,
# m4_detector_v13_transition.sh.
PIN="${PIN:-a5f2d40561f972338260a62ec06eeab0540251b2}"
PROJECT_ID="aedifica-m4-sqltest"
WORK="${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/aedifica-m4-sqltest.XXXXXX")}"
PROJ="$WORK/project"
DB="supabase_db_$PROJECT_ID"
PORTS="55320 55321 55322 55323 55324 55327 55329 9083"
EXCLUDE="${EXCLUDE:-imgproxy,studio,edge-runtime,logflare,vector,supavisor,mailpit,realtime,postgres-meta}"
MIG09="$REPO/supabase/migrations/20261017120000_09_register_aedifica_12_detector.sql"
SEED="$REPO/supabase/seed.sql"
LOG="$WORK/run.log"
RESULTS="$WORK/results.txt"
PASS=0
FAIL=0
STARTED=0

die() { echo "ABORT: $*" >&2; exit 100; }

record() { # PASS|FAIL label
  if [ "$1" = PASS ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); fi
  printf '%s  %s\n' "$1" "$2" | tee -a "$RESULTS"
}

sql() { docker exec -i "$DB" psql -U postgres -d postgres -At -q -v ON_ERROR_STOP=1 "$@"; }

# SQL on stdin; every row "CHECK|PASS|label" or "CHECK|FAIL|label" is recorded.
checks() { # phase
  local out rc
  out="$(sql 2>&1)"; rc=$?
  printf '\n--- checks: %s (exit %s)\n%s\n' "$1" "$rc" "$out" >> "$LOG"
  [ $rc -eq 0 ] || record FAIL "$1: script failed: $(printf '%s\n' "$out" | grep -m1 -E 'ERROR|FATAL')"
  while IFS='|' read -r tag res label; do
    [ "$tag" = CHECK ] && record "$res" "$1: $label"
  done <<< "$out"
}

# SQL on stdin must succeed. Extra psql options (e.g. --single-transaction).
expect_ok() { # label [psql options]
  local label="$1" out rc; shift
  out="$(sql "$@" 2>&1)"; rc=$?
  printf '\n--- expect_ok: %s (exit %s)\n%s\n' "$label" "$rc" "$out" >> "$LOG"
  if [ $rc -eq 0 ]; then record PASS "$label"
  else record FAIL "$label: $(printf '%s\n' "$out" | grep -m1 -E 'ERROR|FATAL')"; fi
}

# SQL on stdin must fail with an error containing [pattern].
expect_fail() { # label pattern [psql options]
  local label="$1" pattern="$2" out rc; shift 2
  out="$(sql "$@" 2>&1)"; rc=$?
  printf '\n--- expect_fail: %s (exit %s)\n%s\n' "$label" "$rc" "$out" >> "$LOG"
  if [ $rc -ne 0 ] && printf '%s' "$out" | grep -qF "$pattern"; then record PASS "$label"
  else record FAIL "$label: exit $rc, expected error \"$pattern\""; fi
}

cleanup() {
  if [ "$STARTED" = 1 ] && [ "${KEEP:-0}" != 1 ]; then
    supabase stop --no-backup --workdir "$PROJ" >> "$LOG" 2>&1 \
      && echo "Stopped and removed the throwaway stack $PROJECT_ID." \
      || echo "WARNING: could not stop $PROJECT_ID; see $LOG"
  fi
  echo "Log: $LOG"
}
trap cleanup EXIT

# --- Preflight: refuse anything that is not clearly isolated -----------------

case "$WORK" in "$REPO"|"$REPO"/*) die "WORK must be outside the repository" ;; esac
command -v supabase >/dev/null || die "supabase CLI not found"
[ -f "$MIG09" ] || die "migration 09 not found at $MIG09"
timeout -s KILL 20 docker info >/dev/null 2>&1 || die "Docker engine does not answer within 20 s"
if timeout -s KILL 20 docker ps -a --format '{{.Names}}' | grep -q "_$PROJECT_ID\$"; then
  die "containers of $PROJECT_ID already exist; inspect them instead of reusing them"
fi
for port in $PORTS; do
  lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1 && die "port $port is in use"
done

mkdir -p "$PROJ/supabase/migrations" "$PROJ/supabase/tests"
: > "$RESULTS"
echo "Work dir: $WORK"
echo "Base commit: $BASE"

# config.toml from BASE with its own project_id and ports.
git -C "$REPO" show "$BASE:supabase/config.toml" \
  | perl -pe 's/^project_id = .*/project_id = "'"$PROJECT_ID"'"/; s/\b543(\d\d)\b/553$1/g; s/\binspector_port = 8083\b/inspector_port = 9083/' \
  > "$PROJ/supabase/config.toml"
grep -qE '\b543[0-9]{2}\b|\b8083\b' "$PROJ/supabase/config.toml" && die "config.toml still has a shared port"

# --- Phase A: previous state from BASE ---------------------------------------

for f in $(git -C "$REPO" ls-tree --name-only "$BASE" supabase/migrations/); do
  git -C "$REPO" show "$BASE:$f" > "$PROJ/$f"
done
git -C "$REPO" show "$BASE:supabase/seed.sql" > "$PROJ/supabase/seed.sql"
ls "$PROJ/supabase/migrations" | tee -a "$LOG"
[ -e "$PROJ/supabase/migrations/$(basename "$MIG09")" ] && die "BASE already contains migration 09"

echo "Starting $PROJECT_ID (excluding: $EXCLUDE)..."
STARTED=1
supabase start --workdir "$PROJ" -x "$EXCLUDE" >> "$LOG" 2>&1 || die "supabase start failed; see $LOG"

helpers() {
sql <<'SQL'
create schema if not exists m4test;
create table if not exists m4test.saved (key text primary key, value text);

create or replace function m4test.check(p_label text, p_ok boolean) returns text
language sql as $$
    select 'CHECK|' || case when coalesce(p_ok, false) then 'PASS' else 'FAIL' end || '|' || p_label
$$;

-- Functional data, without updated_at (refreshed by every seed replay).
create or replace function m4test.digest() returns text
language sql as $$
select md5(concat_ws('#',
  (select string_agg(concat_ws(',', id, provider, model_name, model_version, architecture, is_active, created_at), ';' order by id) from public.detector_models),
  (select string_agg(concat_ws(',', detector_model_id, class_id, raw_label, part_number, is_supported), ';' order by detector_model_id, class_id) from public.detector_classes),
  (select string_agg(concat_ws(',', part_number, name, image_path, created_at), ';' order by part_number) from public.parts),
  (select string_agg(concat_ws(',', id, legacy_id, name, description, created_at), ';' order by id) from public.builds),
  (select string_agg(concat_ws(',', build_id, part_number, quantity_required), ';' order by build_id, part_number) from public.build_parts),
  (select string_agg(concat_ws(',', id, user_id, detector_model_id, source, status, confirmed_at, created_at), ';' order by id) from public.scans),
  (select string_agg(concat_ws(',', id, scan_id, class_id, raw_class, confidence, bbox_x, bbox_y, bbox_width, bbox_height, predicted_part_number, resolved_part_number, review_status), ';' order by id) from public.detections),
  (select string_agg(concat_ws(',', user_id, part_number, quantity), ';' order by user_id, part_number) from public.user_inventory),
  (select string_agg(concat_ws(',', id, user_id, scan_id, part_number, quantity_change, source, reversal_of, created_at), ';' order by id) from public.inventory_transactions)
))
$$;

create or replace function m4test.registry() returns text
language sql as $$
select concat_ws(' | ',
  (select string_agg(model_version || ':' || is_active, ',' order by model_version) from public.detector_models),
  (select string_agg(m.model_version || '/' || dc.class_id || '/' || dc.raw_label || '/' || dc.part_number || '/' || dc.is_supported, ',' order by m.model_version, dc.class_id)
     from public.detector_classes dc join public.detector_models m on m.id = dc.detector_model_id))
$$;
SQL
}

EXPECTED_REGISTRY='11:false,12:true | 11/0/3003/3003/true,11/1/3001/3001/true,12/0/3003/3003/true,12/1/3001/3001/true,12/15/3040/3040/true'

helpers >> "$LOG" 2>&1 || die "could not create the m4test helpers"

checks "A0 previous state" <<'SQL'
select m4test.check('BASE registry: only /11, active, with 0/3003 and 1/3001',
    m4test.registry() = '11:true | 11/0/3003/3003/true,11/1/3001/3001/true');
select m4test.check('BASE catalog has 3001, 3003 and 3040',
    (select count(*) from public.parts where part_number in ('3001', '3003', '3040')) = 3);
insert into m4test.saved select 'model11', id::text from public.detector_models where model_version = '11';

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000f1',
        'authenticated', 'authenticated', 'm4-transition@example.test', '{}', now(), now());

create temp table t_res (name text primary key, r text);
grant all on t_res to authenticated;

set role authenticated;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-0000-4000-8000-0000000000f1", "role": "authenticated"}', false);
insert into t_res
select 'create_old', (s.*)::text
from public.create_scan('f0000000-0000-4000-8000-000000000011',
    (select id from public.detector_models where model_version = '11'), 'camera', '[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.8, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2, "raw_class": "3040", "confidence": 0.7, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1}
]'::jsonb) s;
reset role;

select m4test.check('pending /11 scan created with 3 detections',
    (select r from t_res where name = 'create_old') = '(f0000000-0000-4000-8000-000000000011,3,f)');
select m4test.check('/11 predictions: 0/3003 and 1/3001 mapped, 2/3040 unregistered',
    (select string_agg(class_id || '/' || raw_class || '=' || coalesce(predicted_part_number, 'null'), ',' order by class_id)
     from public.detections where scan_id = 'f0000000-0000-4000-8000-000000000011')
    = '0/3003=3003,1/3001=3001,2/3040=null');

insert into m4test.saved
select 'old_scan', concat_ws(',', id, user_id, detector_model_id, source, status, confirmed_at, created_at)
from public.scans where id = 'f0000000-0000-4000-8000-000000000011';
insert into m4test.saved
select 'old_detections', string_agg(concat_ws(',', id, class_id, raw_class, confidence, bbox_x, bbox_y, bbox_width, bbox_height, predicted_part_number, resolved_part_number, review_status), ';' order by id)
from public.detections where scan_id = 'f0000000-0000-4000-8000-000000000011';
insert into m4test.saved
select 'old_classes', string_agg(concat_ws(',', detector_model_id, class_id, raw_label, part_number, is_supported), ';' order by class_id)
from public.detector_classes where detector_model_id = (select value::uuid from m4test.saved where key = 'model11');
SQL

expect_ok "A1 real migration 09 file applies over /11 active" --single-transaction < "$MIG09"

checks "A2 after migration 09" <<'SQL'
select m4test.check('registry: /12 the only active model, three pairs; /11 kept with its classes',
    m4test.registry() = '11:false,12:true | 11/0/3003/3003/true,11/1/3001/3001/true,12/0/3003/3003/true,12/1/3001/3001/true,12/15/3040/3040/true');
select m4test.check('/11 keeps its uuid',
    (select id::text from public.detector_models where model_version = '11') = (select value from m4test.saved where key = 'model11'));
select m4test.check('/11 classes unchanged',
    (select string_agg(concat_ws(',', detector_model_id, class_id, raw_label, part_number, is_supported), ';' order by class_id)
     from public.detector_classes where detector_model_id = (select value::uuid from m4test.saved where key = 'model11'))
    = (select value from m4test.saved where key = 'old_classes'));
select m4test.check('old scan row unchanged (still /11, pending)',
    (select concat_ws(',', id, user_id, detector_model_id, source, status, confirmed_at, created_at)
     from public.scans where id = 'f0000000-0000-4000-8000-000000000011')
    = (select value from m4test.saved where key = 'old_scan'));
select m4test.check('old detections unchanged',
    (select string_agg(concat_ws(',', id, class_id, raw_class, confidence, bbox_x, bbox_y, bbox_width, bbox_height, predicted_part_number, resolved_part_number, review_status), ';' order by id)
     from public.detections where scan_id = 'f0000000-0000-4000-8000-000000000011')
    = (select value from m4test.saved where key = 'old_detections'));
select m4test.check('migration 09 inserted no scan, detection or inventory row',
    (select count(*) from public.scans) = 1 and (select count(*) from public.detections) = 3
    and (select count(*) from public.user_inventory) = 0 and (select count(*) from public.inventory_transactions) = 0);
insert into m4test.saved select 'model12', id::text from public.detector_models where model_version = '12';
SQL

checks "A3 old /11 scan and new /12 scan" <<'SQL'
create temp table t_res (name text primary key, r text);
grant all on t_res to authenticated;

set role authenticated;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-0000-4000-8000-0000000000f1", "role": "authenticated"}', false);

do $$
begin
    perform public.create_scan('f0000000-0000-4000-8000-000000000012',
        (select id from public.detector_models where model_version = '11'), 'camera',
        '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'::jsonb);
    insert into t_res values ('new11', 'created');
exception when others then
    insert into t_res values ('new11', sqlerrm);
end;
$$;

insert into t_res
select 'retry_old', (s.*)::text
from public.create_scan('f0000000-0000-4000-8000-000000000011',
    (select id from public.detector_models where model_version = '11'), 'camera', '[
  {"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1, "raw_class": "3001", "confidence": 0.8, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2, "raw_class": "3040", "confidence": 0.7, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1}
]'::jsonb) s;

-- Review of the old scan: recognised boxes accepted, the unregistered one rejected.
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'f0000000-0000-4000-8000-000000000011' and predicted_part_number is not null;
update public.detections set review_status = 'rejected', resolved_part_number = null
where scan_id = 'f0000000-0000-4000-8000-000000000011' and predicted_part_number is null;

insert into t_res select 'confirm_old_1', (c.*)::text from public.confirm_scan('f0000000-0000-4000-8000-000000000011') c;
insert into t_res select 'confirm_old_2', (c.*)::text from public.confirm_scan('f0000000-0000-4000-8000-000000000011') c;

-- New /12 scan: supported pairs (two 15/3040), a residual output and a mismatch.
insert into t_res
select 'create_new', (s.*)::text
from public.create_scan('f0000000-0000-4000-8000-000000000021',
    (select id from public.detector_models where model_version = '12'), 'camera', '[
  {"class_id": 0,  "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3040", "confidence": 0.8, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "cat",  "confidence": 0.9, "bbox_x": 0.4, "bbox_y": 0.4, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3001", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}
]'::jsonb) s;

do $$
begin
    perform public.confirm_scan('f0000000-0000-4000-8000-000000000021');
    insert into t_res values ('confirm_new_pending', 'confirmed');
exception when others then
    insert into t_res values ('confirm_new_pending', sqlerrm);
end;
$$;

update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'f0000000-0000-4000-8000-000000000021' and predicted_part_number is not null;
update public.detections set review_status = 'rejected', resolved_part_number = null
where scan_id = 'f0000000-0000-4000-8000-000000000021' and predicted_part_number is null;

insert into t_res select 'confirm_new_1', (c.*)::text from public.confirm_scan('f0000000-0000-4000-8000-000000000021') c;
insert into t_res select 'confirm_new_2', (c.*)::text from public.confirm_scan('f0000000-0000-4000-8000-000000000021') c;
reset role;

select m4test.check('a new scan with /11 is refused',
    (select r from t_res where name = 'new11') = 'detector model is not available');
select m4test.check('retry of the old /11 scan is recognised',
    (select r from t_res where name = 'retry_old') = '(f0000000-0000-4000-8000-000000000011,3,t)');
select m4test.check('old /11 scan confirmed once: 2 movements, 2 units',
    (select r from t_res where name = 'confirm_old_1') = '(f0000000-0000-4000-8000-000000000011,2,2,f)');
select m4test.check('old /11 scan: second confirmation reports the same totals, adds nothing',
    (select r from t_res where name = 'confirm_old_2') = '(f0000000-0000-4000-8000-000000000011,2,2,t)'
    and (select count(*) from public.inventory_transactions where scan_id = 'f0000000-0000-4000-8000-000000000011') = 2);
select m4test.check('old scan still references /11',
    (select detector_model_id::text from public.scans where id = 'f0000000-0000-4000-8000-000000000011')
    = (select value from m4test.saved where key = 'model11'));
select m4test.check('new /12 scan created with 5 detections',
    (select r from t_res where name = 'create_new') = '(f0000000-0000-4000-8000-000000000021,5,f)');
select m4test.check('/12 predictions: 15/3040 -> 3040; residual and mismatch stay null',
    (select string_agg(class_id || '/' || raw_class || '=' || coalesce(predicted_part_number, 'null'), ',' order by class_id, raw_class, bbox_x)
     from public.detections where scan_id = 'f0000000-0000-4000-8000-000000000021')
    = '0/3003=3003,2/cat=null,15/3001=null,15/3040=3040,15/3040=3040');
select m4test.check('/12 scan cannot be confirmed with pending detections',
    (select r from t_res where name = 'confirm_new_pending') = 'scan has unreviewed detections');
select m4test.check('/12 scan confirmed once: 2 movements, 3 units',
    (select r from t_res where name = 'confirm_new_1') = '(f0000000-0000-4000-8000-000000000021,2,3,f)'
    and (select r from t_res where name = 'confirm_new_2') = '(f0000000-0000-4000-8000-000000000021,2,3,t)');
select m4test.check('inventory: 3001=1, 3003=2, 3040=2',
    (select string_agg(part_number || '=' || quantity, ',' order by part_number) from public.user_inventory
     where user_id = 'aaaaaaaa-0000-4000-8000-0000000000f1') = '3001=1,3003=2,3040=2');
SQL

checks "A4 before second run" <<'SQL'
insert into m4test.saved select 'digest_a', m4test.digest();
select m4test.check('digest saved', true);
SQL
expect_ok "A5 migration 09 runs a second time" --single-transaction < "$MIG09"
checks "A6 after second run" <<'SQL'
select m4test.check('second run changes no identity or functional data',
    m4test.digest() = (select value from m4test.saved where key = 'digest_a'));
select m4test.check('model uuids unchanged',
    (select id::text from public.detector_models where model_version = '11') = (select value from m4test.saved where key = 'model11')
    and (select id::text from public.detector_models where model_version = '12') = (select value from m4test.saved where key = 'model12'));
SQL

# --- Phase B: fresh install with the files of $PIN -----------------------------

rm -f "$PROJ"/supabase/migrations/*.sql "$PROJ"/supabase/tests/*.sql
for f in $(git -C "$REPO" ls-tree --name-only "$PIN" supabase/migrations/); do
  git -C "$REPO" show "$PIN:$f" > "$PROJ/$f"
done
for f in $(git -C "$REPO" ls-tree --name-only "$PIN" supabase/tests/ | grep '\.sql$'); do
  git -C "$REPO" show "$PIN:$f" > "$PROJ/$f"
done
git -C "$REPO" show "$PIN:supabase/seed.sql" > "$PROJ/supabase/seed.sql"
SEED="$PROJ/supabase/seed.sql"
MIG09="$PROJ/supabase/migrations/$(basename "$MIG09")"
[ -e "$PROJ/supabase/migrations/20261022120000_10_register_aedifica_13_detector.sql" ] \
  && die "$PIN unexpectedly contains migration 10"

out="$(supabase db reset --local --workdir "$PROJ" 2>&1)"; rc=$?
printf '\n--- db reset (exit %s)\n%s\n' "$rc" "$out" >> "$LOG"
[ $rc -eq 0 ] && record PASS "B0 db reset: migrations 01-09 + seed of $PIN" \
              || { record FAIL "B0 db reset failed (exit $rc)"; exit "$FAIL"; }

out="$(supabase test db --local --workdir "$PROJ" 2>&1)"; rc=$?
printf '\n--- supabase test db (exit %s)\n%s\n' "$rc" "$out" >> "$LOG"
printf '%s\n' "$out" | grep -E '\.sql|^Files=|^Result:' | tee -a "$RESULTS"
[ $rc -eq 0 ] && printf '%s' "$out" | grep -q 'Result: PASS' \
  && record PASS "B1 pgTAP suite (supabase test db)" || record FAIL "B1 pgTAP suite (exit $rc)"

helpers >> "$LOG" 2>&1 || die "could not create the m4test helpers"

checks "B2 fresh install" <<SQL
select m4test.check('registry after migrations + seed', m4test.registry() = '$EXPECTED_REGISTRY');
select m4test.check('migration 09 recorded as applied',
    exists (select 1 from supabase_migrations.schema_migrations where version = '20261017120000'));
insert into m4test.saved select 'digest_fresh', m4test.digest();
SQL

expect_ok "B3 migration 09 replay on a fresh install" --single-transaction < "$MIG09"
checks "B3 migration replay" <<'SQL'
select m4test.check('replay changes nothing', m4test.digest() = (select value from m4test.saved where key = 'digest_fresh'));
SQL

# Zero of the three parts (what a fresh install sees): migration 09 is a no-op.
checks "B4 catalog absent" < <(cat <<'SQL'
begin;
delete from public.detector_classes where part_number in ('3001', '3003', '3040');
delete from public.build_parts where part_number in ('3001', '3003', '3040');
delete from public.parts where part_number in ('3001', '3003', '3040');
create temp table t_before as select m4test.digest() as d;
SQL
cat "$MIG09"
cat <<'SQL'
select m4test.check('without the parts, migration 09 changes nothing', m4test.digest() = (select d from t_before));
rollback;
SQL
)
tail -n 80 "$LOG" | grep -q 'catalog parts not seeded yet' \
  && record PASS "B4 catalog absent: migration 09 reports it with a NOTICE" \
  || record FAIL "B4 catalog absent: NOTICE not seen"

# Partial catalog: 3040 missing.
checks "B5 before" <<'SQL'
insert into m4test.saved values ('digest_b5', m4test.digest()) on conflict (key) do update set value = excluded.value;
SQL
expect_fail "B5 partial catalog aborts migration 09" "parts 3001, 3003 and 3040 must all exist" < <(cat <<'SQL'
begin;
delete from public.detector_classes where part_number = '3040';
delete from public.build_parts where part_number = '3040';
delete from public.parts where part_number = '3040';
SQL
cat "$MIG09"
echo "commit;"
)
checks "B5 after" <<'SQL'
select m4test.check('nothing kept after the partial-catalog abort', m4test.digest() = (select value from m4test.saved where key = 'digest_b5'));
SQL

# Extra supported /12 class. The pre-state also has /11 active, /12 inactive
# and 15/3040 missing, so a partial run would visibly change it.
checks "B6 setup" <<'SQL'
update public.detector_models set is_active = false where model_version = '12';
update public.detector_models set is_active = true where model_version = '11';
delete from public.detector_classes
where detector_model_id = (select id from public.detector_models where model_version = '12') and class_id = 15;
insert into public.detector_classes (detector_model_id, class_id, raw_label, part_number, is_supported)
select id, 2, 'cat', '3001', true from public.detector_models where model_version = '12';
update public.parts set name = 'M4 sentinel' where part_number = '3001';
insert into m4test.saved values ('digest_b6', m4test.digest()) on conflict (key) do update set value = excluded.value;
select m4test.check('pre-state prepared', m4test.registry() = '11:true,12:false | 11/0/3003/3003/true,11/1/3001/3001/true,12/0/3003/3003/true,12/1/3001/3001/true,12/2/cat/3001/true');
SQL
expect_fail "B6 extra supported class aborts migration 09" "has supported classes other than 0, 1 and 15" --single-transaction < "$MIG09"
checks "B6 after migration" <<'SQL'
select m4test.check('migration left no partial change (15/3040 not re-added, /11 still active)',
    m4test.digest() = (select value from m4test.saved where key = 'digest_b6'));
SQL
expect_fail "B6 extra supported class aborts seed.sql" "has supported classes other than 0, 1 and 15" < "$SEED"
checks "B6 after seed" <<'SQL'
select m4test.check('seed left no partial change (catalog sentinel kept, registry as before)',
    m4test.digest() = (select value from m4test.saved where key = 'digest_b6')
    and (select name from public.parts where part_number = '3001') = 'M4 sentinel');
delete from public.detector_classes
where detector_model_id = (select id from public.detector_models where model_version = '12') and class_id = 2;
SQL
expect_ok "B6 restore: seed.sql after removing the extra class" < "$SEED"
checks "B6 restored" <<SQL
select m4test.check('registry restored by the seed', m4test.registry() = '$EXPECTED_REGISTRY');
select m4test.check('catalog restored by the seed', (select name from public.parts where part_number = '3001') = 'Brick 2 x 4');
SQL

# Another active model.
checks "B7 setup" <<'SQL'
update public.detector_models set is_active = false where model_version = '12';
insert into public.detector_models (provider, model_name, model_version, architecture, is_active)
values ('roboflow', 'm4-other', '1', null, true);
insert into m4test.saved values ('digest_b7', m4test.digest()) on conflict (key) do update set value = excluded.value;
select m4test.check('pre-state prepared', (select count(*) from public.detector_models where is_active and model_name = 'm4-other') = 1);
SQL
expect_fail "B7 another active model aborts migration 09" "another detector model is already active" --single-transaction < "$MIG09"
expect_fail "B7 another active model aborts seed.sql" "another detector model is already active" < "$SEED"
checks "B7 after" <<'SQL'
select m4test.check('neither left a partial change', m4test.digest() = (select value from m4test.saved where key = 'digest_b7'));
delete from public.detector_models where model_name = 'm4-other';
SQL
expect_ok "B7 restore: seed.sql after removing the other model" < "$SEED"
checks "B7 restored" <<SQL
select m4test.check('registry restored by the seed', m4test.registry() = '$EXPECTED_REGISTRY');
SQL

# Seed replay with history.
checks "B8 history" <<'SQL'
insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000f2',
        'authenticated', 'authenticated', 'm4-seed-replay@example.test', '{}', now(), now());
set role authenticated;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-0000-4000-8000-0000000000f2", "role": "authenticated"}', false);
select count(*) from public.create_scan('f0000000-0000-4000-8000-000000000031',
    (select id from public.detector_models where model_version = '12'), 'camera',
    '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'::jsonb);
select count(*) from public.create_scan('f0000000-0000-4000-8000-000000000032',
    (select id from public.detector_models where model_version = '12'), 'camera',
    '[{"class_id": 15, "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'::jsonb);
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'f0000000-0000-4000-8000-000000000032';
select count(*) from public.confirm_scan('f0000000-0000-4000-8000-000000000032');
reset role;
insert into m4test.saved values ('digest_b8', m4test.digest()) on conflict (key) do update set value = excluded.value;
insert into m4test.saved values ('ids_b8',
    (select string_agg(model_version || '=' || id, ',' order by model_version) from public.detector_models))
on conflict (key) do update set value = excluded.value;
select m4test.check('history: one pending and one confirmed /12 scan',
    (select string_agg(status, ',' order by id) from public.scans) = 'pending_review,confirmed');
SQL
expect_ok "B8 seed.sql replay" < "$SEED"
checks "B8 after replay" <<'SQL'
select m4test.check('replay keeps identities and functional data (scans, detections, inventory)',
    m4test.digest() = (select value from m4test.saved where key = 'digest_b8'));
select m4test.check('model uuids unchanged',
    (select string_agg(model_version || '=' || id, ',' order by model_version) from public.detector_models)
    = (select value from m4test.saved where key = 'ids_b8'));
select m4test.check('no duplicates: 2 models, 5 classes, one row per part/build',
    (select count(*) from public.detector_models) = 2 and (select count(*) from public.detector_classes) = 5
    and (select count(*) = count(distinct legacy_id) from public.builds));
SQL

echo
echo "TOTAL: $PASS passed, $FAIL failed"
echo "Results: $RESULTS"
exit "$FAIL"
