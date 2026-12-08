#!/bin/sh
# Runs inside the "offsite" service (rclone image). Copies the dumps that
# backup.sh writes to S3-compatible storage (Cloudflare R2, AWS S3, Backblaze
# B2, ...), encrypted with rclone crypt before they leave the server.
#
#   offsite.sh            run forever: copy every hour
#   offsite.sh now        copy once and exit
#   offsite.sh list       list the dumps in the bucket
#   offsite.sh get FILE   download and decrypt FILE into ./backups (then use restore.sh)
#
# Each copy also verifies the uploaded files against the local ones, deletes
# remote dumps older than OFFSITE_KEEP_DAYS, and records the outcome in
# /backups/.offsite-status for status.sh.
set -u
# Downloaded dumps: readable by root only, like the ones backup.sh writes.
umask 077

for name in OFFSITE_S3_ENDPOINT OFFSITE_S3_ACCESS_KEY_ID OFFSITE_S3_SECRET_ACCESS_KEY OFFSITE_BUCKET OFFSITE_ENCRYPTION_PASSWORD; do
  eval "value=\${$name:-}"
  if [ -z "$value" ]; then
    echo "offsite: $name is not set in .env" >&2
    exit 1
  fi
done

export RCLONE_CONFIG_S3_TYPE=s3
export RCLONE_CONFIG_S3_PROVIDER="${OFFSITE_S3_PROVIDER:-Other}"
export RCLONE_CONFIG_S3_ENDPOINT="$OFFSITE_S3_ENDPOINT"
export RCLONE_CONFIG_S3_REGION="${OFFSITE_S3_REGION:-auto}"
export RCLONE_CONFIG_S3_ACCESS_KEY_ID="$OFFSITE_S3_ACCESS_KEY_ID"
export RCLONE_CONFIG_S3_SECRET_ACCESS_KEY="$OFFSITE_S3_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_S3_NO_CHECK_BUCKET=true
# File contents and names are encrypted; the bucket only ever sees ciphertext.
export RCLONE_CONFIG_OFFSITE_TYPE=crypt
export RCLONE_CONFIG_OFFSITE_REMOTE="s3:${OFFSITE_BUCKET}"
RCLONE_CONFIG_OFFSITE_PASSWORD="$(rclone obscure "$OFFSITE_ENCRYPTION_PASSWORD")"
export RCLONE_CONFIG_OFFSITE_PASSWORD

KEEP_DAYS="${OFFSITE_KEEP_DAYS:-90}"
DUMPS="talkinghub-*.sql.gz"

run_copy() {
  # Only dumps younger than KEEP_DAYS, so a long local retention cannot
  # upload files that the delete below removes again.
  if rclone copy /backups offsite: --include "$DUMPS" --max-age "${KEEP_DAYS}d" \
    && rclone cryptcheck /backups offsite: --include "$DUMPS" --max-age "${KEEP_DAYS}d" --one-way \
    && rclone delete offsite: --include "$DUMPS" --min-age "${KEEP_DAYS}d"; then
    echo "ok $(date +%s)" > /backups/.offsite-status
    echo "$(date '+%F %T') offsite copy ok"
  else
    echo "fail $(date +%s)" > /backups/.offsite-status
    echo "$(date '+%F %T') OFFSITE COPY FAILED" >&2
    return 1
  fi
}

case "${1:-}" in
  now) run_copy ;;
  list) rclone lsl offsite: --include "$DUMPS" ;;
  get) rclone copy "offsite:${2:?usage: offsite.sh get talkinghub-<date>.sql.gz}" /backups && echo "downloaded to backups/$2" ;;
  "")
    echo "offsite copy started: every hour to ${OFFSITE_BUCKET}, keeping ${KEEP_DAYS} days"
    while true; do
      run_copy
      sleep 3600
    done
    ;;
  *) echo "usage: offsite.sh [now | list | get FILE]" >&2; exit 2 ;;
esac
