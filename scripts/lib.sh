# Shared helpers, sourced by the other scripts.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRV=${KRIOZA_SRV:-/srv/krioza}
# New layout (one folder per customer, code in customers/<name>/addons):
CUST_ROOT=$SRV/customers
# Old layout (code baked into a krioza-odoo image). Still read, so the demo
# keeps working until scripts/migrate-to-customers.sh moves it.
LEGACY_ROOT=$SRV/instances
# The login user that owns the code folders (uploads, VS Code Remote-SSH).
KRIOZA_USER=${KRIOZA_USER:-krioza}
# Settings for backups (off-site remote, retention). Optional, root only.
BACKUP_ENV=$SRV/backup.env

die() { echo "ERROR: $*" >&2; exit 1; }
need_root() { [[ $EUID -eq 0 ]] || die "run as root (sudo)"; }

valid_name() {
    [[ "$1" =~ ^[a-z][a-z0-9_]{1,30}$ ]] || die "name must be lowercase letters/digits/_ (2-31 chars): $1"
}

# Folder of an instance: customers/<name> if it exists, else the old
# instances/<name>, else (new instance) customers/<name>.
inst_dir() {
    if [[ -d "$CUST_ROOT/$1" ]]; then echo "$CUST_ROOT/$1"
    elif [[ -d "$LEGACY_ROOT/$1" ]]; then echo "$LEGACY_ROOT/$1"
    else echo "$CUST_ROOT/$1"; fi
}
is_customer() { [[ "$(inst_dir "$1")" == "$CUST_ROOT/$1" ]]; }

# Every instance name, both layouts.
all_instances() {
    local f
    for f in "$CUST_ROOT"/*/instance.env "$LEGACY_ROOT"/*/instance.env; do
        [[ -f "$f" ]] && basename "$(dirname "$f")"
    done | sort -u
}

# Where an instance's backups go.
backup_root() {
    if is_customer "$1"; then echo "$CUST_ROOT/$1/backups"; else echo "$SRV/backups/$1"; fi
}

inst_get() {  # inst_get <name> <KEY>  -> value from instance.env
    grep -E "^$2=" "$(inst_dir "$1")/instance.env" | head -1 | cut -d= -f2- | sed 's/^"//; s/"$//'
}

# docker compose for one instance
dc() {
    local name=$1; shift
    local d; d=$(inst_dir "$name")
    [[ -f "$d/instance.env" ]] || die "no instance '$name'"
    docker compose --project-directory "$d" -f "$d/compose.yml" --env-file "$d/instance.env" "$@"
}

psql_admin() {
    # shellcheck disable=SC1091
    . "$SRV/postgres.env"
    docker exec -i krioza-postgres psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres "$@"
}

next_port() {
    local max=8090 p f
    for f in "$CUST_ROOT"/*/instance.env "$LEGACY_ROOT"/*/instance.env "$LEGACY_ROOT"/.migrated-*/instance.env; do
        [[ -f "$f" ]] || continue
        p=$(grep -E '^HTTP_PORT=' "$f" | cut -d= -f2)
        (( p > max )) && max=$p
    done
    echo $(( max + 10 ))
}

randpw() { openssl rand -hex 24; }

# The official Odoo image customers run on (pinned in image/Dockerfile).
base_image() {
    echo "odoo:$(sed -n 's/^ARG ODOO_TAG=//p' "$REPO_DIR/image/Dockerfile" | head -1)"
}

# Wait until Odoo answers /web/health on the instance's local port.
wait_healthy() {
    local name=$1 secs=${2:-180} port i
    port=$(inst_get "$name" HTTP_PORT)
    for ((i = 0; i < secs; i += 5)); do
        if curl -fsS -m 5 "http://127.0.0.1:$port/web/health" >/dev/null 2>&1; then
            echo "odoo-$name is healthy (port $port)"; return 0
        fi
        sleep 5
    done
    echo "odoo-$name did not answer /web/health within ${secs}s" >&2
    return 1
}

# The login user must be able to walk /srv/krioza -> customers -> <name> ->
# addons/ (uploads, VS Code), without reading anything secret on the way.
open_layout() {
    chmod 711 "$SRV"
    install -d -m 755 "$CUST_ROOT"
    local f
    for f in "$SRV/postgres.env" "$BACKUP_ENV"; do [[ -f "$f" ]] && chmod 600 "$f"; done
    for f in "$LEGACY_ROOT" "$SRV/backups" "$SRV/restore"; do [[ -d "$f" ]] && chmod 700 "$f"; done
    return 0
}

# Code folders: owned by the login user, readable by the Odoo container
# (mounted read-only), never writable by it.
fix_code_perms() {
    local d=$1
    chown -R "$KRIOZA_USER:$KRIOZA_USER" "$d"
    chmod -R u+rwX,go+rX,go-w "$d"
}

# Short, human line about a module folder: "name version"
module_version() {
    python3 -c 'import ast,sys; print(ast.literal_eval(open(sys.argv[1]).read()).get("version","?"))' \
        "$1/__manifest__.py" 2>/dev/null || echo "?"
}

# Append one line to a customer's VERSIONS.md
versions_log() {
    local name=$1; shift
    local f; f="$(inst_dir "$name")/VERSIONS.md"
    [[ -f "$f" ]] || return 0
    printf '| %s | %s |\n' "$(date '+%Y-%m-%d %H:%M')" "$*" >> "$f"
}
