#!/usr/bin/python3
# -*- coding: utf-8 -*-
# © 2026 itsj2D. Tous droits réservés.
"""Vérifie les traductions anglaises de Gardien (lancé par barre/construire.sh, ou à la main).

Les textes sont écrits en français dans le code et passent par T() / TN() ; chaque composant a une
seule table anglaise, indexée par le texte français :
  - gardien.py         : le dictionnaire EN, en fin de fichier ;
  - barre/*.m, *.h     : le dictionnaire de barre/Langue.m.
Signale : les textes sans traduction, les traductions qui ne servent plus, et les traductions dont les
%… (nombre, ordre, type) ne correspondent pas au texte français (l'app ou le script planterait).
Rend 1 s'il y a un problème.
"""
import ast
import glob
import importlib.util
import os
import re
import sys

ICI = os.path.dirname(os.path.abspath(__file__))
RACINE = os.path.dirname(ICI)
problemes = []


def formats_py(s):
    return re.findall(r"%(?:\([^)]*\))?[-#0 +]*\d*(?:\.\d+)?[sdirfxXeEgGc%]", s)


def formats_objc(s):
    return re.findall(r"%(?:\d+\$)?[-#0 +]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:l{0,2}|h{0,2}|z|q)?[@dDiuUxXoOfeEgGcCsSp%]", s)


def comparer(composant, francais, anglais, formats):
    """Mêmes %… dans le même ordre ; avec des formats numérotés (%1$@, %2$@), l'ordre peut changer."""
    for a in (anglais if isinstance(anglais, (tuple, list)) else (anglais,)):
        f_fr = [re.sub(r"\d\$", "", f) for f in formats(francais)]
        f_en = [re.sub(r"\d\$", "", f) for f in formats(a)]
        libre = any("$" in f for f in formats(a))
        if (sorted(f_fr) != sorted(f_en)) if libre else (f_fr != f_en):
            problemes.append("%s : formats différents %s / %s\n    %r\n    %r" % (composant, f_fr, f_en, francais, a))


# ---------------------------------------------------------------- gardien.py
def verifier_python():
    chemin = os.path.join(RACINE, "gardien.py")
    source = open(chemin, encoding="utf-8").read()
    arbre = ast.parse(source)
    utilises = set()
    for n in ast.walk(arbre):
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in ("T", "TN"):
            a = n.args[1] if n.func.id == "TN" else n.args[0]
            if isinstance(a, ast.Constant) and isinstance(a.value, str):
                utilises.add(a.value)
    os.environ.setdefault("GARDIEN_DOSSIER", "/nonexistent-gardien-verification")
    spec = importlib.util.spec_from_file_location("gardien_verifie", chemin)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    en, defaut = module.EN, module.DEFAUT
    utilises |= {module.__doc__, module.COPYRIGHT, module.AIDE_CPU}
    bruts = {module.__doc__, module.COPYRIGHT}            # textes jamais passés à « % »

    def aides(d):
        for k, v in d.items():
            if k.startswith("_aide") and isinstance(v, str) and v != module.AIDE_CPU % module.NCPU:
                utilises.add(v)
                bruts.add(v)
            elif isinstance(v, dict):
                aides(v)
    aides(defaut)
    for t in sorted(utilises - set(en)):
        problemes.append("gardien.py : pas de traduction pour %r" % t)
    for t in sorted(set(en) - utilises):
        problemes.append("gardien.py : traduction inutilisée %r" % t)
    for fr_, en_ in en.items():
        if fr_ in utilises and fr_ not in bruts:
            comparer("gardien.py", fr_, en_, formats_py)
    return len(utilises)


# ---------------------------------------------------------------- l'app (Objective-C)
LITTERAL = r'@"((?:[^"\\]|\\.)*)"'
SUITE = r'(?:\s*@"(?:[^"\\]|\\.)*")*'


def litteraux(texte):
    """« @"a" @"b" » -> "ab" (concaténation d'Objective-C), échappements laissés tels quels."""
    return "".join(re.findall(LITTERAL, texte))


def verifier_objc():
    fichiers = sorted(glob.glob(os.path.join(ICI, "*.m")) + glob.glob(os.path.join(ICI, "*.h")))
    utilises = set()
    for f in fichiers:
        if f.endswith("Langue.m"):
            continue
        s = open(f, encoding="utf-8").read()
        s = re.sub(r"//[^\n]*", lambda m: "" if '"' not in m.group(0) or m.group(0).count('"') % 2 == 0 else m.group(0), s)
        for m in re.finditer(r"\bT\(\s*(" + LITTERAL + SUITE + r")\s*\)", s):
            utilises.add(litteraux(m.group(1)))
        for m in re.finditer(r"\bTN\([^,]+,\s*(" + LITTERAL + SUITE + r")\s*,", s):
            utilises.add(litteraux(m.group(1)))
        for m in re.finditer(r"\bT\(\s*(?!@\")", s):
            debut = s.rfind("\n", 0, m.start()) + 1
            fin = s.find("\n", m.start())
            ligne = s[debut:fin].strip()
            if not re.match(r"(static|#define|NSString \*T\(|//|\*)", ligne):
                problemes.append("%s : T() sans texte littéral (non vérifiable) : %s"
                                 % (os.path.basename(f), ligne[:100]))
    table = open(os.path.join(ICI, "Langue.m"), encoding="utf-8").read()
    debut = table.index("TABLE_DEBUT")
    fin = table.index("TABLE_FIN")
    entrees = {}
    for m in re.finditer(r"(" + LITTERAL + SUITE + r")\s*:\s*(@\[\s*" + LITTERAL + SUITE + r"\s*,\s*" + LITTERAL + SUITE +
                         r"\s*\]|" + LITTERAL + SUITE + r")\s*,", table[debut:fin]):
        cle = litteraux(m.group(1))
        valeur = m.group(3)
        if valeur.startswith("@["):
            interieur = valeur[2:-1]
            morceaux = [x.group(0) for x in re.finditer(LITTERAL + SUITE, interieur)]
            valeur = tuple(litteraux(x) for x in morceaux)
        else:
            valeur = litteraux(valeur)
        if cle in entrees:
            problemes.append("Langue.m : clé en double %r" % cle)
        entrees[cle] = valeur
    for t in sorted(utilises - set(entrees)):
        problemes.append("app : pas de traduction pour %r" % t)
    for t in sorted(set(entrees) - utilises):
        problemes.append("app : traduction inutilisée %r" % t)
    for fr_, en_ in entrees.items():
        if fr_ in utilises:
            comparer("app", fr_, en_, formats_objc)
    return len(utilises)


if __name__ == "__main__":
    n_py = verifier_python()
    n_objc = verifier_objc() if os.path.exists(os.path.join(ICI, "Langue.m")) else 0
    for p in problemes:
        print("Textes : " + p)
    print("Textes : %d dans gardien.py, %d dans l'app, %s." % (n_py, n_objc,
          "%d problème(s)" % len(problemes) if problemes else "tous traduits"))
    sys.exit(1 if problemes else 0)
