# Customers: add, update a module, roll back, restore

Layout (Arabic guide #2, "every customer in its own folder"): every customer
runs the **official Odoo image**; their Krioza code lives in
`/srv/krioza/customers/<name>/addons/` (mounted read-only in the container).
No code is shared between customers. GitHub keeps the master copies; the
server keeps them in `/opt/krioza-src/{k-themes,k-api}` (copied from the laptop,
the server has no GitHub access).

```
/srv/krioza/customers/<name>/
  addons/        the customer's modules (you: krioza, read/write; Odoo: read only)
  old-addons/    previous versions, kept for roll-back
  VERSIONS.md    one line per change (the scripts write it)
  backups/       root only
  odoo.conf      root only (passwords)
  instance.env compose.yml
~krioza/incoming/<name>/   uploads land here first (scp / WinSCP)
```

## Add a customer
1. DNS: the customer's domain → A record to the server.
2. One command (instance, modules, theme applied, random admin password printed):
   ```bash
   sudo scripts/new-customer.sh shop1 "shop1.krioza.com" --theme fashion          # website only
   sudo scripts/new-customer.sh shop2 "shop2.com www.shop2.com" --theme market --app --stock
   ```
   Options: `--app` (merchant app module), `--stock`, `--size-guide`, `--no-https` (DNS not ready).
   Never put `krioza_demo_data` or `krioza_merchant_demo` at a real customer.
3. The rest by hand, DEPLOY_CUSTOMER.md sections 2 and 4-9 (company, logo, products, delivery, pages, test order).

Capacity rule (hosting plan): KVM 4 = site + demo + 3 to 5 small customers.

## Update one module at one customer
```bash
# laptop:  scp -r krioza_merchant_api krioza:incoming/shop1/
sudo scripts/update-module.sh shop1 krioza_merchant_api --note "QR sign-in"
```
Backup → old code to `old-addons/` → new code → `odoo -u` → line in VERSIONS.md.
If the upgrade fails, the old code goes back by itself and the restore command is printed.
New module for this customer: add `--install`. Customer-only changes go in a
module `krioza_c_<name>_custom` that inherits the theme (guide #2, section 10).

**Roll back** to the previous version:
```bash
ls /srv/krioza/customers/shop1/old-addons/
sudo scripts/update-module.sh shop1 krioza_merchant_api --from /srv/krioza/customers/shop1/old-addons/krioza_merchant_api-20261206-103000
```
If the data must go back too: `sudo scripts/restore.sh shop1 <stamp of the backup taken just before>`.

**Same theme fix for every customer that uses it**: loop over `customers/*/addons/<theme>` and run `update-module.sh` for each, checking each site before the next (guide #2, section 10).

## Odoo itself (new official image)
Change `ODOO_TAG` in `image/Dockerfile`, then per customer:
`sudo scripts/update-instance.sh shop1 odoo:20.0-<date>` (backup + switch + upgrade of the Krioza modules).

## The demo: move it to the new layout (once)
```bash
sudo scripts/migrate-to-customers.sh demo --check   # shows what will happen
sudo scripts/migrate-to-customers.sh demo
```
Takes a backup, copies the code out of the image the demo runs today (exactly the same code),
starts the demo from `customers/demo/` on the official image, checks it, and rolls back by itself if it
does not come up. The database is not touched. About 1 minute of downtime. Tested on a copy: shop,
theme CSS, merchant API login all worked after the move.

## Backups and restore
See docs/BACKUPS.md.

## Remove an instance
`sudo scripts/remove-instance.sh <name>` (final backup kept in `/srv/krioza/removed/`).
