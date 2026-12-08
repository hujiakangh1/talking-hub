#!/usr/bin/env bash
# Tests the checks in status.sh without Docker or a server: docker, curl, ufw,
# sshd, fail2ban-client and apt-config are replaced by stand-ins whose answers
# each case sets through FAKE_* variables.
#
#   deploy/ci/status-test.sh
set -euo pipefail

DEPLOY="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
cp "$DEPLOY/status.sh" "$WORK/"
mkdir -p "$WORK/bin" "$WORK/backups"
echo "DOMAIN=example.test" > "$WORK/.env"

fake() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$WORK/bin/$1"; chmod +x "$WORK/bin/$1"; }
fake docker 'case "$*" in
  *.Ports*) printf "%b\n" "$FAKE_PORTS" ;;
  *.State*) echo "running healthy" ;;
  *) echo "SERVICE STATE STATUS" ;;
esac'
fake curl 'echo "{\"success\": true}"'
fake ufw 'echo "Status: $FAKE_UFW"'
fake sshd 'echo "passwordauthentication $FAKE_SSH_PASSWORDS"'
fake fail2ban-client '[ "$FAKE_FAIL2BAN" = on ] && printf "|  |- Currently banned:\t2\n"'
fake apt-config 'echo "APT::Periodic::Unattended-Upgrade \"$FAKE_AUTO_UPDATES\";"'

failures=0
# run_case NAME EXPECTED_EXIT [TEXT the output must contain]
run_case() {
  local out code=0
  out=$(PATH="$WORK/bin:$PATH" DISK_ALERT_PERCENT=101 COMPOSE_PROFILES='' "$WORK/status.sh" 2>&1) || code=$?
  if [ "$code" != "$2" ] || { [ -n "${3:-}" ] && ! grep -qF -- "$3" <<< "$out"; }; then
    echo "FAIL: $1 (exit $code, expected $2${3:+, output containing \"$3\"})"
    echo "$out" | sed 's/^/    /'
    failures=1
  else
    echo "ok: $1"
  fi
}

# A hardened server.
reset() {
  export FAKE_PORTS='caddy 0.0.0.0:80->80/tcp, 0.0.0.0:443->443/tcp\npostgres 5432/tcp\nredis 6379/tcp'
  export FAKE_UFW=active FAKE_SSH_PASSWORDS=no FAKE_FAIL2BAN=on FAKE_AUTO_UPDATES=1
  chmod 600 "$WORK/.env"
  rm -f "$WORK/backups/"*
  (umask 077 && echo dump | gzip > "$WORK/backups/talkinghub-2026-12-08_030000.sql.gz")
}

reset
run_case "hardened server is healthy" 0 "security updates: automatic"

reset; chmod 644 "$WORK/.env"
run_case ".env readable by others" 1 "!! .env can be read by other users"

reset; chmod 644 "$WORK/backups/"*.sql.gz
run_case "dump readable by others" 1 "!! some dumps in backups/ can be read"

reset; FAKE_PORTS='caddy 0.0.0.0:443->443/tcp\npostgres 0.0.0.0:5432->5432/tcp'
run_case "database published" 1 "!! published to the internet besides caddy: postgres"

reset; FAKE_AUTO_UPDATES=0
run_case "no automatic updates" 1 "!! security updates are not installed automatically"

if [ "$(id -u)" = 0 ]; then
  reset; FAKE_UFW=inactive
  run_case "firewall off" 1 "!! the firewall (ufw) is not active"
  reset; FAKE_SSH_PASSWORDS=yes
  run_case "SSH passwords on" 1 "!! SSH accepts passwords"
  reset; FAKE_FAIL2BAN=off
  run_case "fail2ban off" 1 "!! fail2ban is not guarding SSH"
else
  reset
  run_case "root-only checks skipped" 0 "not checked (run as root)"
fi

exit "$failures"
