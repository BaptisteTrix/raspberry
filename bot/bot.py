#!/usr/bin/env python3
"""Bot Telegram de monpi : /etat. Ne répond qu'à son propriétaire."""
import json, os, shutil, socket, sys, time, urllib.error, urllib.request

API = os.environ.get("TELEGRAM_API", "https://api.telegram.org")
TOKEN = os.environ["TELEGRAM_TOKEN"]
CODE = os.environ["CODE_APPAIRAGE"]
FICHIER = os.path.join(os.environ.get("STATE_DIRECTORY", "."), "proprietaire")
SITES = [("Poker", 3000), ("Store", 8080)]


def appel(methode, **params):
    req = urllib.request.Request(f"{API}/bot{TOKEN}/{methode}",
                                 json.dumps(params).encode(),
                                 {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)["result"]


def lire_proprietaire():
    """Le propriétaire n'est valable que pour le code d'appairage actuel."""
    try:
        with open(FICHIER) as f:
            code, chat = f.read().split()
        return int(chat) if code == CODE else None
    except (OSError, ValueError):
        return None


def etat():
    lignes = ["📟 monpi"]
    try:
        with open("/sys/class/thermal/thermal_zone0/temp") as f:
            lignes.append(f"🌡 {int(f.read()) / 1000:.0f} °C")
    except (OSError, ValueError):
        lignes.append("🌡 température inconnue")
    d = shutil.disk_usage("/")
    lignes.append(f"💾 {d.free / 1e9:.0f} Go libres sur {d.total / 1e9:.0f} Go")
    with open("/proc/meminfo") as f:
        mem = {l.split(":")[0]: int(l.split()[1]) for l in f}
    lignes.append(f"🧠 {(mem['MemTotal'] - mem['MemAvailable']) / 1e6:.1f} Go de RAM "
                  f"utilisés sur {mem['MemTotal'] / 1e6:.1f} Go")
    with open("/proc/uptime") as f:
        s = int(float(f.read().split()[0]))
    lignes.append(f"⏱ allumé depuis {s // 86400} j {s % 86400 // 3600} h {s % 3600 // 60} min")
    for nom, port in SITES:
        # On teste le site lui-même : répond-il sur son port ?
        try:
            socket.create_connection(("127.0.0.1", port), timeout=3).close()
            lignes.append(f"✅ {nom}")
        except OSError:
            lignes.append(f"❌ {nom}")
    return "\n".join(lignes)


def traiter(message):
    chat = message.get("chat", {})
    texte = message.get("text", "").strip()
    if chat.get("type") != "private" or not texte:
        return
    proprietaire = lire_proprietaire()
    if proprietaire is None:
        if texte == CODE:
            with open(FICHIER, "w") as f:
                f.write(f"{CODE} {chat['id']}")
            appel("sendMessage", chat_id=chat["id"], text="✔ C'est noté, je ne répondrai qu'à toi. Essaie /etat")
        return
    if chat.get("id") != proprietaire:
        return
    commande = texte.split()[0].split("@")[0].lower()
    reponse = etat() if commande == "/etat" else "Commande disponible : /etat"
    appel("sendMessage", chat_id=proprietaire, text=reponse)


def main():
    suivant = 0
    while True:
        try:
            for maj in appel("getUpdates", offset=suivant, timeout=50):
                suivant = maj["update_id"] + 1
                traiter(maj.get("message", {}))
        except Exception as e:  # ne jamais afficher l'URL : elle contient le token
            print(f"Erreur : {type(e).__name__} {getattr(e, 'code', '')}", file=sys.stderr, flush=True)
            time.sleep(10)


if __name__ == "__main__":
    main()
