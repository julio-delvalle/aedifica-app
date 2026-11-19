#!/usr/bin/env bash
# M2 · Guardados: an isolated LOCAL Supabase stack for this block's tests.
#
# The versioned supabase/config.toml (project_id aedifica-app, ports 543xx)
# is shared with other sessions and is not changed. This helper keeps a
# separate, durable workdir with project_id «aedifica-saved» and ports 553xx;
# its migrations/, tests/ and seed.sql are symlinks to this worktree. Every
# command uses that same --workdir, and checks that the containers and ports
# in use are this instance before touching the API or the database.
#
#   bash supabase/tests/saved_local_stack.sh <command>
#
#   prepare      create or refresh the workdir (no containers touched)
#   start        prepare, check the ports are free, start the stack
#   verify       check that the running instance is aedifica-saved
#   migrate      apply pending migrations (migration up; never reset)
#   test-db      pgTAP suite (supabase test db)
#   race         supabase/tests/saved_collections_race.sh
#   access       supabase/tests/saved_collections_access.sh
#   integration  test/integration/saved_models_supabase_test.dart
#   all          verify, migrate, test-db, race, access, integration
#   stop         stop aedifica-saved only (data volume kept)
#
# AEDIFICA_SAVED_WORKDIR overrides the workdir (default:
# <parent of the worktree>/aedifica-local/supabase-saved). Keys are read
# from `supabase status` into the environment of the test process only and
# are never printed. Other stacks are never stopped, reset or queried.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORKDIR="${AEDIFICA_SAVED_WORKDIR:-$(dirname "$ROOT")/aedifica-local/supabase-saved}"
PROJECT=aedifica-saved
API_PORT=55321
DB_PORT=55322
DB_CONTAINER="supabase_db_$PROJECT"
KONG_CONTAINER="supabase_kong_$PROJECT"
# Every host port the generated config.toml may bind.
PORTS=(55320 55321 55322 55323 55324 55327 55329 8183)
EXCLUDE=studio,imgproxy,vector,logflare,realtime,edge-runtime,supavisor,mailpit,postgres-meta

sb() { supabase "$@" --workdir "$WORKDIR"; }
die() { echo "saved_local_stack: $*" >&2; exit 1; }

prepare() {
  mkdir -p "$WORKDIR/supabase"
  sed -e "s/^project_id = \"aedifica-app\"$/project_id = \"$PROJECT\"/" \
      -e 's/= 5432\([0-9]\)$/= 5532\1/' \
      -e 's/^inspector_port = 8083$/inspector_port = 8183/' \
      "$ROOT/supabase/config.toml" > "$WORKDIR/supabase/config.toml"
  grep -q "^project_id = \"$PROJECT\"$" "$WORKDIR/supabase/config.toml" \
    || die "could not set project_id; did supabase/config.toml change?"
  if grep -nE '(^|[^0-9])543[0-9]{2}([^0-9]|$)|^inspector_port = 8083' "$WORKDIR/supabase/config.toml" | grep -v '^\s*[0-9]*:\s*#'; then
    die "a shared port is left in the generated config"
  fi
  for item in migrations tests seed.sql; do
    ln -sfn "$ROOT/supabase/$item" "$WORKDIR/supabase/$item"
  done
  echo "workdir: $WORKDIR (project_id $PROJECT, api $API_PORT, db $DB_PORT) -> $ROOT"
}

running() { docker ps --format '{{.Names}}' | grep -qx "$DB_CONTAINER"; }

port_free() { ! lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1; }

start() {
  prepare
  if running; then echo "$PROJECT is already running"; verify; return; fi
  for port in "${PORTS[@]}"; do
    port_free "$port" || die "port $port is in use by something else; not starting"
  done
  sb start -x "$EXCLUDE" 2>&1 | grep -viE 'key|secret|jwt|token|password'
  verify
}

host_port() { # container internal-port
  docker inspect -f "{{(index (index .NetworkSettings.Ports \"$2\") 0).HostPort}}" "$1" 2>/dev/null
}

# The API, the database and the fixtures container must be one instance.
verify() {
  [ -f "$WORKDIR/supabase/config.toml" ] || die "no workdir; run prepare"
  running || die "$DB_CONTAINER is not running; run start"
  [ "$(host_port "$DB_CONTAINER" 5432/tcp)" = "$DB_PORT" ] || die "$DB_CONTAINER is not on $DB_PORT"
  [ "$(host_port "$KONG_CONTAINER" 8000/tcp)" = "$API_PORT" ] || die "$KONG_CONTAINER is not on $API_PORT"
  local env api db
  env=$(sb status -o env 2>/dev/null) || die "supabase status failed"
  api=$(sed -n 's/^API_URL="\(.*\)"$/\1/p' <<<"$env")
  db=$(sed -n 's/^DB_URL="\(.*\)"$/\1/p' <<<"$env")
  [ "$api" = "http://127.0.0.1:$API_PORT" ] || die "status API is not this instance"
  [[ "$db" == *"@127.0.0.1:$DB_PORT/"* ]] || die "status DB is not this instance"
  local c
  for c in "$DB_CONTAINER" "$KONG_CONTAINER"; do
    [ "$(docker inspect -f '{{index .Config.Labels "com.supabase.cli.project"}}' "$c")" = "$PROJECT" ] \
      || die "$c does not belong to $PROJECT"
  done
  echo "verified: $PROJECT (api $API_PORT, db $DB_PORT, container $DB_CONTAINER)"
}

publishable_key() {
  sb status -o env 2>/dev/null | sed -n 's/^PUBLISHABLE_KEY="\(.*\)"$/\1/p'
}

cmd=${1:-}
case $cmd in
  prepare) prepare ;;
  start) start ;;
  verify) verify ;;
  migrate) verify; sb migration up --local ;;
  test-db) verify; sb test db --local ;;
  race) verify; AEDIFICA_DB_CONTAINER=$DB_CONTAINER bash "$ROOT/supabase/tests/saved_collections_race.sh" ;;
  access) verify; AEDIFICA_DB_CONTAINER=$DB_CONTAINER bash "$ROOT/supabase/tests/saved_collections_access.sh" ;;
  integration)
    verify
    key=$(publishable_key); [ -n "$key" ] || die "no publishable key in status"
    (cd "$ROOT" && AEDIFICA_IT_SUPABASE_URL="http://127.0.0.1:$API_PORT" \
      AEDIFICA_IT_SUPABASE_KEY="$key" AEDIFICA_IT_DB_CONTAINER="$DB_CONTAINER" \
      flutter test test/integration/saved_models_supabase_test.dart) ;;
  all)
    for step in verify migrate test-db race access integration; do
      echo "== $step"; bash "$0" "$step"
    done ;;
  stop) prepare; sb stop ;;
  *) sed -n '2,32p' "$0"; exit 2 ;;
esac
