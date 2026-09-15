#!/bin/sh

set -eu

PATH_MARIADB="/var/lib/mysql/"
PATH_RUNTIME="/run/mysqld/"
PATH_SOCKET="$PATH_RUNTIME/mysqld.sock"

mkdir -p "$PATH_RUNTIME"
chown -R mysql:mysql "$PATH_RUNTIME"

if [ ! -d "$PATH_MARIADB/mysql" ]; then
  echo "Initializing MariaDB system tables..."

  mariadb-install-db \
    --user=mysql \
    --datadir="$PATH_MARIADB"

  echo "Starting temporary MariaDB server ..."

  mariadbd --user=mysql \
    --datadir="$PATH_MARIADB" \
    --socket="$PATH_SOCKET" \
    --skip-networking \
    &

  MYSQL_PID=$!

  echo "Waiting for MariaDB ..."

  if
    ! timeout 30s sh -c
    'until mariadb-admin ping --socket="$1" --silent 2>/dev/null; do
          if ! kill -0 "$2" 2>/dev/null ;then 
              exit 1
          fi
      done' _ "$PATH_SOCKET" "$MYSQL_PID"
  then
    echo "Error: Timed out or MariaDB failed to start."
    kill "$MYSQL_PID"
    exit 1
  fi

  echo "MariaDB temporary server is ready !"

  echo "Creating database user..."

fi
