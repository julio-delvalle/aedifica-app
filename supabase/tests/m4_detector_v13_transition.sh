#!/usr/bin/env bash
# M4: transition, fresh-install and guard tests for migration 10
# (roboflow/aedifica/13) and seed.sql. Not run by `supabase test db`
# (pg_prove only picks up .sql files).
#
#   bash supabase/tests/m4_detector_v13_transition.sh
#
# Runs ONLY against a throwaway Supabase stack that this script creates:
# its own directory outside the repository, project_id aedifica-m4-sqltest13
# and ports 56320-56329 / 9183. It never touches the repository's own stack
# (aedifica-app, 54320-54329), never links a project and never calls a remote
# backend. At the end only this stack is stopped; its Docker volumes are
# kept (KEEP=1 leaves it running). A later run refuses to start while those
# volumes exist, so stale data is never reused: remove them deliberately
# first (docker volume ls | grep aedifica-m4-sqltest13).
#
# Phase A (transition): migrations 01-09 and seed.sql taken from BASE
# (a5f2d40, /12 active) with `git show`, a pending /12 scan using class 15,
# then the REAL migration 10 file, the old scan's review/confirmation/retry,
# a new /13 scan with 2/3040 and 15/3040, and a second run of migration 10.
# Phase B (fresh install): migrations, seed and pgTAP files of PIN
# (1cbea11, where /13 is the newest model) via `supabase db reset`, that
# pgTAP suite, replays of migration 10 (and a refused replay of 09), and the guards (extra supported /13 class, another active
# model, partial or absent catalog) for migration 10 and the seed.
#
# Every check prints PASS/FAIL; the exit code is the number of failures.

set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BASE="${BASE:-a5f2d40561f972338260a62ec06eeab0540251b2}"
# Phase B uses the migrations, seed and pgTAP files of this commit (the last
# one where /13 is the newest model), so the script keeps validating 10 after
# later migrations were added. Migration 12 (aedifica/14) has its own script,
# m4_detector_v14_transition.sh.
PIN="${PIN:-1cbea11183dee87e3f9ce8eb1d3c75cbf5a56179}"
PROJECT_ID="aedifica-m4-sqltest13"
WORK="${WORK:-$(mktemp -d "${TMPDIR:-/tmp}/aedifica-m4-sqltest13.XXXXXX")}"
PROJ="$WORK/project"
DB="supabase_db_$PROJECT_ID"
PORTS="56320 56321 56322 56323 56324 56327 56329 9183"
EXCLUDE="${EXCLUDE:-imgproxy,studio,edge-runtime,logflare,vector,supavisor,mailpit,realtime,postgres-meta}"
MIG10="$REPO/supabase/migrations/20261022120000_10_register_aedifica_13_detector.sql"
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
    supabase stop --workdir "$PROJ" >> "$LOG" 2>&1 \
      && echo "Stopped the throwaway stack $PROJECT_ID (volumes kept)." \
      || echo "WARNING: could not stop $PROJECT_ID; see $LOG"
  fi
  echo "Log: $LOG"
}
trap cleanup EXIT

# --- Preflight: refuse anything that is not clearly isolated -----------------

case "$WORK" in "$REPO"|"$REPO"/*) die "WORK must be outside the repository" ;; esac
command -v supabase >/dev/null || die "supabase CLI not found"
[ -f "$MIG10" ] || die "migration 10 not found at $MIG10"
timeout -s KILL 20 docker info >/dev/null 2>&1 || die "Docker engine does not answer within 20 s"
if timeout -s KILL 20 docker volume ls --format '{{.Name}}' | grep -q "_$PROJECT_ID\$"; then
  die "volumes of $PROJECT_ID from a previous run exist; remove them deliberately instead of reusing them"
fi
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
  | perl -pe 's/^project_id = .*/project_id = "'"$PROJECT_ID"'"/; s/\b543(\d\d)\b/563$1/g; s/\binspector_port = 8083\b/inspector_port = 9183/' \
  > "$PROJ/supabase/config.toml"
grep -qE '\b543[0-9]{2}\b|\b8083\b' "$PROJ/supabase/config.toml" && die "config.toml still has a shared port"

# --- Phase A: previous state from BASE ---------------------------------------

for f in $(git -C "$REPO" ls-tree --name-only "$BASE" supabase/migrations/); do
  git -C "$REPO" show "$BASE:$f" > "$PROJ/$f"
