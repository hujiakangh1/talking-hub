#!/usr/bin/env bash
# Updates a running Talking Hub to the latest code on the current branch:
# pulls, backs up the database, rebuilds, and waits for the gateway to be healthy.
#
#   ./update.sh
set -euo pipefail
cd "$(dirname "$0")"

git pull --ff-only

echo "Backing up the database before the update ..."
docker compose run --rm -T backup now

docker compose up -d --build --remove-orphans

echo "Waiting for the gateway to become healthy ..."
app=$(docker compose ps -q app)
for _ in $(seq 1 60); do
  status=$(docker inspect --format '{{.State.Health.Status}}' "$app" 2>/dev/null || echo unknown)
  if [ "$status" = "healthy" ]; then
    docker image prune -f > /dev/null
    echo "Update complete."
    exit 0
  fi
  sleep 5
done

echo "The gateway is not healthy after 5 minutes (status: ${status}). Recent logs:" >&2
docker compose logs --tail 50 app >&2
exit 1
