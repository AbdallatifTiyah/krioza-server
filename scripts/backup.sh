#!/usr/bin/env bash
# Back up instances: database (pg_dump custom format) + filestore, then copy
# them off the server.
#   sudo scripts/backup.sh            # every instance + server settings (nightly)
#   sudo scripts/backup.sh <name>...  # only these instances (before a change)
#
# Where:
#   customers/<name>/backups/<stamp>/   new layout
#   /srv/krioza/backups/<name>/<stamp>/ old layout (demo until migrated)
#   /srv/krioza/backups/_server/<stamp>/server-config.tgz  (full run only:
#        instance settings, passwords, nginx, certificates: root only)
# Each folder has <name>.dump (database), <name>-filestore.tgz (images,
# attachments), <name>-addons.tgz (the code in addons/ + VERSIONS.md, new
# layout) and SHA256SUMS.
#
# Off-site: if /srv/krioza/backup.env sets OFFSITE_REMOTE (an rclone remote,
# see docs/BACKUPS.md and scripts/setup-offsite.sh), each new folder is copied
# to <remote>:<hostname>/<name>/<stamp>/ and checked. Settings (all optional):
#   OFFSITE_REMOTE=krioza-offsite   rclone remote ("" = local only)
#   KEEP_DAYS=7                     local copies, by age
#   KEEP_MIN=3                      always keep at least this many local copies
#   OFFSITE_KEEP_DAYS=30            off-site copies, by age
#   HEALTHCHECK_URL=                optional ping URL on success (/fail on error)
# Cron: scripts/install-backup-cron.sh (nightly 03:15 server time).
source "$(dirname "$0")/lib.sh"
need_root
KEEP_DAYS=7; KEEP_MIN=3; OFFSITE_KEEP_DAYS=30; OFFSITE_REMOTE=""; HEALTHCHECK_URL=""
# shellcheck disable=SC1090
[[ -f "$BACKUP_ENV" ]] && . "$BACKUP_ENV"
STAMP=$(date +%Y%m%d-%H%M%S)
HOST=$(hostname -s)

# one run at a time (nightly cron and a manual run before an update)
exec 9>/run/krioza-backup.lock
flock -w 3600 9 || die "another backup is still running"

