#!/usr/bin/env bash
# Enregistre le token du bot sur le Pi (jamais dans GitHub).
set -euo pipefail
[[ $EUID -eq 0 ]] || exec sudo bash "$(readlink -f "$0")"

read -rsp "Colle le token donné par BotFather puis Entrée (rien ne s'affiche) : " token
echo
# Ne garde que le token, même collé avec des espaces ou du texte autour
recu=${#token}
# Forme de la saisie, sans rien révéler : 9 = chiffre, a = lettre
forme="$(T="$token" python3 -c 'import os,re; t=os.environ["T"]; t=re.sub("[A-Za-z]","a",t); t=re.sub("[0-9]","9",t); print(ascii(t))')"
token="${token//[[:space:]]/}"
token="$(grep -oE '[0-9]{6,}:[A-Za-z0-9_-]{30,}' <<<"$token" | head -n1 || true)"
if [[ -z $token ]]; then
  echo "✖ Aucun token trouvé ($recu caractères reçus, il en faut environ 46)."
  echo "  Forme reçue (sans ton token) : $forme"
  echo "  Colle avec un clic droit ou Ctrl+Maj+V, pas Ctrl+V."
  exit 1
fi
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
