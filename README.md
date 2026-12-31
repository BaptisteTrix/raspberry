# raspberry

Scripts de mon Raspberry Pi.

Première installation :

```bash
git clone https://github.com/BaptisteTrix/raspberry.git ~/raspberry
bash ~/raspberry/maj.sh
```

Ensuite, pour tout mettre à jour : `maj`

- `store/installer-store.sh` : store d'applications (port 8080)
- `bot/` : bot Telegram (`/etat`, alertes sites et température, nouvelles versions du store). Après le premier `maj`, lancer `configurer-bot`
- `maj.sh` : met à jour ce dépôt, le store, le bot et le poker (`~/sitePoker`)

Dépôt public : aucun mot de passe ni jeton ici.
