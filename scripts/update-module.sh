#!/usr/bin/env bash
# Put a new version of ONE module at ONE customer (new layout).
#
#   sudo scripts/update-module.sh <name> <module> [--from DIR] [--install] [--note "why"]
#     --from DIR   the new module folder (default ~krioza/incoming/<name>/<module>)
#     --install    the module is new for this customer: -i instead of -u
#     --note TEXT  goes into VERSIONS.md
#
# Steps: backup (database + files) -> current code to old-addons/<module>-<stamp>
# -> new code into addons/ -> Odoo upgrade (-u) -> VERSIONS.md line.
# If the upgrade fails, the old code is put back automatically and the exact
# restore command for the database is printed.
#
# Roll back later to an older version: point --from at it, e.g.
#   sudo scripts/update-module.sh shop1 krioza_merchant_api \
#        --from /srv/krioza/customers/shop1/old-addons/krioza_merchant_api-20261206-1030
source "$(dirname "$0")/lib.sh"
need_root
NAME=${1:?usage: update-module.sh <name> <module> [--from DIR] [--install] [--note TEXT]}
MOD=${2:?module name}; shift 2
valid_name "$NAME"
[[ "$MOD" =~ ^[a-z][a-z0-9_]+$ ]] || die "bad module name: $MOD"
is_customer "$NAME" || die "'$NAME' is in the old layout; run scripts/migrate-to-customers.sh $NAME first"
D=$(inst_dir "$NAME")
FROM="/home/$KRIOZA_USER/incoming/$NAME/$MOD"; MODE=-u; NOTE=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --from) FROM=$2; shift 2;;
        --install) MODE=-i; shift;;
        --note) NOTE=$2; shift 2;;
        *) die "unknown option $1";;
    esac
done
case $MOD in krioza_demo_data|krioza_merchant_demo) [[ "$NAME" == demo* ]] || die "$MOD is for the demo only";; esac
FROM=${FROM%/}
[[ -f "$FROM/__manifest__.py" ]] || die "no __manifest__.py in $FROM (is the folder name right?)"
[[ "$(basename "$FROM")" == "$MOD" || "$(basename "$FROM")" == "$MOD"-* ]] || die "$FROM does not look like module $MOD"
if [[ $MODE == -u && ! -d "$D/addons/$MOD" ]]; then die "$MOD is not in $D/addons (new module? add --install)"; fi
if [[ $MODE == -i && -d "$D/addons/$MOD" ]]; then die "$MOD is already in $D/addons (update: leave out --install)"; fi
# the code must not be a half-finished upload
python3 -c 'import ast,sys; ast.literal_eval(open(sys.argv[1]).read())' "$FROM/__manifest__.py" \
    || die "$FROM/__manifest__.py does not parse (upload incomplete?)"
NEWV=$(module_version "$FROM")
OLDV=$([[ -d "$D/addons/$MOD" ]] && module_version "$D/addons/$MOD" || echo "-")
STAMP=$(date +%Y%m%d-%H%M%S)

echo "== $NAME: $MOD $OLDV -> $NEWV  (from $FROM)"
echo "== backup first"
"$REPO_DIR/scripts/backup.sh" "$NAME" || die "backup failed; nothing changed"
BK=$(find "$(backup_root "$NAME")" -mindepth 1 -maxdepth 1 -type d -name '20*' | sort | tail -1)

OLD=""
if [[ -d "$D/addons/$MOD" ]]; then
    OLD="$D/old-addons/$MOD-$STAMP"
    mv "$D/addons/$MOD" "$OLD"
fi
cp -r "$FROM" "$D/addons/$MOD"
find "$D/addons/$MOD" -name __pycache__ -prune -exec rm -rf {} +
fix_code_perms "$D/addons/$MOD"
[[ -n "$OLD" ]] && fix_code_perms "$OLD"

echo "== odoo $MODE $MOD"
if "$REPO_DIR/scripts/odoo-run.sh" "$NAME" "$MODE" "$MOD"; then
    wait_healthy "$NAME" 180 || echo "!! check the site: the upgrade ran but /web/health does not answer yet"
    versions_log "$NAME" "$MOD $OLDV -> $NEWV${NOTE:+ ($NOTE)}; backup $(basename "$BK")${OLD:+; old code old-addons/$(basename "$OLD")}"
    echo "done. Check the site and the app now. Old code: ${OLD:-none}"
else
    echo "!! upgrade FAILED: putting the old code back"
    rm -rf "${D:?}/addons/$MOD"
    [[ -n "$OLD" ]] && mv "$OLD" "$D/addons/$MOD"
    docker restart "odoo-$NAME" >/dev/null || true
    wait_healthy "$NAME" 180 || true
    versions_log "$NAME" "FAILED $MOD $OLDV -> $NEWV, old code put back"
    echo "If the site still misbehaves, put the database back as it was just before:"
    echo "   sudo $REPO_DIR/scripts/restore.sh $NAME $(basename "$BK")"
    exit 1
fi