done
git -C "$REPO" show "$BASE:supabase/seed.sql" > "$PROJ/supabase/seed.sql"
ls "$PROJ/supabase/migrations" | tee -a "$LOG"
[ -e "$PROJ/supabase/migrations/$(basename "$MIG10")" ] && die "BASE already contains migration 10"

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

EXPECTED_REGISTRY='11:false,12:false,13:true | 11/0/3003/3003/true,11/1/3001/3001/true,12/0/3003/3003/true,12/1/3001/3001/true,12/15/3040/3040/true,13/0/3003/3003/true,13/1/3001/3001/true,13/2/3040/3040/true'

helpers >> "$LOG" 2>&1 || die "could not create the m4test helpers"

checks "A0 previous state" <<'SQL'
select m4test.check('BASE registry: /11 inactive, /12 active with 0/3003, 1/3001, 15/3040; no /13',
    m4test.registry() = '11:false,12:true | 11/0/3003/3003/true,11/1/3001/3001/true,12/0/3003/3003/true,12/1/3001/3001/true,12/15/3040/3040/true');
select m4test.check('BASE catalog has 3001, 3003 and 3040',
    (select count(*) from public.parts where part_number in ('3001', '3003', '3040')) = 3);
insert into m4test.saved select 'model11', id::text from public.detector_models where model_version = '11';
insert into m4test.saved select 'model12', id::text from public.detector_models where model_version = '12';

insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000f3',
        'authenticated', 'authenticated', 'm4-v13-transition@example.test', '{}', now(), now());

create temp table t_res (name text primary key, r text);
grant all on t_res to authenticated;

set role authenticated;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-0000-4000-8000-0000000000f3", "role": "authenticated"}', false);
insert into t_res
select 'create_old', (s.*)::text
from public.create_scan('f0000000-0000-4000-8000-000000000112',
    (select id from public.detector_models where model_version = '12'), 'camera', '[
  {"class_id": 0,  "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3040", "confidence": 0.8, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "cat",  "confidence": 0.7, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1}
]'::jsonb) s;
reset role;

select m4test.check('pending /12 scan created with 3 detections',
    (select r from t_res where name = 'create_old') = '(f0000000-0000-4000-8000-000000000112,3,f)');
select m4test.check('/12 predictions: 0/3003 and 15/3040 mapped, residual 2/cat unregistered',
    (select string_agg(class_id || '/' || raw_class || '=' || coalesce(predicted_part_number, 'null'), ',' order by class_id)
     from public.detections where scan_id = 'f0000000-0000-4000-8000-000000000112')
    = '0/3003=3003,2/cat=null,15/3040=3040');

insert into m4test.saved
select 'old_scan', concat_ws(',', id, user_id, detector_model_id, source, status, confirmed_at, created_at)
from public.scans where id = 'f0000000-0000-4000-8000-000000000112';
insert into m4test.saved
select 'old_detections', string_agg(concat_ws(',', id, class_id, raw_class, confidence, bbox_x, bbox_y, bbox_width, bbox_height, predicted_part_number, resolved_part_number, review_status), ';' order by id)
from public.detections where scan_id = 'f0000000-0000-4000-8000-000000000112';
insert into m4test.saved
select 'classes_11_12', string_agg(concat_ws(',', detector_model_id, class_id, raw_label, part_number, is_supported), ';' order by detector_model_id, class_id)
from public.detector_classes
where detector_model_id in (select value::uuid from m4test.saved where key in ('model11', 'model12'));
SQL

expect_ok "A1 real migration 10 file applies over /12 active" --single-transaction < "$MIG10"

checks "A2 after migration 10" <<SQL
select m4test.check('registry: /13 the only active model with 0/3003, 1/3001, 2/3040; /11 and /12 kept',
    m4test.registry() = '$EXPECTED_REGISTRY');
select m4test.check('/11 and /12 keep their uuids',
    (select id::text from public.detector_models where model_version = '11') = (select value from m4test.saved where key = 'model11')
    and (select id::text from public.detector_models where model_version = '12') = (select value from m4test.saved where key = 'model12'));
