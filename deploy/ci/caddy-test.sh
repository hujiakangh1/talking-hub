#!/usr/bin/env bash
# Runs the real Caddy container of docker-compose.yml over plain HTTP on port
# 8080 and checks the security headers and the password on /ops/, with the
# password set by ops-password.sh. Needs Docker.
#
#   deploy/ci/caddy-test.sh
set -euo pipefail

SOURCE=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
cp -r "$SOURCE" "$WORK/deploy"
cd "$WORK/deploy"
cleanup() {
  docker rm -f ci-caddy > /dev/null 2>&1 || true
  # Caddy wrote data/caddy as root inside its container: delete it the same way.
  docker run --rm -v "$WORK:/work" --entrypoint rm caddy:2.8 -rf /work/deploy/data > /dev/null 2>&1 || true
  # A leftover temporary directory must not fail checks that passed.
  rm -rf "${WORK:?}" 2> /dev/null || echo "warning: could not remove $WORK" >&2
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; docker logs ci-caddy 2>&1 | tail -n 20 >&2 || true; exit 1; }
# Plain HTTP on :8080 instead of a real domain with a certificate.
grep -v '^DOMAIN=' .env.example > .env
echo "DOMAIN=:8080" >> .env
mkdir -p data/ops
echo "ci-panel-marker" > data/ops/index.html
PASSWORD='ci-ops-password-123'

start_caddy() {
  docker rm -f ci-caddy > /dev/null 2>&1 || true
  docker compose run -d --no-deps --name ci-caddy --publish 8080:8080 caddy > /dev/null
  for _ in $(seq 30); do
    curl -s -o /dev/null http://localhost:8080/ops/ && return
    sleep 1
  done
  fail "caddy did not start"
}
status() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

echo "=== without a password set, /ops/ is locked"
start_caddy
[ "$(status http://localhost:8080/ops/)" = 401 ] || fail "/ops/ without credentials is not 401"
[ "$(status -u "ops:$PASSWORD" http://localhost:8080/ops/)" = 401 ] || fail "/ops/ opened before a password was set"
echo "ok"

echo "=== ops-password.sh sets the password"
docker rm -f ci-caddy > /dev/null
printf '%s\n%s\n' "$PASSWORD" "$PASSWORD" | ./ops-password.sh
grep -q "^OPS_PASSWORD_HASH='\$2" .env || fail "no quoted hash in .env"
start_caddy
[ "$(status http://localhost:8080/ops/)" = 401 ] || fail "/ops/ without credentials is not 401"
[ "$(status -u ops:wrong-password http://localhost:8080/ops/)" = 401 ] || fail "wrong password accepted"
curl -fsS -u "ops:$PASSWORD" http://localhost:8080/ops/ | grep -q ci-panel-marker || fail "panel not served with the password"
[ "$(status http://localhost:8080/ops)" = 302 ] || fail "/ops does not redirect to /ops/"
echo "ok"

echo "=== security headers"
headers=$(curl -s -D - -o /dev/null -u "ops:$PASSWORD" http://localhost:8080/ops/)
for header in "Strict-Transport-Security: max-age=31536000" "X-Frame-Options: SAMEORIGIN" \
  "X-Content-Type-Options: nosniff" "Referrer-Policy: strict-origin-when-cross-origin" "Cache-Control: no-store"; do
  grep -qi "^${header}" <<< "$headers" || fail "missing header: $header"
done
if grep -qi '^Server:' <<< "$headers"; then fail "Server header not removed"; fi
echo "ok"

echo
echo "All Caddy checks passed."
