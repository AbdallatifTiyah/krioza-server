#!/usr/bin/env bash
# One-time: connect the server to an off-site bucket for backups, encrypted.
#
#   sudo scripts/setup-offsite.sh
#
# Asks for the bucket details (Cloudflare R2 by default; any S3-compatible
# storage works: Backblaze B2, Wasabi, ...), then creates two rclone remotes:
#   krioza-s3       the raw bucket
#   krioza-offsite  an encrypted folder inside it (rclone "crypt"): file
#                   contents AND names are encrypted on the server before
#                   upload, so the storage company only sees noise.
# The two encryption passwords are generated here and shown ONCE. Without
# them the off-site backups cannot be opened: save them outside the server
# (password manager + paper). Then it uploads, reads back and deletes a test
# file, and writes OFFSITE_REMOTE=krioza-offsite to /srv/krioza/backup.env.
#
# Re-running is safe: it refuses to replace existing remotes unless --force.
#
# NEW SERVER after a disaster: sudo scripts/setup-offsite.sh --recover
# asks for the two saved passwords instead of making new ones, then shows
# what the bucket holds (next: scripts/restore-server.sh).
source "$(dirname "$0")/lib.sh"
need_root
command -v rclone >/dev/null || { echo "== installing rclone"; apt-get update -q && apt-get install -y -q rclone; }
FORCE=0; RECOVER=0
for a in "$@"; do case $a in --force) FORCE=1;; --recover) RECOVER=1;; *) die "unknown option $a";; esac; done
if rclone listremotes | grep -qx 'krioza-offsite:' && [[ $FORCE -eq 0 ]]; then
    die "krioza-offsite already exists (rclone config show krioza-offsite). Use --force to replace it."
fi

echo "Off-site bucket details (see docs/BACKUPS.md, step 1)."
read -r -p "Provider: Cloudflare (R2) or Other (any S3-compatible) [Cloudflare]: " PROVIDER; PROVIDER=${PROVIDER:-Cloudflare}
case $PROVIDER in
    Cloudflare)
        read -r -p "Cloudflare Account ID: " ACC
        ENDPOINT="https://$ACC.r2.cloudflarestorage.com";;
    Other)
        read -r -p "S3 endpoint URL (e.g. https://s3.eu-central-003.backblazeb2.com): " ENDPOINT;;
    *) die "answer Cloudflare or Other";;
esac
read -r -p "Bucket name [krioza-backups]: " BUCKET; BUCKET=${BUCKET:-krioza-backups}
read -r -p "Access Key ID: " AKID
read -r -s -p "Secret Access Key (hidden): " SECRET; echo
[[ -n "$ENDPOINT" && -n "$AKID" && -n "$SECRET" ]] || die "missing values"

if [[ $RECOVER -eq 1 ]]; then
    read -r -s -p "Saved password (hidden): " PW1; echo
    read -r -s -p "Saved password2 (hidden): " PW2; echo
    [[ -n "$PW1" && -n "$PW2" ]] || die "both passwords are needed"
else
    PW1=$(openssl rand -base64 33 | tr -d '\n'); PW2=$(openssl rand -base64 33 | tr -d '\n')
fi
[[ $FORCE -eq 1 ]] && { rclone config delete krioza-offsite 2>/dev/null || true; rclone config delete krioza-s3 2>/dev/null || true; }
rclone config create krioza-s3 s3 provider="$PROVIDER" access_key_id="$AKID" secret_access_key="$SECRET" \
    endpoint="$ENDPOINT" acl=private no_check_bucket=true --non-interactive >/dev/null
rclone config create krioza-offsite crypt remote="krioza-s3:$BUCKET/krioza" \
    password="$PW1" password2="$PW2" --obscure --non-interactive >/dev/null
chmod 600 /root/.config/rclone/rclone.conf

if [[ $RECOVER -eq 1 ]]; then
    chmod 600 /root/.config/rclone/rclone.conf
    echo "== what the bucket holds (servers / instances):"
    rclone lsf --dirs-only -R --max-depth 2 krioza-offsite: || die "cannot read the bucket: check keys"
    [[ -n "$(rclone lsf --max-depth 3 -R krioza-offsite: 2>/dev/null | head -1)" ]] \
        || echo "!! nothing readable: wrong passwords give an empty listing"
    touch "$BACKUP_ENV"; chmod 600 "$BACKUP_ENV"
    grep -q '^OFFSITE_REMOTE=' "$BACKUP_ENV" || echo 'OFFSITE_REMOTE=krioza-offsite' >> "$BACKUP_ENV"
    echo "Next: sudo scripts/restore-server.sh <server name from the list above>"
    exit 0
fi
echo "== testing: upload, read back, delete"
T=$(mktemp -d); echo "krioza off-site test $(date)" > "$T/test.txt"
rclone copy "$T/test.txt" "krioza-offsite:_test/" || die "upload failed: check keys, bucket name and that the token can write to the bucket"
rclone cat "krioza-offsite:_test/test.txt" | grep -q "krioza off-site test" || die "read back failed"
rclone purge "krioza-offsite:_test" || true
rm -rf "$T"
echo "   ok: the bucket works and data is encrypted"

touch "$BACKUP_ENV"; chmod 600 "$BACKUP_ENV"
if grep -q '^OFFSITE_REMOTE=' "$BACKUP_ENV"; then
    sed -i 's/^OFFSITE_REMOTE=.*/OFFSITE_REMOTE=krioza-offsite/' "$BACKUP_ENV"
else
    echo 'OFFSITE_REMOTE=krioza-offsite' >> "$BACKUP_ENV"
fi

cat <<MSG

==================================================================
 SAVE THESE NOW, outside the server (password manager + on paper).
 Without them nobody can open the off-site backups, not even you.

   bucket:     $BUCKET   (endpoint $ENDPOINT)
   folder:     krioza
   password:   $PW1
   password2:  $PW2
==================================================================
Next: sudo scripts/install-backup-cron.sh   then   sudo scripts/backup.sh
MSG
