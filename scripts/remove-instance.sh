#!/usr/bin/env bash
# Remove an instance (e.g. the "restoretest" copy after a monthly restore
# test, or a customer who left). Takes a final backup first, which stays in
# /srv/krioza/removed/<name>-<stamp>/ with the instance folder.
#   sudo scripts/remove-instance.sh <name> [--yes]
source "$(dirname "$0")/lib.sh"
need_root
NAME=${1:?usage: remove-instance.sh <name> [--yes]}
valid_name "$NAME"
D=$(inst_dir "$NAME")
[[ -f "$D/instance.env" ]] || die "no instance '$NAME'"
echo "This removes '$NAME': container, database, files volume, nginx site. Domains: $(inst_get "$NAME" DOMAINS)"
if [[ "${2:-}" != "--yes" ]]; then
    read -r -p "Type the instance name ($NAME) to continue: " ans
    [[ "$ans" == "$NAME" ]] || die "cancelled"
fi
STAMP=$(date +%Y%m%d-%H%M%S)
OUT=$SRV/removed/$NAME-$STAMP
"$REPO_DIR/scripts/backup.sh" "$NAME" || die "final backup failed; nothing removed"
BK=$(find "$(backup_root "$NAME")" -mindepth 1 -maxdepth 1 -type d -name '20*' | sort | tail -1)
install -d -m 700 "$SRV/removed" "$OUT"
# new layout: the backups are inside the instance folder, which is kept below
is_customer "$NAME" || cp -a "$BK" "$OUT/final-backup"
dc "$NAME" down
docker volume rm "odoo-$NAME-data" >/dev/null || true
psql_admin <<SQL
DROP DATABASE IF EXISTS "$NAME";
DROP ROLE IF EXISTS "odoo_$NAME";
SQL
rm -f "/etc/nginx/sites-enabled/krioza-$NAME.conf"
[[ -f "/etc/nginx/sites-available/krioza-$NAME.conf" ]] && mv "/etc/nginx/sites-available/krioza-$NAME.conf" "$OUT/"
command -v nginx >/dev/null && nginx -t 2>/dev/null && systemctl reload nginx 2>/dev/null || true
mv "$D" "$OUT/instance"
echo "removed '$NAME'. Kept: $OUT (final backup + settings). Delete it when sure."
echo "Certificate (if any): sudo certbot delete --cert-name krioza-$NAME"