names=("$@"); FULL=0
if [[ ${#names[@]} -eq 0 ]]; then
    FULL=1
    mapfile -t names < <(all_instances)
fi

# shellcheck disable=SC1091
. "$SRV/postgres.env"
fail=0; done_dirs=()

offsite_copy() {  # offsite_copy <local dir> <remote subpath>
    [[ -n "$OFFSITE_REMOTE" ]] || return 0
    local dst="$OFFSITE_REMOTE:$HOST/$2"
    if rclone copy --no-traverse "$1" "$dst" && rclone check --one-way "$1" "$dst" >/dev/null 2>&1; then
        echo "   off-site ok: $dst"
    else
        echo "   OFF-SITE COPY FAILED: $dst"; return 1
    fi
}

prune_local() {  # prune_local <dir>: drop stamps older than KEEP_DAYS, keep the newest KEEP_MIN
    local dir=$1 d n=0
    [[ -d "$dir" ]] || return 0
    while IFS= read -r d; do
        n=$((n + 1))
        (( n <= KEEP_MIN )) && continue
        if [[ -n $(find "$d" -maxdepth 0 -mtime +"$KEEP_DAYS") ]]; then rm -rf -- "$d"; fi
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -type d -name '20[0-9][0-9]*' | sort -r)
}

for n in "${names[@]}"; do
    valid_name "$n"
    [[ -f "$(inst_dir "$n")/instance.env" ]] || { echo "== $n: no such instance"; fail=1; continue; }
    out="$(backup_root "$n")/$STAMP"
    echo "== $n -> $out"
    install -d -m 700 "$(backup_root "$n")" "$out"
    if ! docker exec krioza-postgres pg_dump -U "$POSTGRES_USER" -Fc "$n" > "$out/$n.dump"; then
        echo "   FAILED dump $n"; fail=1; rm -rf -- "$out"; continue
    fi
    if docker run --rm -v "odoo-$n-data:/data:ro" alpine:3.20 test -d "/data/filestore/$n"; then
        docker run --rm -v "odoo-$n-data:/data:ro" -v "$out:/out" alpine:3.20 \
            tar -czf "/out/$n-filestore.tgz" -C /data "filestore/$n" \
            || { echo "   FAILED filestore $n"; fail=1; }
    else
        echo "   (no filestore yet for $n)"
    fi
    # the code this customer runs (their own modules may exist only here)
    if is_customer "$n" && [[ -d "$(inst_dir "$n")/addons" ]]; then
        tar -czf "$out/$n-addons.tgz" -C "$(inst_dir "$n")" --exclude=__pycache__ addons VERSIONS.md 2>/dev/null \
            || { echo "   FAILED code $n"; fail=1; }
    fi
    ( cd "$out" && sha256sum ./*.dump ./*.tgz 2>/dev/null > SHA256SUMS ) || true
    chmod 600 "$out"/*
    echo "   $(du -sh "$out" | cut -f1)"
    offsite_copy "$out" "$n/$STAMP" || fail=1
    prune_local "$(backup_root "$n")"
    done_dirs+=("$out")
done

if [[ $FULL -eq 1 ]]; then
    # Server settings: everything needed to rebuild the server around the
    # data (instance folders without code/backups, postgres password, nginx,
    # certificates, cron). Contains passwords: root only, encrypted off-site.
    out="$SRV/backups/_server/$STAMP"
    install -d -m 700 "$SRV/backups/_server" "$out"
    paths=("$SRV")
    for p in /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/nginx/conf.d /etc/nginx/snippets \
             /etc/letsencrypt /etc/cron.d/krioza-backup /etc/ssh/sshd_config.d /root/.config/rclone; do
        [[ -e "$p" ]] && paths+=("$p")
    done
    tar -czf "$out/server-config.tgz" --exclude="$SRV/backups" --exclude="$SRV/restore" --exclude="$SRV/removed" \
        --exclude="$CUST_ROOT/*/backups" --exclude="$CUST_ROOT/*/addons" --exclude="$CUST_ROOT/*/old-addons" \
        "${paths[@]}" 2>/dev/null || { echo "== FAILED server settings"; fail=1; }
    ( cd "$out" && sha256sum ./* > SHA256SUMS )
    chmod 600 "$out"/*
    echo "== server settings -> $out"
    offsite_copy "$out" "_server/$STAMP" || fail=1
    prune_local "$SRV/backups/_server"
    # old-style folders /srv/krioza/backups/<stamp>/ from before this script
    prune_local "$SRV/backups"

    if [[ -n "$OFFSITE_REMOTE" ]]; then
        echo "== off-site: removing copies older than ${OFFSITE_KEEP_DAYS} days"
        rclone delete --min-age "${OFFSITE_KEEP_DAYS}d" "$OFFSITE_REMOTE:$HOST" || fail=1
        rclone rmdirs --leave-root "$OFFSITE_REMOTE:$HOST" 2>/dev/null || true
    fi
fi

if [[ $fail -eq 0 ]]; then
    date '+%Y-%m-%d %H:%M:%S' > "$SRV/backups/LAST_OK"
    [[ -n "$HEALTHCHECK_URL" ]] && curl -fsS -m 10 --retry 3 "$HEALTHCHECK_URL" >/dev/null || true
    echo "backup ok ($STAMP)${OFFSITE_REMOTE:+, off-site: $OFFSITE_REMOTE}"
else
    date '+%Y-%m-%d %H:%M:%S' > "$SRV/backups/LAST_FAILED"
    [[ -n "$HEALTHCHECK_URL" ]] && curl -fsS -m 10 --retry 3 "$HEALTHCHECK_URL/fail" >/dev/null || true
    echo "BACKUP HAD ERRORS ($STAMP)"; exit 1
fi
