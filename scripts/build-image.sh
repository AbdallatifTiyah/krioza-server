#!/usr/bin/env bash
# Build the Krioza Odoo image from the two addon repos.
#   scripts/build-image.sh [THEMES_REF] [API_REF]     (default: master main)
# Needs read access to the private repos on the server (a GitHub deploy key
# per repo, see docs/SETUP.md). Produces krioza-odoo:20.0-<date>-<sha>.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
THEMES_REF="${1:-master}"
API_REF="${2:-main}"
THEMES_URL="${THEMES_URL:-git@github.com-krioza-themes:AbdallatifTiyah/krioza-odoo-themes.git}"
API_URL="${API_URL:-git@github.com-krioza-api:AbdallatifTiyah/krioza-merchant-api.git}"

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
git clone -q --depth 1 --branch "$THEMES_REF" "$THEMES_URL" "$WORK/themes"
git clone -q --depth 1 --branch "$API_REF" "$API_URL" "$WORK/api"
T_SHA=$(git -C "$WORK/themes" rev-parse --short HEAD)
A_SHA=$(git -C "$WORK/api" rev-parse --short HEAD)

ADDONS="$REPO_DIR/image/addons"
rm -rf "$ADDONS"; mkdir -p "$ADDONS"
# Copy every folder that is an Odoo module (has __manifest__.py), nothing else.
for src in "$WORK/themes" "$WORK/api"; do
    for m in "$src"/*/; do
        [[ -f "$m/__manifest__.py" ]] && cp -r "$m" "$ADDONS/"
    done
done
echo "modules: $(ls "$ADDONS" | tr '\n' ' ')"

TAG="20.0-$(date +%Y%m%d)-${T_SHA}-${A_SHA}"
docker build \
    --build-arg KRIOZA_THEMES_REF="$T_SHA" --build-arg KRIOZA_API_REF="$A_SHA" \
    -t "krioza-odoo:$TAG" "$REPO_DIR/image"
rm -rf "$ADDONS"
echo "built krioza-odoo:$TAG"
echo "use it: scripts/update-instance.sh <name> krioza-odoo:$TAG"
