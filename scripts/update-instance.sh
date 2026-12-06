#!/usr/bin/env bash
# Move an instance to a new image and upgrade its Krioza modules.
#   sudo scripts/update-instance.sh <name> <image> [modules]
# New layout (customers/<name>): only for a new official Odoo image
# (odoo:20.0-<date>); code changes go through scripts/update-module.sh.
# Old layout: a krioza-odoo:<tag> image from scripts/build-image.sh.
#   modules default: every installed krioza_* / theme_krioza_* module
# Takes a backup first. After a theme upgrade the themes must be re-applied
# (see docs/NEW-MERCHANT.md, "after an update").
source "$(dirname "$0")/lib.sh"
need_root
NAME=${1:?usage: update-instance.sh <name> <image> [modules]}; IMAGE=${2:?image}; MODS=${3:-}
D=$(inst_dir "$NAME")
docker image inspect "$IMAGE" >/dev/null || die "image $IMAGE not found"

"$REPO_DIR/scripts/backup.sh" "$NAME"

if [[ -z "$MODS" ]]; then
    MODS=$(psql_admin -d "$NAME" -tAc \
        "select string_agg(name, ',') from ir_module_module where state='installed' and (name like 'krioza\_%' or name like 'theme\_krioza\_%')")
fi
OLD=$(grep '^KRIOZA_IMAGE=' "$D/instance.env" | cut -d= -f2)
sed -i "s|^KRIOZA_IMAGE=.*|KRIOZA_IMAGE=$IMAGE|" "$D/instance.env"
echo "image: $OLD -> $IMAGE"
if [[ -n "$MODS" ]]; then
    echo "upgrading: $MODS"
    "$REPO_DIR/scripts/odoo-run.sh" "$NAME" -u "$MODS"
else
    dc "$NAME" up -d
fi
echo "done. To roll back: set KRIOZA_IMAGE=$OLD in $D/instance.env and restore the backup."
