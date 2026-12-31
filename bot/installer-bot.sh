#!/usr/bin/env bash
# Installe ou met à jour le bot Telegram (lancé par maj.sh, avec sudo).
set -euo pipefail
ici="$(dirname "$(readlink -f "$0")")"

install -D -m 644 "$ici/bot.py" /opt/monbot/bot.py
install -m 755 "$ici/configurer-bot.sh" /usr/local/bin/configurer-bot

cat > /etc/systemd/system/monbot.service <<'UNIT'
[Unit]
Description=Bot Telegram de monpi
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/monbot.env
ExecStart=/usr/bin/python3 /opt/monbot/bot.py
DynamicUser=yes
StateDirectory=monbot
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload

if [[ -f /etc/monbot.env ]]; then
  systemctl enable --quiet monbot
  systemctl restart monbot
  echo "✔ Bot à jour."
else
  echo "Bot installé. Pour l'activer, lance : configurer-bot"
fi
