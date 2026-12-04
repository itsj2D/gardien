#!/usr/bin/python3
# -*- coding: utf-8 -*-
# © 2026 itsj2D. Tous droits réservés. Voir le fichier LICENSE.
"""gardien : surveille la RAM et le processeur du Mac, freine les processus
gourmands et termine ceux que vous avez déclarés inutiles.

  gardien                surveillance en direct (demande avant de fermer une app)
  gardien --auto         sans questions : ne ferme que les processus « inutiles »
  gardien --simulation   montre ce qu'il ferait, sans rien toucher
  gardien statut         photo instantanée des plus gros consommateurs
  gardien journal        dernières actions
  gardien config         ouvre les réglages (seuils, listes protégés / inutiles)
  gardien service        état du gardien automatique (lancé à l'ouverture de session)
  gardien service activer | desactiver | redemarrer
  gardien barre          icône dans la barre des menus : activer | desactiver
  gardien pause [MIN]    met la surveillance en pause (MIN minutes, sinon jusqu'à « reprendre »)
  gardien reprendre      relance la surveillance après une pause
  gardien proteger NOM   ajoute NOM aux protégés (et le retire des inutiles)
  gardien inutile NOM    ajoute NOM aux inutiles (et le retire des protégés)
  gardien reglages       lire | ecrire JSON | origine  (utilisé par la fenêtre de réglages)
  gardien ventilateurs   état ; auto | TR_MIN (ex. 3500) ; installer | desinstaller
  gardien langue         langue de Gardien : fr | en (anglais)
  gardien version        version, auteur et signature
  gardien aide           cette aide

Le gardien automatique tourne en mode --auto, sans fenêtre. Quand vous lancez « gardien »
dans un terminal, il se met en pause et reprend tout seul quand vous quittez.

Options : --cible MOTIF   n'agit que sur les processus dont le nom contient MOTIF
          --intervalle N  secondes entre deux mesures (5 par défaut)
          --duree N       s'arrête tout seul après N secondes

Ce qu'il fait, du plus doux au plus fort :
  1. un processus dépasse le seuil CPU 30 s    -> passé en arrière-plan (priorité basse)
  2. toujours gourmand et Mac saturé           -> plafonné (gelé/dégelé par tranches)
  3. processus de la liste « inutiles »        -> terminé
  4. mémoire saturée ou CPU abusif 10 min      -> vous demande s'il faut fermer l'app
Il ne touche jamais aux processus système, aux protégés, ni à l'app au premier plan.
Quand il s'arrête (q, Ctrl+C, fenêtre fermée), tout ce qu'il a freiné revient à la normale.

Les commandes ont aussi un nom anglais (status, log, resume, protect, fans, language…) :
« gardien language en » passe Gardien en anglais.
"""
import fcntl
import fnmatch
import json
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import threading
import time

VERSION = "0.11.0"                      # seule source du numéro de version (app et paquet le lisent ici)
AUTEUR = "itsj2D"
COPYRIGHT = "© 2026 itsj2D. Tous droits réservés."
from collections import deque
from datetime import datetime

DOSSIER = os.environ.get("GARDIEN_DOSSIER", os.path.expanduser("~/.gardien"))
F_CONFIG = os.path.join(DOSSIER, "config.json")
F_NOTIFS = os.path.join(DOSSIER, "notifications.jsonl")     # lues et affichées par l'app (logo de Gardien)
F_JOURNAL = os.path.join(DOSSIER, "journal.log")
F_ETAT = os.path.join(DOSSIER, "etat.json")
F_VERROU = os.path.join(DOSSIER, "gardien.lock")
F_LOG_SERVICE = os.path.join(DOSSIER, "service.log")
F_STATUT = os.path.join(DOSSIER, "statut.json")      # lu par l'icône de la barre des menus
F_PAUSE = os.path.join(DOSSIER, "pause.json")
LABEL = os.environ.get("GARDIEN_LABEL", "local.gardien")
F_PLIST = os.path.expanduser("~/Library/LaunchAgents/%s.plist" % LABEL)
LABEL_BARRE = LABEL + ".barre"
F_PLIST_BARRE = os.path.expanduser("~/Library/LaunchAgents/%s.plist" % LABEL_BARRE)
def trouver_app():
    """L'app de la barre des menus : dans Applications, sinon dans le dossier de Gardien."""
    for chemin in ("/Applications/Gardien.app", os.path.join(DOSSIER, "GardienBarre.app")):
        if os.path.exists(os.path.join(chemin, "Contents", "MacOS", "GardienBarre")):
            return chemin
    return "/Applications/Gardien.app"


APP_BARRE = trouver_app()
F_LOG_BARRE = os.path.join(DOSSIER, "barre.log")
TOUJOURS_PROTEGES = ["GardienBarre"]
HISTORIQUE = 40                                      # mesures gardées pour les petits graphiques
MOI = os.getuid()
MON_PID = os.getpid()
NCPU = os.cpu_count() or 1
ENV_C = dict(os.environ, LC_ALL="C", LANG="C")
LANGUES = ("fr", "en")                               # langues de Gardien (voir T(), plus bas)

AIDE_CPU = ("100 = un cœur entier (le Mac en compte %d). seuil_systeme_pct = charge totale "
            "du Mac au-delà de laquelle on plafonne. plafond_pct = part de CPU laissée à un "
            "processus plafonné. question_apres_s = durée cumulée d'abus avant de vous "
            "proposer de le fermer.")
DEFAUT = {
    "_aide": "Réglages du gardien. Les noms acceptent * (ex. \"Google*Update*\") et désignent "
             "le nom du processus OU le nom de l'application (.app) qui le contient. "
             "Relancez gardien après une modification.",
    "intervalle_s": 5,
    "cpu": {
        "_aide": AIDE_CPU % NCPU,
        "seuil_processus_pct": 80,
        "duree_avant_action_s": 30,
        "seuil_systeme_pct": 85,
        "plafond_pct": 40,
        "duree_plafond_s": 120,
        "question_apres_s": 600,
    },
    "ram": {
        "_aide": "La mémoire est considérée saturée si macOS signale une pression mémoire ou "
                 "s'il reste moins de seuil_libre_pct %% de libre. Le gardien propose alors de "
                 "fermer la plus grosse app dépassant seuil_app_mo (toutes ses parties comprises). "
                 "macOS ne permet pas de plafonner la RAM d'un processus : on la libère en fermant.",
        "seuil_libre_pct": 15,
        "seuil_app_mo": 1500,
    },
    "inutiles": {
        "_aide": "quand_terminer : \"toujours\" (dès qu'il apparaît), \"si_gourmand\" (s'il dépasse "
                 "cpu_pct ou ram_mo, ou si la mémoire est saturée) ou \"jamais\". Répondre [t] à "
                 "une question ajoute l'app ici.",
        "quand_terminer": "si_gourmand",
        "cpu_pct": 10,
        "ram_mo": 200,
        "liste": [
            "Android File Transfer Agent",
            "GoogleUpdater", "GoogleSoftwareUpdateAgent", "ksfetch",
            "Microsoft AutoUpdate", "Microsoft Update Assistant",
            "AdobeCRDaemon", "Adobe Crash Handler",
            "Install Spotify", "Opera Installer",
        ],
    },
    "proteges": [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "Finder", "Dock",
        "SystemUIServer", "ControlCenter", "NotificationCenter", "Spotlight",
        "Terminal", "iTerm2", "Warp", "Ghostty", "Alacritty", "kitty", "WezTerm",
        "login", "zsh", "-zsh", "bash", "-bash", "sh", "fish", "tmux*", "screen",
        "ssh", "sshd", "claude", "Claude", "Activity Monitor", "coreaudiod", "caffeinate",
    ],
    "sans_gel": [
        "postgres*", "Postgres*", "redis-server*", "mysqld*", "mariadbd*", "mongod*",
        "com.docker.*", "Docker*", "qemu*", "*Virtualization*", "VirtualBox*", "Parallels*", "UTM*",
        "zoom.us", "MSTeams", "Microsoft Teams*", "Discord*", "WhatsApp*", "FaceTime", "Spotify*", "Music",
        "Opera*", "Google Chrome*", "Safari*", "Firefox*", "Microsoft Edge*", "Brave*", "Arc*",
    ],
    "_aide_listes": "proteges : jamais touchés. sans_gel : peuvent passer en arrière-plan mais ne "
                    "sont jamais gelés (bases de données, machines virtuelles, visio, musique, "
                    "navigateurs : un appel dans un onglet ne doit pas saccader).",
    "barre": {
        "_aide": "Icône de la barre des menus. temperature_dans_la_barre : affiche aussi la "
                 "température du processeur à côté du CPU et de la RAM (elle est toujours dans le menu).",
        "temperature_dans_la_barre": False,
    },
    "limites": [],
    "_aide_limites": "limites : une entrée par app limitée {nom, priorite_basse, cpu_max (%, 0 = aucun), "
                     "ram_max_mo (0 = aucun), ram_action (\"prevenir\" ou \"fermer\")}. Elles passent avant "
                     "les protégés et s'arrêtent pendant les pauses. Se règlent dans le Gestionnaire.",
    "ventilateurs": {
        "_aide": "mode : \"auto\" (macOS décide) ou \"manuel\" (au moins tr_min tours/min). Ce n'est qu'un "
                 "minimum, toujours ramené entre le minimum d'Apple et le maximum du Mac. Il faut le "
                 "programme d'aide : gardien ventilateurs installer.",
        "mode": "auto",
        "tr_min": 3500,
    },
}

LABEL_VENTILOS = "local.gardien.ventilateurs"
F_PLIST_VENTILOS = "/Library/LaunchDaemons/%s.plist" % LABEL_VENTILOS
AIDE_VENTILOS = os.path.join(APP_BARRE, "Contents", "MacOS", "GardienVentilateurs")
INSTALLEUR_VENTILOS = os.path.join(DOSSIER, "barre", "ventilateurs-installer.sh")

# Réglages modifiables depuis la fenêtre « Réglages de Gardien » : (minimum, maximum).
LIMITES = {
    ("intervalle_s",): (2, 60),
    ("cpu", "seuil_processus_pct"): (10, 100 * NCPU),
    ("cpu", "duree_avant_action_s"): (5, 600),
    ("cpu", "seuil_systeme_pct"): (30, 100),
    ("cpu", "plafond_pct"): (5, 100),
    ("cpu", "duree_plafond_s"): (30, 3600),
    ("cpu", "question_apres_s"): (60, 7200),
    ("ram", "seuil_libre_pct"): (2, 50),
    ("ram", "seuil_app_mo"): (100, 65536),
    ("inutiles", "cpu_pct"): (1, 100 * NCPU),
    ("inutiles", "ram_mo"): (10, 65536),
    ("ventilateurs", "tr_min"): (1000, 8000),   # le programme d'aide ramène ensuite aux limites du Mac
}
LISTES = {("proteges",), ("sans_gel",), ("inutiles", "liste")}
CHOIX = {("langue",): LANGUES,
         ("inutiles", "quand_terminer"): ("toujours", "si_gourmand", "jamais"),
         ("ventilateurs", "mode"): ("auto", "manuel"),
         ("barre", "temperature_dans_la_barre"): (True, False)}

RE_APP = re.compile(r"^(.*?/([^/]+)\.app)(?:/|$)")
RE_INTERPRETE = re.compile(r"^(node|python[\d.]*|ruby|php[\d.]*|java|bun|deno|perl)$", re.I)
PREFIXES_APPLE = ("/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/",
                  "/Library/Apple/")

COULEUR = sys.stdout.isatty()


def c(texte, code):
    return "\033[%sm%s\033[0m" % (code, texte) if COULEUR else texte


def run(cmd, timeout=10):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, env=ENV_C,
                              timeout=timeout).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def ok(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, env=ENV_C, timeout=10).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


# ---------------------------------------------------------------- langue
# Deux langues, "fr" et "en", choisies dans config.json (clé « langue ») : à l'installation, dans
# Paramètres › Général, ou avec « gardien langue ». Sans choix enregistré (pas encore de config.json,
# ou installation d'avant le choix de la langue) : la langue du Mac (français s'il est en français,
# sinon anglais), inscrite dans config.json à sa création.
# Les textes sont écrits en français dans le code ; T() les traduit avec la table EN, en fin de fichier.
LANGUE = "fr"                                        # réglée par main() et charger_config()


def langue_du_mac():
    """« fr » si la langue principale du Mac est le français, sinon « en »."""
    m = re.search(r'"?([A-Za-z]+)', run(["defaults", "read", "-g", "AppleLanguages"]).replace("(", " ", 1))
    code = m.group(1) if m else os.environ.get("LANG", "")
    return "fr" if code.lower().startswith("fr") else "en"


def langue_de(perso):
    """La langue d'un config.json déjà lu (voir plus haut)."""
    l = perso.get("langue") if isinstance(perso, dict) else None
    return l if l in LANGUES else langue_du_mac()