select m4test.check('/11 and /12 classes unchanged (15 still means 3040 for /12)',
    (select string_agg(concat_ws(',', detector_model_id, class_id, raw_label, part_number, is_supported), ';' order by detector_model_id, class_id)
     from public.detector_classes
     where detector_model_id in (select value::uuid from m4test.saved where key in ('model11', 'model12')))
    = (select value from m4test.saved where key = 'classes_11_12'));
select m4test.check('old /12 scan row unchanged (still /12, pending)',
    (select concat_ws(',', id, user_id, detector_model_id, source, status, confirmed_at, created_at)
     from public.scans where id = 'f0000000-0000-4000-8000-000000000112')
    = (select value from m4test.saved where key = 'old_scan'));
select m4test.check('old /12 detections unchanged',
    (select string_agg(concat_ws(',', id, class_id, raw_class, confidence, bbox_x, bbox_y, bbox_width, bbox_height, predicted_part_number, resolved_part_number, review_status), ';' order by id)
     from public.detections where scan_id = 'f0000000-0000-4000-8000-000000000112')
    = (select value from m4test.saved where key = 'old_detections'));
select m4test.check('migration 10 inserted no scan, detection or inventory row',
    (select count(*) from public.scans) = 1 and (select count(*) from public.detections) = 3
    and (select count(*) from public.user_inventory) = 0 and (select count(*) from public.inventory_transactions) = 0);
insert into m4test.saved select 'model13', id::text from public.detector_models where model_version = '13';
SQL

checks "A3 old /12 scan and new /13 scan" <<'SQL'
create temp table t_res (name text primary key, r text);
grant all on t_res to authenticated;

set role authenticated;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-0000-4000-8000-0000000000f3", "role": "authenticated"}', false);

do $$
begin
    perform public.create_scan('f0000000-0000-4000-8000-000000000113',
        (select id from public.detector_models where model_version = '12'), 'camera',
        '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'::jsonb);
    insert into t_res values ('new12', 'created');
exception when others then
    insert into t_res values ('new12', sqlerrm);
end;
$$;

insert into t_res
select 'retry_old', (s.*)::text
from public.create_scan('f0000000-0000-4000-8000-000000000112',
    (select id from public.detector_models where model_version = '12'), 'camera', '[
  {"class_id": 0,  "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3040", "confidence": 0.8, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "cat",  "confidence": 0.7, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1}
]'::jsonb) s;

update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'f0000000-0000-4000-8000-000000000112' and predicted_part_number is not null;
update public.detections set review_status = 'rejected', resolved_part_number = null
where scan_id = 'f0000000-0000-4000-8000-000000000112' and predicted_part_number is null;

insert into t_res select 'confirm_old_1', (c.*)::text from public.confirm_scan('f0000000-0000-4000-8000-000000000112') c;
insert into t_res select 'confirm_old_2', (c.*)::text from public.confirm_scan('f0000000-0000-4000-8000-000000000112') c;

