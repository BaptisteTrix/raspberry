#!/usr/bin/env bash
# Installe ou met à jour le bot Telegram (lancé par maj.sh, avec sudo).
set -euo pipefail
ici="$(dirname "$(readlink -f "$0")")"

install -D -m 644 "$ici/bot.py" /opt/monbot/bot.py
install -m 755 "$ici/configurer-bot.sh" /usr/local/bin/configurer-bot
install -m 755 -o root -g root "$ici/ordre-bot.sh" /opt/monbot/ordre-bot.sh

cat > /etc/systemd/system/monbot.service <<'UNIT'
[Unit]
Description=Bot Telegram de monpi
After=network-online.target
Wants=network-online.target

[Service]
EnvironmentFile=/etc/monbot.env
ExecStart=/usr/bin/python3 /opt/monbot/bot.py
DynamicUser=yes
SupplementaryGroups=video
StateDirectory=monbot
RuntimeDirectory=monbot
ProtectHome=yes
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT
cat > /etc/systemd/system/monbot-ordre.service <<'UNIT'
[Unit]
Description=Exécute un redémarrage ou une extinction demandé au bot

[Service]
Type=oneshot
ExecStart=/opt/monbot/ordre-bot.sh
UNIT

cat > /etc/systemd/system/monbot-ordre.path <<'UNIT'
[Unit]
Description=Attend un ordre du bot

[Path]
PathExists=/run/monbot/ordre

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --quiet --now monbot-ordre.path

if [[ -f /etc/monbot.env ]]; then
  systemctl enable --quiet monbot
  systemctl restart monbot
  echo "✔ Bot à jour."
else
  echo "Bot installé. Pour l'activer, lance : configurer-bot"
fi
