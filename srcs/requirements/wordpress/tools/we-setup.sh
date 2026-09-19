#!/bin/sh

set -eu

WP_DIR="/var/www/wordpress"

ENV_VARS="DB_NAME DB_USER DB_HOST WP_URL WP_TITLE WP_ADMIN_USER WP_ADMIN_EMAIL WP_USER2 WP_USER2_EMAIL"

DB_PASSWORD_FILE="/run/secrets/db_password"
WP_ADMIN_PASSWORD_FILE="/run/secrets/wp_admin_password"
WP_USER2_PASSWORD_FILE="/run/secrets/wp_user2_password"

WP_CONFIG="$WP_DIR/wp-config.php"
PHP_USER="nobody"

fail() {
  echo "[we-setup.sh] ERROR: $1" >&2
  exit 1
}

log() {
  echo "[we-setup.sh] $1"
}

if [ ! -d "$WP_DIR" ]; then
  fail "WordPress directory not found at $WP_DIR"
fi
log "WordPress directory found: $WP_DIR"

for var_name in $ENV_VARS; do
  eval "value=\${$var_name:-}"
  if [ -z "$value" ]; then
    fail "Required environment variable '$var_name' is missing or empty"
  fi
done
log "All required environment variables are present"

for secret_file in "$DB_PASSWORD_FILE" "$WP_ADMIN_PASSWORD_FILE" "$WP_USER2_PASSWORD_FILE"; do
  if [ ! -f "$secret_file" ]; then
    fail "Secret file not found: $secret_file"
  fi
  if [ ! -s "$secret_file" ]; then
    fail "Secret file is empty: $secret_file"
  fi
done
log "All secret files exist and are non-empty"

DB_PASS="$(cat "$DB_PASSWORD_FILE")"
WP_ADMIN_PASSWORD="$(cat "$WP_ADMIN_PASSWORD_FILE")"
WP_USER2_PASSWORD="$(cat "$WP_USER2_PASSWORD_FILE")"

if [ -z "$DB_PASS" ]; then
  fail "DB password is empty after reading from secret file"
fi
if [ -z "$WP_ADMIN_PASSWORD" ]; then
  fail "WP admin password is empty after reading from secret file"
fi
if [ -z "$WP_USER2_PASSWORD" ]; then
  fail "WP second user password is empty after reading from secret file"
fi
log "All secrets successfully read"

log "All checks passed. Ready to generate wp-config.php"

if [ -f "$WP_CONFIG" ]; then
  log "wp-config.php already exists, skipping creation"
else
  log "wp-config.php not found, creating it now"

  wp config create \
    --path="$WP_DIR" \
    --dbname="$DB_NAME" \
    --dbpass="$DB_PASS" \
    --dbuser="$DB_USER" \
    --dbhost="$DB_HOST" \
    --skip-check \
    --allow-root

  if [ ! -f "$WP_CONFIG" ]; then
    fail "wp-config.php was not created despite wp config create succeeding"
  fi
  log "wp-config.php created successfully"
fi

chown "$PHP_USER":"$PHP_USER" "$WP_CONFIG"
chmod 640 "$WP_CONFIG"
log "Ownership and permissions set on wp-config.php"

if echo "$WP_ADMIN_USER" | grep -i "admin" >/dev/null; then
  fail "WP_ADMIN_USER must not contain 'admin' or 'administrator'"
fi
log "Admin username passed security check"

if wp core is-installed --path="$WP_DIR" --allow-root; then
  IS_INSTALL=0
else
  IS_INSTALL=1
fi

if [ "$IS_INSTALL" -eq 0 ]; then
  log "WordPress is already installed, skipping core install"
else
  log "WordPress not installed, running core install"

  wp core install \
    --path="$WP_DIR" \
    --url="$WP_URL" \
    --title="$WP_TITLE" \
    --admin_user="$WP_ADMIN_USER" \
    --admin_password="$WP_ADMIN_PASSWORD" \
    --admin_email="$WP_ADMIN_EMAIL" \
    --skip-email \
    --allow-root

  log "WordPress core installed successfully"
fi

if wp user get "$WP_USER2" --path="$WP_DIR" --allow-root >/dev/null 2>&1; then
  log "Second user '$WP_USER2' already exists, skipping creation"
else
  log "Creating second user '$WP_USER2'"

  wp user create \
    "$WP_USER2" \
    "$WP_USER2_EMAIL" \
    --user_pass="$WP_USER2_PASSWORD" \
    --role=author \
    --path="$WP_DIR" \
    --allow-root

  log "Second user created successfully"
fi

chown -R "$PHP_USER":"$PHP_USER" "$WP_DIR"
find "$WP_DIR" -type d -exec chmod 755 {} \;
find "$WP_DIR" -type f -exec chmod 644 {} \;
log "Ownership and permissions applied recursively on $WP_DIR"

if [ ! -f "$WP_CONFIG" ]; then
  fail "Final check failed: wp-config.php missing"
fi

if ! wp core is-installed --path="$WP_DIR" --allow-root; then
  fail "Final check failed: WordPress reports as not installed"
fi

if ! wp user get "$WP_ADMIN_USER" --path="$WP_DIR" --allow-root >/dev/null 2>&1; then
  fail "Final check failed: admin user '$WP_ADMIN_USER' not found"
fi

if ! wp user get "$WP_USER2" --path="$WP_DIR" --allow-root >/dev/null 2>&1; then
  fail "Final check failed: second user '$WP_USER2' not found"
fi

log "All final checks passed"

log "Starting PHP-FPM in foreground"
exec php-fpm83 -F
