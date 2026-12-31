#!/usr/bin/env bash
# Lancé en root par monbot-ordre.path. Le bot n'a aucun droit : il dépose un mot,
# et seuls ces deux mots sont acceptés.
set -u
fichier="${1:-/run/monbot/ordre}"
ordre="$(head -c 20 "$fichier" 2>/dev/null)"
rm -f "$fichier"
case "$ordre" in
  redemarrer) systemctl reboot ;;
  eteindre)   systemctl poweroff ;;
  *) echo "Ordre ignoré." ;;
esac
