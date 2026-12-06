#!/usr/bin/env bash
# One-time setup of a fresh Ubuntu 24.04 VPS for Krioza. Run as root:
#   bash scripts/server-setup.sh            # base setup (safe to re-run)
#   bash scripts/server-setup.sh --harden-ssh
#       only AFTER you logged in as the admin user with your SSH key in a
#       second terminal: turns off root login and password login.
set -euo pipefail

ADMIN_USER="${ADMIN_USER:-krioza}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SWAP_SIZE="${SWAP_SIZE:-4G}"

[[ $EUID -eq 0 ]] || { echo "run as root"; exit 1; }
. /etc/os-release
[[ "$VERSION_ID" == "24.04" ]] || echo "WARNING: tested on Ubuntu 24.04, this is $PRETTY_NAME"

if [[ "${1:-}" == "--harden-ssh" ]]; then
    [[ -s /home/$ADMIN_USER/.ssh/authorized_keys ]] || { echo "no key for $ADMIN_USER, refusing"; exit 1; }
    cat > /etc/ssh/sshd_config.d/10-krioza.conf <<EOF
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
AllowUsers $ADMIN_USER
EOF
    sshd -t && systemctl reload ssh
    echo "SSH hardened: only $ADMIN_USER with a key. Keep your current session open and test a new login."
    exit 0
fi

export DEBIAN_FRONTEND=noninteractive
echo "== packages"
apt-get update
apt-get -y upgrade
apt-get install -y ca-certificates curl gnupg git ufw fail2ban unattended-upgrades \
    nginx certbot gettext-base htop jq rclone

echo "== timezone"
timedatectl set-timezone Asia/Hebron || true

echo "== automatic security updates"
dpkg-reconfigure -f noninteractive unattended-upgrades

echo "== admin user $ADMIN_USER"
if ! id "$ADMIN_USER" &>/dev/null; then
    adduser --disabled-password --gecos "" "$ADMIN_USER"
    usermod -aG sudo "$ADMIN_USER"
fi
if [[ -s /root/.ssh/authorized_keys && ! -s /home/$ADMIN_USER/.ssh/authorized_keys ]]; then
    install -d -m 700 -o "$ADMIN_USER" -g "$ADMIN_USER" /home/$ADMIN_USER/.ssh
    install -m 600 -o "$ADMIN_USER" -g "$ADMIN_USER" /root/.ssh/authorized_keys /home/$ADMIN_USER/.ssh/authorized_keys
fi
echo "$ADMIN_USER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-krioza && chmod 440 /etc/sudoers.d/90-krioza

echo "== firewall (ssh, http, https only)"
ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable
# Note: Docker writes its own iptables rules for published ports and skips ufw.
# That is why every container port here is published on 127.0.0.1 only.

echo "== fail2ban (sshd)"
systemctl enable --now fail2ban

echo "== swap $SWAP_SIZE"
if ! swapon --show | grep -q /swapfile; then
    fallocate -l "$SWAP_SIZE" /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
    grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
sysctl -w vm.swappiness=10 >/dev/null
echo 'vm.swappiness=10' > /etc/sysctl.d/90-krioza.conf

echo "== docker (official apt repo, docs.docker.com/engine/install/ubuntu)"
if ! command -v docker &>/dev/null; then
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${UBUNTU_CODENAME} stable" \
        > /etc/apt/sources.list.d/docker.list
    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
mkdir -p /etc/docker
[[ -f /etc/docker/daemon.json ]] || cat > /etc/docker/daemon.json <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": {"max-size": "20m", "max-file": "5"},
  "live-restore": true
}
EOF
systemctl enable --now docker
systemctl restart docker
usermod -aG docker "$ADMIN_USER"
docker network inspect krioza &>/dev/null || docker network create krioza

echo "== nginx base config"
install -m 644 "$REPO_DIR/templates/nginx-common.conf" /etc/nginx/conf.d/krioza-common.conf
install -m 644 "$REPO_DIR/templates/nginx-snippets/"*.conf /etc/nginx/snippets/
mkdir -p /var/www/certbot /var/cache/nginx/krioza
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx
# certbot (Ubuntu package) installs a renew timer; reload nginx after renewals:
mkdir -p /etc/letsencrypt/renewal-hooks/deploy
printf '#!/bin/sh\nsystemctl reload nginx\n' > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh
chmod +x /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh

echo "== data folders"
install -d -m 700 /srv/krioza/instances /srv/krioza/backups
# 711: the login user may pass through to customers/<name>/addons, nothing else
install -d -m 711 /srv/krioza && chmod 711 /srv/krioza
install -d -m 755 /srv/krioza/customers
if [[ ! -f /srv/krioza/postgres.env ]]; then
    umask 077
    printf 'POSTGRES_USER=krioza_admin\nPOSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 24)" > /srv/krioza/postgres.env
    echo "created /srv/krioza/postgres.env (random password, root-only)"
fi

echo "== done. Next: log in as $ADMIN_USER with your key in a NEW terminal, then run --harden-ssh"