def lire_langue():
    try:
        with open(F_CONFIG, encoding="utf-8") as f:
            return langue_de(json.load(f))
    except (OSError, ValueError):            # pas de réglages (ou illisibles) : la langue du Mac
        return langue_du_mac()


def T(texte):
    """Le texte dans la langue choisie : le français sert de clé à la table EN."""
    if LANGUE == "fr":
        return texte
    t = EN.get(texte, texte)
    return t[1] if isinstance(t, tuple) else t


def TN(n, un, plusieurs=None):
    """Singulier ou pluriel selon n (français : 0 et 1 au singulier ; anglais : 1 seulement).
    En anglais, l'entrée de la table peut être un couple (singulier, pluriel)."""
    if LANGUE == "fr":
        return un if n <= 1 or not plusieurs else plusieurs
    t = EN.get(un, un)
    if isinstance(t, tuple):
        return t[0] if n == 1 else t[1]
    return t


def taille(mo):
    return T("%.1f Go") % (mo / 1024) if mo >= 1024 else T("%d Mo") % mo


def icone_lancee():
    return subprocess.run(["/usr/bin/pgrep", "-x", "GardienBarre"], capture_output=True).returncode == 0


def notifier(titre, texte):
    """Affichée par l'app Gardien (avec son logo) quand l'icône tourne ; sinon par AppleScript."""
    if icone_lancee():
        try:
            lignes = []
            if os.path.exists(F_NOTIFS):
                with open(F_NOTIFS, encoding="utf-8") as f:
                    lignes = f.read().splitlines()[-30:]
            lignes.append(json.dumps({"t": time.time(), "titre": titre, "texte": texte}, ensure_ascii=False))
            tmp = F_NOTIFS + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                f.write("\n".join(lignes) + "\n")
            os.replace(tmp, F_NOTIFS)
            return
        except OSError:
            pass
    texte = texte.replace("\\", "").replace('"', "'")
    subprocess.Popen(["osascript", "-e", 'display notification "%s" with title "%s"' % (texte, titre)],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


# ---------------------------------------------------------------- réglages

def fusion(defaut, perso):
    res = dict(defaut)
    for k, v in perso.items():
        if isinstance(v, dict) and isinstance(defaut.get(k), dict):
            res[k] = fusion(defaut[k], v)
        else:
            res[k] = v
    return res


def ecrire_json(chemin, donnees):
    tmp = chemin + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(donnees, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(tmp, chemin)


def defaut(langue):
    """Les réglages d'origine à écrire dans config.json : explications (« _aide ») et langue choisies."""
    d = json.loads(json.dumps(DEFAUT))

    def traduire(x):
        for k, v in x.items():
            if k.startswith("_aide") and isinstance(v, str):
                x[k] = T(v)
            elif isinstance(v, dict):
                traduire(v)
    traduire(d)
    d["cpu"]["_aide"] = T(AIDE_CPU) % NCPU
    d["langue"] = langue
    return d


def remplacer_aides(perso, modele):
    """Remet dans config.json (déjà lu) les explications « _aide » de `modele` (après un changement de langue)."""
    for k, v in modele.items():
        if k.startswith("_aide") and k in perso:
            perso[k] = v
        elif isinstance(v, dict) and isinstance(perso.get(k), dict):
            remplacer_aides(perso[k], v)


def charger_config():
    """Lit config.json (le crée s'il manque) et règle la langue de Gardien d'après lui."""
    global LANGUE
    os.makedirs(DOSSIER, exist_ok=True)
    if not os.path.exists(F_CONFIG):
        LANGUE = langue_du_mac()
        d = defaut(LANGUE)
        ecrire_json(F_CONFIG, d)
        return fusion(DEFAUT, d)
    try:
        with open(F_CONFIG, encoding="utf-8") as f:
            perso = json.load(f)
    except ValueError as e:
        LANGUE = langue_du_mac()
        sys.exit(T("Réglages illisibles (%s) : %s\nCorrigez le fichier, ou supprimez-le pour "
                   "revenir aux valeurs par défaut.") % (F_CONFIG, e))
    LANGUE = langue_de(perso)
    return fusion(DEFAUT, perso)


def modifier_listes(nom, ajouter_a, retirer_de=None):
    """Ajoute `nom` à une liste des réglages (ex. ("inutiles", "liste")) et le retire
    éventuellement d'une autre. Renvoie True si le fichier a changé."""
    cfg = charger_config()
    try:
        with open(F_CONFIG, encoding="utf-8") as f:
            perso = json.load(f)
    except (OSError, ValueError):
        perso = {}

    def liste(chemin):
        d_cfg, d_perso = cfg, perso
        for k in chemin[:-1]:
            d_cfg = d_cfg[k]
            d_perso = d_perso.setdefault(k, dict(d_cfg))
        return d_perso.setdefault(chemin[-1], list(d_cfg[chemin[-1]]))

    change = False
    cible = liste(ajouter_a)
    if nom not in cible:
        cible.append(nom)
        change = True
    if retirer_de:
        source = liste(retirer_de)
        if nom in source:
            source.remove(nom)
            change = True
    if change:
        ecrire_json(F_CONFIG, perso)
    return change


def valider_limites(valeur):
    if not isinstance(valeur, list):
        raise ValueError(T("limites : une liste est attendue"))
    propre, vus = [], set()
    for lim in valeur:
        if not isinstance(lim, dict):
            raise ValueError(T("limites : chaque entrée doit être un objet"))
        nom = lim.get("nom")
        if not isinstance(nom, str) or not nom.strip():
            raise ValueError(T("limites : nom manquant"))
        nom = nom.strip()
        if nom.lower() in vus:
            continue
        vus.add(nom.lower())
        basse = lim.get("priorite_basse", False)
        if not isinstance(basse, bool):
            raise ValueError(T("limites : priorite_basse doit valoir true ou false"))
        nombres = {}
        for cle, bas, haut in (("cpu_max", 10, 100 * NCPU), ("ram_max_mo", 100, 65536)):
            v = lim.get(cle, 0) or 0
            if isinstance(v, bool) or not isinstance(v, (int, float)):
                raise ValueError(T("limites : %s doit être un nombre") % cle)
            nombres[cle] = 0 if v <= 0 else int(round(min(haut, max(bas, v))))
        action = lim.get("ram_action", "prevenir")
        if action not in ("prevenir", "fermer"):
            raise ValueError(T("limites : ram_action doit valoir prevenir ou fermer"))
        if basse or nombres["cpu_max"] or nombres["ram_max_mo"]:      # sinon rien à limiter
            propre.append({"nom": nom, "priorite_basse": basse, "cpu_max": nombres["cpu_max"],
                           "ram_max_mo": nombres["ram_max_mo"], "ram_action": action})
    return propre


def valider_reglage(chemin, valeur):
    """Renvoie la valeur nettoyée (bornée, dédoublonnée…) ou lève ValueError."""
    if chemin == ("limites",):
        return valider_limites(valeur)
    if chemin in LIMITES:
        if isinstance(valeur, bool) or not isinstance(valeur, (int, float)):
            raise ValueError(T("%s : un nombre est attendu") % ".".join(chemin))
        bas, haut = LIMITES[chemin]
        return int(round(min(haut, max(bas, valeur))))
    if chemin in LISTES:
        if not isinstance(valeur, list):
            raise ValueError(T("%s : une liste est attendue") % ".".join(chemin))
        propre = []
        for nom in valeur:
            nom = nom.strip() if isinstance(nom, str) else ""
            if nom and nom not in propre:
                propre.append(nom)
        return propre
    if chemin in CHOIX:
        if valeur not in CHOIX[chemin] or isinstance(valeur, bool) != isinstance(CHOIX[chemin][0], bool):
            raise ValueError(T("%s : valeur non permise (%r)") % (".".join(chemin), valeur))
        return valeur
    raise ValueError(T("réglage inconnu : %s") % ".".join(chemin))


def ecrire_reglages(modifs):
    """Applique {"cpu": {"plafond_pct": 30}, "proteges": [...], ...} au fichier de réglages,
    après validation de chaque valeur. Les listes sont remplacées en entier."""
    charger_config()                      # crée le fichier s'il manque, vérifie qu'il est lisible
    with open(F_CONFIG, encoding="utf-8") as f:
        perso = json.load(f)
    feuilles = []

    def parcourir(d, chemin):
        for k, v in d.items():
            c = chemin + (k,)
            if isinstance(v, dict):
                parcourir(v, c)
            else:
                feuilles.append((c, valider_reglage(c, v)))

    if not isinstance(modifs, dict):
        raise ValueError(T("un objet JSON est attendu"))
    parcourir(modifs, ())
    for chemin, valeur in feuilles:
        d = perso
        for k in chemin[:-1]:
            if not isinstance(d.get(k), dict):
                d[k] = {}
            d = d[k]
        d[chemin[-1]] = valeur
    ecrire_json(F_CONFIG, perso)
    return len(feuilles)


def heure(ts):
    return datetime.fromtimestamp(ts).strftime("%H:%M")


def lire_pause():
    """None : pas de pause. 0 : pause jusqu'à « gardien reprendre ». Sinon : fin de la pause."""
    try:
        with open(F_PAUSE, encoding="utf-8") as f:
            jusqua = json.load(f).get("jusqua")
    except FileNotFoundError:
        return None
    except (OSError, ValueError, AttributeError):
        return 0
    if jusqua and time.time() >= jusqua:
        try:
            os.remove(F_PAUSE)
        except OSError:
            pass
        return None
    return float(jusqua) if jusqua else 0


# ---------------------------------------------------------------- mesures

class Proc(object):
    __slots__ = ("pid", "ppid", "uid", "cpu", "ram", "comm", "nom", "app", "app_chemin", "args")

    def __init__(self, pid, ppid, uid, cpu, ram, comm):
        self.pid, self.ppid, self.uid, self.cpu, self.ram, self.comm = pid, ppid, uid, cpu, ram, comm
        self.nom = comm.rsplit("/", 1)[-1] if "/" in comm else comm
        m = RE_APP.match(comm)
        self.app_chemin = m.group(1) if m else None
        self.app = m.group(2) if m else None
        self.args = ""

    @property
    def cle(self):
        return (self.pid, self.comm)

    @property
    def apple(self):
        return self.comm.startswith(PREFIXES_APPLE) or self.nom.startswith("com.apple.")

    @property
    def groupe(self):
        return self.app_chemin or "pid:%d" % self.pid

    @property
    def nom_groupe(self):
        return self.app or self.nom


def lister_processus():
    procs = {}
    for ligne in run(["ps", "-axo", "pid=,ppid=,uid=,pcpu=,rss=,comm="]).splitlines():
        champs = ligne.split(None, 5)
        if len(champs) < 6:
            continue
        try:
            p = Proc(int(champs[0]), int(champs[1]), int(champs[2]), float(champs[3]),
                     int(champs[4]) / 1024.0, champs[5].strip())
        except ValueError:
            continue
        procs[p.pid] = p
    return procs


def comm_de(pid):
    return run(["ps", "-o", "comm=", "-p", str(pid)]).strip()


def memoire():
    m = re.search(r"free percentage:\s*(\d+)", run(["memory_pressure", "-Q"]))
    libre = int(m.group(1)) if m else None
    try:
        niveau = int(run(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"]).strip())
    except ValueError:
        niveau = 1
    m = re.search(r"total = ([\d.]+)M\s+used = ([\d.]+)M", run(["sysctl", "-n", "vm.swapusage"]))
    swap_t, swap_u = (float(m.group(1)), float(m.group(2))) if m else (0.0, 0.0)
    return libre, niveau, swap_u, swap_t


_RAM_TOTALE = []


def ram_utilisee():
    """(Mo utilisés, Mo au total), calculés comme « Mémoire utilisée » dans le Moniteur
    d'activité : mémoire des apps + mémoire résidente + mémoire compressée."""
    if not _RAM_TOTALE:
        try:
            _RAM_TOTALE.append(int(run(["sysctl", "-n", "hw.memsize"]).strip()) / 1048576.0)
        except ValueError:
            _RAM_TOTALE.append(0.0)
    sortie = run(["vm_stat"])
    m = re.search(r"page size of (\d+)", sortie)
    page = int(m.group(1)) if m else 4096

    def pages(nom):
        m = re.search(r"^%s:\s+(\d+)" % re.escape(nom), sortie, re.M)
        return int(m.group(1)) if m else 0

    apps = pages("Anonymous pages") - pages("Pages purgeable")
    if apps <= 0:
        apps = pages("Pages active")
    utilise = (apps + pages("Pages wired down") + pages("Pages occupied by compressor")) * page
    return utilise / 1048576.0, _RAM_TOTALE[0]


def disque():
    """(Go libres, Go au total) du disque principal."""
    for chemin in ("/System/Volumes/Data", "/"):
        try:
            s = os.statvfs(chemin)
            return s.f_bavail * s.f_frsize / 1e9, s.f_blocks * s.f_frsize / 1e9
        except OSError:
            continue
    return None, None


def apps_graphiques():
    """pid -> bundleID des applications avec interface (type Foreground)."""
    res, bundle = {}, None
    for ligne in run(["lsappinfo", "list"]).splitlines():
        s = ligne.strip()
        if re.match(r"^\d+\) ", s):
            bundle = None
        elif s.startswith("bundleID="):
            bundle = s.split("=", 1)[1].strip('"')
        else:
            m = re.match(r'pid = (\d+) type="(\w+)"', s)
            if m and m.group(2) == "Foreground":
                res[int(m.group(1))] = bundle
    return res


def pid_premier_plan():
    m = re.search(r"ASN:0x([0-9a-fA-F]+)-(?:0x)?([0-9a-fA-F]+)", run(["lsappinfo", "front"]))
    if not m:
        return None
    m2 = re.search(r'"pid"=(\d+)',
                   run(["lsappinfo", "info", "-only", "pid", "0x%s-0x%s" % (m.group(1), m.group(2))]))
    return int(m2.group(1)) if m2 else None


def correspond(p, motifs):
    """'nom' si le nom du processus correspond, 'app' si c'est son application, sinon None."""
    nom, app = p.nom.lower(), (p.app or "").lower()
    for motif in motifs:
        m = motif.lower()
        if fnmatch.fnmatchcase(nom, m):
            return "nom"
        if app and fnmatch.fnmatchcase(app, m):
            return "app"
    return None


# ---------------------------------------------------------------- plafonnement

class Plafond(threading.Thread):
    """Laisse tourner le processus une fraction `part` du temps, par tranches de 100 ms."""

    def __init__(self, pid, part):
        threading.Thread.__init__(self, daemon=True)
        self.pid, self.part, self.stop = pid, part, threading.Event()

    def run(self):
        try:
            while not self.stop.is_set():
                os.kill(self.pid, signal.SIGCONT)
                if self.stop.wait(0.1 * self.part):
                    break
                os.kill(self.pid, signal.SIGSTOP)
                if self.stop.wait(0.1 * (1 - self.part)):
                    break
        except OSError:
            pass
        finally:
            try:
                os.kill(self.pid, signal.SIGCONT)
            except OSError:
                pass

    def arreter(self):
        self.stop.set()
        self.join(2)


# ---------------------------------------------------------------- le gardien

class Gardien(object):
    def __init__(self, cfg, simu=False, auto=False, cible=None, intervalle=None, service=False):
        self.cfg, self.simu, self.cible, self.service = cfg, simu, cible, service
        self.intervalle = intervalle or float(cfg.get("intervalle_s", 5))
        self.tty = sys.stdin.isatty() and not service
        self.interactif = not auto and not simu and not service and self.tty
        self.suivi = {}           # cle -> état de surveillance CPU
        self.plafonds = {}        # cle -> Plafond
        self.limites_plafonds = {}  # cle -> Plafond posé par une limite de l'utilisateur
        self.limites_arriere = {}   # cle -> pid passé en priorité basse par une limite
        self.limites_part = {}      # groupe -> part de temps laissée (ajustée à chaque tour)
        self.limites_vues = set()   # groupes déjà annoncés dans le journal
        self.limites_actions = {}   # groupe -> dernier avertissement / fermeture (mémoire)
        self.arriere = {}         # cle -> pid passé en arrière-plan par nous
        self.a_achever = []       # [echeance, pid, comm, nom] : SIGKILL si toujours là
        self.fermetures = []      # [echeance, pid, nom] : app à qui on a demandé de quitter
        self.terminaisons = {}    # nom -> [instants]
        self.abandon = set()
        self.questions = {}       # groupe -> instant de la dernière question
        self.echecs = set()
        self.args_cache = {}
        self.recentes = deque(maxlen=8)
        self.ancetres, self.apps, self.groupe_front = set(), {}, None
        self.questions_ouvertes = {}  # groupe -> question en attente (affichée dans la barre)
        self.hist_cpu, self.hist_ram, self.hist_ram_etat = (deque(maxlen=HISTORIQUE),
                                                            deque(maxlen=HISTORIQUE),
                                                            deque(maxlen=HISTORIQUE))
        self.en_pause = not simu and lire_pause() is not None
        if not simu and os.path.exists(F_JOURNAL):
            with open(F_JOURNAL, encoding="utf-8") as f:   # montrer ce qui a été fait avant
                for ligne in deque(f, maxlen=5):
                    self.recentes.append(ligne.rstrip("\n")[11:])
        if not simu:                  # garder l'historique des graphiques après un rechargement
            try:
                with open(F_STATUT, encoding="utf-8") as f:
                    ancien = json.load(f)
                if time.time() - ancien.get("t", 0) < 60:
                    self.hist_cpu.extend(ancien["cpu"]["hist"])
                    self.hist_ram.extend(ancien["ram"]["hist"])
                    self.hist_ram_etat.extend(ancien["ram"]["hist_etat"])
            except (OSError, ValueError, KeyError, TypeError, AttributeError):
                pass

    # --- journal
    def log(self, msg, notif=False):
        if self.simu:
            msg = "[simulation] " + msg
        self.recentes.append("%s  %s" % (datetime.now().strftime("%H:%M:%S"), msg))
        if not self.simu:
            try:
                if os.path.exists(F_JOURNAL) and os.path.getsize(F_JOURNAL) > 1000000:
                    os.replace(F_JOURNAL, F_JOURNAL + ".1")
                with open(F_JOURNAL, "a", encoding="utf-8") as f:
                    f.write("%s  %s\n" % (datetime.now().strftime("%Y-%m-%d %H:%M:%S"), msg))
            except OSError:
                pass
            if notif:
                notifier("Gardien", msg)

    # --- état persistant (pour tout dégeler si le gardien est tué brutalement)
    def sauver_etat(self):
        if self.simu:
            return
        ecrire_json(F_ETAT, {"geles": [list(k) for k in list(self.plafonds) + list(self.limites_plafonds)],
                             "arriere_plan": [list(k) for k in list(self.arriere) + list(self.limites_arriere)]})

    def recuperer_etat(self):
        if self.simu or not os.path.exists(F_ETAT):
            return
        try:
            with open(F_ETAT, encoding="utf-8") as f:
                etat = json.load(f)
        except (OSError, ValueError):
            etat = {}
        n = 0
        for pid, comm in etat.get("geles", []):
            if comm_de(pid) == comm:
                try:
                    os.kill(pid, signal.SIGCONT)
                    n += 1
                except OSError:
                    pass
        for pid, comm in etat.get("arriere_plan", []):
            if comm_de(pid) == comm and ok(["taskpolicy", "-B", "-p", str(pid)]):
                n += 1
        os.remove(F_ETAT)
        if n:
            self.log(TN(n, "↺ %d processus remis à la normale après un arrêt brutal du gardien") % n)

    def relacher_tout(self):
        """Remet à la normale tout ce que le gardien a freiné. Renvoie le nombre de processus."""
        n = 0 if self.simu else (len(self.plafonds) + len(self.arriere)
                                 + len(self.limites_plafonds) + len(self.limites_arriere))
        for t in list(self.plafonds.values()) + list(self.limites_plafonds.values()):
            t.arreter()
        if not self.simu:
            for pid in list(self.arriere.values()) + list(self.limites_arriere.values()):
                ok(["taskpolicy", "-B", "-p", str(pid)])
        self.plafonds.clear()
        self.arriere.clear()
        self.limites_plafonds.clear()
        self.limites_arriere.clear()
        self.limites_part.clear()
        self.limites_vues.clear()
        for s in self.suivi.values():
            s["etape"], s["haut"], s["bas"], s["cumul"] = 0, None, None, 0.0
        self.sauver_etat()
        return n

    def nettoyer(self):
        n = self.relacher_tout()
        if not self.simu and os.path.exists(F_ETAT):
            os.remove(F_ETAT)
        print(TN(n, "\nGardien arrêté : %d processus remis à la normale.") % n if n else T("\nGardien arrêté."))

    def suspendre_plafonds(self):
        for cle, t in list(self.plafonds.items()):
            t.arreter()
            del self.plafonds[cle]
            if cle in self.suivi:
                self.suivi[cle]["etape"] = 1
        self.sauver_etat()

    # --- classement
    def categorie(self, p):
        if p.uid != MOI:
            return "systeme"
        if (p.pid in self.ancetres or correspond(p, self.cfg["proteges"])
                or correspond(p, TOUJOURS_PROTEGES)):
            return "protege"
        if self.cible and not correspond(p, ["*%s*" % self.cible]):
            return "hors_cible"
        if correspond(p, self.cfg["inutiles"]["liste"]):
            return "inutile"
        if p.apple:
            return "apple"
        return "normal"

    # --- actions de base
    def arriere_plan(self, p, s, now):
        if p.cle in self.echecs:
            return
        if self.simu or ok(["taskpolicy", "-b", "-p", str(p.pid)]):
            self.arriere[p.cle] = p.pid
            s["etape"], s["t_etape"] = 1, now
            self.log(T("▼ %s (%d) passé en arrière-plan : %.0f %% CPU depuis %d s")
                     % (p.nom, p.pid, p.cpu, now - s["haut"]))
            self.sauver_etat()
        else:
            self.echecs.add(p.cle)
            self.log(T("! impossible de ralentir %s (%d)") % (p.nom, p.pid))

    def plafonner(self, p, s, total, now):
        part = max(0.05, min(1.0, self.cfg["cpu"]["plafond_pct"] / max(p.cpu, 1.0)))
        if not self.simu:
            t = Plafond(p.pid, part)
            t.start()
            self.plafonds[p.cle] = t
        s["etape"], s["t_etape"] = 2, now
        self.log(T("■ %s (%d) plafonné à %d %% : il prenait %.0f %%, Mac chargé à %.0f %%")
                 % (p.nom, p.pid, self.cfg["cpu"]["plafond_pct"], p.cpu, total))
        self.sauver_etat()

    def lever_plafond(self, p, s, now):
        t = self.plafonds.pop(p.cle, None)
        if t:
            t.arreter()
        s["etape"], s["t_etape"], s["haut"], s["bas"] = 1, now, None, None
        self.sauver_etat()

    def liberer(self, cle, raison):
        fait = False
        t = self.plafonds.pop(cle, None)
        if t:
            t.arreter()
            fait = True
        pid = self.arriere.pop(cle, None)
        if pid is not None:
            if not self.simu:
                ok(["taskpolicy", "-B", "-p", str(pid)])
            fait = True
        s = self.suivi.get(cle)
        if s:
            s["etape"], s["bas"] = 0, None
        if fait:
            self.log(T("▲ %s (%d) remis à la normale : %s") % (cle[1].rsplit("/", 1)[-1], cle[0], raison))
            self.sauver_etat()

    def oublier(self, cle):
        t = self.plafonds.pop(cle, None)
        if t:
            t.arreter()
        self.arriere.pop(cle, None)
        self.suivi.pop(cle, None)

    def compter_terminaison(self, nom, now):
        lst = [t for t in self.terminaisons.get(nom, []) if now - t < 600] + [now]
        self.terminaisons[nom] = lst
        if len(lst) >= 3:
            self.abandon.add(nom)
            self.log(T("! %s est relancé automatiquement par macOS : je le laisse. Pour le couper "
                       "pour de bon : Réglages Système > Général > Ouverture > Autoriser en "
                       "arrière-plan.") % nom)

    def terminer_pid(self, p, raison, now):
        if self.simu:
            self.log(T("✗ %s (%d) terminé : %s") % (p.nom, p.pid, raison))
            return
        try:
            os.kill(p.pid, signal.SIGTERM)
        except OSError:
            return
        self.a_achever.append([now + 5, p.pid, p.comm, p.nom])
        self.log(T("✗ %s (%d) terminé : %s") % (p.nom, p.pid, raison), notif=True)
        self.compter_terminaison(p.nom, now)

    def fermer_groupe(self, g, raison, now):
        if g["gui"]:
            bundle, pid = g["gui"]
            if self.simu:
                self.log(T("✗ %s fermée : %s") % (g["nom"], raison))
                return
            script = ('ignoring application responses\ntell application id "%s" to quit\n'
                      'end ignoring' % bundle)
            if bundle and ok(["osascript", "-e", script]):
                self.fermetures.append([now + 20, pid, g["nom"]])
                self.log(T("✗ %s : fermeture demandée (%s). L'app peut vous proposer d'enregistrer.")
                         % (g["nom"], raison), notif=True)
                self.compter_terminaison(g["nom"], now)
            else:
                self.log(T("! %s n'a pas pu être fermée : autorisez le Terminal dans Réglages Système "
                           "> Confidentialité et sécurité > Automatisation.") % g["nom"])
        else:
            for p in g["procs"]:
                self.terminer_pid(p, raison, now)

    def achever(self, procs, now):
        reste = []
        for item in self.a_achever:
            ech, pid, comm, nom = item
            if now < ech:
                reste.append(item)
            elif pid in procs and procs[pid].comm == comm:
                try:
                    os.kill(pid, signal.SIGKILL)
                    self.log(T("✗ %s (%d) ne répondait pas : arrêt forcé") % (nom, pid))
                except OSError:
                    pass
        self.a_achever = reste
        reste = []
        for item in self.fermetures:
            ech, pid, nom = item
            if now < ech:
                reste.append(item)
            elif pid in procs:
                self.log(T("… %s est toujours ouverte (une fenêtre attend peut-être votre réponse)") % nom)
        self.fermetures = reste

    def en_cours(self, pid):
        return any(item[1] == pid for item in self.a_achever + self.fermetures)

    # --- règles
    def traiter_inutile(self, p, g, pression, now):
        regle = self.cfg["inutiles"]
        mode = regle.get("quand_terminer", "si_gourmand")
        if (mode == "jamais" or g["cle"] == self.groupe_front or p.nom in self.abandon
                or g["nom"] in self.abandon or self.en_cours(p.pid)):
            return
        quoi = correspond(p, regle["liste"])
        # une app entière déclarée inutile : on la juge sur l'ensemble de ses processus
        cpu, ram = (g["cpu"], g["ram"]) if quoi == "app" else (p.cpu, p.ram)
        if mode != "toujours" and not (cpu >= regle["cpu_pct"] or ram >= regle["ram_mo"] or pression):
            return
        raison = T("déclaré inutile (%.0f %% CPU, %s)") % (cpu, taille(ram))
        if quoi == "app" and g["gui"]:
            if p.pid == g["gui"][1]:          # une seule demande de fermeture, via l'app elle-même
                self.fermer_groupe(g, raison, now)
        else:
            self.terminer_pid(p, raison, now)

    def traiter_cpu(self, p, cat, total, now, candidats):
        if p.cle in self.limites_plafonds:
            return
        c = self.cfg["cpu"]
        s = self.suivi.setdefault(p.cle, {"haut": None, "bas": None, "etape": 0, "t_etape": now,
                                          "cumul": 0.0, "vu": now})
        dt, s["vu"] = now - s["vu"], now
        seuil = c["seuil_processus_pct"]
        if p.cpu >= seuil:
            s["haut"], s["bas"] = s["haut"] or now, None
        else:
            s["haut"] = None
            s["bas"] = (s["bas"] or now) if p.cpu < seuil / 2.0 else None
        if p.cpu >= seuil or s["etape"] == 2:
            s["cumul"] += dt

        if p.groupe == self.groupe_front:
            if s["etape"]:
                self.liberer(p.cle, T("passé au premier plan"))
            return
        if s["etape"] == 0:
            if s["haut"] and now - s["haut"] >= c["duree_avant_action_s"]:
                self.arriere_plan(p, s, now)
        elif s["etape"] == 1:
            gelable = (cat == "normal" and p.pid not in self.apps
                       and not correspond(p, self.cfg["sans_gel"]))
            if (gelable and s["haut"] and now - s["t_etape"] >= c["duree_avant_action_s"]
                    and total >= c["seuil_systeme_pct"]):
                self.plafonner(p, s, total, now)
            elif s["bas"] and now - s["bas"] >= 60:
                self.liberer(p.cle, T("redevenu calme"))
                s["cumul"] = 0.0
        elif s["etape"] == 2 and now - s["t_etape"] >= c["duree_plafond_s"]:
            self.lever_plafond(p, s, now)

        if cat == "normal" and s["cumul"] >= c["question_apres_s"]:
            s["cumul"] = 0.0
            candidats.append((p.groupe, T("consomme beaucoup de processeur depuis plus de %d min (%s)")
                              % (c["question_apres_s"] // 60, p.nom), "cpu"))

    def proposer(self, g, raison, genre, now):
        if now - self.questions.get(g["cle"], 0) < 900:
            return False
        self.questions[g["cle"]] = now
        if not self.interactif:
            if not self.simu:         # la question attend dans le menu de la barre
                if genre == "ram":
                    titre = T("%s occupe %s : mémoire saturée") % (g["nom"], taille(g["ram"]))
                elif genre == "limite":
                    titre = T("%s dépasse sa limite de mémoire (%s)") % (g["nom"], taille(g["ram"]))
                else:
                    titre = T("%s surcharge le processeur depuis %d min") % (
                        g["nom"], self.cfg["cpu"]["question_apres_s"] // 60)
                self.questions_ouvertes[g["cle"]] = {"cle": g["cle"], "nom": g["nom"], "titre": titre,
                                                     "raison": raison, "genre": genre, "depuis": now}
            if self.service:
                self.log(T("? %s %s. Cliquez sur l'icône Gardien en haut de l'écran pour répondre.")
                         % (g["nom"], raison), notif=True)
            else:
                self.log(T("? %s %s : à fermer ? (je ne ferme rien sans vous en mode %s)")
                         % (g["nom"], raison, "simulation" if self.simu else "auto"))
            return True
        notifier("Gardien", T("Question dans le Terminal : fermer %s ?") % g["nom"])
        rep = self.demander(T("%s %s. La fermer ?") % (c(g["nom"], "1"), raison))
        if rep in ("o", "y"):                       # oui / yes
            self.fermer_groupe(g, T("fermé à votre demande"), now)
        elif rep in ("t", "a"):                     # toujours / always
            self.ajouter_liste(["inutiles", "liste"], g["nom"])
            self.log(T("+ %s ajouté aux inutiles") % g["nom"])
            self.fermer_groupe(g, T("marqué inutile"), now)
        elif rep in ("j", "p"):                     # jamais / protect
            self.ajouter_liste(["proteges"], g["nom"])
            self.log(T("+ %s ajouté aux protégés : je n'y toucherai plus") % g["nom"])
            for p in g["procs"]:
                self.liberer(p.cle, T("protégé à votre demande"))
        else:
            self.log(T("· %s laissé ouvert") % g["nom"])
        return True

    def ajouter_liste(self, chemin, nom):
        modifier_listes(nom, chemin)
        lst = self.cfg
        for k in chemin:
            lst = lst[k]
        if nom not in lst:
            lst.append(nom)

    # --- entrée clavier
    def vider_entree(self):
        while self.tty and select.select([sys.stdin], [], [], 0)[0]:
            if not sys.stdin.readline():
                break

    def demander(self, texte, delai=30):
        self.vider_entree()
        sys.stdout.write(T("\a\n%s %s\n  [o] oui   [n] non (défaut)   [j] jamais (protéger)   "
                           "[t] toujours (marquer inutile)   %d s : ") % (c("?", "1;33"), texte, delai))
        sys.stdout.flush()
        if not select.select([sys.stdin], [], [], delai)[0]:
            print(T("\n  Pas de réponse : rien n'est fait."))
            return "n"
        rep = sys.stdin.readline().strip().lower()
        return rep[:1] if rep else "n"

    def attendre(self, duree):
        fin = time.time() + duree
        while True:
            reste = fin - time.time()
            if reste <= 0:
                return
            if not self.tty:
                time.sleep(reste)
                return
            if select.select([sys.stdin], [], [], reste)[0]:
                ligne = sys.stdin.readline()
                if not ligne:
                    self.tty = False
                elif ligne.strip().lower() in ("q", "quitter", "quit", "exit"):
                    raise KeyboardInterrupt

    # --- un tour de surveillance
    def mesurer(self):
        procs = lister_processus()
        self.ancetres = set()
        pid = MON_PID
        while pid in procs and pid > 1 and pid not in self.ancetres:
            self.ancetres.add(pid)
            pid = procs[pid].ppid
        self.apps = apps_graphiques()
        fp = pid_premier_plan()
        self.groupe_front = procs[fp].groupe if fp in procs else None
        libre, niveau, swap_u, swap_t = memoire()
        total = min(100.0, sum(p.cpu for p in procs.values()) / NCPU)
        pression = niveau >= 2 or (libre is not None and libre < self.cfg["ram"]["seuil_libre_pct"])
        cats = dict((p.pid, self.categorie(p)) for p in procs.values())
        groupes = {}
        for p in procs.values():
            if p.uid != MOI:
                continue
            g = groupes.setdefault(p.groupe, {"cle": p.groupe, "nom": p.nom_groupe, "procs": [],
                                              "ram": 0.0, "cpu": 0.0, "gui": None, "cats": set()})
            g["procs"].append(p)
            g["ram"] += p.ram
            g["cpu"] += p.cpu
            g["cats"].add(cats[p.pid])
            if p.pid in self.apps:
                g["gui"] = (self.apps[p.pid], p.pid)
        return procs, cats, groupes, total, libre, niveau, swap_u, swap_t, pression

    def tour(self):
        now = time.time()
        procs, cats, groupes, total, libre, niveau, swap_u, swap_t, pression = self.mesurer()
        pause = None if self.simu else lire_pause()
        if pause is not None:         # en pause : on mesure toujours, on n'agit plus
            if not self.en_pause:
                self.en_pause = True
                n = self.relacher_tout()
                quand = T("jusqu'à %s") % heure(pause) if pause else T("jusqu'à nouvel ordre")
                self.log(T("⏸ surveillance en pause %s") % quand
                         + (TN(n, " : %d processus remis à la normale") % n if n else ""))
            self.questions_ouvertes.clear()
            self.afficher(procs, cats, total, libre, niveau, swap_u, swap_t)
            self.ecrire_statut(groupes, total, libre, niveau, pression, now, pause)
            return
        if self.en_pause:
            self.en_pause = False
            self.log(T("▶ fin de la pause : surveillance reprise"))
        self.achever(procs, now)
        candidats, vivants = [], set()
        for p in procs.values():
            cat = cats[p.pid]
            vivants.add(p.cle)
            if cat == "inutile":
                self.traiter_inutile(p, groupes[p.groupe], pression, now)
            elif cat in ("normal", "apple"):
                self.traiter_cpu(p, cat, total, now, candidats)
            elif p.cle in self.plafonds or p.cle in self.arriere:
                self.liberer(p.cle, T("désormais protégé"))
        for cle in list(self.suivi):
            if cle not in vivants:
                self.oublier(cle)
        self.appliquer_limites(groupes, now)
        if pression:
            gros = sorted((g for g in groupes.values()
                           if g["cats"] == {"normal"} and g["cle"] != self.groupe_front
                           and g["ram"] >= self.cfg["ram"]["seuil_app_mo"]),
                          key=lambda g: -g["ram"])
            for g in gros[:1]:
                candidats.append((g["cle"], T("occupe %s alors que la mémoire est saturée (%s %% libre)")
                                  % (taille(g["ram"]), libre), "ram"))
        self.afficher(procs, cats, total, libre, niveau, swap_u, swap_t)
        for cle, q in list(self.questions_ouvertes.items()):   # questions devenues sans objet
            g = groupes.get(cle)
            if (not g or (q["genre"] != "limite" and g["cats"] != {"normal"}) or now - q["depuis"] > 900
                    or (q["genre"] == "ram" and not pression)):
                del self.questions_ouvertes[cle]
        for cle, raison, genre in candidats:
            g = groupes.get(cle)
            if g and g["cats"] == {"normal"} and self.proposer(g, raison, genre, now):
                break
        self.ecrire_statut(groupes, total, libre, niveau, pression, now, None)

    # --- limites choisies par l'utilisateur, app par app
    def limite_de(self, g):
        for lim in self.cfg.get("limites", []):
            nom = lim.get("nom")
            if nom and g["procs"] and (correspond(g["procs"][0], [nom])
                                       or fnmatch.fnmatchcase(g["nom"].lower(), nom.lower())):
                return lim
        return None

    def appliquer_limites(self, groupes, now):
        actifs, limites_groupes, changement = set(), set(), False
        for g in groupes.values():
            lim = self.limite_de(g)
            if not lim or any(p.pid == MON_PID for p in g["procs"]):
                continue
            cle_g = g["cle"]
            limites_groupes.add(cle_g)
            annonce = []
            # priorité basse : processeur, disque et réseau seulement quand les autres n'en ont pas besoin
            if lim.get("priorite_basse"):
                for p in g["procs"]:
                    actifs.add(("b", p.cle))
                    if p.cle in self.limites_arriere or p.cle in self.arriere:
                        continue
                    if self.simu or ok(["taskpolicy", "-b", "-p", str(p.pid)]):
                        self.limites_arriere[p.cle] = p.pid
                        changement = True
                if ("b", cle_g) not in self.limites_vues:
                    annonce.append(T("priorité basse"))
                    self.limites_vues.add(("b", cle_g))
            # plafond du processeur : la part de temps laissée s'ajuste pour tenir la limite
            cpu_max = lim.get("cpu_max") or 0
            part = self.limites_part.get(cle_g)
            if cpu_max:
                if part is None:
                    if g["cpu"] > cpu_max * 1.1:
                        part = max(0.05, min(1.0, cpu_max / max(g["cpu"], 1.0)))
                elif g["cpu"] > cpu_max * 1.1:
                    part = max(0.05, part * cpu_max / max(g["cpu"], 1.0))
                elif g["cpu"] < cpu_max * 0.6:
                    part = min(1.0, part * 1.25)
            if part is not None and part < 0.98:
                self.limites_part[cle_g] = part
                for p in g["procs"]:
                    actifs.add(("p", p.cle))
                    t = self.limites_plafonds.get(p.cle)
                    if t:
                        t.part = part
                        continue
                    if p.cle in self.plafonds:            # la limite remplace le frein automatique
                        self.liberer(p.cle, T("limite choisie par vous"))
                    if not self.simu:
                        t = Plafond(p.pid, part)
                        t.start()
                        self.limites_plafonds[p.cle] = t
                        changement = True
                if ("p", cle_g) not in self.limites_vues:
                    annonce.append(T("%d %% de processeur au maximum (il en prenait %.0f %%)") % (cpu_max, g["cpu"]))
                    self.limites_vues.add(("p", cle_g))
            else:
                self.limites_part.pop(cle_g, None)
                self.limites_vues.discard(("p", cle_g))
            if annonce:
                self.log(T("◆ %s limité : %s") % (g["nom"], ", ".join(annonce)))
            # mémoire : macOS ne permet pas de la plafonner, on prévient ou on ferme
            ram_max = lim.get("ram_max_mo") or 0
            if ram_max and g["ram"] > ram_max and now - self.limites_actions.get(cle_g, 0) > 600:
                self.limites_actions[cle_g] = now
                raison = T("dépasse sa limite de %s (%s)") % (taille(ram_max), taille(g["ram"]))
                if lim.get("ram_action") == "fermer" and g["cle"] != self.groupe_front:
                    self.fermer_groupe(g, raison, now)
                else:
                    self.questions.pop(cle_g, None)
                    self.proposer(g, raison, "limite", now)
        # ce qui n'est plus limité revient à la normale
        for cle in list(self.limites_arriere):
            if ("b", cle) not in actifs:
                pid = self.limites_arriere.pop(cle)
                changement = True
                if not self.simu:
                    ok(["taskpolicy", "-B", "-p", str(pid)])
        for cle in list(self.limites_plafonds):
            if ("p", cle) not in actifs:
                self.limites_plafonds.pop(cle).arreter()
                changement = True
        # une app limitée qu'on quitte puis relance sera de nouveau annoncée
        self.limites_vues = {v for v in self.limites_vues if v[1] in limites_groupes}
        if changement:
            self.sauver_etat()

    # --- état publié pour l'icône de la barre des menus
    def ecrire_statut(self, groupes, total, libre, niveau, pression, now, pause):
        if self.simu:
            return
        try:
            utilise, totale = ram_utilisee()
            ram_pct = 100.0 * utilise / totale if totale else 100.0 - (libre or 0)
            seuil_libre = self.cfg["ram"]["seuil_libre_pct"]
            if pression:
                etat_ram = "sature"
            elif niveau >= 2 or (libre is not None and libre < 2 * seuil_libre):
                etat_ram = "haut"
            else:
                etat_ram = "ok"
            self.hist_cpu.append(round(total, 1))
            self.hist_ram.append(round(ram_pct, 1))
            self.hist_ram_etat.append(etat_ram)
            rouge = float(self.cfg["cpu"]["seuil_systeme_pct"])
            libre_go, total_go = disque()
            etat_disque = "ok"
            if libre_go is not None and total_go:
                part = 100.0 * libre_go / total_go
                etat_disque = "sature" if part < 10 else ("haut" if part < 20 else "ok")

            candidats = [g for g in groupes.values()
                         if g["cats"] & {"normal", "inutile", "protege"}
                         and g["nom"] not in TOUJOURS_PROTEGES
                         and not any(p.pid == MON_PID for p in g["procs"])]
            candidats.sort(key=lambda g: (0, -g["cpu"]) if g["cpu"] >= 20 else (1, -g["ram"]))
            apps = []
            for g in candidats[:6]:
                cats = g["cats"]
                if any(p.cle in self.plafonds for p in g["procs"]):
                    etat = "plafonne"
                elif any(p.cle in self.arriere for p in g["procs"]):
                    etat = "ralenti"
                else:
                    etat = None
                apps.append({"cle": g["cle"], "nom": g["nom"], "cpu": round(g["cpu"]),
                             "ram_mo": round(g["ram"]),
                             "categorie": ("protege" if "protege" in cats else
                                           "inutile" if "inutile" in cats else "normal"),
                             "gui_pid": g["gui"][1] if g["gui"] else None,
                             "pids": [p.pid for p in g["procs"]], "etat": etat})
            questions = []
            for q in self.questions_ouvertes.values():
                g = groupes.get(q["cle"])
                if g:
                    questions.append(dict(q, gui_pid=g["gui"][1] if g["gui"] else None,
                                          pids=[p.pid for p in g["procs"]]))
            ecrire_json(F_STATUT, {
                "version": 1, "t": now, "intervalle": self.intervalle,
                "mode": "service" if self.service else ("actif" if self.interactif else "auto"),
                "pause": None if pause is None else {"jusqua": pause or None},
                "cpu": {"total": round(total, 1), "seuil_orange": min(60.0, rouge - 10),
                        "seuil_rouge": rouge, "hist": list(self.hist_cpu)},
                "ram": {"pct": round(ram_pct, 1), "utilise_go": round(utilise / 1024, 1),
                        "total_go": round(totale / 1024, 1), "libre_pct": libre, "etat": etat_ram,
                        "hist": list(self.hist_ram), "hist_etat": list(self.hist_ram_etat)},
                "disque": {"libre_go": None if libre_go is None else round(libre_go, 1),
                           "total_go": None if total_go is None else round(total_go),
                           "etat": etat_disque},
                "questions": questions, "apps": apps, "recentes": list(self.recentes)[-5:],
                "barre": {"temperature": bool(self.cfg.get("barre", {}).get("temperature_dans_la_barre"))},
                # pour le Gestionnaire : tout ce que Gardien freine, et ses listes
                "freines": [{"pid": cle[0], "etat": "plafonne"} for cle in self.plafonds]
                           + [{"pid": cle[0], "etat": "ralenti"} for cle in self.arriere
                              if cle not in self.plafonds]
                           + [{"pid": cle[0], "etat": "limite"}
                              for cle in set(self.limites_plafonds) | set(self.limites_arriere)],
                "listes": {"proteges": self.cfg["proteges"] + TOUJOURS_PROTEGES,
                           "inutiles": self.cfg["inutiles"]["liste"],
                           "sans_gel": self.cfg["sans_gel"]},
                "ventilateurs": {"mode": self.cfg.get("ventilateurs", {}).get("mode", "auto"),
                                 "tr_min": self.cfg.get("ventilateurs", {}).get("tr_min", 3500),
                                 "installe": os.path.exists(F_PLIST_VENTILOS)},
            })
        except (OSError, ValueError, KeyError, TypeError, ZeroDivisionError) as e:
            if self.service:
                print(T("statut non écrit : %s") % e, flush=True)

    # --- affichage
    def completer_args(self, liste):
        manquants = [p.pid for p in liste if RE_INTERPRETE.match(p.nom) and p.pid not in self.args_cache]
        if manquants:
            for ligne in run(["ps", "-o", "pid=,args=", "-p", ",".join(map(str, manquants))]).splitlines():
                morceaux = ligne.split(None, 2)
                if len(morceaux) >= 2:
                    reste = morceaux[2] if len(morceaux) > 2 else ""
                    self.args_cache[int(morceaux[0])] = re.sub(r"\S*/", "", reste)[:60]
        for p in liste:
            p.args = self.args_cache.get(p.pid, "")

    def texte_etat(self, p, cat):
        s = self.suivi.get(p.cle)
        if s and s["etape"] == 2:
            return T("■ plafonné"), "1;35"
        if s and s["etape"] == 1:
            return T("▼ arrière-plan"), "33"
        if cat == "systeme":
            return T("système"), "2"
        if cat == "protege":
            return T("protégé"), "32"
        if cat == "inutile":
            return T("inutile"), "31"
        if p.groupe == self.groupe_front and cat in ("normal", "apple"):
            return T("premier plan"), "36"
        if s and s["haut"]:
            return T("• surveillé %ds") % (time.time() - s["haut"]), "33"
        if cat == "apple":
            return "macOS", "2"
        return "", "0"

    def lignes_tableau(self, procs, cats, largeur):
        tri_cpu = sorted(procs.values(), key=lambda p: -p.cpu)[:10]
        deja = set(p.pid for p in tri_cpu)
        tri_ram = [p for p in sorted(procs.values(), key=lambda p: -p.ram) if p.pid not in deja][:4]
        liste = tri_cpu + tri_ram
        self.completer_args(liste)
        L = [c(" %6s %6s %8s  %-16s %s" % ("PID", "CPU %", "RAM", T("ÉTAT"), T("PROCESSUS")), "1")]
        for i, p in enumerate(liste):
            if i == len(tri_cpu) and tri_ram:
                L.append(c(T("  … plus gros en mémoire :"), "2"))
            etat, code = self.texte_etat(p, cats.get(p.pid, ""))
            nom = p.nom + ((" " + p.args) if p.args else "")
            if p.app and p.app != p.nom:
                nom += "  [%s]" % p.app
            debut = " %6d %6.1f %8s  " % (p.pid, p.cpu, taille(p.ram))
            fin = (" " + nom)[: max(10, largeur - len(debut) - 18)]
            L.append(debut + c("%-16s" % etat, code) + fin)
        return L

    def entete(self, total, libre, niveau, swap_u, swap_t):
        n = int(round(total / 5.0))
        couleur = "32" if total < 60 else ("33" if total < 85 else "31")
        barre = c("█" * n, couleur) + c("░" * (20 - n), "2")
        pr = {1: c(T("normale"), "32"), 2: c(T("élevée"), "33"), 4: c(T("critique"), "31")}.get(niveau, str(niveau))
        return (T(" CPU %s %3.0f %%    RAM libre %s %%  pression %s    swap %.1f / %.1f Go")
                % (barre, total, "?" if libre is None else libre, pr, swap_u / 1024, swap_t / 1024))

    def afficher(self, procs, cats, total, libre, niveau, swap_u, swap_t):
        if self.service:
            return
        largeur = shutil.get_terminal_size((110, 30)).columns
        mode = "simulation" if self.simu else (T("actif") if self.interactif else "auto")
        if self.cible:
            mode += T(" · cible « %s »") % self.cible
        if self.en_pause:
            mode += c(T(" · EN PAUSE (gardien reprendre)"), "1;33")
        L = [c(" GARDIEN ", "1;7") + T("  %s   mode %s   (q + Entrée ou Ctrl+C pour quitter)")
             % (datetime.now().strftime("%H:%M:%S"), mode),
             self.entete(total, libre, niveau, swap_u, swap_t), ""]
        L += self.lignes_tableau(procs, cats, largeur)
        L += ["", c(T(" Dernières actions :"), "1")]
        L += ["  " + r[: largeur - 3] for r in self.recentes] or [T("  (aucune pour l'instant)")]
        sys.stdout.write(("\033[H\033[2J" if COULEUR else "\n") + "\n".join(L) + "\n")
        sys.stdout.flush()

    def photo(self):
        procs, cats, groupes, total, libre, niveau, swap_u, swap_t, pression = self.mesurer()
        largeur = shutil.get_terminal_size((110, 30)).columns
        print(self.entete(total, libre, niveau, swap_u, swap_t) + "\n")
        print("\n".join(self.lignes_tableau(procs, cats, largeur)))
        print(c(T("\n Applications les plus lourdes (toutes leurs parties) :"), "1"))
        for g in sorted(groupes.values(), key=lambda g: -g["ram"])[:6]:
            print(TN(len(g["procs"]), "   %8s  %5.0f %% CPU  %s (%d processus)")
                  % (taille(g["ram"]), g["cpu"], g["nom"], len(g["procs"])))
        inut = sorted(set(p.nom for p in procs.values() if cats[p.pid] == "inutile"))
        if inut:
            print(c(T("\n Inutiles en cours d'exécution : "), "1") + ", ".join(inut))
        if pression:
            print(c(T("\n Mémoire saturée : lancez « gardien » pour libérer de la place."), "31"))
        print(T("\n Gardien automatique : ") + etat_service())


# ---------------------------------------------------------------- service (LaunchAgent)

def cible_launchd(label=LABEL):
    return "gui/%d/%s" % (MOI, label)


def info_service(label=LABEL):
    """(chargé, pid) du gardien automatique (ou de l'icône, avec LABEL_BARRE)."""
    sortie = run(["launchctl", "print", cible_launchd(label)])
    if "state = " not in sortie:
        return False, None
    m = re.search(r"^\s*pid = (\d+)", sortie, re.M)
    return True, (int(m.group(1)) if m else None)


def etat_service():
    charge, pid = info_service()
    if not charge:
        return T("désactivé (pour l'activer : gardien service activer)")
    return (T("actif (PID %d), démarre à chaque ouverture de session") % pid if pid
            else T("chargé, en cours de redémarrage"))


def activer_service():
    import plistlib
    os.makedirs(os.path.dirname(F_PLIST), exist_ok=True)
    with open(F_PLIST, "wb") as f:
        plistlib.dump({
            "Label": LABEL,
            "ProgramArguments": ["/usr/bin/python3", os.path.realpath(__file__), "--service"],
            "RunAtLoad": True,
            "KeepAlive": True,
            "ThrottleInterval": 30,
            "ProcessType": "Standard",
            "StandardOutPath": F_LOG_SERVICE,
            "StandardErrorPath": F_LOG_SERVICE,
            "EnvironmentVariables": {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                                     "LANG": "fr_FR.UTF-8", "PYTHONIOENCODING": "utf-8",
                                     **{k: os.environ[k] for k in ("GARDIEN_DOSSIER", "GARDIEN_LABEL")
                                        if k in os.environ}},
        }, f)
    desactiver_service(garder_plist=True)
    subprocess.call(["launchctl", "enable", cible_launchd()])
    r = subprocess.run(["launchctl", "bootstrap", "gui/%d" % MOI, F_PLIST], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(T("Échec du démarrage du service : %s") % (r.stderr.strip() or r.returncode))
    for _ in range(20):
        if info_service()[1]:
            break
        time.sleep(0.25)
    print(T("Gardien automatique : ") + etat_service())


def desactiver_service(garder_plist=False):
    subprocess.call(["launchctl", "bootout", cible_launchd()],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(40):
        if not info_service()[0]:
            break
        time.sleep(0.25)
    if not garder_plist and os.path.exists(F_PLIST):
        os.remove(F_PLIST)


def binaire_barre():
    return os.path.join(APP_BARRE, "Contents", "MacOS", "GardienBarre")


def etat_barre():
    charge, pid = info_service(LABEL_BARRE)
    if not charge:
        return T("désactivée (pour l'activer : gardien barre activer)")
    return (T("affichée (PID %d), réapparaît à chaque ouverture de session") % pid if pid
            else T("quittée : elle reviendra à la prochaine ouverture de session (ou : gardien barre activer)"))


def activer_barre():
    import plistlib
    if not os.path.exists(binaire_barre()):
        sys.exit(T("L'icône n'est pas encore construite : lancez %s")
                 % os.path.join(DOSSIER, "barre", "construire.sh"))
    os.makedirs(os.path.dirname(F_PLIST_BARRE), exist_ok=True)
    with open(F_PLIST_BARRE, "wb") as f:
        plistlib.dump({
            "Label": LABEL_BARRE,
            "ProgramArguments": [binaire_barre()],
            "RunAtLoad": True,
            "KeepAlive": {"SuccessfulExit": False},   # relancée si elle plante, pas si on la quitte
            "ThrottleInterval": 10,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
            "StandardOutPath": F_LOG_BARRE,
            "StandardErrorPath": F_LOG_BARRE,
            "EnvironmentVariables": {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                                     "LANG": "fr_FR.UTF-8",
                                     **{k: os.environ[k] for k in ("GARDIEN_DOSSIER", "GARDIEN_LABEL")
                                        if k in os.environ}},
        }, f)
    subprocess.call(["launchctl", "bootout", cible_launchd(LABEL_BARRE)],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(40):
        if not info_service(LABEL_BARRE)[0]:
            break
        time.sleep(0.25)
    subprocess.call(["launchctl", "enable", cible_launchd(LABEL_BARRE)])
    r = subprocess.run(["launchctl", "bootstrap", "gui/%d" % MOI, F_PLIST_BARRE],
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(T("Échec du démarrage de l'icône : %s") % (r.stderr.strip() or r.returncode))
    for _ in range(20):
        if info_service(LABEL_BARRE)[1]:
            break
        time.sleep(0.25)
    print(T("Icône de la barre des menus : ") + etat_barre())


def desactiver_barre():
    subprocess.call(["launchctl", "bootout", cible_launchd(LABEL_BARRE)],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if os.path.exists(F_PLIST_BARRE):
        os.remove(F_PLIST_BARRE)


def chaine_applescript(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"')


def nombre_ventilateurs():
    """Nombre de ventilateurs du Mac (0 : aucun, ou impossible à savoir)."""
    try:
        return len(json.loads(run([AIDE_VENTILOS, "--etat"]))["ventilateurs"])
    except Exception:
        return 0


def ventilateurs(action):
    """gardien ventilateurs [auto | TR_MIN | installer | desinstaller | etat]"""
    installe = os.path.exists(F_PLIST_VENTILOS)
    if action in ("installer", "desinstaller", "désinstaller"):
        action = "desinstaller" if action != "installer" else action
        if action == "installer" and not os.path.exists(AIDE_VENTILOS):
            sys.exit(T("Le programme d'aide n'est pas construit : lancez %s")
                     % os.path.join(DOSSIER, "barre", "construire.sh"))
        if action == "installer" and not nombre_ventilateurs():
            sys.exit(T("Ce Mac n'a pas de ventilateur : il n'y a rien à régler."))
        charger_config()
        args = [INSTALLEUR_VENTILOS, action] + ([AIDE_VENTILOS, F_CONFIG] if action == "installer" else [])
        commande = " & \" \" & ".join("quoted form of %s" % chaine_applescript(a) for a in args)
        invite = (T("Gardien a besoin de votre mot de passe pour installer le réglage des ventilateurs.")
                  if action == "installer" else
                  T("Gardien a besoin de votre mot de passe pour retirer le réglage des ventilateurs."))
        script = ('do shell script "GARDIEN_LANGUE=%s /bin/bash " & %s with administrator privileges with prompt %s'
                  % (LANGUE, commande, chaine_applescript(invite)))
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
        if r.returncode != 0:
            if "-128" in r.stderr:
                sys.exit(T("Annulé : rien n'a été modifié."))
            sys.exit(T("Échec : %s") % (r.stderr.strip() or r.stdout.strip()))
        print(r.stdout.strip())
        return
    if action in ("auto",) or (action and action.isdigit()):
        modifs = ({"ventilateurs": {"mode": "auto"}} if action == "auto"
                  else {"ventilateurs": {"mode": "manuel", "tr_min": int(action)}})
        try:
            ecrire_reglages(modifs)
        except ValueError as e:
            sys.exit(T("Réglage refusé : %s") % e)
        cfg = charger_config()["ventilateurs"]
        print(T("Ventilateurs : automatiques (macOS décide).") if cfg["mode"] == "auto"
              else T("Ventilateurs : au moins %d tours/min.") % cfg["tr_min"])
        if not installe and cfg["mode"] == "manuel":
            print(T("Attention : le programme d'aide n'est pas installé, rien ne changera tant que "
                    "vous n'aurez pas lancé « gardien ventilateurs installer »."))
        return
    cfg = charger_config()["ventilateurs"]
    print(T("Réglage : automatique (macOS décide)") if cfg["mode"] == "auto"
          else T("Réglage : au moins %d tours/min") % cfg["tr_min"])
    print(T("Programme d'aide : installé") if installe else
          T("Programme d'aide : non installé (gardien ventilateurs installer)"))
    if os.path.exists(AIDE_VENTILOS):
        try:
            etat = json.loads(run([AIDE_VENTILOS, "--etat"]))
            for n, v in enumerate(etat["ventilateurs"], 1):
                print(T("  ventilateur %d : %d tours/min (minimum actuel %d, plage %s-%d)")
                      % (n, v["actuel"], v["minimum"], v["minimum_apple"] or v["minimum"], v["maximum"]))
        except (ValueError, KeyError, TypeError):
            pass


def boucle_service():
    """Mode lancé par launchd : surveille sans fenêtre, cède la place à un gardien ouvert
    dans un terminal, recharge les réglages quand ils changent."""
    verrou = open(F_VERROU, "a")
    drapeaux = {"ceder": False}

    def ceder(signum, frame):
        drapeaux["ceder"] = True

    def stop(signum, frame):
        raise SystemExit(0)

    signal.signal(signal.SIGUSR1, ceder)
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGHUP, signal.SIG_IGN)
    en_pause = False
    while True:
        try:
            fcntl.flock(verrou, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:              # un gardien est ouvert dans un terminal : on attend
            drapeaux["ceder"], en_pause = False, True
            time.sleep(3)
            continue
        try:
            cfg = charger_config()
        except SystemExit as e:      # réglages illisibles : valeurs par défaut, sans s'arrêter
            print(e, flush=True)
            notifier("Gardien", T("Réglages illisibles : valeurs par défaut utilisées."))
            cfg = json.loads(json.dumps(DEFAUT))
        try:
            mtime = os.path.getmtime(F_CONFIG)
        except OSError:
            mtime = None
        g = Gardien(cfg, auto=True, service=True)
        drapeaux["ceder"] = False
        try:
            g.recuperer_etat()
            if en_pause:
                g.log(T("▶ reprise de la surveillance automatique"))
            en_pause = False
            while not drapeaux["ceder"]:
                g.tour()
                fin = time.time() + g.intervalle
                while time.time() < fin and not drapeaux["ceder"]:
                    time.sleep(0.5)
                try:
                    if os.path.getmtime(F_CONFIG) != mtime:
                        g.log(T("↻ réglages modifiés : rechargement"))
                        break
                except OSError:
                    break
        finally:
            g.nettoyer()
        if drapeaux["ceder"]:
            g.log(T("⏸ pause : un gardien a été ouvert dans un terminal"))
            en_pause = True
            fcntl.flock(verrou, fcntl.LOCK_UN)
            time.sleep(3)


def prendre(verrou):
    try:
        fcntl.flock(verrou, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return True
    except OSError:
        return False


# ---------------------------------------------------------------- commandes

ACTIONS_SERVICE = {"activer": "activer", "desactiver": "desactiver", "désactiver": "desactiver",
                   "redemarrer": "redemarrer", "redémarrer": "redemarrer", "statut": "statut",
                   "enable": "activer", "disable": "desactiver", "restart": "redemarrer", "status": "statut"}
# noms anglais des commandes -> nom français
COMMANDES_EN = {"status": "statut", "log": "journal", "help": "aide", "resume": "reprendre",
                "protect": "proteger", "unwanted": "inutile", "bar": "barre", "settings": "reglages",
                "fans": "ventilateurs", "language": "langue"}
ACTIONS_REGLAGES = {"lire": "lire", "read": "lire", "ecrire": "ecrire", "écrire": "ecrire", "write": "ecrire",
                    "origine": "origine", "reset": "origine"}
ACTIONS_VENTILOS = {"auto": "auto", "installer": "installer", "install": "installer",
                    "desinstaller": "desinstaller", "désinstaller": "desinstaller", "uninstall": "desinstaller",
                    "etat": "etat", "état": "etat", "status": "etat"}
NOMS_LANGUES = {"fr": "fr", "francais": "fr", "français": "fr", "french": "fr",
                "en": "en", "anglais": "en", "english": "en"}


def main():
    global LANGUE
    LANGUE = lire_langue()
    args, cmd, action = sys.argv[1:], None, "statut"
    simu = auto = service = False
    cible = intervalle = duree = nom = minutes = None
    i = 0
    try:
        while i < len(args):
            a = COMMANDES_EN.get(args[i], args[i])
            if a in ("statut", "journal", "config", "aide", "-h", "--help",
                     "reprendre", "version", "--version"):
                cmd = a
            elif a in ("service", "barre"):
                cmd = a
                if i + 1 < len(args) and args[i + 1] in ACTIONS_SERVICE:
                    i += 1
                    action = ACTIONS_SERVICE[args[i]]
            elif a in ("reglages", "réglages"):
                cmd = "reglages"
                if i + 1 < len(args) and args[i + 1] in ACTIONS_REGLAGES:
                    i += 1
                    action = ACTIONS_REGLAGES[args[i]]
                    if action == "ecrire":
                        i += 1
                        nom = args[i]
                else:
                    action = "lire"
            elif a == "ventilateurs":
                cmd = "ventilateurs"
                if i + 1 < len(args):
                    i += 1
                    nom = ACTIONS_VENTILOS.get(args[i], args[i])
                    if not (nom in ACTIONS_VENTILOS.values() or nom.isdigit()):
                        raise ValueError
            elif a == "langue":
                cmd = "langue"
                if i + 1 < len(args):
                    i += 1
                    nom = NOMS_LANGUES.get(args[i].lower())
                    if not nom:
                        raise ValueError
            elif a == "pause":
                cmd = "pause"
                if i + 1 < len(args) and args[i + 1].isdigit():
                    i += 1
                    minutes = int(args[i])
            elif a in ("proteger", "protéger", "inutile"):
                cmd = "inutile" if a == "inutile" else "proteger"
                i += 1
                nom = args[i].strip()
                if not nom:
                    raise ValueError
            elif a == "--service":
                service = True
            elif a in ("--simulation", "-s", "simulation"):
                simu = True
            elif a in ("--auto", "-a", "auto"):
                auto = True
            elif a in ("--cible", "--target"):
                i += 1
                cible = args[i]
            elif a in ("--intervalle", "--interval"):
                i += 1
                intervalle = max(1.0, float(args[i]))
            elif a in ("--duree", "--duration"):
                i += 1
                duree = float(args[i])
            else:
                sys.exit(T("Option inconnue : %s (voir « gardien aide »)") % args[i])
            i += 1
    except (IndexError, ValueError):
        sys.exit(T("Valeur manquante ou invalide après %s (voir « gardien aide »)") % args[i - 1])

    if service:
        os.makedirs(DOSSIER, exist_ok=True)
        boucle_service()
        return
    if cmd in ("version", "--version"):
        print(T("Gardien %s par %s\n%s") % (VERSION, AUTEUR, T(COPYRIGHT)))
        r = subprocess.run(["/usr/bin/codesign", "-dvv", APP_BARRE], capture_output=True, text=True)
        auteurs = [l.split("=", 1)[1] for l in r.stderr.splitlines() if l.startswith("Authority=")]
        ok = subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", APP_BARRE],
                            capture_output=True).returncode == 0
        print(T("App : %s\nSignature : %s") % (APP_BARRE, ("%s, %s" % (auteurs[0] if auteurs else T("locale (ad hoc)"),
                                                                     T("intacte") if ok else T("INVALIDE : l'app a été modifiée")))))
        return
    if cmd in ("aide", "-h", "--help"):
        print(T(__doc__))
        print(T(COPYRIGHT))
        print(T("Fichiers : %s (réglages), %s (journal)") % (F_CONFIG, F_JOURNAL))
        return
    if cmd == "langue":
        if nom:
            try:
                ecrire_reglages({"langue": nom})
            except ValueError as e:
                sys.exit(T("Réglage refusé : %s") % e)
            LANGUE = nom
            with open(F_CONFIG, encoding="utf-8") as f:
                perso = json.load(f)
            remplacer_aides(perso, defaut(nom))           # explications de config.json dans la même langue
            ecrire_json(F_CONFIG, perso)
            print(T("Gardien est maintenant en français. L'icône et la surveillance suivent en quelques secondes."))
        else:
            print(T("Langue de Gardien : français. Pour passer en anglais : gardien langue en"))
        return
    if cmd == "service":
        if action == "activer":
            charger_config()
            activer_service()
        elif action == "desactiver":
            desactiver_service()
            print(T("Gardien automatique désactivé : il ne démarrera plus à l'ouverture de session."))
        elif action == "redemarrer":
            subprocess.call(["launchctl", "kickstart", "-k", cible_launchd()])
            time.sleep(1)
            print(T("Gardien automatique : ") + etat_service())
        else:
            print(T("Gardien automatique : ") + etat_service())
            if os.path.exists(F_LOG_SERVICE) and os.path.getsize(F_LOG_SERVICE) > 0:
                print(T("Messages techniques : %s") % F_LOG_SERVICE)
        return
    if cmd == "barre":
        if action == "activer":
            activer_barre()
        elif action == "desactiver":
            desactiver_barre()
            print(T("Icône de la barre des menus désactivée : elle ne reviendra plus à l'ouverture de session."))
        elif action == "redemarrer":
            subprocess.call(["launchctl", "kickstart", "-k", cible_launchd(LABEL_BARRE)])
            time.sleep(1)
            print(T("Icône de la barre des menus : ") + etat_barre())
        else:
            print(T("Icône de la barre des menus : ") + etat_barre())
        return
    if cmd == "reglages":             # utilisé par la fenêtre « Réglages de Gardien »
        if action == "ecrire":
            try:
                n = ecrire_reglages(json.loads(nom))
            except ValueError as e:
                sys.exit(T("Réglage refusé : %s") % e)
            print(TN(n, "%d réglage enregistré.", "%d réglages enregistrés.") % n)
        elif action == "origine":
            if os.path.exists(F_CONFIG):
                shutil.copy(F_CONFIG, F_CONFIG + ".ancien")
            ecrire_json(F_CONFIG, defaut(LANGUE))          # la langue choisie est gardée
            print(T("Réglages d'origine rétablis (les anciens sont dans %s.ancien).") % F_CONFIG)
        else:
            cfg = charger_config()
            print(json.dumps({"reglages": cfg, "ncpu": NCPU,
                              "service_actif": info_service()[0],
                              "barre_active": info_service(LABEL_BARRE)[0],
                              "ventilateurs_installe": os.path.exists(F_PLIST_VENTILOS),
                              "fichier": F_CONFIG, "journal": F_JOURNAL}, ensure_ascii=False))
        return
    if cmd == "ventilateurs":
        ventilateurs(nom)
        return
    if cmd == "pause":
        os.makedirs(DOSSIER, exist_ok=True)
        jusqua = time.time() + minutes * 60 if minutes else None
        ecrire_json(F_PAUSE, {"jusqua": jusqua})
        print(T("Gardien en pause jusqu'à %s. Il ne freine et ne ferme plus rien ; pour reprendre : "
                "gardien reprendre") % heure(jusqua) if jusqua else
              T("Gardien en pause jusqu'à nouvel ordre. Il ne freine et ne ferme plus rien ; pour reprendre : "
                "gardien reprendre"))
        return
    if cmd == "reprendre":
        if os.path.exists(F_PAUSE):
            os.remove(F_PAUSE)
            print(T("Surveillance reprise."))
        else:
            print(T("Gardien n'était pas en pause."))
        return
    if cmd == "proteger":
        change = modifier_listes(nom, ("proteges",), ("inutiles", "liste"))
        print((T("%s ajouté aux protégés : Gardien n'y touchera plus.") if change
               else T("%s était déjà protégé.")) % nom)
        return
    if cmd == "inutile":
        change = modifier_listes(nom, ("inutiles", "liste"), ("proteges",))
        print((T("%s ajouté aux inutiles : Gardien le fermera quand il le faut.") if change
               else T("%s était déjà dans les inutiles.")) % nom)
        return
    cfg = charger_config()
    if cmd == "config":
        print(T("Réglages : %s\nLe gardien automatique les relit dès que vous enregistrez.") % F_CONFIG)
        subprocess.call(["open", "-t", F_CONFIG])
        return
    if cmd == "journal":
        if not os.path.exists(F_JOURNAL):
            print(T("Aucune action enregistrée pour l'instant."))
            return
        with open(F_JOURNAL, encoding="utf-8") as f:
            print("".join(deque(f, maxlen=40)), end="")
        return
    if cmd == "statut":
        Gardien(cfg, simu=True).photo()
        return

    if not simu:                      # une simulation n'agit pas : pas besoin du verrou
        verrou = open(F_VERROU, "a")
        if not prendre(verrou):
            tenu = False
            if info_service()[1]:
                print(T("Le gardien automatique se met en pause pendant que vous êtes là…"))
                subprocess.call(["launchctl", "kill", str(int(signal.SIGUSR1)), cible_launchd()],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                fin = time.time() + 15
                while time.time() < fin and not tenu:
                    tenu = prendre(verrou)
                    if not tenu:
                        time.sleep(0.2)
            if not tenu:
                sys.exit(T("Un gardien tourne déjà dans une autre fenêtre."))

    g = Gardien(cfg, simu=simu, auto=auto, cible=cible, intervalle=intervalle)

    def stop(signum, frame):
        raise SystemExit(0)

    def suspendre(signum, frame):
        g.suspendre_plafonds()          # ne jamais laisser un processus gelé pendant Ctrl+Z
        signal.signal(signal.SIGTSTP, signal.SIG_DFL)
        os.kill(os.getpid(), signal.SIGTSTP)
        signal.signal(signal.SIGTSTP, suspendre)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGHUP, stop)
    signal.signal(signal.SIGTSTP, suspendre)
    g.recuperer_etat()
    debut = time.time()
    try:
        while True:
            g.tour()
            if duree and time.time() - debut >= duree:
                break
            g.attendre(g.intervalle)
    except KeyboardInterrupt:
        pass
    finally:
        g.nettoyer()


# ---------------------------------------------------------------- textes anglais
# La seule table de traduction de gardien.py : texte français (tel qu'écrit dans le code) -> anglais.
# Un couple (singulier, pluriel) pour les textes passés à TN(). barre/verifier-textes.py vérifie
# qu'aucun texte n'est oublié.
EN = {
    # réglages et fichiers
    "Réglages illisibles (%s) : %s\nCorrigez le fichier, ou supprimez-le pour revenir aux valeurs par défaut.":
        "Unreadable settings (%s): %s\nFix the file, or delete it to go back to the default values.",
    "limites : une liste est attendue": "limits: a list is expected",
    "limites : chaque entrée doit être un objet": "limits: each entry must be an object",
    "limites : nom manquant": "limits: name missing",
    "limites : priorite_basse doit valoir true ou false": "limits: priorite_basse must be true or false",
    "limites : %s doit être un nombre": "limits: %s must be a number",
    "limites : ram_action doit valoir prevenir ou fermer": "limits: ram_action must be prevenir or fermer",
    "%s : un nombre est attendu": "%s: a number is expected",
    "%s : une liste est attendue": "%s: a list is expected",
    "%s : valeur non permise (%r)": "%s: value not allowed (%r)",
    "réglage inconnu : %s": "unknown setting: %s",
    "un objet JSON est attendu": "a JSON object is expected",
    "%.1f Go": "%.1f GB",
    "%d Mo": "%d MB",

    # journal (les signes ▼ ▲ ■ ✗ ? … sont lus par l'app : à garder en tête de ligne)
    "↺ %d processus remis à la normale après un arrêt brutal du gardien":
        ("↺ %d process back to normal after Gardien stopped unexpectedly",
         "↺ %d processes back to normal after Gardien stopped unexpectedly"),
    "▼ %s (%d) passé en arrière-plan : %.0f %% CPU depuis %d s": "▼ %s (%d) moved to the background: %.0f%% CPU for %d s",
    "! impossible de ralentir %s (%d)": "! couldn't slow down %s (%d)",
    "■ %s (%d) plafonné à %d %% : il prenait %.0f %%, Mac chargé à %.0f %%":
        "■ %s (%d) capped at %d%%: it was using %.0f%%, Mac load at %.0f%%",
    "▲ %s (%d) remis à la normale : %s": "▲ %s (%d) back to normal: %s",
    "! %s est relancé automatiquement par macOS : je le laisse. Pour le couper pour de bon : Réglages Système > "
    "Général > Ouverture > Autoriser en arrière-plan.":
        "! %s keeps being relaunched by macOS: leaving it alone. To stop it for good: System Settings > "
        "General > Login Items > Allow in the Background.",
    "✗ %s (%d) terminé : %s": "✗ %s (%d) terminated: %s",
    "✗ %s fermée : %s": "✗ %s quit: %s",
    "✗ %s : fermeture demandée (%s). L'app peut vous proposer d'enregistrer.":
        "✗ %s: asked to quit (%s). The app may offer to save your work.",
    "! %s n'a pas pu être fermée : autorisez le Terminal dans Réglages Système > Confidentialité et sécurité > "
    "Automatisation.":
        "! %s couldn't be quit: allow Terminal in System Settings > Privacy & Security > Automation.",
    "✗ %s (%d) ne répondait pas : arrêt forcé": "✗ %s (%d) wasn't responding: force quit",
    "… %s est toujours ouverte (une fenêtre attend peut-être votre réponse)":
        "… %s is still open (a window may be waiting for your answer)",
    "déclaré inutile (%.0f %% CPU, %s)": "marked as unwanted (%.0f%% CPU, %s)",
    "passé au premier plan": "brought to the front",
    "redevenu calme": "calmed down",
    "désormais protégé": "now protected",
    "protégé à votre demande": "protected at your request",
    "limite choisie par vous": "replaced by your own limit",
    "fermé à votre demande": "quit at your request",
    "marqué inutile": "marked as unwanted",
    "consomme beaucoup de processeur depuis plus de %d min (%s)": "has been using a lot of CPU for over %d min (%s)",
    "occupe %s alors que la mémoire est saturée (%s %% libre)": "is using %s while memory is full (%s%% free)",
    "dépasse sa limite de %s (%s)": "is over its %s limit (%s)",
    "%s occupe %s : mémoire saturée": "%s is using %s: memory is full",
    "%s dépasse sa limite de mémoire (%s)": "%s is over its memory limit (%s)",
    "%s surcharge le processeur depuis %d min": "%s has been overloading the CPU for %d min",
    "? %s %s. Cliquez sur l'icône Gardien en haut de l'écran pour répondre.":
        "? %s %s. Click the Gardien icon in the menu bar to answer.",
    "? %s %s : à fermer ? (je ne ferme rien sans vous en mode %s)":
        "? %s %s: quit it? (I don't quit anything without you in %s mode)",
    "Question dans le Terminal : fermer %s ?": "Question in Terminal: quit %s?",
    "%s %s. La fermer ?": "%s %s. Quit it?",
    "\a\n%s %s\n  [o] oui   [n] non (défaut)   [j] jamais (protéger)   [t] toujours (marquer inutile)   %d s : ":
        "\a\n%s %s\n  [y] yes   [n] no (default)   [p] never (protect)   [a] always (mark as unwanted)   %d s: ",
    "\n  Pas de réponse : rien n'est fait.": "\n  No answer: nothing was done.",
    "+ %s ajouté aux inutiles": "+ %s added to unwanted apps",
    "+ %s ajouté aux protégés : je n'y toucherai plus": "+ %s added to protected apps: I won't touch it again",
    "· %s laissé ouvert": "· %s left open",
    "⏸ surveillance en pause %s": "⏸ monitoring paused %s",
    "jusqu'à %s": "until %s",
    "jusqu'à nouvel ordre": "until further notice",
    " : %d processus remis à la normale": (": %d process back to normal", ": %d processes back to normal"),
    "▶ fin de la pause : surveillance reprise": "▶ pause over: monitoring resumed",
    "priorité basse": "low priority",
    "%d %% de processeur au maximum (il en prenait %.0f %%)": "%d%% CPU at most (it was using %.0f%%)",
    "◆ %s limité : %s": "◆ %s limited: %s",
    "↻ réglages modifiés : rechargement": "↻ settings changed: reloading",
    "▶ reprise de la surveillance automatique": "▶ automatic monitoring resumed",
    "⏸ pause : un gardien a été ouvert dans un terminal": "⏸ paused: Gardien was opened in a terminal",
    "Réglages illisibles : valeurs par défaut utilisées.": "Unreadable settings: using the default values.",
    "statut non écrit : %s": "status not written: %s",

    # affichage dans le Terminal
    "\nGardien arrêté.": "\nGardien stopped.",
    "\nGardien arrêté : %d processus remis à la normale.":
        ("\nGardien stopped: %d process back to normal.", "\nGardien stopped: %d processes back to normal."),
    "■ plafonné": "■ capped",
    "▼ arrière-plan": "▼ background",
    "système": "system",
    "protégé": "protected",
    "inutile": "unwanted",
    "premier plan": "in front",
    "• surveillé %ds": "• watched %ds",
    "ÉTAT": "STATE",
    "PROCESSUS": "PROCESS",
    "  … plus gros en mémoire :": "  … largest in memory:",
    "normale": "normal",
    "élevée": "high",
    "critique": "critical",
    " CPU %s %3.0f %%    RAM libre %s %%  pression %s    swap %.1f / %.1f Go":
        " CPU %s %3.0f%%    RAM free %s%%  pressure %s    swap %.1f / %.1f GB",
    "actif": "active",
    " · cible « %s »": " · target \"%s\"",
    " · EN PAUSE (gardien reprendre)": " · PAUSED (gardien resume)",
    "  %s   mode %s   (q + Entrée ou Ctrl+C pour quitter)": "  %s   mode %s   (q + Return or Ctrl+C to quit)",
    " Dernières actions :": " Latest actions:",
    "  (aucune pour l'instant)": "  (none yet)",
    "\n Applications les plus lourdes (toutes leurs parties) :": "\n Heaviest apps (all their parts):",
    "   %8s  %5.0f %% CPU  %s (%d processus)":
        ("   %8s  %5.0f%% CPU  %s (%d process)", "   %8s  %5.0f%% CPU  %s (%d processes)"),
    "\n Inutiles en cours d'exécution : ": "\n Unwanted apps running: ",
    "\n Mémoire saturée : lancez « gardien » pour libérer de la place.": "\n Memory is full: run \"gardien\" to free some up.",
    "\n Gardien automatique : ": "\n Automatic monitoring: ",

    # service, icône, ventilateurs
    "désactivé (pour l'activer : gardien service activer)": "disabled (to enable it: gardien service enable)",
    "actif (PID %d), démarre à chaque ouverture de session": "active (PID %d), starts at every login",
    "chargé, en cours de redémarrage": "loaded, restarting",
    "Échec du démarrage du service : %s": "Couldn't start the service: %s",
    "Gardien automatique : ": "Automatic monitoring: ",
    "désactivée (pour l'activer : gardien barre activer)": "disabled (to enable it: gardien bar enable)",
    "affichée (PID %d), réapparaît à chaque ouverture de session": "shown (PID %d), comes back at every login",
    "quittée : elle reviendra à la prochaine ouverture de session (ou : gardien barre activer)":
        "quit: it will come back at the next login (or: gardien bar enable)",
    "L'icône n'est pas encore construite : lancez %s": "The menu bar icon isn't built yet: run %s",
    "Échec du démarrage de l'icône : %s": "Couldn't start the menu bar icon: %s",
    "Icône de la barre des menus : ": "Menu bar icon: ",
    "Le programme d'aide n'est pas construit : lancez %s": "The helper isn't built: run %s",
    "Ce Mac n'a pas de ventilateur : il n'y a rien à régler.": "This Mac has no fans: there's nothing to adjust.",
    "Gardien a besoin de votre mot de passe pour installer le réglage des ventilateurs.":
        "Gardien needs your password to install fan control.",
    "Gardien a besoin de votre mot de passe pour retirer le réglage des ventilateurs.":
        "Gardien needs your password to remove fan control.",
    "Annulé : rien n'a été modifié.": "Cancelled: nothing was changed.",
    "Échec : %s": "Failed: %s",
    "Réglage refusé : %s": "Setting refused: %s",
    "Ventilateurs : automatiques (macOS décide).": "Fans: automatic (macOS decides).",
    "Ventilateurs : au moins %d tours/min.": "Fans: at least %d rpm.",
    "Attention : le programme d'aide n'est pas installé, rien ne changera tant que vous n'aurez pas lancé "
    "« gardien ventilateurs installer ».":
        "Note: the helper isn't installed, so nothing will change until you run \"gardien fans install\".",
    "Réglage : automatique (macOS décide)": "Setting: automatic (macOS decides)",
    "Réglage : au moins %d tours/min": "Setting: at least %d rpm",
    "Programme d'aide : installé": "Helper: installed",
    "Programme d'aide : non installé (gardien ventilateurs installer)": "Helper: not installed (gardien fans install)",
    "  ventilateur %d : %d tours/min (minimum actuel %d, plage %s-%d)":
        "  fan %d: %d rpm (current minimum %d, range %s-%d)",

    # commandes
    "Option inconnue : %s (voir « gardien aide »)": "Unknown option: %s (see \"gardien help\")",
    "Valeur manquante ou invalide après %s (voir « gardien aide »)": "Missing or invalid value after %s (see \"gardien help\")",
    "Gardien %s par %s\n%s": "Gardien %s by %s\n%s",
    "App : %s\nSignature : %s": "App: %s\nSignature: %s",
    "locale (ad hoc)": "local (ad hoc)",
    "intacte": "intact",
    "INVALIDE : l'app a été modifiée": "INVALID: the app has been modified",
    "Fichiers : %s (réglages), %s (journal)": "Files: %s (settings), %s (log)",
    "Gardien est maintenant en français. L'icône et la surveillance suivent en quelques secondes.":
        "Gardien is now in English. The menu bar icon and monitoring follow within a few seconds.",
    "Langue de Gardien : français. Pour passer en anglais : gardien langue en":
        "Gardien's language: English. To switch to French: gardien language fr",
    "Gardien automatique désactivé : il ne démarrera plus à l'ouverture de session.":
        "Automatic monitoring disabled: it won't start at login anymore.",
    "Messages techniques : %s": "Technical messages: %s",
    "Icône de la barre des menus désactivée : elle ne reviendra plus à l'ouverture de session.":
        "Menu bar icon disabled: it won't come back at login anymore.",
    "%d réglage enregistré.": ("%d setting saved.", "%d settings saved."),
    "Réglages d'origine rétablis (les anciens sont dans %s.ancien).":
        "Default settings restored (the previous ones are in %s.ancien).",
    "Gardien en pause jusqu'à %s. Il ne freine et ne ferme plus rien ; pour reprendre : gardien reprendre":
        "Gardien is paused until %s. It won't slow down or quit anything; to resume: gardien resume",
    "Gardien en pause jusqu'à nouvel ordre. Il ne freine et ne ferme plus rien ; pour reprendre : gardien reprendre":
        "Gardien is paused until further notice. It won't slow down or quit anything; to resume: gardien resume",
    "Surveillance reprise.": "Monitoring resumed.",
    "Gardien n'était pas en pause.": "Gardien wasn't paused.",
    "%s ajouté aux protégés : Gardien n'y touchera plus.": "%s added to protected apps: Gardien won't touch it anymore.",
    "%s était déjà protégé.": "%s was already protected.",
    "%s ajouté aux inutiles : Gardien le fermera quand il le faut.": "%s added to unwanted apps: Gardien will quit it when needed.",
    "%s était déjà dans les inutiles.": "%s was already an unwanted app.",
    "Réglages : %s\nLe gardien automatique les relit dès que vous enregistrez.":
        "Settings: %s\nAutomatic monitoring reloads them as soon as you save.",
    "Aucune action enregistrée pour l'instant.": "No actions recorded yet.",
    "Le gardien automatique se met en pause pendant que vous êtes là…": "Automatic monitoring pauses while you're here…",
    "Un gardien tourne déjà dans une autre fenêtre.": "Gardien is already running in another window.",
}
# textes longs, repris tels quels de leur définition plus haut
EN.update({
    COPYRIGHT: "© 2026 itsj2D. All rights reserved.",
    AIDE_CPU: "100 = one full core (this Mac has %d). seuil_systeme_pct = total load of the Mac above which a "
              "process gets capped. plafond_pct = share of CPU left to a capped process. question_apres_s = "
              "cumulative overuse time before Gardien offers to quit it.",
    DEFAUT["_aide"]: "Gardien settings. Names accept * (e.g. \"Google*Update*\") and match the process name OR the "
                     "name of the application (.app) that contains it. Restart gardien after a change.",
    DEFAUT["ram"]["_aide"]: "Memory counts as full when macOS reports memory pressure or when less than "
                            "seuil_libre_pct % is free. Gardien then offers to quit the largest app above "
                            "seuil_app_mo (all its parts included). macOS can't cap a process's memory: it is freed "
                            "by quitting.",
    DEFAUT["inutiles"]["_aide"]: "quand_terminer: \"toujours\" (as soon as it appears), \"si_gourmand\" (if it goes "
                                 "over cpu_pct or ram_mo, or if memory is full) or \"jamais\" (never). Answering [a] "
                                 "to a question adds the app here.",
    DEFAUT["_aide_listes"]: "proteges: never touched. sans_gel: can be moved to the background but are never frozen "
                            "(databases, virtual machines, video calls, music, browsers: a call in a tab must not "
                            "stutter).",
    DEFAUT["barre"]["_aide"]: "Menu bar icon. temperature_dans_la_barre: also shows the CPU temperature next to CPU "
                              "and RAM (it is always in the menu).",
    DEFAUT["_aide_limites"]: "limites: one entry per limited app {nom, priorite_basse, cpu_max (%, 0 = none), "
                             "ram_max_mo (0 = none), ram_action (\"prevenir\" to warn or \"fermer\" to quit)}. They "
                             "take precedence over protected apps and stop during pauses. Set them in the Gardien "
                             "window.",
    DEFAUT["ventilateurs"]["_aide"]: "mode: \"auto\" (macOS decides) or \"manuel\" (at least tr_min rpm). It is only "
                                     "a minimum, always kept between Apple's minimum and the Mac's maximum. Requires "
                                     "the helper: gardien fans install.",
    __doc__: """gardien: watches your Mac's memory and CPU, slows down greedy processes
and quits the ones you have marked as unwanted.

  gardien                live monitoring (asks before quitting an app)
  gardien --auto         no questions: only quits "unwanted" processes
  gardien --simulation   shows what it would do, without touching anything
  gardien status         snapshot of the biggest consumers
  gardien log            latest actions
  gardien config         opens the settings (thresholds, protected / unwanted lists)
  gardien service        status of automatic monitoring (started at login)
  gardien service enable | disable | restart
  gardien bar            menu bar icon: enable | disable
  gardien pause [MIN]    pauses monitoring (for MIN minutes, otherwise until "resume")
  gardien resume         resumes monitoring after a pause
  gardien protect NAME   adds NAME to the protected apps (and removes it from the unwanted ones)
  gardien unwanted NAME  adds NAME to the unwanted apps (and removes it from the protected ones)
  gardien settings       read | write JSON | reset  (used by the settings window)
  gardien fans           status; auto | RPM (e.g. 3500); install | uninstall
  gardien language       Gardien's language: en | fr (French)
  gardien version        version, author and signature
  gardien help           this help

Automatic monitoring runs in --auto mode, without a window. When you run "gardien"
in a terminal, it pauses and resumes on its own when you quit.

Options: --target PATTERN  only acts on processes whose name contains PATTERN
         --interval N      seconds between two measurements (5 by default)
         --duration N      stops on its own after N seconds

What it does, from gentlest to strongest:
  1. a process stays above the CPU threshold for 30 s  -> moved to the background (low priority)
  2. still greedy while the Mac is saturated           -> capped (frozen and thawed in slices)
  3. a process on the "unwanted" list                  -> quit
  4. memory full, or CPU overuse for 10 min            -> asks you whether to quit the app
It never touches system processes, protected apps, or the app in front.
When it stops (q, Ctrl+C, window closed), everything it slowed down goes back to normal.

The French command names (statut, journal, reprendre, proteger, ventilateurs, langue…) also work.
""",
})


if __name__ == "__main__":
    main()
