#!/usr/bin/env python3
"""Bot Telegram de monpi : /etat, alertes, redémarrage et extinction. Ne parle qu'à son propriétaire."""
import json, os, re, shutil, socket, subprocess, sys, time, urllib.error, urllib.request

API = os.environ.get("TELEGRAM_API", "https://api.telegram.org")
TOKEN = os.environ["TELEGRAM_TOKEN"]
CODE = os.environ["CODE_APPAIRAGE"]
FICHIER = os.path.join(os.environ.get("STATE_DIRECTORY", "."), "proprietaire")
SITES = [("Poker", 3000), ("Store", 8080)]
SUIVI = os.path.join(os.path.dirname(FICHIER), "suivi.json")
VERSIONS = os.environ.get("VERSIONS", "/var/www/monstore/versions.json")
TEMPERATURE = "/sys/class/thermal/thermal_zone0/temp"
TROP_CHAUD, REDEVENU_NORMAL = 75, 70
echecs = {}
ENERGIE = os.path.join(os.path.dirname(FICHIER), "energie.json")
PRIX_KWH = 0.2001  # € TTC, tarif bleu EDF option base 3-6 kVA (août 2026)
ORDRE = os.path.join(os.environ.get("RUNTIME_DIRECTORY", "."), "ordre")
DELAI = 60  # secondes pour confirmer avec /oui
attente = {}  # en mémoire seulement : un redémarrage du bot annule tout
AIDE = "Commandes : /etat, /redemarrer, /eteindre"
CONFIRMER = {
    "/redemarrer": "Redémarrer le Pi ? Réponds /oui dans la minute, ou /non.",
    "/eteindre": "Éteindre le Pi ? Tu ne pourras le rallumer qu'avec son bouton ou en coupant "
                 "puis remettant le courant. Réponds /oui dans la minute, ou /non.",
}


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


def temperature():
    try:
        with open(TEMPERATURE) as f:
            return int(f.read()) / 1000
    except (OSError, ValueError):
        return None


def repond(port):
    try:
        socket.create_connection(("127.0.0.1", port), timeout=3).close()
        return True
    except OSError:
        return False


