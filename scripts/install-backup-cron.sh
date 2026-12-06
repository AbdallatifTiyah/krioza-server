#!/usr/bin/env bash
# Install the nightly backup (03:15 server time) and rotate its log.
#   sudo scripts/install-backup-cron.sh [HH:MM]
source "$(dirname "$0")/lib.sh"
need_root
AT=${1:-03:15}
[[ "$AT" =~ ^([01][0-9]|2[0-3]):([0-5][0-9])$ ]] || die "time must be HH:MM"
H=$((10#${AT%:*})); M=$((10#${AT#*:}))
cat > /etc/cron.d/krioza-backup <<CRON
# Krioza nightly backup (krioza-server/scripts/install-backup-cron.sh)
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
$M $H * * * root $REPO_DIR/scripts/backup.sh >> /var/log/krioza-backup.log 2>&1
CRON
chmod 644 /etc/cron.d/krioza-backup
cat > /etc/logrotate.d/krioza-backup <<'ROT'
/var/log/krioza-backup.log {
    monthly
    rotate 12
    compress
    missingok
    notifempty
}
ROT
echo "nightly backup at $AT server time ($(date +%Z)): /etc/cron.d/krioza-backup"
echo "log: /var/log/krioza-backup.log   status: sudo $REPO_DIR/scripts/backup-status.sh"
