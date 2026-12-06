#!/usr/bin/env bash
# Create a new Odoo instance (a customer, or the company site): its own
# PostgreSQL role + database, its folder, container, and nginx site.
#
#   sudo scripts/add-instance.sh <name> "<domain> [more domains]" [options]
#     --image odoo:<tag>          image to run (default: the official Odoo
#                                 image pinned in image/Dockerfile)
#     --workers N                 Odoo workers (default 2)
#     --mem 1500m                 container memory limit
#     --no-https                  skip nginx/certificate (DNS not ready yet);
#                                 run scripts/nginx-site.sh <name> later
#
# Makes /srv/krioza/customers/<name>/:
#   addons/ old-addons/ VERSIONS.md   owned by the login user (krioza): you
#                                     upload and edit code here
#   odoo.conf backups/                root only (passwords, customer data)
#   instance.env compose.yml          written by the scripts
# addons/ starts empty: copy the customer's modules in (or use
# scripts/new-customer.sh, which does everything). The database is created
# with only "base" installed.
source "$(dirname "$0")/lib.sh"
need_root

NAME=${1:-}; DOMAINS=${2:-}
[[ -n "$NAME" && -n "$DOMAINS" ]] || die "usage: add-instance.sh <name> \"<domains>\" [options]"
shift 2
valid_name "$NAME"
IMAGE=""; WORKERS=2; MEM=1500m; HTTPS=1
while [[ $# -gt 0 ]]; do
    case $1 in
        --image) IMAGE=$2; shift 2;;
        --workers) WORKERS=$2; shift 2;;
        --mem) MEM=$2; shift 2;;
        --no-https) HTTPS=0; shift;;
        *) die "unknown option $1";;
    esac
done
IMAGE=${IMAGE:-$(base_image)}
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "== pulling $IMAGE"; docker pull -q "$IMAGE"; }
id "$KRIOZA_USER" >/dev/null 2>&1 || die "login user '$KRIOZA_USER' does not exist (set KRIOZA_USER)"

D=$CUST_ROOT/$NAME
[[ -e "$D" || -e "$LEGACY_ROOT/$NAME" ]] && die "instance '$NAME' already exists"
docker ps --format '{{.Names}}' | grep -qx krioza-postgres || die "postgres is not running (docker compose -f compose/postgres.yml ... up -d)"

HTTP_PORT=$(next_port); WS_PORT=$((HTTP_PORT + 1))
DB_NAME=$NAME; DB_USER="odoo_$NAME"; DB_PASSWORD=$(randpw); ADMIN_PASSWD=$(randpw)
ADDONS_PATH=/mnt/extra-addons

echo "== database $DB_NAME (role $DB_USER)"
psql_admin <<SQL
CREATE ROLE "$DB_USER" LOGIN PASSWORD '$DB_PASSWORD' NOSUPERUSER NOCREATEDB NOCREATEROLE CONNECTION LIMIT 40;
CREATE DATABASE "$DB_NAME" OWNER "$DB_USER" ENCODING 'UTF8' TEMPLATE template0 LC_COLLATE 'C' LC_CTYPE 'C.UTF-8';
REVOKE CONNECT, TEMPORARY ON DATABASE "$DB_NAME" FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE "$DB_NAME" TO "$DB_USER";
SQL

echo "== files in $D"
open_layout
# the folder: root, the login user may enter and list it (to reach addons/)
install -d -m 750 -o root -g "$KRIOZA_USER" "$D"
install -d -m 700 "$D/backups"
install -d -m 755 -o "$KRIOZA_USER" -g "$KRIOZA_USER" "$D/addons" "$D/old-addons"
umask 077
cat > "$D/instance.env" <<ENV
NAME=$NAME
DOMAINS="$DOMAINS"
KRIOZA_IMAGE=$IMAGE
HTTP_PORT=$HTTP_PORT
WS_PORT=$WS_PORT
MEM_LIMIT=$MEM
ENV
chmod 640 "$D/instance.env"; chgrp "$KRIOZA_USER" "$D/instance.env"
export NAME DB_NAME DB_USER DB_PASSWORD ADMIN_PASSWD WORKERS ADDONS_PATH
envsubst '${NAME} ${DB_NAME} ${DB_USER} ${DB_PASSWORD} ${ADMIN_PASSWD} ${WORKERS} ${ADDONS_PATH}' \
    < "$REPO_DIR/templates/odoo.conf" > "$D/odoo.conf"
# Secrets: readable by root and by the "odoo" user inside the container
# (its group id), not by the login user, VS Code or WinSCP.
ODOO_GID=$(docker run --rm --entrypoint id "$IMAGE" -g odoo)
chown "root:$ODOO_GID" "$D/odoo.conf"; chmod 640 "$D/odoo.conf"
cp "$REPO_DIR/templates/instance-compose.yml" "$D/compose.yml"
chmod 644 "$D/compose.yml"
cat > "$D/VERSIONS.md" <<MD
# $NAME: what runs here

Domains: $DOMAINS
Odoo image: $IMAGE

Add a line after every change (scripts/update-module.sh does it for you).

| When | What |
|---|---|
MD
chown "$KRIOZA_USER:$KRIOZA_USER" "$D/VERSIONS.md"; chmod 644 "$D/VERSIONS.md"
versions_log "$NAME" "created (image $IMAGE)"
install -d -m 755 -o "$KRIOZA_USER" -g "$KRIOZA_USER" "/home/$KRIOZA_USER/incoming" "/home/$KRIOZA_USER/incoming/$NAME"

echo "== initialise database (base module)"
dc "$NAME" run --rm odoo odoo -d "$DB_NAME" -i base --stop-after-init --no-http

echo "== start container odoo-$NAME"
dc "$NAME" up -d

if [[ $HTTPS -eq 1 ]]; then
    "$REPO_DIR/scripts/nginx-site.sh" "$NAME"
else
    echo "nginx skipped. Odoo is on 127.0.0.1:$HTTP_PORT (ssh tunnel to test)."
fi

echo
echo "Instance '$NAME' is up. Master password and DB password are in $D/odoo.conf (root only)."
echo "Code goes in $D/addons/ (uploads: ~/incoming/$NAME/). Next: scripts/new-customer.sh does modules + theme,"
echo "or by hand: scripts/odoo-run.sh $NAME -i website_sale --load-language=ar_001"
