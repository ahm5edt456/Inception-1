# Developer Documentation — Inception

This file is for anyone maintaining or extending this codebase (including future you). It documents *how* each piece works internally, the reasoning behind non-obvious decisions, and where to look when something breaks. It complements, but does not replace, `README.md` (evaluation-facing) and `USER_DOC.md` (operator-facing).

---

## 1. Repository layout

```text
.
├── Makefile
├── secrets/                          # gitignored — passwords only, one per file
└── srcs/
    ├── .env                          # non-secret configuration
    ├── docker-compose.yml
    └── requirements/
        ├── mariadb/
        │   ├── Dockerfile
        │   ├── conf/50-server.cnf    # MariaDB server config override
        │   └── tools/mariadb-init.sh # entrypoint script
        ├── nginx/
        │   ├── Dockerfile
        │   ├── conf/nginx.conf
        │   └── tools/nginx-init.sh   # entrypoint script
        └── wordpress/
            ├── Dockerfile
            ├── conf/www.conf         # PHP-FPM pool config
            └── tools/we-setup.sh     # entrypoint script
```

Each service directory is a self-contained build context. Nothing outside a given `requirements/<service>/` directory is available to that service's `Dockerfile` — this is why, for example, `wordpress`'s Dockerfile cannot `COPY` a file from `mariadb/`.

---

## 2. Service internals

### 2.1 MariaDB (`requirements/mariadb/`)

**Dockerfile**: Alpine + `mariadb` + `mariadb-client`, with the distro-default server config removed (`rm -f /etc/my.cnf.d/mariadb-server.cnf`) so that only `conf/50-server.cnf` applies.

**`mariadb-init.sh`** logic:

1. Read `MYSQL_PASSWORD` / `MYSQL_ROOT_PASSWORD` from `/run/secrets/db_password` and `/run/secrets/db_root_password` (note: **no** `.txt` suffix at this path — Docker names the in-container secret file after the secret key in `docker-compose.yml`, not after the source file on the host).
2. Validate `DB_NAME`, `DB_USER` (from `.env`) and the two passwords above are all non-empty. `MYSQL_DATABASE`/`MYSQL_USER` are set from `DB_NAME`/`DB_USER` internally so the rest of the script can use standard MySQL env var naming without requiring those exact names in `.env`.
3. **First-run only** (`if [ ! -d "$PATH_MARIADB/mysql" ]`): run `mariadb-install-db`, start a temporary `mariadbd --skip-networking` instance, create the database/user via SQL, set the root password, then cleanly shut the temporary instance down.
4. Always finish with `exec mariadbd --user=mysql --datadir="$PATH_MARIADB"` — this is the real, production server, running in the foreground as PID 1.

**Why a temporary server first?** `mariadb-install-db` only creates the base system tables; it does not know about our application database/user. Starting a throwaway instance with `--skip-networking` lets us run arbitrary SQL to provision things safely (no external connections possible yet), then shut it down before starting the real, network-facing server — this avoids any window where an unconfigured server is reachable from other containers.

**Idempotency**: the entire first-run block is skipped on subsequent starts because `$PATH_MARIADB/mysql` (the system schema) will already exist in the persisted volume.

### 2.2 WordPress + PHP-FPM (`requirements/wordpress/`)

**Dockerfile** key points:

- Installs `php83` + extensions, plus `php83-phar` (required — `wp-cli.phar` is a PHP Archive and won't run without it) and `php83-fpm`.
- `ln -s /usr/bin/php83 /usr/bin/php` — WP-CLI's shebang line is `#!/usr/bin/env php`, and it looks for a binary literally named `php`. Alpine's `php83` package does not provide that name, so a symlink is required; without it you get `env: can't execute 'php'`.
- Downloads `wp-cli.phar` from the official WP-CLI builds mirror and installs it as `/usr/local/bin/wp`.
- Downloads and extracts WordPress core into `/var/www/` — note the archive extracts into a `wordpress/` subdirectory on its own, so the final path is `/var/www/wordpress/`.

**`we-setup.sh`** logic, in order:

1. **Preconditions**: `set -eu`, WordPress directory exists, all required `.env` variables are present (via `eval` for indirect variable expansion — POSIX `/bin/sh` has no native array/indirect syntax), all three secret files exist and are non-empty, secrets are read into shell variables.
2. **`wp-config.php` generation** (idempotent — skipped if the file already exists): `wp config create` with DB name/user/pass/host from the values above, using `--skip-check` so this step doesn't itself depend on MariaDB being reachable yet.
3. Ownership/permissions on `wp-config.php` set to the PHP-FPM runtime user.
4. **Admin username validation**: rejects any `WP_ADMIN_USER` containing `admin` (case-insensitive) via `grep -i`, per the subject's requirement.
5. **Core install** (idempotent — checked via `wp core is-installed`): only runs `wp core install` if not already installed. At this point a real database connection is required, which is where startup ordering/health-check timing matters most (see §3).
6. **Second user creation** (idempotent — checked via `wp user get`).
7. **Recursive ownership/permission fix** across the whole WordPress tree: `755` for directories, `644` for files. This must run *after* installation, since `wp core install` creates additional files (uploads directory scaffolding, etc.) that also need correct ownership. Permissions are intentionally world-readable (not `750`/`640`) because NGINX runs as a different Linux user than PHP-FPM and needs read access to serve static assets and locate `index.php`.
8. **Final verification block**: re-checks `wp-config.php` presence, install status, and both users exist, before proceeding — this exists purely to fail loudly with a clear message if something upstream silently didn't work, rather than handing a broken state to `php-fpm`.
9. `exec php-fpm83 -F` — foreground mode, becomes PID 1.

**PHP-FPM listen address** (`conf/www.conf`): must be `listen = 0.0.0.0:9000`, not `127.0.0.1:9000` or a Unix socket. NGINX connects to `wordpress:9000` over the Docker network from a *different* container, so PHP-FPM must accept connections from any address, not just loopback.

### 2.3 NGINX (`requirements/nginx/`)

**Dockerfile**: Alpine + `nginx` + `openssl` (needed by `nginx-init.sh` to generate the self-signed certificate).

**`nginx-init.sh`** logic:

1. Ensure `/etc/nginx/ssl/` exists.
2. If `inception.crt`/`inception.key` don't already exist, generate a self-signed cert/key pair with `openssl req -x509 -nodes -newkey rsa:2048 ... -subj "/CN=<domain>"`. `-nodes` is required so the key isn't itself password-protected (NGINX needs to read it unattended at startup).
3. `chmod 600` on the private key, `644` on the certificate — the key must not be group/world-readable; the certificate is public by design.
4. `nginx -t` to validate `nginx.conf` syntax *before* attempting to actually start — fails fast with a clear diagnostic instead of a runtime crash loop.
5. `exec nginx -g "daemon off;"` — foreground mode.

**`nginx.conf`** structure: `events {}` (required top-level block, empty is fine at this scale) → `http {}` (holds `mime.types`/`default_type`, without which static assets get served with wrong `Content-Type` and browsers refuse to apply CSS/JS) → a single `server {}` block:

- `listen 443 ssl;` + `ssl_protocols TLSv1.2 TLSv1.3;` — no port 80 is opened at all, per the subject's HTTPS-only requirement.
- `root /var/www/wordpress;` — must match the mount path of the shared `wordpress_data` volume exactly.
- `location / { try_files $uri $uri/ /index.php?$args; }` — required for WordPress permalinks, which mostly don't correspond to real files on disk.
- `location ~ \.php$ { ... try_files $uri =404; fastcgi_pass wordpress:9000; ... }` — the `try_files $uri =404;` line before `fastcgi_pass` blocks a known PHP-FPM misconfiguration exploit where a request like `/uploads/image.jpg/x.php` gets executed as PHP; it forces NGINX to confirm the requested file actually exists first.
- `location ~ /\.ht { deny all; }` — blanket-blocks `.htaccess`/`.htpasswd` access (defensive, even though this stack doesn't rely on `.htaccess`).

---

## 3. Cross-container startup ordering

This was the single most time-consuming class of bug during development, so it's worth documenting explicitly.

**The problem**: `docker compose`'s `depends_on: condition: service_healthy` only guarantees that a dependency's health check *currently* reports healthy — it says nothing about whether that health check is actually a good proxy for "ready to serve the thing the dependent container needs."

**What went wrong initially**: MariaDB's health check was `mysqladmin ping`, which can succeed the instant the server process responds to *any* ping — even in a narrow window before all users/databases are fully provisioned. WordPress would then start, fail its first `wp core install` attempt with a database connection error, crash (by design, `set -e`), and get restarted by Docker's `restart: unless-stopped` policy — succeeding a few retries later once MariaDB genuinely settled.

**Two valid fixes, both applied conceptually in this project**:

1. **Let `restart: unless-stopped` do its job.** This is explicitly sanctioned by the subject ("Your containers have to restart in case of a crash"). A transient failure-and-retry on first boot is an acceptable, subject-compliant outcome, not a bug to "solve away" — but it does add a few seconds of startup latency.
2. **Make the health check assert real readiness.** Changed MariaDB's health check from a bare ping to an actual query against the target database:
   ```yaml
   test: ["CMD-SHELL", "mysql -h localhost -u root -p\"$$(cat /run/secrets/db_root_password)\" -e 'USE wordpress' || exit 1"]
   ```
   This only succeeds once the `wordpress` database genuinely exists and is queryable, which is exactly the precondition WordPress needs.

**A mistake worth flagging for future reference**: the same "real readiness" health check pattern was briefly (and incorrectly) copy-pasted onto the *WordPress* service, checking `mysql -h localhost` — but WordPress's container doesn't run MySQL at all, so that check could never pass. Each service's health check must test something that service itself can actually satisfy:

- MariaDB → can it be queried for the expected database?
- WordPress → is WordPress actually installed (`wp core is-installed`)?
- NGINX → does it serve an HTTPS response at all (`curl -k -f https://localhost:443`)?

**Note on `$$` in `docker-compose.yml`**: inside a `CMD-SHELL` health check string, `$$` is required (not `$`) wherever you want a literal shell `$` to survive Compose's own variable interpolation — e.g. `$$(cat /run/secrets/...)`. A single `$` there gets swallowed by Compose itself before the shell ever sees it.

---

## 4. Known rough edges / things to revisit

- **DNS caching across container restarts**: if you ever restart a single container in isolation (e.g. `docker compose restart wordpress`) without restarting NGINX too, NGINX may keep using WordPress's *previous* internal IP and return `502 Bad Gateway` until it's restarted as well. This does not happen during a normal full `make up`/`make re` cycle, only when manually restarting one service mid-session. Not fixed at the `nginx.conf` level (would require a dynamic `resolver` directive) since it's outside the project's expected usage pattern.
- **Permission model**: PHP-FPM runs as `nobody` (per `www.conf`); WordPress files are `chown`'d to that same user and made world-readable (`755`/`644`) so NGINX (running as its own `nginx` user) can read them. If PHP-FPM's runtime user is ever changed in `www.conf`, `PHP_USER` in `we-setup.sh` must be updated to match, or you'll reproduce the original `403 Forbidden` issue.
- **Named volumes with `driver_opts`**: `wordpress_data`/`mariadb_data` use `driver: local` with `driver_opts: {type: none, o: bind, device: /home/<login>/data/...}`. This is still a Docker-managed named volume (satisfies the subject's "no bind mounts" rule) — the `o: bind` option here is a *mount option* internal to how the `local` volume driver attaches the given host path, not the Docker "bind mount" concept the subject prohibits. Don't simplify this to a bare `- /home/<login>/data/wordpress:/var/www/wordpress` line in `docker-compose.yml`; that *would* be a real bind mount and would violate the requirement.

---

## 5. Where to look first when something breaks

| Symptom | Start here |
|---|---|
| `docker compose up --build` fails during build | Read the exact failing layer/step in the build output — it's almost always a typo, a missing `mkdir -p` before a `COPY`/`tar`, or a missing `&&` between chained `RUN` commands |
| A container is `Created`/`Error` and never reaches `Healthy` | `docker logs <container>` — the entrypoint script logs every step it passes through |
| `403`/`502`/`Could not resolve host` from `curl` | These are host/NGINX-layer issues, not application bugs — see the Troubleshooting table in `USER_DOC.md` |
| Container restarts in a loop, then eventually succeeds | Check the relevant health check actually verifies the right thing (§3) |
