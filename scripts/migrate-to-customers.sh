#!/usr/bin/env bash
# One-time: move an instance from the old layout (code baked into a
# krioza-odoo image, folder /srv/krioza/instances/<name>) to the new one
# (official Odoo image + code in /srv/krioza/customers/<name>/addons).
#
#   sudo scripts/migrate-to-customers.sh <name> [--check]
#     --check   only show what would happen
#
# Nothing changes in the database. The code is copied out of the image the
# instance runs today, so it is exactly the same code, only in a folder.
# Steps: backup -> new folder -> stop old container -> start from the new
# folder -> health check. If the new one does not come up, it rolls back by
# itself. The old folder stays as instances/.migrated-<name>-<stamp>.
source "$(dirname "$0")/lib.sh"
need_root
NAME=${1:?usage: migrate-to-customers.sh <name> [--check]}; CHECK=0
[[ "${2:-}" == "--check" ]] && CHECK=1
valid_name "$NAME"
OLD_D=$LEGACY_ROOT/$NAME; NEW_D=$CUST_ROOT/$NAME
[[ -f "$OLD_D/instance.env" ]] || die "no old-layout instance at $OLD_D"
[[ -e "$NEW_D" ]] && die "$NEW_D already exists"
id "$KRIOZA_USER" >/dev/null 2>&1 || die "login user '$KRIOZA_USER' does not exist"
OLD_IMG=$(grep '^KRIOZA_IMAGE=' "$OLD_D/instance.env" | cut -d= -f2)
NEW_IMG=$(base_image)
docker image inspect "$OLD_IMG" >/dev/null || die "image $OLD_IMG not found"
docker image inspect "$NEW_IMG" >/dev/null 2>&1 || docker pull -q "$NEW_IMG"

# The old image must be the new one + addons: same Odoo, so no upgrade needed.
base_layers=$(docker image inspect -f '{{range .RootFS.Layers}}{{.}} {{end}}' "$NEW_IMG")
old_layers=$(docker image inspect -f '{{range .RootFS.Layers}}{{.}} {{end}}' "$OLD_IMG")
[[ "$old_layers" == "$base_layers"* ]] \
    || die "$OLD_IMG is not built on $NEW_IMG (different Odoo build). Set ODOO_TAG in image/Dockerfile to the tag it was built from."
MODS=$(docker run --rm --entrypoint ls "$OLD_IMG" /opt/krioza/addons | tr '\n' ' ')
echo "instance:  $NAME"
echo "image:     $OLD_IMG  ->  $NEW_IMG (same Odoo, verified by layers)"
echo "modules:   $MODS"
echo "folder:    $OLD_D  ->  $NEW_D"
[[ $CHECK -eq 1 ]] && { echo "(check only, nothing changed)"; exit 0; }

STAMP=$(date +%Y%m%d-%H%M%S)
echo "== backup"
"$REPO_DIR/scripts/backup.sh" "$NAME" || die "backup failed; nothing changed"

