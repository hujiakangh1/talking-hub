#!/usr/bin/env bash
# Runs inside the "backup" service (postgres image, so pg_dump matches the server).
#
#   backup.sh          run forever: one dump every day at BACKUP_HOUR (container time)
#   backup.sh now      take one dump and exit (used by update.sh)
#
# Each run writes /backups/talkinghub-<date>_<time>.sql.gz, then deletes dumps
# older than BACKUP_KEEP_DAYS and gateway log files older than LOG_KEEP_DAYS.
# On RESTORE_TEST_WEEKDAY (1 = Monday ... 7 = Sunday) the scheduled run also
# loads the new dump into a scratch database to prove it restores, and records
# the outcome in /backups/.restore-test for status.sh.
# Connection settings come from the PG* environment variables.
set -uo pipefail
# Dumps hold every account and key: readable by root only.
umask 077

BACKUP_HOUR="${BACKUP_HOUR:-3}"
BACKUP_KEEP_DAYS="${BACKUP_KEEP_DAYS:-14}"
LOG_KEEP_DAYS="${LOG_KEEP_DAYS:-30}"
RESTORE_TEST_WEEKDAY="${RESTORE_TEST_WEEKDAY:-7}"
SCRATCH_DB=talkinghub_restore_test

run_backup() {
  local name tmp
  name="/backups/talkinghub-$(date +%F_%H%M%S).sql.gz"
  tmp="${name}.partial"
  # --clean --if-exists lets restore.sh load the dump over an existing database.
  if pg_dump --clean --if-exists --no-owner | gzip > "$tmp" && gzip -t "$tmp"; then
    mv "$tmp" "$name"
    LATEST="$name"
    echo "$(date '+%F %T') backup written: $name ($(du -h "$name" | cut -f1))"
  else
    rm -f "$tmp"
    echo "$(date '+%F %T') BACKUP FAILED" >&2
    return 1
  fi
  find /backups -name 'talkinghub-*.sql.gz' -mtime +"$BACKUP_KEEP_DAYS" -print -delete
  if [ -d /app-logs ]; then
    find /app-logs -type f -name '*.log' -mtime +"$LOG_KEEP_DAYS" -print -delete
  fi
}

restore_test() {
  local PGOPTIONS="-c client_min_messages=warning"
  export PGOPTIONS
  local restored live
  psql -d postgres -qc "DROP DATABASE IF EXISTS ${SCRATCH_DB}" &&
    psql -d postgres -qc "CREATE DATABASE ${SCRATCH_DB}" &&
    gunzip -c "$1" | psql -d "$SCRATCH_DB" -q -v ON_ERROR_STOP=1 --single-transaction -o /dev/null &&
    restored=$(psql -d "$SCRATCH_DB" -Atc "SELECT count(*) FROM users") &&
    live=$(psql -Atc "SELECT count(*) FROM users")
  local ok=$?
  psql -d postgres -qc "DROP DATABASE IF EXISTS ${SCRATCH_DB}"
  # Users can sign up after the dump, so the live count may only be higher.
  if [ "$ok" -eq 0 ] && [ "${restored:-0}" -gt 0 ] && [ "$restored" -le "$live" ]; then
    echo "ok $(date +%s) $(basename "$1") users=${restored}" > /backups/.restore-test
    echo "$(date '+%F %T') restore test passed: $(basename "$1") has ${restored} users"
  else
    echo "fail $(date +%s) $(basename "$1")" > /backups/.restore-test
    echo "$(date '+%F %T') RESTORE TEST FAILED for $1" >&2
    return 1
  fi
}

case "${1:-}" in
  now)
    run_backup
    exit $?
    ;;
  restore-test)
    run_backup && restore_test "$LATEST"
    exit $?
    ;;
esac

echo "backup scheduler started: daily at ${BACKUP_HOUR}:00, keeping ${BACKUP_KEEP_DAYS} days"
while true; do
  now=$(date +%s)
  next=$(date -d "today ${BACKUP_HOUR}:00" +%s)
  if [ "$next" -le "$now" ]; then
    next=$(date -d "tomorrow ${BACKUP_HOUR}:00" +%s)
  fi
  sleep $((next - now))
  if run_backup && [ "$(date +%u)" = "$RESTORE_TEST_WEEKDAY" ]; then
    restore_test "$LATEST" || true
  fi
done
