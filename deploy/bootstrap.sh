#!/usr/bin/env bash
# One-time initialisation of a fresh Talking Hub instance:
# creates the root admin (if the instance is not set up yet) and applies
# the launch settings: site name, server address and the 20% markup.
#
# Usage:
#   BASE_URL=https://api.example.com ADMIN_USER=admin ./bootstrap.sh
# The admin password is read from ADMIN_PASSWORD, or prompted for.
# Safe to run again: every setting is simply written again.
set -euo pipefail

BASE_URL="${BASE_URL:?set BASE_URL, e.g. https://api.example.com}"
ADMIN_USER="${ADMIN_USER:-admin}"
MARKUP_RATIO="${MARKUP_RATIO:-1.2}"
SITE_NAME="${SITE_NAME:-Talking Hub}"

if [ -z "${ADMIN_PASSWORD:-}" ]; then
  read -r -s -p "Admin password for ${ADMIN_USER}: " ADMIN_PASSWORD
  echo
fi

json_field() { python3 -c "import sys,json; d=json.load(sys.stdin); print($1)"; }

setup_done=$(curl -fsS "${BASE_URL}/api/setup" | json_field 'str(d["data"]["status"]).lower()')
if [ "$setup_done" != "true" ]; then
  echo "Creating root admin ${ADMIN_USER} ..."
  body=$(ADMIN_USER="$ADMIN_USER" ADMIN_PASSWORD="$ADMIN_PASSWORD" python3 -c '
import json, os
pw = os.environ["ADMIN_PASSWORD"]
print(json.dumps({"username": os.environ["ADMIN_USER"], "password": pw, "confirmPassword": pw,
                  "SelfUseModeEnabled": False, "DemoSiteEnabled": False}))')
  curl -fsS -X POST "${BASE_URL}/api/setup" -H 'Content-Type: application/json' -d "$body" \
    | json_field 'd["message"]'
fi

login_body=$(ADMIN_USER="$ADMIN_USER" ADMIN_PASSWORD="$ADMIN_PASSWORD" python3 -c '
import json, os
print(json.dumps({"username": os.environ["ADMIN_USER"], "password": os.environ["ADMIN_PASSWORD"]}))')
login=$(curl -fsS -X POST "${BASE_URL}/api/user/login" -H 'Content-Type: application/json' -d "$login_body")
token=$(echo "$login" | json_field 'd["data"]["access_token"] if d.get("success") else ""')
user_id=$(echo "$login" | json_field 'd["data"]["id"] if d.get("success") and "id" in d["data"] else 1')
if [ -z "$token" ]; then
  echo "Login failed: $(echo "$login" | json_field 'd.get("message")')" >&2
  exit 1
fi

set_option() {
  local key="$1" value="$2" body result
  body=$(KEY="$key" VALUE="$value" python3 -c '
import json, os
print(json.dumps({"key": os.environ["KEY"], "value": os.environ["VALUE"]}))')
  result=$(curl -fsS -X PUT "${BASE_URL}/api/option/" \
    -H "Authorization: Bearer ${token}" -H "New-Api-User: ${user_id}" \
    -H 'Content-Type: application/json' -d "$body")
  if [ "$(echo "$result" | json_field 'str(d.get("success")).lower()')" != "true" ]; then
    echo "Failed to set ${key}: $(echo "$result" | json_field 'd.get("message")')" >&2
    exit 1
  fi
  echo "set ${key}"
}

set_option SystemName "$SITE_NAME"
set_option ServerAddress "$BASE_URL"
# Every group pays the official price x MARKUP_RATIO.
set_option GroupRatio "{\"default\": ${MARKUP_RATIO}, \"vip\": ${MARKUP_RATIO}, \"svip\": ${MARKUP_RATIO}}"

echo "Done. Next: add channels and payment settings in the admin console."
