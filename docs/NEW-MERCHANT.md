# Instances: add, update, restore

Module steps follow `DEPLOY_CUSTOMER.md` in krioza-odoo-themes; only the way
commands are run differs (`scripts/odoo-run.sh <name> ...` instead of odoo-bin).

## Add a merchant
1. DNS: the merchant's domain (or `shop1.krioza.com`) → A record to the server.
2. Create the instance:
   ```bash
   sudo scripts/add-instance.sh shop1 "shop1.krioza.com"
   ```
3. Install modules (same order as DEPLOY_CUSTOMER.md section 1):
   ```bash
   sudo scripts/odoo-run.sh shop1 -i website_sale,delivery,payment_custom --load-language=ar_001
   sudo scripts/odoo-run.sh shop1 -i krioza_ps_setup,krioza_ps_features,krioza_website_base,theme_krioza_fashion
   sudo scripts/odoo-run.sh shop1 -i krioza_merchant_api          # mobile app
   ```
   Never install `krioza_demo_data` or `krioza_merchant_demo` on a merchant.
4. Apply the theme (DEPLOY_CUSTOMER.md section 3), in the Odoo shell:
   ```bash
   sudo scripts/odoo-run.sh shop1 shell
   ```
5. Set the website domain in Odoo (Website → Settings) to the merchant's domain.

Capacity rule (hosting plan): KVM 4 = site + demo + 3 to 5 small merchants.
Before the 6th, decide on KVM 8 or a second server.

## The demo
`krioza_demo` locally has 4 websites (fashion, street, beauty, market), each on
its own domain. On the server give the demo instance all its domains:
```bash
sudo scripts/add-instance.sh demo "demo.krioza.com fashion.krioza.com street.krioza.com beauty.krioza.com market.krioza.com"
```
Run `tools/clean_demo.sh` logic before showing it. Never upload the local `Krioza` database.

## Update (new addon code)
```bash
cd /opt/krioza-server && sudo git pull
sudo scripts/build-image.sh
sudo scripts/update-instance.sh shop1 krioza-odoo:<new tag>
```
After a theme upgrade, re-apply the theme (homepages go back to default
otherwise), then visit the main pages once to warm the asset cache.

## Restore a backup
```bash
B=/srv/krioza/backups/<date>
cd /opt/krioza-server && source scripts/lib.sh
dc shop1 stop
. /srv/krioza/postgres.env
docker exec -i krioza-postgres pg_restore -U "$POSTGRES_USER" -d shop1 --clean --if-exists --no-owner --role=odoo_shop1 < $B/shop1.dump
docker run --rm --user root --entrypoint sh -v odoo-shop1-data:/var/lib/odoo -v $B:/in $(grep ^KRIOZA_IMAGE= /srv/krioza/instances/shop1/instance.env | cut -d= -f2) \
  -c 'rm -rf /var/lib/odoo/filestore/shop1 && tar -xzf /in/shop1-filestore.tgz -C /var/lib/odoo && chown -R odoo:odoo /var/lib/odoo/filestore'
dc shop1 up -d
```
Test a restore into a throw-away instance once a month.
