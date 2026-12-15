#!/usr/bin/env bash
# One-screen health report: containers, public HTTPS endpoint, backups
# (latest dump, weekly restore test, off-site copy), disk, security.
#
#   sudo ./status.sh
#
# The firewall, SSH and fail2ban checks need root; without it they are skipped.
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
echo "== Database"
# For capacity planning only: the request logs grow with traffic (see REQUEST_LOG_KEEP_DAYS).
docker compose exec -T postgres psql -U talkinghub -d talkinghub -Atc "SELECT
  'database ' || pg_size_pretty(pg_database_size(current_database()))
  || ', request logs ' || pg_size_pretty(pg_total_relation_size('logs'))
  || ' (about ' || (SELECT greatest(reltuples, 0)::bigint FROM pg_class WHERE relname = 'logs') || ' rows)'" 2>/dev/null ||
  echo "(the database is not answering)"

echo
echo "== Disk"
df -h . | tail -n 1
du -sh data/* backups 2>/dev/null
used=$(df --output=pcent . | tail -n 1 | tr -dc '0-9')
if [ "$used" -ge "${DISK_ALERT_PERCENT:-85}" ]; then
  echo "!! the disk is ${used}% full"
  problems=1
fi

echo
echo "== Security"
env_mode=$(stat -c %a .env 2>/dev/null)
if [ -z "$env_mode" ]; then
  echo "!! .env is missing"
  problems=1
elif [ "${env_mode: -2}" != "00" ]; then
  echo "!! .env can be read by other users (mode ${env_mode}): chmod 600 .env"
  problems=1
else
  echo ".env: owner only (${env_mode})"
fi
if [ -n "$(find backups -maxdepth 1 -name 'talkinghub-*.sql.gz' -perm /044 2>/dev/null | head -n 1)" ]; then
  echo "!! some dumps in backups/ can be read by other users: sudo ./harden.sh"
  problems=1
fi
# Docker publishes ports past the firewall: only caddy may have any.
published=$(docker compose ps --format '{{.Service}} {{.Ports}}' 2>/dev/null | grep -- '->' | grep -v '^caddy ')
if [ -n "$published" ]; then
  echo "!! published to the internet besides caddy: ${published}"
  problems=1
fi

if [ "$(id -u)" != 0 ]; then
  echo "firewall, SSH and fail2ban: not checked (run as root)"
else
  if ufw status 2>/dev/null | grep -q '^Status: active'; then
    echo "firewall: active"
  else
    echo "!! the firewall (ufw) is not active: sudo ./harden.sh"
    problems=1
  fi
  if [ "$(sshd -T 2>/dev/null | awk '$1 == "passwordauthentication" {print $2}')" = "no" ]; then
    echo "SSH: keys only"
  else
    echo "!! SSH accepts passwords: sudo ./harden.sh"
    problems=1
  fi
  banned=$(fail2ban-client status sshd 2>/dev/null | grep -i 'currently banned' | grep -o '[0-9]*$')
  if [ -n "$banned" ]; then
    echo "fail2ban: ${banned} address(es) banned"
  else
    echo "!! fail2ban is not guarding SSH: sudo ./harden.sh"
    problems=1
  fi
fi
if command -v apt-config > /dev/null; then
  if apt-config dump APT::Periodic::Unattended-Upgrade 2>/dev/null | grep -q '"1"'; then
    echo "security updates: automatic"
  else
    echo "!! security updates are not installed automatically: sudo ./harden.sh"
    problems=1
  fi
fi
if [ -f /var/run/reboot-required ]; then
  pending_days=$(( ($(date +%s) - $(stat -c %Y /var/run/reboot-required)) / 86400 ))
  echo "a reboot is pending for ${pending_days} day(s) to finish installing updates"
  if [ "$pending_days" -gt 7 ]; then
    echo "!! reboot the server: sudo reboot (the stack starts again by itself)"
    problems=1
  fi
fi

exit "$problems"
