#!/usr/bin/env bash
# A new customer from start to finish: instance + their modules only + theme
# applied. One theme per customer; the merchant app module only if they
# bought the app.
#
#   sudo scripts/new-customer.sh <name> "<domains>" --theme fashion|street|beauty|market [options]
#     --app                 add krioza_merchant_api (customer bought the app)
#     --stock               add krioza_ps_stock (stock / availability)
#     --size-guide          add krioza_size_guide (size chart button)
#     --themes-src DIR      master copy of krioza-odoo-themes (default /opt/krioza-src/k-themes)
#     --api-src DIR         master copy of krioza-merchant-api (default /opt/krioza-src/k-api)
#     --no-https            DNS not ready yet (run scripts/nginx-site.sh <name> later)
#     --workers N --mem 1500m   passed to add-instance.sh
#
# Steps (same as DEPLOY_CUSTOMER.md in krioza-odoo-themes, sections 1 and 3):
#  1. add-instance.sh: database, folder, container, HTTPS
#  2. copy the modules into customers/<name>/addons and log them in VERSIONS.md
#  3. install Odoo apps + Arabic, then the Krioza modules, then the theme
#  4. apply the theme to the website (like the "Switch theme" button)
# Never copies krioza_demo_data or krioza_merchant_demo.
source "$(dirname "$0")/lib.sh"
need_root
NAME=${1:-}; DOMAINS=${2:-}
[[ -n "$NAME" && -n "$DOMAINS" ]] || die "usage: new-customer.sh <name> \"<domains>\" --theme <theme> [--app]"
shift 2
valid_name "$NAME"
THEME=""; APP=0; EXTRA=(); PASS=()
TSRC=/opt/krioza-src/k-themes; ASRC=/opt/krioza-src/k-api
while [[ $# -gt 0 ]]; do
    case $1 in
        --theme) THEME=$2; shift 2;;
        --app) APP=1; shift;;
        --stock) EXTRA+=(krioza_ps_stock); shift;;
        --size-guide) EXTRA+=(krioza_size_guide); shift;;
        --themes-src) TSRC=$2; shift 2;;
        --api-src) ASRC=$2; shift 2;;
        --no-https) PASS+=(--no-https); shift;;
        --workers|--mem|--image) PASS+=("$1" "$2"); shift 2;;
        *) die "unknown option $1";;
    esac
done
[[ "$THEME" =~ ^(fashion|street|beauty|market)$ ]] || die "--theme fashion|street|beauty|market"
BASE=(krioza_ar_i18n krioza_ps_delivery krioza_ps_setup krioza_ps_features krioza_website_base)
MODS=("${BASE[@]}" "theme_krioza_$THEME" "${EXTRA[@]}")
for m in "${MODS[@]}"; do [[ -f "$TSRC/$m/__manifest__.py" ]] || die "$m not found in $TSRC"; done
if [[ $APP -eq 1 ]]; then
    [[ -f "$ASRC/krioza_merchant_api/__manifest__.py" ]] || die "krioza_merchant_api not found in $ASRC"
fi
src_ref() { git -C "$1" log -1 --format='%h' 2>/dev/null || echo "no git"; }

"$REPO_DIR/scripts/add-instance.sh" "$NAME" "$DOMAINS" "${PASS[@]}"
D=$(inst_dir "$NAME")

echo "== copy modules into $D/addons"
for m in "${MODS[@]}"; do
    cp -r "$TSRC/$m" "$D/addons/$m"
    versions_log "$NAME" "added $m $(module_version "$TSRC/$m") from krioza-odoo-themes $(src_ref "$TSRC")"
done
if [[ $APP -eq 1 ]]; then
    cp -r "$ASRC/krioza_merchant_api" "$D/addons/krioza_merchant_api"
    versions_log "$NAME" "added krioza_merchant_api $(module_version "$ASRC/krioza_merchant_api") from krioza-merchant-api $(src_ref "$ASRC")"
fi
find "$D/addons" -name __pycache__ -prune -exec rm -rf {} +
fix_code_perms "$D/addons"

echo "== install Odoo apps + Arabic"
"$REPO_DIR/scripts/odoo-run.sh" "$NAME" -i website_sale,delivery,payment_custom --load-language=ar_001
echo "== install Krioza modules"
K=$(IFS=,; echo "${BASE[*]},theme_krioza_$THEME")
"$REPO_DIR/scripts/odoo-run.sh" "$NAME" -i "$K"
if [[ ${#EXTRA[@]} -gt 0 ]]; then
    "$REPO_DIR/scripts/odoo-run.sh" "$NAME" -i "$(IFS=,; echo "${EXTRA[*]}")"
fi
[[ $APP -eq 1 ]] && "$REPO_DIR/scripts/odoo-run.sh" "$NAME" -i krioza_merchant_api

echo "== apply theme_krioza_$THEME to the website"
"$REPO_DIR/scripts/odoo-run.sh" "$NAME" shell <<PY
import secrets
m = env['ir.module.module'].search([('name', '=', 'theme_krioza_$THEME')])
w = env['website'].search([], limit=1)
m.with_context(website_id=w.id).button_choose_theme()
w.domain = 'https://$(echo "$DOMAINS" | awk '{print $1}')'
pw = secrets.token_urlsafe(12)
env.ref('base.user_admin').password = pw
env.cr.commit()
print('theme applied to website', w.id, w.domain)
print('ADMIN LOGIN: admin   PASSWORD: ' + pw + '   (save it, then change it in Odoo)')
PY
versions_log "$NAME" "installed and applied theme_krioza_$THEME$([[ $APP -eq 1 ]] && echo ', merchant app')"
docker restart "odoo-$NAME" >/dev/null
wait_healthy "$NAME" 180 || true

cat <<MSG

Customer '$NAME' is ready: https://$(echo "$DOMAINS" | awk '{print $1}')
Next by hand (DEPLOY_CUSTOMER.md sections 2, 4-9): admin password and company
details, logo/colours, products, delivery zones, pages, then a test order.
MSG
