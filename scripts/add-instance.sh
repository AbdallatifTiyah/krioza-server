#!/usr/bin/env bash
# Create a new Odoo instance (site, demo, or a merchant): its own PostgreSQL
# role + database, config, container, and nginx site.
#
#   sudo scripts/add-instance.sh <name> "<domain> [more domains]" [options]
#     --image krioza-odoo:<tag>   image to run (default: newest krioza-odoo)
#     --workers N                 Odoo workers (default 2)
#     --mem 1500m                 container memory limit
#     --no-https                  skip nginx/certificate (DNS not ready yet);
#                                 run scripts/nginx-site.sh <name> later
#
# Example: sudo scripts/add-instance.sh demo "demo.krioza.com fashion.krioza.com"
# The database is created empty; install modules with scripts/odoo-run.sh
# (see docs/NEW-MERCHANT.md).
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
if [[ -z "$IMAGE" ]]; then
    IMAGE=$(docker images krioza-odoo --format '{{.Repository}}:{{.Tag}}' | head -1)
    [[ -n "$IMAGE" ]] || die "no krioza-odoo image; run scripts/build-image.sh first"
fi

D=$(inst_dir "$NAME")
[[ -e "$D" ]] && die "instance '$NAME' already exists at $D"
docker ps --format '{{.Names}}' | grep -qx krioza-postgres || die "postgres is not running (docker compose -f compose/postgres.yml ... up -d)"

HTTP_PORT=$(next_port); WS_PORT=$((HTTP_PORT + 1))
DB_NAME=$NAME; DB_USER="odoo_$NAME"; DB_PASSWORD=$(randpw); ADMIN_PASSWD=$(randpw)

echo "== database $DB_NAME (role $DB_USER)"
psql_admin <<SQL
CREATE ROLE "$DB_USER" LOGIN PASSWORD '$DB_PASSWORD' NOSUPERUSER NOCREATEDB NOCREATEROLE CONNECTION LIMIT 40;
CREATE DATABASE "$DB_NAME" OWNER "$DB_USER" ENCODING 'UTF8' TEMPLATE template0 LC_COLLATE 'C' LC_CTYPE 'C.UTF-8';
REVOKE CONNECT, TEMPORARY ON DATABASE "$DB_NAME" FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE "$DB_NAME" TO "$DB_USER";
SQL

echo "== files in $D"
umask 077
install -d -m 700 "$D"
cat > "$D/instance.env" <<EOF
NAME=$NAME
DOMAINS="$DOMAINS"
KRIOZA_IMAGE=$IMAGE
HTTP_PORT=$HTTP_PORT
WS_PORT=$WS_PORT
MEM_LIMIT=$MEM
EOF
export NAME DB_NAME DB_USER DB_PASSWORD ADMIN_PASSWD WORKERS
envsubst '${NAME} ${DB_NAME} ${DB_USER} ${DB_PASSWORD} ${ADMIN_PASSWD} ${WORKERS}' \
    < "$REPO_DIR/templates/odoo.conf" > "$D/odoo.conf"
# Odoo runs as the non-root "odoo" user in the container and must read it;
# the 700 folder keeps it private on the host.
chmod 644 "$D/odoo.conf"
cp "$REPO_DIR/templates/instance-compose.yml" "$D/compose.yml"
chmod 600 "$D/compose.yml"

echo "== initialise database (base module)"
# Same flags as the local install in DEPLOY_CUSTOMER.md (no demo data flag).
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
echo "Next: install modules, e.g. scripts/odoo-run.sh $NAME -i website_sale --load-language=ar_001"
