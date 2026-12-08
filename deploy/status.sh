#!/usr/bin/env bash
# One-screen health report: containers, public HTTPS endpoint, backups
# (latest dump, weekly restore test, off-site copy), disk.
#
#   ./status.sh
set -uo pipefail
cd "$(dirname "$0")" || exit 1

DOMAIN="${DOMAIN:-$(sed -n 's/^DOMAIN=//p' .env 2>/dev/null | tr -d '"'"'"'')}"
COMPOSE_PROFILES="${COMPOSE_PROFILES:-$(sed -n 's/^COMPOSE_PROFILES=//p' .env 2>/dev/null)}"
problems=0
services="app postgres redis caddy backup"
offsite=0
case ",${COMPOSE_PROFILES}," in *,offsite,*) offsite=1; services="$services offsite" ;; esac

# Reads a status file written by backup.sh or offsite.sh: "ok|fail <epoch> ...".
# Prints a problem when it failed or is older than $2 hours.
check_marker() {
  local file="$1" max_hours="$2" label="$3" result when rest age
  read -r result when rest < "$file"
  age=$(( ($(date +%s) - when) / 3600 ))
  echo "${label}: ${result} ${age}h ago ${rest}"
  if [ "$result" != "ok" ]; then
    echo "!! ${label} failed"
    problems=1
  elif [ "$age" -gt "$max_hours" ]; then
    echo "!! ${label} has not succeeded for ${age}h"
    problems=1
  fi
}

echo "== Containers"
docker compose ps --format 'table {{.Service}}\t{{.State}}\t{{.Status}}'
for service in $services; do
  state=$(docker compose ps --format '{{.State}} {{.Health}}' "$service" 2>/dev/null)
  case "$state" in
    "running healthy" | "running ") ;;
    *) echo "!! ${service}: ${state:-not running}"; problems=1 ;;
  esac
done

echo
echo "== Public endpoint"
if [ -n "$DOMAIN" ] && curl -fsS --max-time 10 "https://${DOMAIN}/api/status" | grep -q '"success":\s*true'; then
  echo "https://${DOMAIN}/api/status OK"
else
  echo "!! https://${DOMAIN}/api/status is not answering"
  problems=1
fi

echo
echo "== Latest backup"
latest=$(ls -1t backups/talkinghub-*.sql.gz 2>/dev/null | head -n 1)
if [ -z "$latest" ]; then
  echo "!! no backup yet"
  problems=1
else
  age_hours=$(( ($(date +%s) - $(stat -c %Y "$latest")) / 3600 ))
  echo "${latest} ($(du -h "$latest" | cut -f1), ${age_hours}h ago)"
  if [ "$age_hours" -gt 26 ]; then
    echo "!! the latest backup is older than a day"
    problems=1
  fi
fi

if [ -f backups/.restore-test ]; then
  check_marker backups/.restore-test $((8 * 24)) "restore test"
else
  echo "restore test: not run yet (weekly, or: docker compose run --rm backup restore-test)"
fi
if [ "$offsite" = 1 ]; then
  if [ -f backups/.offsite-status ]; then
    check_marker backups/.offsite-status 26 "off-site copy"
  else
    echo "!! off-site copy has not run yet"
    problems=1
  fi
fi

echo
echo "== Disk"
df -h . | tail -n 1
du -sh data/* backups 2>/dev/null
used=$(df --output=pcent . | tail -n 1 | tr -dc '0-9')
if [ "$used" -ge "${DISK_ALERT_PERCENT:-85}" ]; then
  echo "!! the disk is ${used}% full"
  problems=1
fi

exit "$problems"