echo "== new folder $NEW_D"
open_layout
install -d -m 750 -o root -g "$KRIOZA_USER" "$NEW_D"
install -d -m 700 "$NEW_D/backups"
install -d -m 755 -o "$KRIOZA_USER" -g "$KRIOZA_USER" "$NEW_D/old-addons"
CID=$(docker create "$OLD_IMG")
docker cp -q "$CID:/opt/krioza/addons" "$NEW_D/addons"
docker rm -f "$CID" >/dev/null
fix_code_perms "$NEW_D/addons"
sed "s|^KRIOZA_IMAGE=.*|KRIOZA_IMAGE=$NEW_IMG|" "$OLD_D/instance.env" > "$NEW_D/instance.env"
chmod 640 "$NEW_D/instance.env"; chgrp "$KRIOZA_USER" "$NEW_D/instance.env"
sed 's|^addons_path *=.*|addons_path = /mnt/extra-addons|' "$OLD_D/odoo.conf" > "$NEW_D/odoo.conf"
ODOO_GID=$(docker run --rm --entrypoint id "$NEW_IMG" -g odoo)
chown "root:$ODOO_GID" "$NEW_D/odoo.conf"; chmod 640 "$NEW_D/odoo.conf"
cp "$REPO_DIR/templates/instance-compose.yml" "$NEW_D/compose.yml"; chmod 644 "$NEW_D/compose.yml"
THEMES_REF=$(docker image inspect -f '{{index .Config.Labels "org.krioza.themes_ref"}}' "$OLD_IMG")
API_REF=$(docker image inspect -f '{{index .Config.Labels "org.krioza.api_ref"}}' "$OLD_IMG")
{
    echo "# $NAME: what runs here"; echo
    echo "Domains: $(grep '^DOMAINS=' "$OLD_D/instance.env" | cut -d= -f2- | tr -d '"')"
    echo "Odoo image: $NEW_IMG"; echo
    echo "| When | What |"; echo "|---|---|"
    echo "| $(date '+%Y-%m-%d %H:%M') | moved from image $OLD_IMG (krioza-odoo-themes $THEMES_REF, krioza-merchant-api $API_REF) |"
    for m in "$NEW_D"/addons/*/; do
        echo "| $(date '+%Y-%m-%d %H:%M') | $(basename "$m") $(module_version "$m") |"
    done
} > "$NEW_D/VERSIONS.md"
chown "$KRIOZA_USER:$KRIOZA_USER" "$NEW_D/VERSIONS.md"; chmod 644 "$NEW_D/VERSIONS.md"
install -d -m 755 -o "$KRIOZA_USER" -g "$KRIOZA_USER" "/home/$KRIOZA_USER/incoming" "/home/$KRIOZA_USER/incoming/$NAME"
# backups taken before the move go along, so restore.sh finds them
if [[ -d "$SRV/backups/$NAME" ]]; then cp -a "$SRV/backups/$NAME/." "$NEW_D/backups/"; fi

rollback() {
    echo "!! rolling back to the old layout"
    docker compose --project-directory "$NEW_D" -f "$NEW_D/compose.yml" --env-file "$NEW_D/instance.env" down || true
    mv "$NEW_D" "$SRV/customers-failed-$NAME-$STAMP"
    docker compose --project-directory "$OLD_D" -f "$OLD_D/compose.yml" --env-file "$OLD_D/instance.env" up -d
    die "migration failed; $NAME runs as before from $OLD_D. Failed folder kept: $SRV/customers-failed-$NAME-$STAMP"
}

echo "== switch: stop old container, start from the new folder"
docker compose --project-directory "$OLD_D" -f "$OLD_D/compose.yml" --env-file "$OLD_D/instance.env" down
dc "$NAME" up -d || rollback
wait_healthy "$NAME" 240 || rollback
# the instance must still see all its installed modules
missing=$(psql_admin -d "$NAME" -tAc "select string_agg(name, ' ') from ir_module_module where state='installed' and (name like 'krioza%' or name like 'theme_krioza%')" \
    | tr ' ' '\n' | while read -r m; do [[ -n "$m" && ! -d "$NEW_D/addons/$m" ]] && echo "$m"; done || true)
[[ -z "$missing" ]] || { echo "installed but not in addons/: $missing"; rollback; }

mv "$OLD_D" "$LEGACY_ROOT/.migrated-$NAME-$STAMP"
echo
echo "done: $NAME now runs $NEW_IMG with code from $NEW_D/addons"
echo "check the sites in the browser and the app. To go back:"
echo "  sudo docker compose --project-directory $NEW_D -f $NEW_D/compose.yml --env-file $NEW_D/instance.env down"
echo "  sudo mv $NEW_D $SRV/customers-undone-$NAME && sudo mv $LEGACY_ROOT/.migrated-$NAME-$STAMP $OLD_D"
echo "  sudo docker compose --project-directory $OLD_D -f $OLD_D/compose.yml --env-file $OLD_D/instance.env up -d"
