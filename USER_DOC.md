# User Guide — Inception

This file is different from `README.md`: while `README.md` documents the project for evaluation purposes (per the subject's requirements), this file is purely practical — a day-to-day guide for running, using, and maintaining the infrastructure once it's deployed.

---

## 1. Accessing the site

| Purpose | URL |
|---|---|
| Public website | `https://<login>.42.fr/` |
| WordPress admin dashboard | `https://<login>.42.fr/wp-admin/` |

> Your browser will show a "not secure" warning because the certificate is self-signed — this is expected in a local environment. Click "Proceed anyway" (or the equivalent).

### Credentials

- **Administrator account:** username from `WP_ADMIN_USER` (`.env` file), password in `secrets/wp_admin_password.txt`.
- **Second account:** username from `WP_USER2`, password in `secrets/wp_user2_password.txt`.

---

## 2. Everyday operation commands

| You want to | Command |
|---|---|
| Start everything | `make` or `make up` |
| Stop everything (keep data) | `make down` |
| Quick pause | `make stop` |
| Resume after a pause | `make start` |
| Restart after a code change | `make down && make up` |
| Full rebuild from scratch (wipes data!) | `make re` |
| Follow logs live | `make logs` |
| Show container status | `make ps` |

---

## 3. Checking container status manually

```bash
docker ps
```

You should see three containers: `nginx`, `wordpress`, `mariadb`, all with status `Up (healthy)`.

```bash
docker logs -f wordpress
docker logs -f mariadb
docker logs -f nginx
```

To follow a specific container's logs when troubleshooting.

---

## 4. Getting a shell inside a container

```bash
docker exec -it wordpress sh
docker exec -it mariadb sh
docker exec -it nginx sh
```

Opens an interactive shell inside the given container. Type `exit` to leave.

### Useful commands inside the WordPress container

```bash
# List all users
docker exec -it wordpress wp user list --path=/var/www/wordpress --allow-root

# Show WordPress version
docker exec -it wordpress wp core version --path=/var/www/wordpress --allow-root

# Change a user's password manually
docker exec -it wordpress wp user update <username> --user_pass=<new_password> --path=/var/www/wordpress --allow-root

# Check the database connection
docker exec -it wordpress wp db check --path=/var/www/wordpress --allow-root
```

### Useful commands inside the MariaDB container

```bash
# Open a MySQL shell (will prompt for the root password)
docker exec -it mariadb mysql -u root -p

# List databases
docker exec -it mariadb mysql -u root -p -e "SHOW DATABASES;"
```

---

## 5. Changing configuration

| To change | File | Requires |
|---|---|---|
| Site title, admin email | `srcs/.env` | `make down && make up` |
| Passwords | files under `secrets/*.txt` | removing the existing `wp-config.php` from the volume, or `make re` (wipes everything) |
| NGINX settings (TLS, routing) | `srcs/requirements/nginx/conf/nginx.conf` | `make down && make up` (to rebuild the image) |
| PHP-FPM settings | `srcs/requirements/wordpress/conf/www.conf` | `make down && make up` |
| MariaDB settings | `srcs/requirements/mariadb/conf/50-server.cnf` | `make down && make up` |

> ⚠️ Changing a password in `secrets/` after `wp-config.php` has already been generated will **not** take effect automatically — the setup script is idempotent and won't recreate the file. You'll need to manually delete `wp-config.php` from inside the volume, or run `make re` as a full reset.

---

## 6. Backup and restore

### Backing up the database

```bash
docker exec mariadb mysqldump -u root -p"$(cat secrets/db_root_password.txt)" wordpress > backup_$(date +%Y%m%d).sql
```

### Restoring from a backup

```bash
cat backup_YYYYMMDD.sql | docker exec -i mariadb mysql -u root -p"$(cat secrets/db_root_password.txt)" wordpress
```

### Backing up WordPress files (uploads, plugins, themes)

```bash
docker run --rm -v srcs_wordpress_data:/data -v $(pwd):/backup alpine tar czf /backup/wordpress_files_$(date +%Y%m%d).tar.gz -C /data .
```

---

## 7. Wiping everything and starting over

```bash
make fclean
```

This deletes:
- All containers and images.
- All volumes (WordPress and MariaDB data).
- The actual data directories on the host (`/home/<login>/data/`).

It does **not** delete `secrets/` or `.env` — those stay in place, ready for a clean rebuild via `make up`.

---

## 8. Common issues and quick fixes

| Issue | Quick fix |
|---|---|
| Site won't load, `Could not resolve host` | Check `/etc/hosts`: `cat /etc/hosts \| grep 42.fr` |
| `permission denied` when running `make` | `sudo usermod -aG docker $USER`, then log out/in |
| `502 Bad Gateway` page | `docker compose -f srcs/docker-compose.yml restart nginx wordpress` |
| `403 Forbidden` page | Check WordPress file permissions inside the container (`docker exec -it wordpress ls -la /var/www/wordpress`) |
| Forgot the admin password | Use the `wp user update` command above to reset it directly |
| A config file edit doesn't take effect | Make sure you rebuilt (`make down && make up`), not just `restart` |
