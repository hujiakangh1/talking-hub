#!/usr/bin/env bash
# One-screen health report: containers, public HTTPS endpoint, latest backup, disk.
#
#   ./status.sh
set -uo pipefail
cd "$(dirname "$0")"

DOMAIN="${DOMAIN:-$(sed -n 's/^DOMAIN=//p' .env 2>/dev/null | tr -d '"'"'"'')}"
problems=0

echo "== Containers"
docker compose ps --format 'table {{.Service}}\t{{.State}}\t{{.Status}}'
for service in app postgres redis caddy backup; do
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
