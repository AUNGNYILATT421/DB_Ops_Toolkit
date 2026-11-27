#!/usr/bin/env bash
# One-command install for Linux/macOS: build images, start databases, run migrations, seed, test.
#   ./scripts/setup.sh                 # default volume (1.5M bookings)
#   BOOKINGS=100000 ./scripts/setup.sh # smaller, faster
#   ./scripts/setup.sh --no-seed
set -euo pipefail
cd "$(dirname "$0")/.."

HOTELS=${HOTELS:-10000}
CUSTOMERS=${CUSTOMERS:-200000}
BOOKINGS=${BOOKINGS:-1500000}
SEED=1
[[ "${1:-}" == "--no-seed" ]] && SEED=0
SA=${MSSQL_SA_PASSWORD:-DbOps!Passw0rd}

log() { printf '\033[1;34m[setup]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[setup] %s\033[0m\n' "$*" >&2; exit 1; }

command -v docker >/dev/null || die "Docker is not installed"
docker info >/dev/null 2>&1 || die "Docker daemon is not running"

log "building images and starting SQL Server, PostgreSQL, MongoDB"
docker compose up -d --build mssql postgres mongo

log "waiting for SQL Server to become healthy"
for i in $(seq 1 60); do
  status=$(docker inspect -f '{{.State.Health.Status}}' dbops-mssql 2>/dev/null || echo starting)
  [[ "$status" == "healthy" ]] && break
  [[ $i -eq 60 ]] && die "SQL Server did not become healthy; check: docker logs dbops-mssql"
  sleep 5
done
log "SQL Server healthy"

log "applying Flyway migrations"
docker compose run --rm flyway

sqlcmd() { docker exec dbops-mssql /opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P "$SA" -b "$@"; }

log "running schema tests"
sqlcmd -d HotelBooking -i /opt/dbops/tests/test_schema.sql

if [[ $SEED -eq 1 ]]; then
  log "seeding data: hotels=$HOTELS customers=$CUSTOMERS bookings=$BOOKINGS"
  sqlcmd -d HotelBooking -v HOTELS="$HOTELS" CUSTOMERS="$CUSTOMERS" BOOKINGS="$BOOKINGS" \
    -i /opt/dbops/seed/seed_data.sql
fi

log "done. Connect: localhost,1433 (sa) | postgres://dbops@localhost:5433/hotel_booking | mongodb://localhost:27017"
