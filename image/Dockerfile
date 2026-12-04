# Krioza Odoo image: official Odoo 20.0 image + Krioza addons baked in.
# Base: https://hub.docker.com/_/odoo (built from github.com/odoo/docker 20.0,
# Ubuntu 24.04 "noble", Odoo nightly .deb, wkhtmltopdf 0.12.6.1).
# Pin a dated tag so every rebuild is reproducible; bump it on purpose.
ARG ODOO_TAG=20.0-20261203
FROM odoo:${ODOO_TAG}

# Addons are copied by scripts/build-image.sh into image/addons/ (git-ignored).
# They go to /opt/krioza/addons, NOT /mnt/extra-addons: that path is a VOLUME
# in the base image, and a volume would hide new addon versions after rebuilds.
USER root
COPY --chown=odoo:odoo addons/ /opt/krioza/addons/
ARG KRIOZA_THEMES_REF=unknown
ARG KRIOZA_API_REF=unknown
LABEL org.krioza.themes_ref=${KRIOZA_THEMES_REF} \
      org.krioza.api_ref=${KRIOZA_API_REF}
USER odoo
