#!/usr/bin/env bash
# Restores the database from a dump written by backup.sh.
#
#   sudo ./restore.sh backups/talkinghub-2026-12-01_030000.sql.gz
#
# The gateway is stopped while the dump loads. The load runs in one
# transaction: if any statement fails, the database is left as it was.
set -euo pipefail
cd "$(dirname "$0")"

dump="${1:?usage: ./restore.sh backups/<file>.sql.gz}"
if [ ! -f "$dump" ]; then
  echo "No such file: $dump" >&2
  exit 1
fi
if [ ! -r "$dump" ]; then
  echo "Cannot read ${dump}: dumps are readable by root only, run: sudo ./restore.sh ${dump}" >&2
  exit 1
fi
gzip -t "$dump"

read -r -p "This replaces ALL data in the database with ${dump}. Type 'restore' to continue: " answer
if [ "$answer" != "restore" ]; then
  echo "Cancelled."
  exit 1
fi

echo "Taking a safety backup of the current data first ..."
docker compose run --rm -T backup now

docker compose stop app
# Start the gateway again however the load ends: a failed load changes nothing.
trap 'docker compose start app > /dev/null' EXIT
gunzip -c "$dump" | docker compose exec -T postgres \
  psql -U talkinghub -d talkinghub --single-transaction -v ON_ERROR_STOP=1 -q -o /dev/null
# Redis only caches database rows (balances, tokens); drop it so nothing stale survives.
docker compose exec -T redis redis-cli FLUSHALL > /dev/null
echo "Restored from ${dump}."
