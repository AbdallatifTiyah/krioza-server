#!/usr/bin/env bash
# Get a Let's Encrypt certificate for an instance's domains and enable its
# nginx site. Needs the domains' DNS A records pointing to this server first.
#   sudo LE_EMAIL=you@example.com scripts/nginx-site.sh <name>
source "$(dirname "$0")/lib.sh"
need_root
NAME=${1:?usage: nginx-site.sh <name>}
D=$(inst_dir "$NAME")
# shellcheck disable=SC1091
set -a; . "$D/instance.env"; set +a
: "${LE_EMAIL:=$(cat $SRV/letsencrypt-email 2>/dev/null || true)}"
[[ -n "$LE_EMAIL" ]] || die "set LE_EMAIL (or write it to $SRV/letsencrypt-email)"

AVAIL=/etc/nginx/sites-available/krioza-$NAME.conf
ENABLED=/etc/nginx/sites-enabled/krioza-$NAME.conf

if [[ ! -d /etc/letsencrypt/live/krioza-$NAME ]]; then
    echo "== temporary HTTP site for the certificate challenge"
    cat > "$AVAIL" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAINS;
    location /.well-known/acme-challenge/ { root /var/www/certbot; }
    location / { return 503; }
}
EOF
    ln -sf "$AVAIL" "$ENABLED"
    nginx -t
    systemctl reload nginx

    DARGS=(); for d in $DOMAINS; do DARGS+=(-d "$d"); done
    certbot certonly --webroot -w /var/www/certbot --cert-name "krioza-$NAME" \
        "${DARGS[@]}" --non-interactive --agree-tos -m "$LE_EMAIL"
fi

echo "== full nginx site"
export NAME DOMAINS HTTP_PORT WS_PORT
envsubst '${NAME} ${DOMAINS} ${HTTP_PORT} ${WS_PORT}' \
    < "$REPO_DIR/templates/nginx-instance.conf" > "$AVAIL"
ln -sf "$AVAIL" "$ENABLED"
nginx -t
systemctl reload nginx
echo "https://$(echo $DOMAINS | cut -d' ' -f1) -> odoo-$NAME"