def puissance():
    """Watts estimés d'après les capteurs du Pi 5 (None si indisponible)."""
    try:
        sortie = subprocess.run(["vcgencmd", "pmic_read_adc"], capture_output=True,
                                text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    volts, amperes = {}, {}
    for nom, genre, valeur in re.findall(r"(\w+)_[AV] +(current|volt)\(\d+\)=([\d.]+)", sortie):
        (amperes if genre == "current" else volts)[nom] = float(valeur)
    rails = [volts[n] * a for n, a in amperes.items() if n in volts]
    if not rails:
        return None
    # correction mesurée au wattmètre (github.com/jfikar/RPi5-power)
    return sum(rails) * 1.1451 + 0.5879


def duree_allumage():
    with open("/proc/uptime") as f:
        return float(f.read().split()[0])


derniere_mesure = None  # time.monotonic()


def mesurer():
    """Ajoute une mesure. Renvoie (watts, moyenne depuis l'allumage, total Wh, date de début)."""
    global derniere_mesure
    try:
        with open("/proc/sys/kernel/random/boot_id") as f:
            demarrage = f.read().strip()
    except OSError:
        demarrage = ""
    w = puissance()
    if w is None:
        return None
    suivi = lire_json(ENERGIE) or {}
    if suivi.get("demarrage") != demarrage:  # la moyenne repart, pas le total
        suivi.update(demarrage=demarrage, somme=0, nombre=0)
    suivi["somme"] += w
    suivi["nombre"] += 1
    maintenant = time.monotonic()
    ecoule = 0 if derniere_mesure is None else min(maintenant - derniere_mesure, 120)
    derniere_mesure = maintenant
    suivi.setdefault("depuis", time.strftime("%d/%m/%Y"))
    # l'année ne change qu'à partir du 1er janvier à 00 h 01
    annee = time.localtime(time.time() - 60).tm_year
    ancienne = suivi.setdefault("annee", int(suivi["depuis"][-4:]))
    if annee > ancienne:
        suivi["bilan"] = {"annee": ancienne, "wh": suivi.get("total_wh", 0), "depuis": suivi["depuis"]}
        suivi.update(annee=annee, total_wh=0, depuis=f"01/01/{annee}")
    suivi["total_wh"] = suivi.get("total_wh", 0) + w * ecoule / 3600
    with open(ENERGIE, "w") as f:
        json.dump(suivi, f)
    return w, suivi["somme"] / suivi["nombre"], suivi["total_wh"], suivi["depuis"]


def energie_lisible(wh):
    texte = f"{wh:.1f} Wh" if wh < 1000 else f"{wh / 1000:.2f} kWh"
    return texte.replace(".", ",")


def conso():
    mesure = mesurer()
    if mesure is None:
        return ["⚡ consommation inconnue"]
    w, moyenne, total, depuis = mesure
    kwh = moyenne * duree_allumage() / 3_600_000
    fr = lambda x, n: f"{x:.{n}f}".replace(".", ",")
    return [f"⚡ environ {fr(w, 1)} W en ce moment",
            f"🔋 depuis l'allumage : {fr(kwh * 1000, 1)} Wh, soit {fr(kwh * PRIX_KWH, 4)} €",
            f"📊 total depuis le {depuis} : "
            f"{energie_lisible(total)}, "
            f"soit {fr(total / 1000 * PRIX_KWH, 4)} €",
            f"💶 par heure : {fr(moyenne / 1000 * PRIX_KWH * 100, 3)} centime "
            f"(environ {fr(moyenne * 8.76 * PRIX_KWH, 2)} € par an)"]


def lire_json(chemin):
    try:
        with open(chemin, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def surveiller():
    """Envoie un message seulement quand quelque chose change."""
    chat = lire_proprietaire()
    if chat is None:
        return
    suivi = lire_json(SUIVI) or {}
    messages = []
    for nom, port in SITES:
        # deux échecs de suite : évite une fausse alerte pendant un « maj »
        echecs[nom] = 0 if repond(port) else echecs.get(nom, 0) + 1
        if echecs[nom] >= 2 and not suivi.get(nom):
            suivi[nom] = True
            messages.append(f"❌ {nom} ne répond plus")
        elif echecs[nom] == 0 and suivi.get(nom):
            suivi[nom] = False
            messages.append(f"✅ {nom} est revenu")
    t = temperature()
    if t is not None:
        if t >= TROP_CHAUD and not suivi.get("chaud"):
            suivi["chaud"] = True
            messages.append(f"🔥 Le Pi chauffe : {t:.0f} °C")
        elif t <= REDEVENU_NORMAL and suivi.get("chaud"):
            suivi["chaud"] = False
            messages.append(f"🌡 Température redevenue normale : {t:.0f} °C")
    versions = lire_json(VERSIONS)
    if versions is not None:
        connues = suivi.get("versions")
        if connues is not None:  # la première fois, on note sans annoncer
            for cle, v in versions.items():
                ancien = connues.get(cle)
                if ancien is None:
                    messages.append(f"🆕 Nouvelle appli dans le store : {v['nom']} {v['version']}")
                elif (ancien["version"], ancien["maj"]) != (v["version"], v["maj"]):
                    messages.append(f"📦 {v['nom']} : nouvelle version ({v['version']})")
        # on garde les applis déjà vues, même si elles manquent une fois
        suivi["versions"] = {**(connues or {}), **versions}
    energie = lire_json(ENERGIE) or {}
    bilan = energie.get("bilan")
    if bilan:
        euros = f"{bilan['wh'] / 1000 * PRIX_KWH:.2f}".replace(".", ",")
        messages.append(f"🎉 Bilan {bilan['annee']} (depuis le {bilan['depuis']}) : "
                        f"{energie_lisible(bilan['wh'])}, soit environ {euros} €")
    if messages:
        appel("sendMessage", chat_id=chat, text="\n".join(messages))
    # enregistré après l'envoi : si l'envoi échoue, on réessaiera
    if bilan:
        del energie["bilan"]
        with open(ENERGIE, "w") as f:
            json.dump(energie, f)
    with open(SUIVI, "w", encoding="utf-8") as f:
        json.dump(suivi, f)


def etat():
    lignes = ["📟 monpi"]
    t = temperature()
    lignes.append("🌡 température inconnue" if t is None else f"🌡 {t:.0f} °C")
    d = shutil.disk_usage("/")
    lignes.append(f"💾 {d.free / 1e9:.0f} Go libres sur {d.total / 1e9:.0f} Go")
    with open("/proc/meminfo") as f:
        mem = {l.split(":")[0]: int(l.split()[1]) for l in f}
    lignes.append(f"🧠 {(mem['MemTotal'] - mem['MemAvailable']) / 1e6:.1f} Go de RAM "
                  f"utilisés sur {mem['MemTotal'] / 1e6:.1f} Go")
    with open("/proc/uptime") as f:
        s = int(float(f.read().split()[0]))
    lignes.append(f"⏱ allumé depuis {s // 86400} j {s % 86400 // 3600} h {s % 3600 // 60} min")
    lignes += conso()
    for nom, port in SITES:
        lignes.append(f"{'✅' if repond(port) else '❌'} {nom}")
    return "\n".join(lignes)


def traiter(message, suivant=0):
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
    en_cours = attente.pop("ordre", None)  # toute autre commande annule
    if commande in ("/redemarrer", "/eteindre", "/oui"):
        # un vieux message (envoyé Pi éteint, par exemple) ne doit rien déclencher
        if abs(time.time() - message.get("date", 0)) > 120:
            return
    if commande in CONFIRMER:
        attente["ordre"] = (commande[1:], time.monotonic())
        reponse = CONFIRMER[commande]
    elif commande == "/oui":
        if en_cours and time.monotonic() - en_cours[1] <= DELAI:
            executer(en_cours[0], proprietaire, suivant)
            return
        reponse = "Rien à confirmer."
    elif commande == "/non":
        reponse = "Annulé."
    elif commande in ("/etat", "/eta"):
        reponse = etat()
    else:
        reponse = AIDE
    appel("sendMessage", chat_id=proprietaire, text=reponse)


def executer(ordre, chat, suivant):
    # Marque le message comme lu AVANT d'agir, sinon le Pi redémarrerait en boucle
    appel("getUpdates", offset=suivant, timeout=0)
    texte = "🔄 Je redémarre…" if ordre == "redemarrer" else "⏻ J'éteins le Pi."
    appel("sendMessage", chat_id=chat, text=texte)
    with open(ORDRE, "w") as f:
        f.write(ordre)


def signaler(e):  # ne jamais afficher l'URL : elle contient le token
    print(f"Erreur : {type(e).__name__} {getattr(e, 'code', '')}", file=sys.stderr, flush=True)


def main():
    suivant, controle = 0, time.monotonic()
    while True:
        try:
            for maj in appel("getUpdates", offset=suivant, timeout=30):
                suivant = maj["update_id"] + 1
                traiter(maj.get("message", {}), suivant)
        except Exception as e:
            signaler(e)
            time.sleep(10)
        if time.monotonic() - controle >= 60:
            controle = time.monotonic()
            try:
                mesurer()
                surveiller()
            except Exception as e:
                signaler(e)


if __name__ == "__main__":
    main()
