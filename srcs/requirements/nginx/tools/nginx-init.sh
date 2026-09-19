#!/bin/sh

set -eu

SSL_DIR="/etc/nginx/ssl"
SSL_CERT="$SSL_DIR/inception.crt"
SSL_KEY="$SSL_DIR/inception.key"
WP_DIR="/var/www/wordpress"
DOMAIN="aalshoub.42.fr"

fail() {
  echo "[nginx-setup.sh] ERROR: $1" >&2
  exit 1
}

log() {
  echo "[nginx-setup.sh] $1"
}

if [ ! -d "$SSL_DIR" ]; then
  log "SSL directory not found, creating it"
  mkdir -p "$SSL_DIR"
fi
log "SSL directory ready: $SSL_DIR"

if [ -f "$SSL_CERT" ] && [ -f "$SSL_KEY" ]; then
  log "Certificate and key already exist, skipping generation"
else
  log "Certificate or key missing, generating self-signed certificate"

  openssl req \
    -x509 \
    -nodes \
    -days 365 \
    -newkey rsa:2048 \
    -keyout "$SSL_KEY" \
    -out "$SSL_CERT" \
    -subj "/CN=$DOMAIN"

  if [ ! -f "$SSL_CERT" ] || [ ! -f "$SSL_KEY" ]; then
    fail "Certificate generation failed"
  fi
  log "Certificate and key generated successfully"
fi

chmod 600 "$SSL_KEY"
chmod 644 "$SSL_CERT"
log "Permissions set on certificate and key"

if [ ! -d "$WP_DIR" ]; then
  log "WARNING: WordPress directory not found at $WP_DIR (volume may not be mounted yet)"
fi

if nginx -t; then
  log "NGINX configuration is valid"
else
  fail "NGINX configuration test failed"
fi

log "Starting NGINX in foreground"
exec nginx -g "daemon off;"
