#!/usr/bin/env bash
# Met à jour le Raspberry. Première fois : bash ~/raspberry/maj.sh  —  ensuite : maj
set -uo pipefail

principal() {
  if [[ $EUID -eq 0 ]]; then echo "Lance « maj » sans sudo."; exit 1; fi
  local ici poker="$HOME/sitePoker" avant echec=0
  ici="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

  echo "==> Récupération des nouveautés"
  if [[ -z "${MAJ_RELANCE:-}" ]]; then
    avant="$(git -C "$ici" rev-parse HEAD)"
    git -C "$ici" pull --ff-only || { echo "git pull a échoué, rien n'a été changé."; exit 1; }
    if [[ "$(git -C "$ici" rev-parse HEAD)" != "$avant" ]]; then
      MAJ_RELANCE=1 exec bash "$ici/maj.sh"
    fi
  fi
  sudo ln -sf "$ici/maj.sh" /usr/local/bin/maj

  echo "==> Store"
  sudo bash "$ici/store/installer-store.sh" || echec=1

  echo "==> Bot Telegram"
  sudo bash "$ici/bot/installer-bot.sh" || echec=1

  if [[ -d "$poker/.git" ]]; then
    echo "==> Poker"
    avant="$(git -C "$poker" rev-parse HEAD)"
    if ! git -C "$poker" pull --ff-only; then
      echec=1
    elif [[ "$(git -C "$poker" rev-parse HEAD)" != "$avant" ]]; then
      { sudo bash "$poker/deploy/install-pi.sh" && sudo systemctl restart sitepoker; } || echec=1
    else
      echo "Poker déjà à jour."
    fi
  fi

  if [[ $echec -eq 0 ]]; then echo "✔ Tout est à jour."; else echo "✖ Une étape a échoué, lis les messages ci-dessus."; exit 1; fi
}

principal
