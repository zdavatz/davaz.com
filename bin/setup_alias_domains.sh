#!/usr/bin/env bash
# Expand the davaz.com Let's Encrypt cert to cover alias domains and swap in
# etc/davaz.com.conf.sample as the active Apache site config, so every alias
# host (www.davaz.com, davaz.ch, www.davaz.ch, da-vaz.ch, www.da-vaz.ch)
# 301-redirects to https://davaz.com/.
#
# Safe-by-default: creates a timestamped backup, aborts on any error,
# and rolls Apache back automatically if the new config fails configtest
# or if `systemctl reload` fails.
#
# Must be run as root. Invoke with:
#     sudo bash bin/setup_alias_domains.sh
#
# Flags:
#     --skip-certbot   Skip the certbot step (use if cert already covers all SANs)
#     --skip-dns       Skip the DNS preflight check
#     --yes / -y       Don't prompt for confirmation

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SITE_CONF=/etc/apache2/sites-available/001_davaz.com-ssl.conf
NEW_CONF="$REPO_ROOT/etc/davaz.com.conf.sample"
BACKUP_DIR=/root/apache-config-backups
EXPECTED_IP=65.109.137.20
DOMAINS=(davaz.com www.davaz.com davaz.ch www.davaz.ch da-vaz.ch www.da-vaz.ch)

SKIP_CERTBOT=0
SKIP_DNS=0
ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --skip-certbot) SKIP_CERTBOT=1 ;;
    --skip-dns)     SKIP_DNS=1 ;;
    --yes|-y)       ASSUME_YES=1 ;;
    *) echo "unknown flag: $arg" >&2; exit 2 ;;
  esac
done

log() { printf '\033[1;34m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
err() { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; }

if [[ $EUID -ne 0 ]]; then
  err "Must be run as root (sudo)."
  exit 1
fi

if [[ ! -f "$NEW_CONF" ]]; then
  err "Sample config not found at $NEW_CONF"
  exit 1
fi

if [[ ! -f "$SITE_CONF" ]]; then
  err "Existing site config not found at $SITE_CONF"
  exit 1
fi

# ---------- Preflight: DNS ----------
if [[ $SKIP_DNS -eq 0 ]]; then
  log "DNS preflight: checking every host resolves to $EXPECTED_IP ..."
  missing=()
  for h in "${DOMAINS[@]}"; do
    ip=$(dig +short "@1.1.1.1" "$h" A | head -1)
    if [[ -z "$ip" ]]; then
      err "  $h: no A record (public resolver)"
      missing+=("$h")
    elif [[ "$ip" != "$EXPECTED_IP" ]]; then
      err "  $h: resolves to $ip (expected $EXPECTED_IP)"
      missing+=("$h")
    else
      printf '  %-25s %s\n' "$h" "$ip"
    fi
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    err "DNS not ready for: ${missing[*]}"
    err "Fix DNS first or re-run with --skip-dns (not recommended)."
    exit 1
  fi
fi

# ---------- Confirm ----------
if [[ $ASSUME_YES -eq 0 ]]; then
  cat <<EOF

Plan:
  1. Backup  $SITE_CONF -> $BACKUP_DIR/
EOF
  [[ $SKIP_CERTBOT -eq 0 ]] && echo "  2. Run certbot --expand for: ${DOMAINS[*]}"
  cat <<EOF
  $([[ $SKIP_CERTBOT -eq 0 ]] && echo 3 || echo 2). Replace Apache config, run configtest, reload
  $([[ $SKIP_CERTBOT -eq 0 ]] && echo 4 || echo 3). HTTPS probe each host and show status
  (automatic rollback if configtest or reload fails)

EOF
  read -r -p "Proceed? [y/N] " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { log "Aborted."; exit 0; }
fi

# ---------- Backup ----------
mkdir -p "$BACKUP_DIR"
stamp=$(date +%Y%m%d-%H%M%S)
BACKUP_FILE="$BACKUP_DIR/001_davaz.com-ssl.conf.bak_$stamp"
cp -a "$SITE_CONF" "$BACKUP_FILE"
log "Backup saved: $BACKUP_FILE"

# ---------- Certbot ----------
if [[ $SKIP_CERTBOT -eq 0 ]]; then
  log "Expanding Let's Encrypt cert to include all alias domains ..."
  cert_args=()
  for h in "${DOMAINS[@]}"; do cert_args+=(-d "$h"); done
  if ! certbot certonly --apache --expand -n --keep-until-expiring "${cert_args[@]}"; then
    err "certbot failed. Apache config NOT touched. Investigate before retrying."
    exit 1
  fi
  log "Cert now covers: $(openssl x509 -in /etc/letsencrypt/live/davaz.com/cert.pem -noout -ext subjectAltName | tr -d '\n' | sed 's/.*DNS://; s/,DNS:/, /g')"
fi

# ---------- Swap config ----------
log "Installing new Apache config ..."
cp "$NEW_CONF" "$SITE_CONF"

log "Running apachectl configtest ..."
if ! apachectl configtest; then
  err "configtest FAILED. Restoring backup."
  cp -a "$BACKUP_FILE" "$SITE_CONF"
  apachectl configtest || true
  exit 1
fi

log "Reloading Apache ..."
if ! systemctl reload apache2; then
  err "Reload FAILED. Restoring backup and reloading."
  cp -a "$BACKUP_FILE" "$SITE_CONF"
  systemctl reload apache2 || systemctl restart apache2
  exit 1
fi

log "Apache reloaded successfully."

# ---------- Smoke test ----------
log "HTTPS smoke test (GET; expect 200 for davaz.com, 301 for aliases):"
for h in "${DOMAINS[@]}"; do
  line=$(curl -ks -o /dev/null -w "%{http_code} %{redirect_url}\n" --max-time 8 "https://$h/")
  printf '  %-25s %s\n' "$h" "$line"
done

log "Done. Backup kept at $BACKUP_FILE in case of rollback."
