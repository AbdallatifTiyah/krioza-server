#!/usr/bin/env bash
# Run a one-off Odoo command against ONE instance's database, e.g. install or
# upgrade modules. The running container is stopped meanwhile (no two Odoo
# processes upgrading the same database) and started again after.
#   sudo scripts/odoo-run.sh <name> -i website_sale,delivery --load-language=ar_001
#   sudo scripts/odoo-run.sh <name> -u krioza_website_base
#   sudo scripts/odoo-run.sh <name> shell      (Odoo shell; also reads a script from stdin)
source "$(dirname "$0")/lib.sh"
need_root
NAME=${1:?usage: odoo-run.sh <name> <odoo args>}; shift
valid_name "$NAME"
DB=$NAME

if [[ "${1:-}" == "shell" ]]; then
    shift
    TTY=(); [[ -t 0 ]] && TTY=(-t)
    exec docker exec -i "${TTY[@]}" "odoo-$NAME" odoo shell -c /etc/odoo/odoo.conf -d "$DB" --no-http "$@"
fi

dc "$NAME" stop odoo
trap 'dc "$NAME" up -d' EXIT
dc "$NAME" run --rm odoo odoo -d "$DB" --stop-after-init --no-http "$@"
