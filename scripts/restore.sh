#!/usr/bin/env bash
# Put a backup back: database + filestore of one instance.
#
#   sudo scripts/restore.sh <name> <stamp|folder> [options]
#     <stamp>          e.g. 20261206-031500, looked up in the instance's backups
#     <folder>         or a path to a backup folder (with <src>.dump inside)
#     --offsite        fetch <stamp> from the off-site copy first
#     --from <src>     the backup belongs to instance <src> (default: <name>);
#                      use it to restore into ANOTHER instance, e.g. a monthly
#                      test:  restore.sh restoretest 20261206-031500 --from demo
#     --yes            don't ask for confirmation
#     --no-safety      skip the backup of the current state (not recommended)
#     --with-code      also put back addons/ + VERSIONS.md from the backup
#                      (new server, or code lost); current addons/ is kept in
#                      old-addons/addons-<stamp>
#
#   sudo scripts/restore.sh <name> --list [--offsite]    list available backups
#
# The instance must exist (on a new server: scripts/add-instance.sh first,
# same name). Before overwriting, the current state is backed up, so a wrong
# restore can be undone with the same script.
source "$(dirname "$0")/lib.sh"
need_root
OFFSITE_REMOTE=""
# shellcheck disable=SC1090
[[ -f "$BACKUP_ENV" ]] && . "$BACKUP_ENV"
HOST=${KRIOZA_RESTORE_HOST:-$(hostname -s)}  # restore-server.sh: the old server's name

NAME=${1:?usage: restore.sh <name> <stamp|folder|--list> [--offsite] [--from <src>] [--yes]}; shift
WHAT=${1:?which backup? (stamp, folder, or --list)}; shift
valid_name "$NAME"
SRC=$NAME; OFFSITE=0; YES=0; SAFETY=1; CODE=0
while [[ $# -gt 0 ]]; do
    case $1 in
        --offsite) OFFSITE=1; shift;;
        --from) SRC=$2; shift 2;;
        --yes) YES=1; shift;;
        --no-safety) SAFETY=0; shift;;
        --with-code) CODE=1; shift;;
        *) die "unknown option $1";;
    esac
done
valid_name "$SRC"
if [[ $OFFSITE -eq 1 ]]; then
    [[ -n "$OFFSITE_REMOTE" ]] || die "no OFFSITE_REMOTE in $BACKUP_ENV"
fi

if [[ "$WHAT" == "--list" ]]; then
    if [[ $OFFSITE -eq 1 ]]; then
        rclone lsf --dirs-only "$OFFSITE_REMOTE:$HOST/$SRC/" | tr -d /
    else
        ls -1 "$(backup_root "$SRC")" 2>/dev/null || true
    fi
    exit 0
fi

D=$(inst_dir "$NAME")
[[ -f "$D/instance.env" ]] || die "no instance '$NAME' (create it first with scripts/add-instance.sh)"

# find the backup folder
if [[ -d "$WHAT" ]]; then
    B=$(cd "$WHAT" && pwd)
elif [[ $OFFSITE -eq 1 ]]; then
    B=$SRV/restore/$SRC-$WHAT
    install -d -m 700 "$SRV/restore" "$B"
    echo "== fetching $OFFSITE_REMOTE:$HOST/$SRC/$WHAT"
    rclone copy "$OFFSITE_REMOTE:$HOST/$SRC/$WHAT" "$B"
else
    B=$(backup_root "$SRC")/$WHAT
fi
[[ -f "$B/$SRC.dump" ]] || die "no $SRC.dump in $B"
if [[ -f "$B/SHA256SUMS" ]]; then
    ( cd "$B" && sha256sum --quiet -c SHA256SUMS ) || die "checksum mismatch in $B: backup damaged"
    echo "== checksums ok"
fi

if [[ $CODE -eq 1 ]]; then
    is_customer "$NAME" || die "--with-code needs the new layout"
    [[ -f "$B/$SRC-addons.tgz" ]] || die "no $SRC-addons.tgz in $B"
fi

