# Shared helpers, sourced by the other scripts.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRV=/srv/krioza
INST_ROOT=$SRV/instances

die() { echo "ERROR: $*" >&2; exit 1; }
need_root() { [[ $EUID -eq 0 ]] || die "run as root (sudo)"; }

inst_dir() { echo "$INST_ROOT/$1"; }

valid_name() {
    [[ "$1" =~ ^[a-z][a-z0-9_]{1,30}$ ]] || die "name must be lowercase letters/digits/_ (2-31 chars): $1"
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
    . $SRV/postgres.env
    docker exec -i krioza-postgres psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres "$@"
}

next_port() {
    local max=8090 p
    for f in "$INST_ROOT"/*/instance.env; do
        [[ -f "$f" ]] || continue
        p=$(grep -E '^HTTP_PORT=' "$f" | cut -d= -f2)
        (( p > max )) && max=$p
    done
    echo $(( max + 10 ))
}

randpw() { openssl rand -hex 24; }