-- New /13 scan: 0/3003, two 2/3040, /12's 15/3040 and a mismatched 1/3003.
insert into t_res
select 'create_new', (s.*)::text
from public.create_scan('f0000000-0000-4000-8000-000000000213',
    (select id from public.detector_models where model_version = '13'), 'camera', '[
  {"class_id": 0,  "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.1, "bbox_y": 0.1, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.2, "bbox_y": 0.2, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 2,  "raw_class": "3040", "confidence": 0.8, "bbox_x": 0.3, "bbox_y": 0.3, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 15, "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.4, "bbox_y": 0.4, "bbox_width": 0.1, "bbox_height": 0.1},
  {"class_id": 1,  "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}
]'::jsonb) s;

do $$
begin
    perform public.confirm_scan('f0000000-0000-4000-8000-000000000213');
    insert into t_res values ('confirm_new_pending', 'confirmed');
exception when others then
    insert into t_res values ('confirm_new_pending', sqlerrm);
end;
$$;

update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'f0000000-0000-4000-8000-000000000213' and predicted_part_number is not null;
update public.detections set review_status = 'rejected', resolved_part_number = null
where scan_id = 'f0000000-0000-4000-8000-000000000213' and predicted_part_number is null;

insert into t_res select 'confirm_new_1', (c.*)::text from public.confirm_scan('f0000000-0000-4000-8000-000000000213') c;
insert into t_res select 'confirm_new_2', (c.*)::text from public.confirm_scan('f0000000-0000-4000-8000-000000000213') c;
reset role;

select m4test.check('a new scan with /12 is refused',
    (select r from t_res where name = 'new12') = 'detector model is not available');
select m4test.check('retry of the old /12 scan is recognised',
    (select r from t_res where name = 'retry_old') = '(f0000000-0000-4000-8000-000000000112,3,t)');
select m4test.check('old /12 scan confirmed once: 2 movements, 2 units',
    (select r from t_res where name = 'confirm_old_1') = '(f0000000-0000-4000-8000-000000000112,2,2,f)');
select m4test.check('old /12 scan: second confirmation reports the same totals, adds nothing',
    (select r from t_res where name = 'confirm_old_2') = '(f0000000-0000-4000-8000-000000000112,2,2,t)'
    and (select count(*) from public.inventory_transactions where scan_id = 'f0000000-0000-4000-8000-000000000112') = 2);
select m4test.check('old scan still references /12',
    (select detector_model_id::text from public.scans where id = 'f0000000-0000-4000-8000-000000000112')
    = (select value from m4test.saved where key = 'model12'));
select m4test.check('new /13 scan created with 5 detections',
    (select r from t_res where name = 'create_new') = '(f0000000-0000-4000-8000-000000000213,5,f)');
select m4test.check('/13 predictions: 2/3040 -> 3040; /12''s 15/3040 and mismatch stay null',
    (select string_agg(class_id || '/' || raw_class || '=' || coalesce(predicted_part_number, 'null'), ',' order by class_id, raw_class, bbox_x)
     from public.detections where scan_id = 'f0000000-0000-4000-8000-000000000213')
    = '0/3003=3003,1/3003=null,2/3040=3040,2/3040=3040,15/3040=null');
select m4test.check('/13 scan cannot be confirmed with pending detections',
    (select r from t_res where name = 'confirm_new_pending') = 'scan has unreviewed detections');
select m4test.check('/13 scan confirmed once: 2 movements, 3 units',
    (select r from t_res where name = 'confirm_new_1') = '(f0000000-0000-4000-8000-000000000213,2,3,f)'
    and (select r from t_res where name = 'confirm_new_2') = '(f0000000-0000-4000-8000-000000000213,2,3,t)');
select m4test.check('inventory: 3003=2, 3040=3',
    (select string_agg(part_number || '=' || quantity, ',' order by part_number) from public.user_inventory
     where user_id = 'aaaaaaaa-0000-4000-8000-0000000000f3') = '3003=2,3040=3');
SQL

checks "A4 before second run" <<'SQL'
insert into m4test.saved select 'digest_a', m4test.digest();
select m4test.check('digest saved', true);
SQL
expect_ok "A5 migration 10 runs a second time" --single-transaction < "$MIG10"
checks "A6 after second run" <<'SQL'
select m4test.check('second run changes no identity or functional data',
    m4test.digest() = (select value from m4test.saved where key = 'digest_a'));
select m4test.check('model uuids unchanged',
    (select id::text from public.detector_models where model_version = '11') = (select value from m4test.saved where key = 'model11')
    and (select id::text from public.detector_models where model_version = '12') = (select value from m4test.saved where key = 'model12')
    and (select id::text from public.detector_models where model_version = '13') = (select value from m4test.saved where key = 'model13'));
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
MIG10="$PROJ/supabase/migrations/$(basename "$MIG10")"
MIG09="$PROJ/supabase/migrations/20261017120000_09_register_aedifica_12_detector.sql"
[ -e "$PROJ/supabase/migrations/20261125120000_12_register_aedifica_14_detector.sql" ] \
  && die "$PIN unexpectedly contains migration 12"

out="$(supabase db reset --local --workdir "$PROJ" 2>&1)"; rc=$?
printf '\n--- db reset (exit %s)\n%s\n' "$rc" "$out" >> "$LOG"
[ $rc -eq 0 ] && record PASS "B0 db reset: migrations of $PIN + its seed" \
              || { record FAIL "B0 db reset failed (exit $rc)"; exit "$FAIL"; }

out="$(supabase test db --local --workdir "$PROJ" 2>&1)"; rc=$?
printf '\n--- supabase test db (exit %s)\n%s\n' "$rc" "$out" >> "$LOG"
printf '%s\n' "$out" | grep -E '\.sql|^Files=|^Result:' | tee -a "$RESULTS"
[ $rc -eq 0 ] && printf '%s' "$out" | grep -q 'Result: PASS' \
  && record PASS "B1 pgTAP suite of $PIN (supabase test db)" || record FAIL "B1 pgTAP suite (exit $rc)"

helpers >> "$LOG" 2>&1 || die "could not create the m4test helpers"

checks "B2 fresh install" <<SQL
select m4test.check('registry after migrations + seed', m4test.registry() = '$EXPECTED_REGISTRY');
select m4test.check('migrations 09 and 10 recorded as applied',
    (select count(*) from supabase_migrations.schema_migrations where version in ('20261017120000', '20261022120000')) = 2);
insert into m4test.saved select 'digest_fresh', m4test.digest();
SQL

expect_ok "B3 migration 10 replay on a fresh install" --single-transaction < "$MIG10"
checks "B3 migration 10 replay" <<'SQL'
select m4test.check('replay changes nothing', m4test.digest() = (select value from m4test.saved where key = 'digest_fresh'));
SQL
expect_fail "B3 migration 09 replayed with /13 active stops instead of reactivating /12" \
  "another detector model is already active" --single-transaction < "$MIG09"
checks "B3 after migration 09 replay" <<'SQL'
select m4test.check('the refused 09 replay changed nothing', m4test.digest() = (select value from m4test.saved where key = 'digest_fresh'));
SQL

# Zero of the three parts (what a fresh install sees): migration 10 is a no-op.
checks "B4 catalog absent" < <(cat <<'SQL'
begin;
delete from public.detector_classes where part_number in ('3001', '3003', '3040');
delete from public.build_parts where part_number in ('3001', '3003', '3040');
delete from public.parts where part_number in ('3001', '3003', '3040');
create temp table t_before as select m4test.digest() as d;
SQL
cat "$MIG10"
cat <<'SQL'
select m4test.check('without the parts, migration 10 changes nothing', m4test.digest() = (select d from t_before));
rollback;
SQL
)
tail -n 80 "$LOG" | grep -q 'seed.sql registers roboflow/aedifica/13' \
  && record PASS "B4 catalog absent: migration 10 reports it with a NOTICE" \
  || record FAIL "B4 catalog absent: NOTICE not seen"

# Partial catalog: 3040 missing.
checks "B5 before" <<'SQL'
insert into m4test.saved values ('digest_b5', m4test.digest()) on conflict (key) do update set value = excluded.value;
SQL
expect_fail "B5 partial catalog aborts migration 10" "parts 3001, 3003 and 3040 must all exist to register roboflow/aedifica/13" < <(cat <<'SQL'
begin;
delete from public.detector_classes where part_number = '3040';
delete from public.build_parts where part_number = '3040';
delete from public.parts where part_number = '3040';
SQL
cat "$MIG10"
echo "commit;"
)
checks "B5 after" <<'SQL'
select m4test.check('nothing kept after the partial-catalog abort', m4test.digest() = (select value from m4test.saved where key = 'digest_b5'));
SQL

# Extra supported /13 class. The pre-state also has /12 active, /13 inactive
# and 2/3040 missing, so a partial run would visibly change it.
checks "B6 setup" <<'SQL'
update public.detector_models set is_active = false where model_version = '13';
update public.detector_models set is_active = true where model_version = '12';
delete from public.detector_classes
where detector_model_id = (select id from public.detector_models where model_version = '13') and class_id = 2;
insert into public.detector_classes (detector_model_id, class_id, raw_label, part_number, is_supported)
select id, 3, 'cat', '3001', true from public.detector_models where model_version = '13';
update public.parts set name = 'M4 sentinel' where part_number = '3001';
insert into m4test.saved values ('digest_b6', m4test.digest()) on conflict (key) do update set value = excluded.value;
select m4test.check('pre-state prepared', m4test.registry() = '11:false,12:true,13:false | 11/0/3003/3003/true,11/1/3001/3001/true,12/0/3003/3003/true,12/1/3001/3001/true,12/15/3040/3040/true,13/0/3003/3003/true,13/1/3001/3001/true,13/3/cat/3001/true');
SQL
expect_fail "B6 extra supported class aborts migration 10" "has supported classes other than 0, 1 and 2" --single-transaction < "$MIG10"
checks "B6 after migration" <<'SQL'
select m4test.check('migration left no partial change (2/3040 not re-added, /12 still active)',
    m4test.digest() = (select value from m4test.saved where key = 'digest_b6'));
SQL
expect_fail "B6 extra supported class aborts seed.sql" "roboflow/aedifica/13 has supported classes other than 0, 1 and 2" < "$SEED"
checks "B6 after seed" <<'SQL'
select m4test.check('seed left no partial change (catalog sentinel kept, registry as before)',
    m4test.digest() = (select value from m4test.saved where key = 'digest_b6')
    and (select name from public.parts where part_number = '3001') = 'M4 sentinel');
delete from public.detector_classes
where detector_model_id = (select id from public.detector_models where model_version = '13') and class_id = 3;
SQL
expect_ok "B6 restore: seed.sql after removing the extra class" < "$SEED"
checks "B6 restored" <<SQL
select m4test.check('registry restored by the seed', m4test.registry() = '$EXPECTED_REGISTRY');
select m4test.check('catalog restored by the seed', (select name from public.parts where part_number = '3001') = 'Brick 2 x 4');
SQL

# Another active model.
checks "B7 setup" <<'SQL'
update public.detector_models set is_active = false where model_version = '13';
insert into public.detector_models (provider, model_name, model_version, architecture, is_active)
values ('roboflow', 'm4-other', '1', null, true);
insert into m4test.saved values ('digest_b7', m4test.digest()) on conflict (key) do update set value = excluded.value;
select m4test.check('pre-state prepared', (select count(*) from public.detector_models where is_active and model_name = 'm4-other') = 1);
SQL
expect_fail "B7 another active model aborts migration 10" "another detector model is already active; resolve it before activating roboflow/aedifica/13" --single-transaction < "$MIG10"
expect_fail "B7 another active model aborts seed.sql" "another detector model is already active; resolve it before seeding roboflow/aedifica/13" < "$SEED"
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
values ('00000000-0000-0000-0000-000000000000', 'aaaaaaaa-0000-4000-8000-0000000000f4',
        'authenticated', 'authenticated', 'm4-v13-seed-replay@example.test', '{}', now(), now());
set role authenticated;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-0000-4000-8000-0000000000f4", "role": "authenticated"}', false);
select count(*) from public.create_scan('f0000000-0000-4000-8000-000000000231',
    (select id from public.detector_models where model_version = '13'), 'camera',
    '[{"class_id": 0, "raw_class": "3003", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'::jsonb);
select count(*) from public.create_scan('f0000000-0000-4000-8000-000000000232',
    (select id from public.detector_models where model_version = '13'), 'camera',
    '[{"class_id": 2, "raw_class": "3040", "confidence": 0.9, "bbox_x": 0.5, "bbox_y": 0.5, "bbox_width": 0.1, "bbox_height": 0.1}]'::jsonb);
update public.detections set review_status = 'accepted', resolved_part_number = predicted_part_number
where scan_id = 'f0000000-0000-4000-8000-000000000232';
select count(*) from public.confirm_scan('f0000000-0000-4000-8000-000000000232');
reset role;
insert into m4test.saved values ('digest_b8', m4test.digest()) on conflict (key) do update set value = excluded.value;
insert into m4test.saved values ('ids_b8',
    (select string_agg(model_version || '=' || id, ',' order by model_version) from public.detector_models))
on conflict (key) do update set value = excluded.value;
select m4test.check('history: one pending and one confirmed /13 scan',
    (select string_agg(status, ',' order by id) from public.scans) = 'pending_review,confirmed');
SQL
expect_ok "B8 seed.sql replay" < "$SEED"
checks "B8 after replay" <<'SQL'
select m4test.check('replay keeps identities and functional data (scans, detections, inventory)',
    m4test.digest() = (select value from m4test.saved where key = 'digest_b8'));
select m4test.check('model uuids unchanged',
    (select string_agg(model_version || '=' || id, ',' order by model_version) from public.detector_models)
    = (select value from m4test.saved where key = 'ids_b8'));
select m4test.check('no duplicates: 3 models, 8 classes, one row per part/build',
    (select count(*) from public.detector_models) = 3 and (select count(*) from public.detector_classes) = 8
    and (select count(*) = count(distinct legacy_id) from public.builds));
SQL

echo
echo "TOTAL: $PASS passed, $FAIL failed"
echo "Results: $RESULTS"
exit "$FAIL"
