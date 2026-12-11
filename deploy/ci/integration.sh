#!/usr/bin/env bash
# End-to-end check of the deployment scripts against a real gateway, PostgreSQL
# and Redis, with a fake SMTP server (aiosmtpd) and a fake S3 server (moto).
# Docker is not used: docker compose calls are replaced by a shim that runs
# psql directly, so status.sh, update.sh and restore.sh are not covered here.
#
#   NEWAPI_BIN=/path/to/new-api deploy/ci/integration.sh
#
# Needs: PostgreSQL on localhost:5432 with user talkinghub / password
# talkinghub and database talkinghub, Redis on localhost:6379 without a
# password, writable /backups and /app-logs, and on PATH: psql, pg_dump,
# rclone, python3 with aiosmtpd and moto[server].
set -euo pipefail

: "${NEWAPI_BIN:?set NEWAPI_BIN to the gateway binary}"
SOURCE=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
cp -r "$SOURCE" "$WORK/deploy"
cd "$WORK/deploy"
rm -f .env .monitor-state
mkdir -p "$WORK/mail" "$WORK/shim" "$WORK/run" /backups /app-logs

export PGHOST=localhost PGUSER=talkinghub PGPASSWORD=talkinghub PGDATABASE=talkinghub
PORT=3300
BASE_URL="http://localhost:${PORT}"
ADMIN_PASSWORD='Ci-Admin-Pass-123'
PIDS=()
trap 'kill "${PIDS[@]}" 2>/dev/null || true; rm -rf "${WORK:?}"' EXIT

