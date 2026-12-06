# Backups: nightly, encrypted, off the server

What is saved, every night at 03:15 (server time, UTC) and before every change:

| File | What |
|---|---|
| `<name>.dump` | the database (orders, products, customers, settings) |
| `<name>-filestore.tgz` | images and attachments |
| `<name>-addons.tgz` | the code in `customers/<name>/addons` + `VERSIONS.md` |
| `_server/server-config.tgz` | passwords and settings of every instance, PostgreSQL password, nginx sites, certificates, backup cron (nightly run only) |

Local copies: `customers/<name>/backups/<stamp>/` (old layout: `/srv/krioza/backups/<name>/<stamp>/`), 7 days, always at least the newest 3.
Off-site copies: an S3 bucket (Cloudflare R2 by default), **encrypted on the server before upload** (rclone crypt: contents and file names), 30 days.

Tested end to end on a copy of this setup (Odoo 20 official image, PostgreSQL 16, rclone 1.60 like Ubuntu 24.04): nightly run, restore one instance from the bucket, restore into another instance, failed module update with automatic code roll-back, and a full disaster: the server wiped and rebuilt from the bucket alone with `restore-server.sh`.

## 1. Bucket (once, in the browser)

Cloudflare R2 (the hosting plan's choice): free up to 10 GB stored per month, no fee for downloads. Our backups are a few MB per shop. Cloudflare usually asks for a payment method before it turns R2 on, even for the free tier.

1. dash.cloudflare.com → **R2 Object Storage** → turn it on.
2. **Create bucket** → name `krioza-backups`, location: Automatic (or Europe). Keep it private (no public access).
3. R2 → **Manage API tokens** → **Create API token** → permission **Object Read & Write**, only bucket `krioza-backups`. Copy: **Access Key ID**, **Secret Access Key**, and the **Account ID** (on the R2 overview page).

Any S3-compatible storage works the same way (answer `Other` in step 2 and give its endpoint).

## 2. Connect the server (once)

```bash
cd /opt/krioza-server
sudo scripts/setup-offsite.sh           # asks for the values from step 1
```
It tests the bucket (upload, read back, delete) and prints **two encryption passwords once**. Save them in a password manager AND on paper. Without them nobody can open the backups. Cloudflare cannot help, and neither can a new server.

```bash
sudo scripts/install-backup-cron.sh     # nightly 03:15 server time
sudo scripts/backup.sh                  # first run now
sudo scripts/backup-status.sh           # newest local + off-site copy per instance
```

Optional alert: set `HEALTHCHECK_URL=https://hc-ping.com/<id>` in `/srv/krioza/backup.env` (free healthchecks.io check, daily period); it emails you when a night is missed or fails.

## 3. Restore

```bash
sudo scripts/restore.sh shop1 --list                 # local backups
sudo scripts/restore.sh shop1 --list --offsite       # off-site backups
sudo scripts/restore.sh shop1 20261206-031500        # put one back (asks to type the name)
sudo scripts/restore.sh shop1 20261206-031500 --offsite --with-code
```
Before overwriting, `restore.sh` backs up the current state, so a wrong restore can be undone the same way.

**Monthly test** (on the real server, takes ~5 minutes, touches nothing live):
```bash
sudo scripts/add-instance.sh restoretest "restoretest.local" --no-https
sudo cp -r /srv/krioza/customers/demo/addons/. /srv/krioza/customers/restoretest/addons/
sudo scripts/restore.sh restoretest <stamp> --from demo --offsite --yes --no-safety
curl -s -H "Host: demo.krioza.com" http://127.0.0.1:$(sudo grep HTTP_PORT /srv/krioza/customers/restoretest/instance.env | cut -d= -f2)/shop | grep -c product
sudo scripts/remove-instance.sh restoretest
```
A copy restored with `--from` gets a new database id and has scheduled jobs and mail servers switched off.

## 4. The whole server is gone

On a new Ubuntu 24.04 server:
1. `scripts/server-setup.sh` (docs/SETUP.md), copy this repo to `/opt/krioza-server`.
2. `sudo scripts/setup-offsite.sh --recover` → bucket keys + the two saved passwords. It lists the old server's name (e.g. `srv2232052`).
3. `sudo scripts/restore-server.sh srv2232052` → settings, PostgreSQL, every customer (database, files, code), nginx, certificates, cron.
4. DNS A records → the new IP. Check every site and the app. `sudo scripts/backup.sh`.

Instances still in the old layout (code inside a `krioza-odoo` image) are listed as "by hand": migrate them with `scripts/migrate-to-customers.sh` first so this never happens.
