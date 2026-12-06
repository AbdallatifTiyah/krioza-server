# krioza-server

Everything needed to run Krioza's Odoo 20 hosting on the Hostinger VPS
(KVM 4, Ubuntu 24.04, Paris): one Docker image with the Krioza addons, one
container per instance (company site, demo, each merchant), one shared
PostgreSQL 16, nginx in front with Let's Encrypt HTTPS.

**No secrets in this repo.** Passwords are generated on the server and live in
`/srv/krioza/` (root only).

## Layout

Every customer runs the **official Odoo image**; their own copy of the Krioza
modules lives in their folder (`customers/<name>/addons`, mounted read-only).
No GitHub Actions, no code shared between customers. See docs/NEW-MERCHANT.md.

| Path | What |
|---|---|
| `compose/postgres.yml` | shared PostgreSQL 16, not exposed outside Docker |
| `templates/` | per-instance compose, `odoo.conf`, nginx site, nginx shared config |
| `scripts/server-setup.sh` | one-time VPS setup: updates, admin user, firewall, fail2ban, swap, Docker, nginx, certbot |
| `scripts/new-customer.sh` | new customer in one go: instance + their modules + theme applied |
| `scripts/add-instance.sh` | the instance only: DB role + database, folder, container, HTTPS site |
| `scripts/update-module.sh` | new version (or roll-back) of one module at one customer, with backup and auto roll-back |
| `scripts/migrate-to-customers.sh` | one-time move of an old-layout instance (the demo) to its own folder |
| `scripts/nginx-site.sh` | certificate + nginx site for an instance (after DNS points here) |
| `scripts/odoo-run.sh` | install/upgrade modules or open an Odoo shell on one instance |
| `scripts/update-instance.sh` | switch an instance to a new Odoo image, upgrade Krioza modules |
| `scripts/backup.sh` | database + files + code per instance, server settings; encrypted off-site copy |
| `scripts/setup-offsite.sh`, `install-backup-cron.sh`, `backup-status.sh` | off-site bucket, nightly cron, status |
| `scripts/restore.sh`, `restore-server.sh` | restore one instance / rebuild a whole new server from the bucket |
| `scripts/remove-instance.sh` | remove an instance (final backup kept) |
| `scripts/build-image.sh`, `image/Dockerfile` | old layout only (code baked in an image); `ODOO_TAG` there pins the official image for everyone |
| `docs/SETUP.md`, `docs/NEW-MERCHANT.md`, `docs/BACKUPS.md` | step by step |

## On the server

```
/opt/krioza-server/                  this repo (copied from the laptop)
/opt/krioza-src/{k-themes,k-api}     master copies of the modules
/srv/krioza/postgres.env             postgres superuser password (root only)
/srv/krioza/backup.env               off-site settings (root only)
/srv/krioza/customers/<name>/        addons/ old-addons/ VERSIONS.md (krioza), odoo.conf backups/ (root)
/srv/krioza/instances/<name>/        old layout (demo until migrated)
/home/krioza/incoming/<name>/        uploads land here
```

Ports: each instance gets `127.0.0.1:81x0` (HTTP) and `81x1` (websocket);
only nginx (80/443) and SSH are open to the internet.

## Sources followed

- Official image: https://hub.docker.com/_/odoo and https://github.com/odoo/docker (20.0: Ubuntu noble base, Odoo nightly .deb, wkhtmltopdf 0.12.6.1)
- Odoo 20 requirements: https://www.odoo.com/documentation/20.0/administration/on_premise/source.html (Python 3.12+, PostgreSQL 16+, no `postgres` role for Odoo)
- Packages: https://www.odoo.com/documentation/20.0/administration/on_premise/packages.html (Ubuntu 24.04 supported)
- Docker Engine on Ubuntu: https://docs.docker.com/engine/install/ubuntu/
- Krioza hosting plan (project files): sizing, workers, memory limits, nightly R2 backups
