#!/bin/sh

set -eu

PATH_MARIADB="/var/lib/mysql"
PATH_RUNTIME="/run/mysqld"
PATH_SOCKET="$PATH_RUNTIME/mysqld.sock"

if [ -f /run/secrets/db_root_password ]; then
  MYSQL_ROOT_PASSWORD=$(tr -d '\r\n' </run/secrets/db_root_password)
fi

if [ -f /run/secrets/db_password ]; then
  MYSQL_PASSWORD=$(tr -d '\r\n' </run/secrets/db_password)
fi

if [ -z "${DB_NAME:-}" ] || [ -z "${DB_USER:-}" ] ||
  [ -z "${MYSQL_PASSWORD:-}" ] || [ -z "${MYSQL_ROOT_PASSWORD:-}" ]; then
  echo "Error: required environment variables or secrets are missing!" >&2
  exit 1
fi

MYSQL_DATABASE="$DB_NAME"
MYSQL_USER="$DB_USER"

mkdir -p "$PATH_RUNTIME"
chown -R mysql:mysql "$PATH_RUNTIME"

if [ ! -d "$PATH_MARIADB/mysql" ]; then
  echo "Initializing MariaDB system tables..."

  mariadb-install-db \
    --user=mysql \
    --datadir="$PATH_MARIADB"

  echo "Starting temporary MariaDB server..."

  mariadbd \
    --user=mysql \
    --datadir="$PATH_MARIADB" \
    --socket="$PATH_SOCKET" \
    --skip-networking &

  MYSQL_PID=$!

  echo "Waiting for MariaDB..."

  if ! mariadb-admin \
    --socket="$PATH_SOCKET" \
    --wait=30 \
    ping >/dev/null 2>&1; then
    echo "Error: MariaDB failed to start within timeout." >&2
    kill "$MYSQL_PID" 2>/dev/null || true
    exit 1
  fi

  echo "MariaDB temporary server is ready!"

  echo "Creating database user..."

  mariadb --socket="$PATH_SOCKET" -e "
    CREATE DATABASE IF NOT EXISTS \`${MYSQL_DATABASE}\`;
    CREATE USER IF NOT EXISTS '${MYSQL_USER}'@'%' IDENTIFIED BY '${MYSQL_PASSWORD}';
    GRANT ALL PRIVILEGES ON \`${MYSQL_DATABASE}\`.* TO '${MYSQL_USER}'@'%';
    ALTER USER 'root'@'localhost' IDENTIFIED BY '${MYSQL_ROOT_PASSWORD}';
    FLUSH PRIVILEGES;
  "

  echo "Database and user created successfully."

  echo "Stopping temporary MariaDB server..."

  mariadb-admin \
    --socket="$PATH_SOCKET" \
    -u root \
    -p"$MYSQL_ROOT_PASSWORD" \
    shutdown

  wait "$MYSQL_PID"

  echo "Temporary MariaDB server stopped successfully"
fi

echo "Starting production MariaDB server..."

exec mariadbd --user=mysql --datadir="$PATH_MARIADB"
