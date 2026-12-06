#!/usr/bin/env bash
# Disaster recovery: rebuild every customer on a NEW server from the
# off-site backups. Run on the new server after:
#   1. scripts/server-setup.sh (Docker, nginx, certbot, user krioza, firewall)
#   2. this repo copied to /opt/krioza-server
#   3. sudo scripts/setup-offsite.sh --recover   (bucket keys + the 2 saved passwords)
# then:
#   sudo scripts/restore-server.sh <old server name> [--stamp <server stamp>]
# <old server name> is the folder name shown by setup-offsite.sh --recover
# (the old server's short hostname, e.g. srv2232052).
#
# It puts back the server settings (postgres password, customer folders and
# passwords, nginx sites, certificates, backup cron), starts PostgreSQL, and
# restores each customer's newest off-site backup: database, files and code.
# SSH settings are NOT restored (no lock-out risk on the new server).
# Afterwards: point the DNS A records to the new server, check every site.
source "$(dirname "$0")/lib.sh"
need_root
OLDHOST=${1:?usage: restore-server.sh <old server name> [--stamp <stamp>]}; shift
STAMP=""
[[ "${1:-}" == "--stamp" ]] && STAMP=${2:?stamp}
grep -q '^OFFSITE_REMOTE=' "$BACKUP_ENV" 2>/dev/null || die "run scripts/setup-offsite.sh --recover first"
# shellcheck disable=SC1090
. "$BACKUP_ENV"
R="$OFFSITE_REMOTE:$OLDHOST"
[[ -z "$(all_instances)" ]] || die "this server already has instances ($(all_instances | tr '\n' ' ')); restore-server.sh is for an empty server. Use restore.sh per instance."

if [[ -z "$STAMP" ]]; then
    STAMP=$(rclone lsf --dirs-only "$R/_server/" | tr -d / | sort | tail -1)
    [[ -n "$STAMP" ]] || die "no server settings found at $R/_server/"
fi
echo "== server settings from $R/_server/$STAMP"
W=$SRV/restore/_server-$STAMP
install -d -m 700 "$SRV/restore" "$W"
rclone copy "$R/_server/$STAMP" "$W"
( cd "$W" && sha256sum --quiet -c SHA256SUMS ) || die "server settings damaged"
# keep this server's own rclone config and backup.env (just made by --recover)
tar -xzf "$W/server-config.tgz" -C / --exclude='etc/ssh' --exclude='root/.config/rclone' --exclude='srv/krioza/backup.env'
open_layout

echo "== PostgreSQL"
docker network inspect krioza >/dev/null 2>&1 || docker network create krioza >/dev/null
docker compose -f "$REPO_DIR/compose/postgres.yml" --env-file "$SRV/postgres.env" up -d
for _ in $(seq 1 30); do docker exec krioza-postgres pg_isready -q 2>/dev/null && break; sleep 2; done

ok=(); failed=(); skipped=()
for n in $(all_instances); do
    echo
    echo "=================== $n"
    if ! is_customer "$n"; then
        echo "old layout (code inside a krioza-odoo image): restore by hand, see docs/BACKUPS.md"
        skipped+=("$n"); continue
    fi
    D=$CUST_ROOT/$n
    pw=$(sed -n 's/^db_password *= *//p' "$D/odoo.conf")
    psql_admin -c "CREATE ROLE \"odoo_$n\" LOGIN PASSWORD '$pw' NOSUPERUSER NOCREATEDB NOCREATEROLE CONNECTION LIMIT 40;" >/dev/null
    chown root:"$KRIOZA_USER" "$D" "$D/instance.env"; chmod 750 "$D"
    install -d -m 700 "$D/backups"
    install -d -m 755 -o "$KRIOZA_USER" -g "$KRIOZA_USER" "$D/addons" "$D/old-addons" "/home/$KRIOZA_USER/incoming/$n"
    img=$(inst_get "$n" KRIOZA_IMAGE)
    docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img"
    chown "root:$(docker run --rm --entrypoint id "$img" -g odoo)" "$D/odoo.conf"; chmod 640 "$D/odoo.conf"
    last=$(rclone lsf --dirs-only "$R/$n/" | tr -d / | sort | tail -1)
    if [[ -z "$last" ]]; then echo "no off-site backup for $n"; failed+=("$n"); continue; fi
    # restore.sh looks for backups of this server's hostname; point it at the old one
    if KRIOZA_RESTORE_HOST=$OLDHOST "$REPO_DIR/scripts/restore.sh" "$n" "$last" --offsite --with-code --yes --no-safety; then
        ok+=("$n $last")
    else
        failed+=("$n")
    fi
done

if command -v nginx >/dev/null; then
    echo "== nginx"
    nginx -t && systemctl reload nginx || echo "!! nginx config test failed: check /etc/nginx/sites-enabled/krioza-*"
fi
echo
echo "restored:  ${ok[*]:-none}"
[[ ${#skipped[@]} -gt 0 ]] && echo "by hand:   ${skipped[*]}"
[[ ${#failed[@]} -gt 0 ]] && echo "FAILED:    ${failed[*]}"
echo "Next: DNS A records -> this server's IP, then check each site; then sudo scripts/backup.sh"
[[ ${#failed[@]} -eq 0 ]]
