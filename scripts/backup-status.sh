#!/usr/bin/env bash
# Show the newest backups of every instance, local and off-site.
#   sudo scripts/backup-status.sh
source "$(dirname "$0")/lib.sh"
need_root
OFFSITE_REMOTE=""
# shellcheck disable=SC1090
[[ -f "$BACKUP_ENV" ]] && . "$BACKUP_ENV"
HOST=$(hostname -s)
echo "last ok:     $(cat "$SRV/backups/LAST_OK" 2>/dev/null || echo never)"
[[ -f "$SRV/backups/LAST_FAILED" ]] && echo "last failed: $(cat "$SRV/backups/LAST_FAILED")"
echo "off-site:    ${OFFSITE_REMOTE:-NOT SET UP (docs/BACKUPS.md)}"
echo "cron:        $(grep -v '^#' /etc/cron.d/krioza-backup 2>/dev/null | grep backup.sh | awk '{print $2":"$1}' || true)"
echo
printf '%-14s %-18s %-8s %-6s %s\n' INSTANCE NEWEST-LOCAL SIZE COUNT NEWEST-OFFSITE
for n in $(all_instances) _server; do
    if [[ $n == _server ]]; then dir=$SRV/backups/_server; else dir=$(backup_root "$n"); fi
    newest=$(ls -1 "$dir" 2>/dev/null | grep '^20' | sort | tail -1 || true)
    count=$(ls -1 "$dir" 2>/dev/null | grep -c '^20' || true)
    size=$([[ -n "$newest" ]] && du -sh "$dir/$newest" | cut -f1 || echo -)
    off=-
    if [[ -n "$OFFSITE_REMOTE" ]]; then
        off=$(rclone lsf --dirs-only "$OFFSITE_REMOTE:$HOST/$n/" 2>/dev/null | tr -d / | sort | tail -1)
        off=${off:-none}
    fi
    printf '%-14s %-18s %-8s %-6s %s\n' "$n" "${newest:--}" "$size" "$count" "$off"
done
echo
df -h "$SRV" | tail -1 | awk '{print "disk: "$3" used of "$2" ("$5")"}'
