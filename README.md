# krioza-server

Everything needed to run Krioza's Odoo 20 hosting on the Hostinger VPS
(KVM 4, Ubuntu 24.04, Paris): one Docker image with the Krioza addons, one
container per instance (company site, demo, each merchant), one shared
PostgreSQL 16, nginx in front with Let's Encrypt HTTPS.

**No secrets in this repo.** Passwords are generated on the server and live in
`/srv/krioza/` (root only).

## Layout

| Path | What |
|---|---|
| `image/Dockerfile` | `odoo:20.0-<date>` (official image) + Krioza addons in `/opt/krioza/addons` |
| `compose/postgres.yml` | shared PostgreSQL 16, not exposed outside Docker |
| `templates/` | per-instance compose, `odoo.conf`, nginx site, nginx shared config |
| `scripts/server-setup.sh` | one-time VPS setup: updates, admin user, firewall, fail2ban, swap, Docker, nginx, certbot |
| `scripts/build-image.sh` | clone the themes + merchant-api repos, build `krioza-odoo:<tag>` |
| `scripts/add-instance.sh` | new instance: DB role + database, config, container, HTTPS site |
| `scripts/nginx-site.sh` | certificate + nginx site for an instance (after DNS points here) |
| `scripts/odoo-run.sh` | install/upgrade modules or open an Odoo shell on one instance |
| `scripts/update-instance.sh` | backup, switch to a new image, upgrade Krioza modules |
| `scripts/backup.sh` | nightly pg_dump + filestore, 7 days local, optional copy to Cloudflare R2 |
| `docs/SETUP.md` | first-time setup, step by step |
| `docs/NEW-MERCHANT.md` | adding a merchant, updating, restoring |

## On the server

```
/opt/krioza-server/            this repo
/srv/krioza/postgres.env       postgres superuser password (generated)
/srv/krioza/instances/<name>/  instance.env, odoo.conf (secrets), compose.yml
/srv/krioza/backups/<date>/    local backups
```

Ports: each instance gets `127.0.0.1:81x0` (HTTP) and `81x1` (websocket);
only nginx (80/443) and SSH are open to the internet.

## Sources followed

- Official image: https://hub.docker.com/_/odoo and https://github.com/odoo/docker (20.0: Ubuntu noble base, Odoo nightly .deb, wkhtmltopdf 0.12.6.1)
- Odoo 20 requirements: https://www.odoo.com/documentation/20.0/administration/on_premise/source.html (Python 3.12+, PostgreSQL 16+, no `postgres` role for Odoo)
- Packages: https://www.odoo.com/documentation/20.0/administration/on_premise/packages.html (Ubuntu 24.04 supported)
- Docker Engine on Ubuntu: https://docs.docker.com/engine/install/ubuntu/
- Krioza hosting plan (project files): sizing, workers, memory limits, nightly R2 backups
