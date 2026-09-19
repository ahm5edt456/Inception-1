*This activity has been created as part of the 42 curriculum by aalshoub.*

# Inception

## Description

Inception is a system administration project whose goal is to design and deploy a small, containerized web infrastructure using Docker and Docker Compose, built entirely from custom Dockerfiles (no pre-built third-party images).

The infrastructure is made of three isolated services, each running in its own container:

- **NGINX** — the single entry point of the infrastructure, serving HTTPS traffic on port 443 only, with TLS 1.2/1.3 enforced.
- **WordPress + PHP-FPM** — the application layer, running WordPress without any embedded web server.
- **MariaDB** — the persistence layer, storing the WordPress database.

```text
                        ┌─────────────────────┐
   HTTPS (443)          │        NGINX         │
   ────────────────────▶│  TLS 1.2/1.3 only    │
                        └──────────┬───────────┘
                                   │ FastCGI (9000)
                        ┌──────────▼───────────┐
                        │      WordPress        │
                        │      + PHP-FPM        │
                        └──────────┬───────────┘
                                   │ MySQL (3306)
                        ┌──────────▼───────────┐
                        │       MariaDB         │
                        └──────────────────────┘
```

All containers communicate over a single custom Docker bridge network, restart automatically on crash, and persist their data in Docker named volumes mapped to `/home/<login>/data` on the host.

## Project Description: Docker and Design Choices

### Use of Docker in this project

Each service (NGINX, WordPress/PHP-FPM, MariaDB) is built from its own `Dockerfile`, based on Alpine Linux, and installs only the packages strictly required for that service. Entrypoint scripts (`we-setup.sh`, `mariadb-init.sh`, `nginx-init.sh`) validate configuration, generate configuration files idempotently, and finally `exec` the real foreground process (`php-fpm`, `mariadbd`, `nginx`) so that it becomes PID 1 of the container — no `tail -f`, `sleep infinity`, or infinite loops are used to keep containers alive.

### Main design choices

- **Configuration validation before startup**: every entrypoint script checks required environment variables and Docker secrets before doing any work, and fails fast with a clear error message if something is missing.
- **Idempotent initialization**: `wp-config.php`, the WordPress installation, and the MariaDB database/users are only created once; restarting a container does not repeat these steps or lose data.
- **Health checks reflect real readiness**: MariaDB is checked via an actual SQL connection to the `wordpress` database (not just a ping), and WordPress is checked via `wp core is-installed`, so dependent services only start once their dependency is truly ready — not just running.
- **Least-privilege file permissions**: WordPress files are owned by the PHP-FPM runtime user and made readable (not writable) by NGINX, avoiding overly permissive modes such as `777`.

### Virtual Machines vs Docker

A Virtual Machine virtualizes an entire hardware stack and runs a full guest operating system on top of a hypervisor, which makes it heavier to start, larger in disk footprint, and slower to provision, but it offers strong isolation at the kernel level. Docker containers instead share the host's kernel and only isolate the process, filesystem, and network namespace, which makes them start in seconds, consume far less memory and disk, and are trivial to reproduce and orchestrate — at the cost of slightly weaker isolation than a full VM. For a project like Inception, where multiple lightweight, disposable services need to be built, torn down, and rebuilt frequently, containers are the more practical choice.

### Secrets vs Environment Variables

Plain environment variables (as set via `environment:` or `.env` files) are visible to any process that can inspect the container (e.g. `docker inspect`, `/proc/<pid>/environ`), and end up baked into shell history, logs, or process listings more easily. Docker secrets are mounted as files under `/run/secrets/` inside the container at runtime, are never persisted in the image layers, and are not exposed through `docker inspect`. In this project, non-sensitive configuration (domain name, database name, usernames) is passed via `.env`, while all passwords (database root password, database user password, WordPress admin and second-user passwords) are passed exclusively as Docker secrets, read from files and never hardcoded in any Dockerfile, script, or the `docker-compose.yml` itself.

### Docker Network vs Host Network

With `network: host`, a container shares the host's network stack directly, which removes network isolation and requires ports to be free directly on the host — increasing the attack surface and forbidden by the project's requirements. A custom Docker (bridge) network instead gives each container its own network namespace, lets services reach each other by container/service name through Docker's internal DNS (e.g. `wordpress:9000`, `mariadb:3306`), and exposes to the host machine only the ports explicitly published (here, only port 443 on the NGINX container). This project uses a single custom bridge network (`inception`) connecting all three services, with only NGINX publishing a port to the host.

### Docker Volumes vs Bind Mounts

A bind mount maps an arbitrary path on the host filesystem directly into the container; it is simple but ties the container to the host's exact directory layout and is managed entirely outside of Docker. A Docker named volume is instead managed by the Docker engine itself, is decoupled from any specific host path by default, and can still be configured (via `driver_opts`) to physically store its data at a chosen host path while remaining a first-class Docker-managed volume. This project uses named volumes (`wordpress_data`, `mariadb_data`) for both persistent stores — WordPress files and the MariaDB database — configured through `driver_opts` to store their data under `/home/<login>/data/`, as required by the subject, which explicitly forbids bind mounts for these two volumes.

## Instructions

