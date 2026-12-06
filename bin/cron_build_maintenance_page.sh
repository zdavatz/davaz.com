#!/usr/bin/env bash
# Daily cron wrapper for bin/build_maintenance_page.rb.
#
# Install with:
#     crontab -e
# and add (daily at 03:17 -- offset to avoid cron clustering):
#     17 3 * * * /var/www/davaz.com/bin/cron_build_maintenance_page.sh
#
# Keeps bin/ as the single source of truth for env setup, log location
# and lock handling, so the crontab line stays a one-liner. flock
# prevents overlapping runs if a previous invocation hung.

set -euo pipefail

REPO=/var/www/davaz.com
LOG="$REPO/log/maintenance_build.log"
BUNDLE=/home/zdavatz/.rbenv/versions/3.4.5/bin/bundle
LOCK=/tmp/davaz-build-maintenance-page.lock

mkdir -p "$(dirname "$LOG")"

{
  echo
  echo "=== $(date '+%Y-%m-%d %H:%M:%S %Z') ==="

  (
    flock -n 9 || { echo "another build is running; skipping"; exit 0; }
    cd "$REPO"
    "$BUNDLE" exec ruby bin/build_maintenance_page.rb
  ) 9>"$LOCK"
} >> "$LOG" 2>&1