step() { echo; echo "=== $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }
expect_sql() {
  local got
  got=$(psql -Atc "$1")
  [ "$got" = "$2" ] || fail "$1 returned '$got', expected '$2'"
  echo "ok: $1 = $2"
}
expect_output() {
  grep -qF -- "$2" <<< "$1" || { echo "$1"; fail "output lacks: $2"; }
  echo "ok: output has: $2"
}

step "Start fake SMTP, fake S3 and the gateway"
cat > "$WORK/smtpsink.py" <<'EOF'
import sys, time
from aiosmtpd.controller import Controller
class Sink:
    async def handle_DATA(self, server, session, envelope):
        with open(f"{sys.argv[1]}/{time.time_ns()}.eml", "wb") as f:
            f.write(envelope.content)
        return "250 OK"
Controller(Sink(), hostname="127.0.0.1", port=2525).start()
while True:
    time.sleep(3600)
EOF
python3 "$WORK/smtpsink.py" "$WORK/mail" & PIDS+=($!)
moto_server -p 5055 > "$WORK/moto.log" 2>&1 & PIDS+=($!)
(cd "$WORK/run" && SQL_DSN="postgresql://talkinghub:talkinghub@localhost:5432/talkinghub" \
  REDIS_CONN_STRING="redis://localhost:6379" SESSION_SECRET=ci-session-secret-0123456789 PORT=$PORT \
  exec "$NEWAPI_BIN" --log-dir "$WORK/run/logs" > "$WORK/gateway.log" 2>&1) & PIDS+=($!)
for _ in $(seq 1 60); do
  curl -fs "$BASE_URL/api/status" > /dev/null && break
  sleep 1
done
curl -fs "$BASE_URL/api/status" > /dev/null || { tail -50 "$WORK/gateway.log"; fail "gateway did not start"; }

# docker compose exec -T postgres psql ARGS  ->  psql ARGS (for report.py)
cat > "$WORK/shim/docker" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ] && [ "$1" != "psql" ]; do shift; done
[ $# -gt 0 ] || { echo "docker shim: only 'docker compose exec ... psql' is supported" >&2; exit 1; }
shift
exec psql "$@"
EOF
chmod +x "$WORK/shim/docker"

export SMTP_SERVER=127.0.0.1 SMTP_PORT=2525 SMTP_FROM=noreply@ci.test ALERT_EMAIL=ops@ci.test
for f in content/*.example; do cp "$f" "${f%.example}"; done
sed -i 's/{{REQUEST_CONTENT_RETENTION}}/We do not store request bodies./' content/privacy-policy.md content/privacy-policy.en.md
export VIP_MARKUP_RATIO=1.1 SVIP_MARKUP_RATIO=1.05

step "bootstrap.py: first run with a password"
out=$(BASE_URL=$BASE_URL ADMIN_PASSWORD=$ADMIN_PASSWORD DOMAIN=api.ci.test \
  ANTHROPIC_API_KEY=sk-ant-ci ANTHROPIC_MODELS=claude-sonnet-4-5-20250929,ci-unpriced-model \
  NEW_USER_CREDIT_USD=1 TOPUP_AMOUNTS=5,10,20 \
  STRIPE_API_SECRET=sk_test_ci STRIPE_WEBHOOK_SECRET=whsec_ci STRIPE_PRICE_ID=price_ci \
  EMAIL_VERIFICATION=true RATE_LIMIT_PER_MINUTE=60 VIP_RATE_LIMIT_PER_MINUTE=120 SVIP_RATE_LIMIT_PER_MINUTE=0 \
  CONTENT_LANGUAGES=en,zh \
  COMPANY_NAME="CI Pte. Ltd." CONTACT_EMAIL=support@ci.test \
  python3 bootstrap.py 2>&1) || { echo "$out"; fail "bootstrap.py failed"; }
echo "$out"
expect_output "$out" "Creating root admin admin"
expect_output "$out" "channel Anthropic created with 2 models"
expect_output "$out" "Payments stay hidden until an admin confirms the compliance terms"
expect_output "$out" "channel notices for the admin go to ops@ci.test"
expect_output "$out" "listed models have no price and will refuse requests: ci-unpriced-model"
expect_output "$out" "The admin account signs in with a password alone"
expect_sql "SELECT value FROM options WHERE key = 'GroupRatio'" '{"default": 1.2, "vip": 1.1, "svip": 1.05}'
expect_sql "SELECT value FROM options WHERE key = 'UserUsableGroups'" '{"default": "Default group"}'
expect_sql "SELECT value FROM options WHERE key = 'ModelRequestRateLimitGroup'" '{"vip": [120, 120], "svip": [0, 1000000]}'
expect_sql "SELECT value LIKE '# About Talking Hub%---%# 关于 Talking Hub%' FROM options WHERE key = 'About'" "t"
expect_sql "SELECT value LIKE '%Privacy Policy%隐私政策%' FROM options WHERE key = 'legal.privacy_policy'" "t"
expect_sql "SELECT value FROM options WHERE key = 'QuotaForNewUser'" "500000"
expect_sql "SELECT value FROM options WHERE key = 'EmailVerificationEnabled'" "true"
expect_sql "SELECT value FROM options WHERE key = 'ModelRequestRateLimitCount'" "60"
expect_sql "SELECT value FROM options WHERE key = 'StripePriceId'" "price_ci"
expect_sql "SELECT \"group\" FROM channels WHERE name = 'Anthropic'" "default,vip,svip"
expect_sql "SELECT value LIKE '%CI Pte. Ltd.%' FROM options WHERE key = 'About'" "t"
expect_sql "SELECT value LIKE '%<!--%' FROM options WHERE key = 'legal.privacy_policy'" "f"
expect_sql "SELECT setting::json->>'notification_email' FROM users WHERE id = 1" "ops@ci.test"

step "bootstrap.py: second run leaves the channel alone"
out=$(BASE_URL=$BASE_URL ADMIN_PASSWORD=$ADMIN_PASSWORD ANTHROPIC_API_KEY=sk-ant-other python3 bootstrap.py 2>&1)
expect_output "$out" "channel Anthropic already exists, left unchanged"
expect_sql "SELECT count(*) || ':' || max(key) FROM channels" "1:sk-ant-ci"

step "bootstrap.py: wrong Stripe key is refused"
if out=$(BASE_URL=$BASE_URL ADMIN_PASSWORD=$ADMIN_PASSWORD STRIPE_API_SECRET=whsec_swapped \
  STRIPE_WEBHOOK_SECRET=sk_test_x STRIPE_PRICE_ID=price_x python3 bootstrap.py 2>&1); then
  fail "bootstrap.py accepted swapped Stripe keys"
fi
expect_output "$out" "STRIPE_API_SECRET must be a Stripe secret key"

step "Gateway sends the registration email through the configured SMTP"
curl -fs "$BASE_URL/api/verification?email=newuser@ci.test" > /dev/null
sleep 2
grep -lq "newuser@ci.test" "$WORK"/mail/*.eml || fail "no verification email"
echo "ok: verification email delivered"

step "backup.sh: dump, pruning and restore test"
touch -d '40 days ago' /app-logs/ci-old.log
bash backup.sh restore-test
expect_output "$(cat /backups/.restore-test)" "ok "
[ ! -e /app-logs/ci-old.log ] || fail "old log file was not pruned"
dump=$(ls -1t /backups/talkinghub-*.sql.gz | head -n 1)
echo 'not sql;' | gzip > "$WORK/bad.sql.gz"
if bash -c "source <(sed -n '/^restore_test() {/,/^}/p' backup.sh); SCRATCH_DB=talkinghub_restore_test; restore_test $WORK/bad.sql.gz"; then
  fail "restore test passed on a broken dump"
fi
expect_output "$(cat /backups/.restore-test)" "fail "
expect_sql "SELECT count(*) FROM pg_database WHERE datname = 'talkinghub_restore_test'" "0"

step "offsite.sh: encrypted copy, list and get"
export OFFSITE_S3_ENDPOINT=http://127.0.0.1:5055 OFFSITE_S3_REGION=us-east-1 \
  OFFSITE_S3_ACCESS_KEY_ID=ci OFFSITE_S3_SECRET_ACCESS_KEY=ci \
  OFFSITE_BUCKET=ci-backups/db OFFSITE_ENCRYPTION_PASSWORD=ci-encryption-password
RCLONE_CONFIG_S3_TYPE=s3 RCLONE_CONFIG_S3_PROVIDER=Other RCLONE_CONFIG_S3_ENDPOINT=$OFFSITE_S3_ENDPOINT \
  RCLONE_CONFIG_S3_ACCESS_KEY_ID=ci RCLONE_CONFIG_S3_SECRET_ACCESS_KEY=ci RCLONE_CONFIG_S3_REGION=us-east-1 \
  rclone mkdir s3:ci-backups
sh offsite.sh now
expect_output "$(cat /backups/.offsite-status)" "ok "
raw=$(RCLONE_CONFIG_S3_TYPE=s3 RCLONE_CONFIG_S3_PROVIDER=Other RCLONE_CONFIG_S3_ENDPOINT=$OFFSITE_S3_ENDPOINT \
  RCLONE_CONFIG_S3_ACCESS_KEY_ID=ci RCLONE_CONFIG_S3_SECRET_ACCESS_KEY=ci RCLONE_CONFIG_S3_REGION=us-east-1 \
  rclone lsf -R s3:ci-backups)
if grep -q talkinghub- <<< "$raw"; then fail "file names reached the bucket unencrypted"; fi
expect_output "$(sh offsite.sh list)" "$(basename "$dump")"
before=$(sha256sum "$dump" | cut -d' ' -f1)
rm "$dump"
sh offsite.sh get "$(basename "$dump")"
[ "$(sha256sum "$dump" | cut -d' ' -f1)" = "$before" ] || fail "downloaded dump differs"
echo "ok: downloaded dump matches"

step "report.py: figures for a seeded day"
day_start=$(TZ=Asia/Singapore date -d '2026-01-15 00:00' +%s)
noon=$((day_start + 43200))
psql -q <<SQL
INSERT INTO users (username, password, display_name, role, status, quota, "group", aff_code, created_at)
  VALUES ('ci_report', 'x', 'ci', 1, 1, 1000000, 'default', 'cirpt', $noon);
INSERT INTO top_ups (user_id, amount, money, trade_no, payment_method, create_time, complete_time, status) VALUES
  (1, 10, 10, 'ci-1', 'stripe', $noon, $noon, 'success'),
  (1, 5, 5, 'ci-2', 'stripe', $noon, $noon, 'pending'),
  (1, 20, 20, 'ci-3', 'stripe', $((day_start + 86400)), $((day_start + 86400)), 'success');
INSERT INTO logs (user_id, created_at, type, content, model_name, quota, prompt_tokens, completion_tokens) VALUES
  (1, $noon, 2, '', 'model-a', 750000, 130000, 35000),
  (1, $noon, 2, '', 'model-b', 300000, 50000, 8000),
  (1, $noon, 6, 'refund', 'model-b', 50000, 0, 0),
  (1, $((day_start + 86400)), 2, '', 'model-a', 999999, 1, 1);
UPDATE logs SET "group" = 'vip' WHERE model_name = 'model-a';
SQL
out=$(PATH="$WORK/shim:$PATH" VIP_TOPUP_USD=30 SVIP_TOPUP_USD=1000 python3 report.py --print 2026-01-15)
echo "$out"
expect_output "$out" "Top-ups            1 orders from 1 users, 10.00 paid"
expect_output "$out" "Credit consumed    \$2.00"
# vip: 1.50 / 1.1 + default: (0.60 - 0.10 refund) / 1.2
expect_output "$out" "Upstream cost      \$1.78"
expect_output "$out" "vip              1.1        1.50        1.36"
expect_output "$out" "admin (id 1, default): 30.00 paid -> vip"

step "report.py: cost alerts and the ops panel"
now=$(date +%s)
psql -q <<SQL
UPDATE channels SET balance = 3.5, balance_updated_time = $now WHERE name = 'Anthropic';
INSERT INTO logs (user_id, created_at, type, content, model_name, quota, prompt_tokens, completion_tokens, channel_id) VALUES
  ((SELECT id FROM users WHERE username = 'ci_report'), $((now - 3600)), 2, '', 'model-a', 30000000, 1, 1,
   (SELECT id FROM channels WHERE name = 'Anthropic')),
  (1, $((now - 3 * 86400)), 2, '', 'model-a', 500000, 1, 1, (SELECT id FROM channels WHERE name = 'Anthropic'));
SQL
out=$(PATH="$WORK/shim:$PATH" python3 -c "import report; print('\n'.join(report.cost_problems()))")
echo "$out"
expect_output "$out" "!! upstream balance of Anthropic: \$3.50, about 0.5 days at last week's usage (below \$10)"
expect_output "$out" "!! credit consumed in the last 24h: \$60.00 (average day before: \$0.14), over 3x the usual"
expect_output "$out" "!! user ci_report"
PATH="$WORK/shim:$PATH" python3 -c "
import report
report.write_panel('== Containers\napp running', '\n'.join(report.cost_problems()))"
panel=$(cat data/ops/index.html)
expect_output "$panel" '<span class="bad">!! upstream balance of Anthropic'
expect_output "$panel" "So far today,"
expect_output "$panel" "3 problem(s)"

step "monitor.py and report.py send mail"
python3 monitor.py --test
PATH="$WORK/shim:$PATH" python3 report.py 2026-01-15
grep -lq "Test alert" "$WORK"/mail/*.eml || fail "no test alert email"
grep -lq "Daily report 2026-01-15" "$WORK"/mail/*.eml || fail "no daily report email"
echo "ok: alert and report emails delivered"

echo
echo "All deployment checks passed."
