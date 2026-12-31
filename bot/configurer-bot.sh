#!/usr/bin/env bash
# Enregistre le token du bot sur le Pi (jamais dans GitHub).
set -euo pipefail
[[ $EUID -eq 0 ]] || exec sudo bash "$(readlink -f "$0")"

read -rsp "Colle le token donné par BotFather puis Entrée (rien ne s'affiche) : " token
echo
[[ $token =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]] || { echo "✖ Ce n'est pas un token valide."; exit 1; }

nom="$(TOKEN="$token" python3 - <<'PY'
import json, os, urllib.request
try:
    with urllib.request.urlopen(f"https://api.telegram.org/bot{os.environ['TOKEN']}/getMe", timeout=20) as r:
        print(json.load(r)["result"]["username"])
except Exception:
    pass
PY
)"
[[ -n $nom ]] || { echo "✖ Telegram refuse ce token (ou pas d'internet)."; exit 1; }

code="$(python3 -c 'import secrets; print(secrets.token_hex(4))')"
( umask 077; printf 'TELEGRAM_TOKEN=%s\nCODE_APPAIRAGE=%s\n' "$token" "$code" > /etc/monbot.env )
systemctl enable --quiet monbot
systemctl restart monbot
echo "✔ Bot @$nom lancé."
echo "Envoie-lui ce code dans Telegram : $code"
