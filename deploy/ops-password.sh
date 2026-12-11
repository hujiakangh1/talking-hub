#!/usr/bin/env bash
# Sets the password of the ops panel at https://<DOMAIN>/ops/ (user: OPS_USER, default "ops").
#
#   ./ops-password.sh
#
# Asks for the password twice, stores only its bcrypt hash in .env as
# OPS_PASSWORD_HASH, and restarts Caddy so the new password works at once.
set -euo pipefail
cd "$(dirname "$0")"

read -rs -p "New ops panel password: " password; echo
read -rs -p "Same password again: " again; echo
if [ "$password" != "$again" ]; then
  echo "The two passwords differ; nothing changed." >&2
  exit 1
fi
if [ "${#password}" -lt 12 ]; then
  echo "Use at least 12 characters; nothing changed." >&2
  exit 1
fi

# Caddy's own hasher, reading the password from stdin (not the command line).
hash=$(printf '%s\n' "$password" | docker compose run --rm --no-deps -T caddy caddy hash-password 2>/dev/null | tail -n 1)
case "$hash" in
  '$2'*) ;;
  *) echo "caddy hash-password failed; nothing changed." >&2; exit 1 ;;
esac

# Single quotes stop docker compose from reading the $ signs in the hash as variables.
touch .env
if grep -q '^OPS_PASSWORD_HASH=' .env; then
  sed -i "s|^OPS_PASSWORD_HASH=.*|OPS_PASSWORD_HASH='${hash}'|" .env
else
  echo "OPS_PASSWORD_HASH='${hash}'" >> .env
fi
echo "Saved the password hash in .env."

if [ -n "$(docker compose ps -q caddy 2>/dev/null)" ]; then
  docker compose up -d --no-deps --force-recreate caddy
  echo "Caddy restarted: https://$(sed -n 's/^DOMAIN=//p' .env)/ops/"
else
  echo "Caddy is not running; the password applies when the stack starts."
fi