echo "Restore $SRC backup $(basename "$B") INTO instance '$NAME'."
echo "Everything in '$NAME' since then (orders, products, images) will be replaced."
if [[ $YES -eq 0 ]]; then
    read -r -p "Type the instance name ($NAME) to continue: " ans
    [[ "$ans" == "$NAME" ]] || die "cancelled"
fi

if [[ $SAFETY -eq 1 ]]; then
    echo "== safety backup of the current '$NAME'"
    "$REPO_DIR/scripts/backup.sh" "$NAME" || die "safety backup failed; nothing changed"
fi

IMG=$(inst_get "$NAME" KRIOZA_IMAGE)
# shellcheck disable=SC1091
. "$SRV/postgres.env"
echo "== stop odoo-$NAME"
dc "$NAME" create odoo >/dev/null 2>&1 || true   # new server: makes the files volume the compose way
dc "$NAME" stop odoo
if [[ $CODE -eq 1 ]]; then
    echo "== code: addons/ + VERSIONS.md from the backup"
    C=$(inst_dir "$NAME"); T=$(date +%Y%m%d-%H%M%S)
    install -d -m 755 -o "$KRIOZA_USER" -g "$KRIOZA_USER" "$C/old-addons"
    [[ -d "$C/addons" ]] && mv "$C/addons" "$C/old-addons/addons-$T"
    [[ -f "$C/VERSIONS.md" ]] && cp "$C/VERSIONS.md" "$C/old-addons/VERSIONS-$T.md"
    tar -xzf "$B/$SRC-addons.tgz" -C "$C"
    fix_code_perms "$C/addons"; chown "$KRIOZA_USER:$KRIOZA_USER" "$C/VERSIONS.md"
    versions_log "$NAME" "code restored from backup $SRC $(basename "$B")"
fi
trap 'echo "!! restore interrupted: odoo-$NAME is stopped. Fix the error, then run the restore again (or: dc $NAME up -d)."' ERR

echo "== database"
# Recreate the database empty (cleaner than --clean on a live schema), owned
# by the instance's role, then load the dump as that role.
psql_admin <<SQL
SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$NAME' AND pid <> pg_backend_pid();
DROP DATABASE IF EXISTS "$NAME";
CREATE DATABASE "$NAME" OWNER "odoo_$NAME" ENCODING 'UTF8' TEMPLATE template0 LC_COLLATE 'C' LC_CTYPE 'C.UTF-8';
REVOKE CONNECT, TEMPORARY ON DATABASE "$NAME" FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE "$NAME" TO "odoo_$NAME";
SQL
docker exec -i krioza-postgres pg_restore -U "$POSTGRES_USER" -d "$NAME" --no-owner --role="odoo_$NAME" \
    --exit-on-error < "$B/$SRC.dump"

echo "== filestore"
if [[ -f "$B/$SRC-filestore.tgz" ]]; then
    docker run --rm --user root --entrypoint sh -v "odoo-$NAME-data:/var/lib/odoo" -v "$B:/in:ro" "$IMG" -c "
        set -e
        rm -rf /var/lib/odoo/filestore/$NAME /tmp/fs && mkdir -p /tmp/fs /var/lib/odoo/filestore
        tar -xzf /in/$SRC-filestore.tgz -C /tmp/fs
        mv /tmp/fs/filestore/$SRC /var/lib/odoo/filestore/$NAME
        chown -R odoo:odoo /var/lib/odoo/filestore"
else
    echo "   (backup has no filestore)"
fi

if [[ "$SRC" != "$NAME" ]]; then
    # A copy must not act like the original: new database id, no outgoing
    # mail or scheduled jobs until checked.
    echo "== neutralise copy (new uuid, crons off, mail servers off)"
    docker exec -i krioza-postgres psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$NAME" <<'SQL'
UPDATE ir_config_parameter SET value = gen_random_uuid()::text WHERE key = 'database.uuid';
UPDATE ir_cron SET active = false;
UPDATE ir_mail_server SET active = false;
SQL
fi

trap - ERR
dc "$NAME" up -d
wait_healthy "$NAME" 180 || die "restored, but odoo-$NAME is not healthy: docker logs --tail 100 odoo-$NAME"
echo "restore done: $SRC $(basename "$B") -> $NAME"
