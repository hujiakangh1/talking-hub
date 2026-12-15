#!/usr/bin/env bash
# Runs inside the "backup" service (postgres image, so pg_dump matches the server).
#
#   backup.sh          run forever: one dump every day at BACKUP_HOUR (container time)
#   backup.sh now      take one dump and exit (used by update.sh)
#   backup.sh prune-request-logs   delete request logs older than REQUEST_LOG_KEEP_DAYS now
#
# Each run writes /backups/talkinghub-<date>_<time>.sql.gz, then deletes dumps
# older than BACKUP_KEEP_DAYS and gateway log files older than LOG_KEEP_DAYS.
# On RESTORE_TEST_WEEKDAY (1 = Monday ... 7 = Sunday) the scheduled run also
# loads the new dump into a scratch database to prove it restores, and records
# the outcome in /backups/.restore-test for status.sh. With REQUEST_LOG_KEEP_DAYS
# above 0, the scheduled run then deletes request logs (usage records) older
# than that, after they are safely in the new dump.
# Connection settings come from the PG* environment variables.
set -uo pipefail
# Dumps hold every account and key: readable by root only.
umask 077

BACKUP_HOUR="${BACKUP_HOUR:-3}"
BACKUP_KEEP_DAYS="${BACKUP_KEEP_DAYS:-14}"
LOG_KEEP_DAYS="${LOG_KEEP_DAYS:-30}"
RESTORE_TEST_WEEKDAY="${RESTORE_TEST_WEEKDAY:-7}"
REQUEST_LOG_KEEP_DAYS="${REQUEST_LOG_KEEP_DAYS:-0}"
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

# Deletes request logs older than REQUEST_LOG_KEEP_DAYS, 5000 rows at a time
# so the gateway is never kept waiting on the table.
prune_request_logs() {
  [ "$REQUEST_LOG_KEEP_DAYS" -gt 0 ] || return 0
  local cutoff deleted total=0
  cutoff=$(( $(date +%s) - REQUEST_LOG_KEEP_DAYS * 86400 ))
  while true; do
    deleted=$(psql -Atc "WITH gone AS (DELETE FROM logs WHERE id IN
      (SELECT id FROM logs WHERE created_at < ${cutoff} LIMIT 5000) RETURNING 1) SELECT count(*) FROM gone") || {
      echo "$(date '+%F %T') REQUEST LOG PRUNING FAILED" >&2
      return 1
    }
    total=$((total + deleted))
    [ "$deleted" -lt 5000 ] && break
  done
  echo "$(date '+%F %T') deleted ${total} request logs older than ${REQUEST_LOG_KEEP_DAYS} days"
}

case "${1:-}" in
  prune-request-logs)
    prune_request_logs
    exit $?
    ;;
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
  if run_backup; then
    if [ "$(date +%u)" = "$RESTORE_TEST_WEEKDAY" ]; then
      restore_test "$LATEST" || true
    fi
    # Only after a good dump: the deleted logs are still in the backups.
    prune_request_logs || true
  fi
done
