#!/usr/bin/env bash
# Back up instances: database (pg_dump custom format) + filestore.
#   sudo scripts/backup.sh            # all instances
#   sudo scripts/backup.sh <name>     # one instance
# Keeps KEEP_DAYS days locally in /srv/krioza/backups. If an rclone remote
# named "r2" exists (Cloudflare R2), copies there too. Cron (nightly 03:15):
#   15 3 * * * root /opt/krioza-server/scripts/backup.sh >> /var/log/krioza-backup.log 2>&1
source "$(dirname "$0")/lib.sh"
need_root
KEEP_DAYS=${KEEP_DAYS:-7}
R2_BUCKET=${R2_BUCKET:-krioza-backups}
STAMP=$(date +%Y%m%d-%H%M)
OUT=$SRV/backups/$STAMP
install -d -m 700 "$OUT"

names=("$@")
if [[ ${#names[@]} -eq 0 ]]; then
    for d in "$INST_ROOT"/*/; do [[ -f "$d/instance.env" ]] && names+=("$(basename "$d")"); done
fi

. $SRV/postgres.env
fail=0
for n in "${names[@]}"; do
    echo "== $n"
    if ! docker exec krioza-postgres pg_dump -U "$POSTGRES_USER" -Fc "$n" > "$OUT/$n.dump"; then
        echo "FAILED dump $n"; fail=1; continue
    fi
    docker run --rm -v "odoo-$n-data:/data:ro" -v "$OUT:/out" alpine:3.20 \
        tar -czf "/out/$n-filestore.tgz" -C /data filestore/"$n" 2>/dev/null \
        || echo "(no filestore yet for $n)"
done
( cd "$OUT" && sha256sum ./* > SHA256SUMS )

find "$SRV/backups" -mindepth 1 -maxdepth 1 -type d -mtime +"$KEEP_DAYS" -exec rm -rf {} +

if rclone listremotes 2>/dev/null | grep -qx 'r2:'; then
    rclone copy "$OUT" "r2:$R2_BUCKET/$(hostname)/$STAMP" || fail=1
fi
[[ $fail -eq 0 ]] && echo "backup ok: $OUT" || { echo "BACKUP HAD ERRORS"; exit 1; }