### Prerequisites

- Docker Engine and Docker Compose V2 (`docker compose`, not the legacy `docker-compose`).
- Your user added to the `docker` group, to run Docker without `sudo`:

  ```bash
  sudo usermod -aG docker $USER
  ```

  Log out and back in for this to take effect.

- A host entry pointing your domain to your local machine:

  ```bash
  echo "127.0.0.1    <login>.42.fr" | sudo tee -a /etc/hosts
  ```

### Project structure

```text
.
├── Makefile
├── secrets/
│   ├── db_password.txt
│   ├── db_root_password.txt
│   ├── wp_admin_password.txt
│   └── wp_user2_password.txt
└── srcs/
    ├── .env
    ├── docker-compose.yml
    └── requirements/
        ├── mariadb/
        │   ├── Dockerfile
        │   ├── conf/50-server.cnf
        │   └── tools/mariadb-init.sh
        ├── nginx/
        │   ├── Dockerfile
        │   ├── conf/nginx.conf
        │   └── tools/nginx-init.sh
        └── wordpress/
            ├── Dockerfile
            ├── conf/www.conf
            └── tools/we-setup.sh
```

### Setup before running

**1. Secrets**

Create a `secrets/` directory at the project root (outside `srcs/`) containing four plain-text files, each holding a single password with no additional formatting:

```text
secrets/db_password.txt
secrets/db_root_password.txt
secrets/wp_admin_password.txt
secrets/wp_user2_password.txt
```

These files must never be committed to git.

**2. Environment file**

Create `srcs/.env`:

```bash
DOMAIN_NAME=<login>.42.fr
LOGIN=<login>

DB_NAME=wordpress
DB_USER=wp_user
DB_HOST=mariadb

WP_URL=https://<login>.42.fr
WP_TITLE=Inception

WP_ADMIN_USER=boss
WP_ADMIN_EMAIL=boss@example.com

WP_USER2=editor
WP_USER2_EMAIL=editor@example.com
```

> `WP_ADMIN_USER` must not contain `admin` or `administrator`, in any letter case — this is enforced automatically by the WordPress setup script.

### Running the project

```bash
make
```

Other available targets:

| Target | Purpose |
|---|---|
| `make up` | Build and start everything (same as `make`) |
| `make down` | Stop and remove containers (keeps data and images) |
| `make stop` / `make start` | Stop/start existing containers without rebuilding |
| `make clean` | `down` + remove built images |
| `make fclean` | `clean` + remove volumes and host data directories |
| `make re` | Full rebuild from scratch (`fclean` then `up`) |
| `make logs` | Follow logs of all containers |
| `make ps` | Show container status |

### Verifying the setup

```bash
curl -k https://<login>.42.fr/
```

should return the default WordPress homepage HTML.

```bash
docker exec -it wordpress wp user list --path=/var/www/wordpress --allow-root
```

should list two users: the administrator (`WP_ADMIN_USER`) and the second user (`WP_USER2`).

### Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `permission denied ... docker.sock` | User not in the `docker` group | `sudo usermod -aG docker $USER`, then log out/in |
| `Could not resolve host` | Domain missing from `/etc/hosts` | Add the entry shown above |
| `502 Bad Gateway` | NGINX cached a stale IP for WordPress after restarting it alone | Restart NGINX too, or restart the whole stack together |
| `403 Forbidden` | Ownership/permission mismatch between the PHP-FPM user and NGINX | Ensure WordPress files are `644`/`755` and world-readable |
| WordPress container fails a few times then succeeds | MariaDB reported healthy before it could actually accept connections | Health-check MariaDB via an actual SQL query (`mysql -e 'USE wordpress'`) instead of a plain `mysqladmin ping` |

## Resources

- [Docker documentation](https://docs.docker.com/)
- [Docker Compose file reference](https://docs.docker.com/compose/compose-file/)
- [WP-CLI documentation](https://wp-cli.org/)
- [WordPress Codex — wp-config.php](https://developer.wordpress.org/apis/wp-config-php/)
- [NGINX documentation — FastCGI](https://nginx.org/en/docs/)
- [MariaDB Knowledge Base](https://mariadb.com/kb/en/)
- [Alpine Linux `apk` package index](https://pkgs.alpinelinux.org/packages)

**Use of AI**: An AI assistant (Claude, Anthropic) was used throughout this project as a learning and debugging aid, not to generate a finished solution to submit unreviewed. Specifically, it was used to:

- Review and explain shell scripts (`we-setup.sh`, `mariadb-init.sh`) line by line, to build understanding of `set -eu`, POSIX parameter expansion, Docker secrets handling, and idempotent service initialization.
- Diagnose build and runtime errors from actual `docker build`/`docker compose` output and container logs (e.g. missing build-context files, missing PHP extensions such as `phar`, permission errors, DNS caching between containers, health-check design flaws), by reading the exact error messages and explaining their root cause.
- Discuss and compare design trade-offs required by the subject (Docker secrets vs environment variables, named volumes vs bind mounts, health-check strategies), which are summarized in the Project Description section above.
- Draft this README structure based on the subject's explicit requirements.

All resulting code was reviewed, tested against the actual project requirements, and adjusted by the author before being used.
