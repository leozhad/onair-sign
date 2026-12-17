#!/bin/sh
# Copies the onair_bar_screen integration and its package to a Home Assistant host over ssh.
#   deploy.sh SSH_HOST HA_CONFIG_DIR     e.g. deploy.sh my-nas /volume1/docker/homeassistant/config
# Needs sudo -n on the host. Anything it replaces is kept in HA_CONFIG_DIR/onair-backups/ as
# <name>.bak-onair-<UTC stamp>, outside custom_components, where Home Assistant would try to load it.
# It doesn't restart Home Assistant: check the config, then restart (README.md, Deploy).
set -eu
HOST="$1"; CONF="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
STAMP="$(date -u +%Y%m%d-%H%M%S)"
COPYFILE_DISABLE=1 tar --no-xattrs -C "$HERE" -cf - custom_components/onair_bar_screen/__init__.py \
  custom_components/onair_bar_screen/camera.py custom_components/onair_bar_screen/screen.py \
  custom_components/onair_bar_screen/manifest.json onair_bar_screen.yaml |
ssh "$HOST" "set -eu; C='$CONF'; T=\$(mktemp -d); tar -C \"\$T\" -xf -
  sudo -n mkdir -p \"\$C/onair-backups\"
  [ -e \"\$C/custom_components/onair_bar_screen\" ] && sudo -n cp -Rp \"\$C/custom_components/onair_bar_screen\" \"\$C/onair-backups/onair_bar_screen.bak-onair-$STAMP\"
  [ -e \"\$C/packages/onair_bar_screen.yaml\" ] && sudo -n cp -p \"\$C/packages/onair_bar_screen.yaml\" \"\$C/onair-backups/onair_bar_screen.yaml.bak-onair-$STAMP\"
  sudo -n mkdir -p \"\$C/custom_components/onair_bar_screen\"
  for f in __init__.py camera.py screen.py manifest.json; do
    sudo -n install -m 644 \"\$T/custom_components/onair_bar_screen/\$f\" \"\$C/custom_components/onair_bar_screen/\$f\"
  done
  sudo -n chmod 755 \"\$C/custom_components/onair_bar_screen\"
  sudo -n install -m 644 \"\$T/onair_bar_screen.yaml\" \"\$C/packages/onair_bar_screen.yaml\"
  rm -rf \"\$T\"; echo deployed $STAMP"
