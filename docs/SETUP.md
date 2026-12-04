# First-time setup (Hostinger VPS, Ubuntu 24.04)

Each step is run by hand and checked before the next one.

## 1. Base system (as root)
```bash
ssh root@<server-ip>
git clone https://github.com/AbdallatifTiyah/krioza-server.git /opt/krioza-server
cd /opt/krioza-server
bash scripts/server-setup.sh
```
Then, **in a second terminal**, check the admin user works with your key:
```bash
ssh krioza@<server-ip>
sudo whoami     # -> root
```
Only if that works, lock SSH down (root login and passwords off):
```bash
sudo bash /opt/krioza-server/scripts/server-setup.sh --harden-ssh
```
From now on: `ssh krioza@<server-ip>` and `sudo`.

## 2. Read access to the private addon repos
One read-only deploy key per repo (GitHub allows a deploy key on one repo only):
```bash
sudo ssh-keygen -t ed25519 -N "" -f /root/.ssh/krioza-themes -C krioza-server-themes
sudo ssh-keygen -t ed25519 -N "" -f /root/.ssh/krioza-api    -C krioza-server-api
sudo cat /root/.ssh/krioza-themes.pub /root/.ssh/krioza-api.pub
```
Add each `.pub` in GitHub: repo → Settings → Deploy keys → Add (read only):
`krioza-odoo-themes` gets `krioza-themes.pub`, `krioza-merchant-api` gets `krioza-api.pub`.
Then:
```bash
sudo tee -a /root/.ssh/config >/dev/null <<'EOF'
Host github.com-krioza-themes
  HostName github.com
  IdentityFile /root/.ssh/krioza-themes
  IdentitiesOnly yes
Host github.com-krioza-api
  HostName github.com
  IdentityFile /root/.ssh/krioza-api
  IdentitiesOnly yes
EOF
sudo ssh -T git@github.com-krioza-themes   # "successfully authenticated"
```
(The krioza-server repo itself is cloned the same way if it stays private:
a third deploy key, or clone with a fine-grained read-only token once.)

## 3. PostgreSQL and the image
```bash
cd /opt/krioza-server
sudo docker compose -f compose/postgres.yml --env-file /srv/krioza/postgres.env up -d
sudo docker ps            # krioza-postgres healthy
sudo scripts/build-image.sh            # themes master + api main
sudo docker images krioza-odoo
```

## 4. DNS
At the DNS host of krioza.com (currently Microsoft 365) add A records to the
server IP for every name you will use, e.g. `demo`, `www`, `@`, `hub`.
Check: `dig +short demo.krioza.com` returns the server IP.

## 5. First instances
```bash
echo "you@example.com" | sudo tee /srv/krioza/letsencrypt-email   # for certificate expiry mails
sudo scripts/add-instance.sh demo "demo.krioza.com"
sudo scripts/add-instance.sh site "krioza.com www.krioza.com"
```
Then install modules (see NEW-MERCHANT.md) and open https://demo.krioza.com.

## 6. Backups and monitoring
```bash
echo '15 3 * * * root /opt/krioza-server/scripts/backup.sh >> /var/log/krioza-backup.log 2>&1' | sudo tee /etc/cron.d/krioza-backup
sudo scripts/backup.sh      # test once
```
Cloudflare R2: `sudo rclone config` → new remote named `r2`, type S3,
provider Cloudflare, with an R2 API token limited to the backup bucket.
External uptime check (UptimeRobot / Uptime Kuma elsewhere) on
`https://<domain>/web/health`.
