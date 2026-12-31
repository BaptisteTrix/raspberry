#!/usr/bin/env bash
# Mon Store : page listant les APK des Releases GitHub publiques.
# Installation : sudo bash installer-store.sh   (relancer le script met à jour)
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Lance ce script avec sudo."; exit 1; }

mkdir -p /opt/monstore /var/www/monstore
chown nobody:nogroup /var/www/monstore

cat > /opt/monstore/generer.py <<'PY'
#!/usr/bin/env python3
import base64, html, json, os, re, shutil, sys, urllib.parse, urllib.request
import xml.etree.ElementTree as ET

COMPTES = ["BaptisteTrix", "BaptisteNOX"]   # comptes GitHub à parcourir
SORTIE = os.environ.get("SORTIE", "/var/www/monstore/index.html")

def api(chemin):
    req = urllib.request.Request("https://api.github.com" + chemin,
        headers={"Accept": "application/vnd.github+json", "User-Agent": "monstore"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)

A = "{http://schemas.android.com/apk/res/android}"

def brut(depot, chemin):
    url = (f"https://raw.githubusercontent.com/{depot['full_name']}/"
           f"{urllib.parse.quote(depot.get('default_branch', 'main'))}/{urllib.parse.quote(chemin)}")
    with urllib.request.urlopen(url, timeout=20) as r:
        return r.read()

def couleur(v):
    """Couleur Android (#AARRGGBB) -> CSS."""
    v = (v or "").strip()
    if v.endswith("/white"): return "#fff"
    if v.endswith("/black"): return "#000"
    if v.endswith("/transparent"): return "none"
    if not v.startswith("#"): return None
    h = v[1:]
    if len(h) in (3, 4): h = "".join(c * 2 for c in h)
    if len(h) == 8:
        return "rgba(%d,%d,%d,%.3f)" % (int(h[2:4], 16), int(h[4:6], 16), int(h[6:8], 16), int(h[0:2], 16) / 255)
    return "#" + h

class Res:
    """Lit les ressources Android d'un dépôt et les convertit en SVG (repère 108x108)."""
    def __init__(self, depot, fichiers, racine):
        self.depot, self.fichiers, self.racine, self.defs, self.n = depot, fichiers, racine, [], 0

    def teinte(self, v, p=0):
        if v and v.startswith("@color/") and p < 5:
            nom = v.split("/")[1]
            for f in self.fichiers:
                if f.startswith(self.racine + "/values") and f.endswith(".xml"):
                    for c in ET.fromstring(brut(self.depot, f)).iter("color"):
                        if c.get("name") == nom:
                            return self.teinte(c.text.strip(), p + 1)
            return None
        return couleur(v)

    def dessin(self, ref, p=0):
        if not ref or p > 5: return ""
        if not ref.startswith("@") or ref.startswith(("@color/", "@android:")):
            c = self.teinte(ref)
            return f'<rect width="108" height="108" fill="{c}"/>' if c else ""
        genre, nom = ref[1:].split("/")
        motif = re.compile(re.escape(self.racine) + rf"/{genre}(-[^/]+)?/{re.escape(nom)}\.(png|webp|jpg|xml)$")
        trouves = [f for f in self.fichiers if motif.match(f)]
        images = [f for f in trouves if not f.endswith(".xml")]
        xml = [f for f in trouves if f.endswith(".xml")]
        if xml and (genre != "mipmap" or any("anydpi" in f for f in xml) or not images):
            return self.element(ET.fromstring(brut(self.depot, xml[0])), p + 1)
        if not images: return ""
        ordre = ["-mdpi", "-hdpi", "-xhdpi", "-xxhdpi", "-xxxhdpi"]
        f = max(images, key=lambda x: max([i for i, d in enumerate(ordre) if d + "/" in x or d + "-" in x] or [0]))
        mime = {"png": "png", "webp": "webp", "jpg": "jpeg"}[f.rsplit(".", 1)[1]]
        return (f'<image width="108" height="108" href="data:image/{mime};base64,'
                f'{base64.b64encode(brut(self.depot, f)).decode()}"/>')

    def couche(self, el, balise, p):
        c = el.find(balise)
        if c is None: return ""
        if c.get(A + "drawable"): return self.dessin(c.get(A + "drawable"), p)
        return "".join(self.element(x, p) for x in c)

    def element(self, el, p):
        if el.tag == "adaptive-icon":
            return self.couche(el, "background", p) + self.couche(el, "foreground", p)
        if el.tag == "vector":
            l, h = float(el.get(A + "viewportWidth", 24)), float(el.get(A + "viewportHeight", 24))
            corps = "".join(self.forme(x) for x in el)
            return f'<svg width="108" height="108" viewBox="0 0 {l} {h}">{corps}</svg>'
        if el.tag == "shape":
            s = el.find("solid")
            return self.dessin(s.get(A + "color"), p) if s is not None else self.degrade_forme(el)
        if el.tag in ("inset", "bitmap"):
            return self.dessin(el.get(A + "drawable") or el.get(A + "src"), p)
        if el.tag == "layer-list":
            return "".join(self.dessin(i.get(A + "drawable"), p) for i in el.findall("item"))
        return ""

    def degrade_forme(self, el):
        g = el.find("gradient")
        if g is None: return ""
        a, b = self.teinte(g.get(A + "startColor")), self.teinte(g.get(A + "endColor"))
        self.n += 1
        self.defs.append(f'<linearGradient id="g{self.n}" x1="0" y1="0" x2="1" y2="1"><stop stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient>')
        return f'<rect width="108" height="108" fill="url(#g{self.n})"/>'

    def peinture(self, el, attr):
        for x in el:   # dégradé déclaré dans <aapt:attr>
            if x.get("name") == "android:" + attr:
                g = x[0]
                arrets = [(i.get(A + "offset", "0"), i.get(A + "color")) for i in g.findall("item")]
                arrets = arrets or [("0", g.get(A + "startColor")), ("1", g.get(A + "endColor"))]
                self.n += 1
                stops = "".join(f'<stop offset="{o}" stop-color="{self.teinte(c)}"/>' for o, c in arrets)
                v = lambda k: g.get(A + k, "0")
                if g.get(A + "type") == "radial":
                    self.defs.append(f'<radialGradient id="g{self.n}" gradientUnits="userSpaceOnUse" cx="{v("centerX")}" cy="{v("centerY")}" r="{v("gradientRadius")}">{stops}</radialGradient>')
                else:
                    self.defs.append(f'<linearGradient id="g{self.n}" gradientUnits="userSpaceOnUse" x1="{v("startX")}" y1="{v("startY")}" x2="{v("endX")}" y2="{v("endY")}">{stops}</linearGradient>')
                return f"url(#g{self.n})"
        return self.teinte(el.get(A + attr))

    def forme(self, el):
        g = lambda k, d: el.get(A + k, d)
        if el.tag == "group":
            px, py = float(g("pivotX", 0)), float(g("pivotY", 0))
            t = (f'translate({float(g("translateX", 0)) + px} {float(g("translateY", 0)) + py}) rotate({g("rotation", 0)}) '
                 f'scale({g("scaleX", 1)} {g("scaleY", 1)}) translate({-px} {-py})')
            return f'<g transform="{t}">' + "".join(self.forme(x) for x in el) + "</g>"
        if el.tag != "path": return ""
        s = f'<path d="{html.escape(g("pathData", ""))}" fill="{self.peinture(el, "fillColor") or "none"}"'
        if g("fillAlpha", None): s += f' fill-opacity="{g("fillAlpha", 1)}"'
        if g("fillType", "") == "evenOdd": s += ' fill-rule="evenodd"'
        trait = self.peinture(el, "strokeColor")
        if trait:
            s += (f' stroke="{trait}" stroke-width="{g("strokeWidth", 1)}" stroke-opacity="{g("strokeAlpha", 1)}"'
                  f' stroke-linecap="{g("strokeLineCap", "butt")}" stroke-linejoin="{g("strokeLineJoin", "miter")}"')
        return s + "/>"

def icone_android(depot, fichiers):
    manifestes = sorted((f for f in fichiers if f.endswith("app/src/main/AndroidManifest.xml")), key=len)
    if not manifestes: return None
    app = ET.fromstring(brut(depot, manifestes[0])).find("application")
    ref = app.get(A + "icon") if app is not None else None
    if not ref: return None
    res = Res(depot, fichiers, manifestes[0].rsplit("/", 1)[0] + "/res")
    corps = res.dessin(ref)
    if not corps: return None
    # icône adaptative : Android n'affiche que le centre (72 sur 108)
    cadre = "18 18 72 72" if any("anydpi" in f and ref.split("/")[1] + ".xml" in f for f in fichiers) else "0 0 108 108"
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{cadre}"><defs>{"".join(res.defs)}</defs>{corps}</svg>'
    return "data:image/svg+xml;base64," + base64.b64encode(svg.encode()).decode()

def icone_depot(depot):
    """La vraie icône de l'appli, lue dans le dépôt (None si elle n'en a pas)."""
    try:
        branche = urllib.parse.quote(depot.get("default_branch", "main"))
        arbre = api(f"/repos/{depot['full_name']}/git/trees/{branche}?recursive=1")["tree"]
        return icone_android(depot, [f["path"] for f in arbre if f.get("type") == "blob"])
    except Exception as err:
        print(f"Icône de {depot['name']} illisible : {err}", file=sys.stderr)
        return None

def copier_apks(depot, version, apks):
    """Copie les APK sur le Pi : le bouton peut alors afficher la progression."""
    propre = lambda t: re.sub(r"[^A-Za-z0-9._-]", "_", t).lstrip(".") or "x"
    rel = f"apk/{propre(depot)}/{propre(version)}"
    dossier = os.path.join(os.path.dirname(SORTIE) or ".", rel)
    for a in apks:
        nom = propre(a["name"])
        cible = os.path.join(dossier, nom)
        try:
            if not (os.path.exists(cible) and os.path.getsize(cible) == a["size"]):
                os.makedirs(dossier, exist_ok=True)
                with urllib.request.urlopen(a["browser_download_url"], timeout=60) as r, open(cible + ".tmp", "wb") as f:
                    shutil.copyfileobj(r, f)
                os.chmod(cible + ".tmp", 0o644)
                os.replace(cible + ".tmp", cible)
            a["local"] = f"{rel}/{nom}"
        except Exception as err:       # à défaut, le bouton pointera vers GitHub
            print(f"APK {nom} non copié : {err}", file=sys.stderr)
    # supprime les anciennes versions
    parent = os.path.dirname(dossier)
    if os.path.isdir(dossier):
        for ancien in os.listdir(parent):
            if ancien != os.path.basename(dossier):
                shutil.rmtree(os.path.join(parent, ancien), ignore_errors=True)

def chercher():
    applis = []
    for compte in COMPTES:
        for depot in api(f"/users/{compte}/repos?per_page=100&sort=pushed"):
            if depot["fork"]:
                continue
            for rel in api(f"/repos/{depot['full_name']}/releases?per_page=10"):
                apks = [a for a in rel["assets"] if a["name"].lower().endswith(".apk")]
                if rel["draft"] or not apks:
                    continue
                copier_apks(depot["name"], rel["tag_name"], apks)
                applis.append({"nom": depot["name"], "desc": depot["description"] or "",
                               "version": rel["tag_name"], "date": (rel["published_at"] or "")[:10],
                               "notes": (rel.get("body") or "")[:600], "depot": depot.get("html_url", ""),
                               "icone": icone_depot(depot), "apks": apks})
                break
    return sorted(applis, key=lambda a: a["date"], reverse=True)

# Pictogrammes de secours (tracés au trait) quand le dépôt n'a pas d'icône
GLYPHES = [
    (r"clavier|keyboard", "#4f46e5", '<rect x="3" y="6" width="18" height="12" rx="2"/><path d="M7 10h.01M11 10h.01M15 10h.01M8 14h8"/>'),
    (r"game|jeu|poker|loup", "#db2777", '<rect x="2" y="7" width="20" height="11" rx="5"/><path d="M7 11v3M5.5 12.5h3M16 12h.01M18 14h.01"/>'),
    (r"recette|cuisine", "#ea580c", '<path d="M6 3v7a2 2 0 0 0 4 0V3M8 12v9M17 3c-2 2-3 5-3 8h3v10"/>'),
    (r"edt|agenda|planning", "#0891b2", '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>'),
    (r"scan|manga|lecture", "#16a34a", '<path d="M12 6c-2-2-5-2-9-1v14c4-1 7-1 9 1 2-2 5-2 9-1V5c-4-1-7-1-9 1zM12 6v14"/>'),
    (r"glotte|langue", "#7c3aed", '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18"/>'),
    (r"", "#475569", '<rect x="4" y="4" width="7" height="7" rx="2"/><rect x="13" y="4" width="7" height="7" rx="2"/><rect x="4" y="13" width="7" height="7" rx="2"/><rect x="13" y="13" width="7" height="7" rx="2"/>'),
]

def joli(nom):
    nom = re.sub(r"[-_]+", " ", nom)
    nom = re.sub(r"(?<=[a-z])(?=[A-Z])", " ", nom)
    return nom[:1].upper() + nom[1:]

def icone(a, i):
    for motif, couleur, trait in GLYPHES:
        if re.search(motif, a["nom"], re.I):
            break
    img = f'<img src="{html.escape(a["icone"])}" alt="" loading="lazy" onerror="this.remove()">' if a.get("icone") else ""
    return (f'<span class="ico" style="--c:{couleur}"><svg viewBox="0 0 24 24" fill="none" stroke="#fff" '
            f'stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">{trait}</svg>{img}</span>')

def page(applis):
    e = html.escape
    lignes, fiches = "", ""
    for i, a in enumerate(applis):
        apk = a["apks"][0]
        taille = f'{apk["size"]/1048576:.1f}'.replace(".", ",") + " Mo"
        jour = "/".join(reversed(a["date"].split("-")))
        nom, desc = e(joli(a["nom"])), e(a["desc"] or "Application Android")
        url = e(apk.get("local") or apk["browser_download_url"])
        dl = f'href="{url}" data-nom="{e(apk["name"])}" data-taille="{apk["size"]}"'
        autres = "".join(f'<a class="lien" href="{e(x["browser_download_url"])}">{e(x["name"])}</a>' for x in a["apks"][1:])
        notes = f'<h3>Nouveautés</h3><p class="notes">{e(a["notes"])}</p>' if a.get("notes") else ""
        source = f'<a class="lien" href="{e(a["depot"])}">Code source sur GitHub</a>' if a.get("depot") else ""
        lignes += (f'<li data-q="{e((a["nom"]+" "+joli(a["nom"])+" "+a["desc"]).lower())}">'
                   f'<a class="ouvrir" href="#app{i}">{icone(a,i)}<span class="txt"><b>{nom}</b><span>{desc}</span>'
                   f'<small>{e(a["version"])} · {taille}</small></span></a><a class="btn dl" {dl}><span>Installer</span></a></li>')
        fiches += (f'<section class="fiche" id="app{i}"><div class="panneau"><a class="retour" href="#_" aria-label="Retour">&#8592;</a>'
                   f'<div class="tete">{icone(a,i)}<div><h2>{nom}</h2><p>Baptiste Barré</p></div></div>'
                   f'<dl><div><dt>Version</dt><dd>{e(a["version"])}</dd></div><div><dt>Taille</dt><dd>{taille}</dd></div>'
                   f'<div><dt>Mise à jour</dt><dd>{jour}</dd></div></dl><a class="btn large dl" {dl}><span>Installer</span></a>'
                   f'<h3>À propos</h3><p>{desc}</p>{notes}{autres}{source}</div></section>')
    vide = "" if applis else '<p class="vide">Aucune application publiée pour le moment.</p>'
    n = len(applis)
    return f"""<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light dark">
<title>Baptiste Store</title><style>
:root{{--fond:#fff;--texte:#1f1f1f;--gris:#5f6368;--doux:#f1f3f4;--trait:#e3e5e8;--acc:#01875f;--sur:#fff}}
@media(prefers-color-scheme:dark){{:root{{--fond:#131314;--texte:#e3e3e3;--gris:#a8abb0;--doux:#1f2023;--trait:#2f3033;--acc:#7fd1ae;--sur:#04301f}}}}
*{{box-sizing:border-box;margin:0;padding:0}}body{{background:var(--fond);color:var(--texte);font:15px/1.45 system-ui,Roboto,sans-serif}}
a{{color:inherit;text-decoration:none}}.page{{max-width:760px;margin:auto;padding:0 16px 40px}}
header{{position:sticky;top:0;background:var(--fond);padding:14px 0 10px;z-index:1}}
h1{{font-size:21px;font-weight:600;margin-bottom:12px}}h1 i{{font-style:normal;color:var(--acc)}}
input{{width:100%;border:0;border-radius:28px;background:var(--doux);color:var(--texte);font:inherit;padding:14px 20px}}
.compte{{color:var(--gris);font-size:13px;margin:14px 0 4px}}ul{{list-style:none}}
li{{display:flex;align-items:center;gap:12px;padding:12px 0;border-bottom:1px solid var(--trait)}}li[hidden]{{display:none}}
.ouvrir{{display:flex;gap:14px;align-items:center;flex:1;min-width:0}}.txt{{display:flex;flex-direction:column;min-width:0}}
.txt b{{font-weight:600;font-size:16px}}.txt span,.txt small{{color:var(--gris);font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}}
.ico{{position:relative;display:grid;place-items:center;flex:0 0 60px;height:60px;border-radius:15px;overflow:hidden;background:var(--c)}}
.ico svg{{width:56%;height:56%}}.ico img{{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;background:#fff}}
.btn{{position:relative;overflow:hidden;display:inline-block;min-width:104px;text-align:center;background:var(--acc);color:var(--sur);font-weight:600;font-size:14px;padding:9px 18px;border-radius:22px;white-space:nowrap;-webkit-tap-highlight-color:transparent;transition:transform .1s}}
.btn:active{{transform:scale(.95)}}.btn span{{position:relative}}
.btn.charge,.btn.fini{{background:var(--doux);color:var(--texte)}}
.btn.charge::before{{content:"";position:absolute;left:0;top:0;bottom:0;width:var(--p,0%);background:var(--acc);opacity:.35;transition:width .2s}}
.btn.charge span::before{{content:"";display:inline-block;width:11px;height:11px;margin-right:7px;border:2px solid var(--acc);border-right-color:transparent;border-radius:50%;animation:tour .7s linear infinite;vertical-align:-1px}}
@keyframes tour{{to{{transform:rotate(360deg)}}}}
.fiche{{display:none;position:fixed;inset:0;background:var(--fond);overflow:auto;z-index:2}}.fiche:target{{display:block}}
.panneau{{max-width:760px;margin:auto;padding:14px 20px 40px}}.retour{{display:inline-block;font-size:26px;padding:0 12px 12px 0}}
.tete{{display:flex;gap:18px;align-items:center}}.tete .ico{{flex-basis:88px;height:88px;border-radius:22px}}
h2{{font-size:24px;font-weight:600}}.tete p{{color:var(--acc);font-weight:600}}
dl{{display:flex;justify-content:space-between;text-align:center;margin:22px 0}}dl div{{flex:1;border-left:1px solid var(--trait)}}dl div:first-child{{border:0}}
dt{{color:var(--gris);font-size:12px}}dd{{font-weight:600}}.btn.large{{display:block;padding:13px}}
h3{{font-size:17px;margin:26px 0 8px}}.panneau p{{overflow-wrap:anywhere}}.notes{{white-space:pre-line;color:var(--gris)}}
.lien{{display:block;color:var(--acc);margin-top:18px;font-weight:600}}.vide{{color:var(--gris);text-align:center;padding:50px 0}}
</style></head><body><div class="page"><header><h1>Baptiste <i>Store</i></h1>
<input type="search" placeholder="Rechercher une application" aria-label="Rechercher une application"></header>
<p class="compte">{n} application{'s' if n > 1 else ''}</p><ul>{lignes}</ul>{vide}</div>{fiches}
<script>document.querySelector('input').addEventListener('input',function(){{var q=this.value.toLowerCase();
document.querySelectorAll('li').forEach(function(l){{l.hidden=l.dataset.q.indexOf(q)<0}})}})
function fin(b,t){{b.classList.add('fini');t.textContent='✓';clearTimeout(b.retour);b.retour=setTimeout(function(){{b.classList.remove('fini');t.textContent='Installer'}},2500)}}
function enregistrer(u,n){{var a=document.createElement('a');a.href=u;a.download=n;document.body.appendChild(a);a.click();a.remove()}}
document.querySelectorAll('.dl').forEach(function(b){{b.addEventListener('click',async function(ev){{
if(!b.getAttribute('href').startsWith('apk/'))return;ev.preventDefault();var t=b.querySelector('span'),n=b.dataset.nom;
if(b.classList.contains('charge'))return;if(b.blob){{enregistrer(b.blob,n);fin(b,t);return}}
b.classList.add('charge');t.textContent='0 %';
try{{var r=await fetch(b.getAttribute('href'));if(!r.ok)throw 0;var lu=r.body.getReader(),morceaux=[],recu=0;
for(;;){{var x=await lu.read();if(x.done)break;morceaux.push(x.value);recu+=x.value.length;
var p=Math.min(100,Math.round(recu*100/b.dataset.taille));b.style.setProperty('--p',p+'%');t.textContent=p+' %'}}
b.blob=URL.createObjectURL(new Blob(morceaux,{{type:'application/vnd.android.package-archive'}}));
enregistrer(b.blob,n);fin(b,t)}}
catch(err){{t.textContent='Réessayer'}}b.classList.remove('charge')}})}})</script></body></html>"""

def ecrire_versions(applis):
    """Petit fichier lu par le bot Telegram pour annoncer les nouvelles versions."""
    versions = {a["depot"] or a["nom"]: {"nom": joli(a["nom"]), "version": a["version"],
                "maj": max(str(x.get("updated_at") or x["size"]) for x in a["apks"])} for a in applis}
    cible = os.path.join(os.path.dirname(SORTIE) or ".", "versions.json")
    with open(cible + ".tmp", "w", encoding="utf-8") as f:
        json.dump(versions, f)
    os.chmod(cible + ".tmp", 0o644)
    os.replace(cible + ".tmp", cible)

if __name__ == "__main__":
    try:
        applis = chercher()
        contenu = page(applis)
    except Exception as err:          # ex. limite de l'API : on garde l'ancienne page
        sys.exit(f"GitHub inaccessible : {err}")
    tmp = SORTIE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(contenu)
    os.chmod(tmp, 0o644)
    os.replace(tmp, SORTIE)
    ecrire_versions(applis)
PY

cat > /etc/systemd/system/monstore.service <<'UNIT'
[Unit]
Description=Mon Store (serveur web)
After=network.target
[Service]
User=nobody
ExecStart=/usr/bin/python3 -m http.server 8080 --directory /var/www/monstore
Restart=always
[Install]
WantedBy=multi-user.target
UNIT

cat > /etc/systemd/system/monstore-maj.service <<'UNIT'
[Unit]
Description=Mise à jour de Mon Store
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
User=nobody
ExecStart=/usr/bin/python3 /opt/monstore/generer.py
UNIT

cat > /etc/systemd/system/monstore-maj.timer <<'UNIT'
[Unit]
Description=Mise à jour horaire de Mon Store
[Timer]
OnBootSec=1min
OnUnitActiveSec=1h
[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now monstore.service monstore-maj.timer
systemctl restart monstore.service
systemctl start monstore-maj.service || echo "Mise à jour échouée : journalctl -u monstore-maj"
echo "✔ Mon Store : http://monpi:8080"
