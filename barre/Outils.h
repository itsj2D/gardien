// © 2026 J2D_dev. Tous droits réservés.
// Outils.h : chemins, lecture tolérante du JSON de gardien.py, textes, couleurs, symboles, journal.
// Partagé par GardienBarre.m (l'icône) et Gestionnaire.m (la fenêtre).
#pragma once
#import <Cocoa/Cocoa.h>
#include <math.h>
#include <signal.h>
#include <unistd.h>
#include "smc.h"

// MARK: - Chemins (GARDIEN_DOSSIER, sinon ~/.gardien)

static inline NSString *dossierGardien(void) {
    NSString *d = NSProcessInfo.processInfo.environment[@"GARDIEN_DOSSIER"];
    return d.length ? d : [NSHomeDirectory() stringByAppendingPathComponent:@".gardien"];
}
#define DOSSIER dossierGardien()
#define F_STATUT [DOSSIER stringByAppendingPathComponent:@"statut.json"]
#define F_SCRIPT [DOSSIER stringByAppendingPathComponent:@"gardien.py"]
#define F_JOURNAL [DOSSIER stringByAppendingPathComponent:@"journal.log"]
#define F_CONFIG [DOSSIER stringByAppendingPathComponent:@"config.json"]
#define F_HISTORIQUE [DOSSIER stringByAppendingPathComponent:@"historique.json"]

// MARK: - Lecture tolérante du JSON publié par gardien.py

static inline NSDictionary *D(id o) { return [o isKindOfClass:NSDictionary.class] ? o : nil; }
static inline NSArray *A(id o) { return [o isKindOfClass:NSArray.class] ? o : @[]; }
static inline NSString *S(id o) { return [o isKindOfClass:NSString.class] ? o : @""; }
static inline double N(id o, double defaut) { return [o isKindOfClass:NSNumber.class] ? [o doubleValue] : defaut; }
static inline NSNumber *NumOuNil(id o) { return [o isKindOfClass:NSNumber.class] ? o : nil; }

static inline id valeurA(NSDictionary *d, NSArray<NSString *> *chemin) {
    id v = d;
    for (NSString *k in chemin) v = D(v)[k];
    return v;
}

// MARK: - Ventilateurs

/// Plage réglable : du plus bas des minimums d'Apple au plus haut des maximums.
static inline void limitesVentilateurs(double *mini, double *maxi) {
    NSDictionary *o = ventilateursOrigine();
    int n = nombreVentilateurs();
    double lo = NAN, hi = NAN;
    for (int i = 0; i < n; i++) {
        double mn = o && i < (int)[o[@"min"] count] ? [o[@"min"][i] doubleValue] : ventilateur(i, "Mn");
        double mx = o && i < (int)[o[@"max"] count] ? [o[@"max"][i] doubleValue] : ventilateur(i, "Mx");
        if (!isnan(mn) && !(lo <= mn)) lo = mn;
        if (!isnan(mx) && !(hi >= mx)) hi = mx;
    }
    *mini = isnan(lo) ? 2000 : lo;
    *maxi = (isnan(hi) || hi <= *mini) ? 6000 : hi;
}

/// Paliers « Modéré » et « Fort », relatifs à la plage du Mac (arrondis à 100 tr/min).
static inline void paliersVentilateurs(double *modere, double *fort) {
    double mini, maxi;
    limitesVentilateurs(&mini, &maxi);
    *modere = round((mini + 0.4 * (maxi - mini)) / 100) * 100;
    *fort = round((mini + 0.7 * (maxi - mini)) / 100) * 100;
}

// MARK: - Niveaux et couleurs

typedef NS_ENUM(NSInteger, Niveau) { NiveauOk, NiveauHaut, NiveauSature, NiveauInconnu };

static inline Niveau niveauDe(NSString *s) {
    if ([s isEqualToString:@"sature"]) return NiveauSature;
    if ([s isEqualToString:@"haut"]) return NiveauHaut;
    if ([s isEqualToString:@"ok"]) return NiveauOk;
    return NiveauInconnu;
}

static inline NSColor *couleur(Niveau n) {
    switch (n) {
        case NiveauOk: return NSColor.systemGreenColor;
        case NiveauHaut: return NSColor.systemOrangeColor;
        case NiveauSature: return NSColor.systemRedColor;
        default: return NSColor.tertiaryLabelColor;
    }
}

static inline Niveau niveauCPU(double v, NSDictionary *cpu) {
    double rouge = N(cpu[@"seuil_rouge"], 85), orange = N(cpu[@"seuil_orange"], 60);
    return v >= rouge ? NiveauSature : (v >= orange ? NiveauHaut : NiveauOk);
}

/// Seuils pour un processeur Intel (il se bride lui-même vers 100 °C). Avec `etatMac`, tient
/// aussi compte de ce que macOS dit de la chauffe (bridage thermique en cours).
static inline Niveau niveauTemperature(double t, BOOL etatMac) {
    if (isnan(t)) return NiveauInconnu;
    NSProcessInfoThermalState e = etatMac ? NSProcessInfo.processInfo.thermalState : NSProcessInfoThermalStateNominal;
    if (t >= 90 || e >= NSProcessInfoThermalStateSerious) return NiveauSature;
    if (t >= 75 || e == NSProcessInfoThermalStateFair) return NiveauHaut;
    return NiveauOk;
}

/// °C -> hauteur de barre (0-100) : 30 °C en bas, 100 °C en haut.
static inline double echelleTemperature(double t) { return MAX(0, MIN(100, (t - 30) / 70 * 100)); }

static inline NSArray<NSColor *> *couleursCPU(NSArray *hist, NSDictionary *cpu) {
    NSMutableArray *c = [NSMutableArray arrayWithCapacity:hist.count];
    for (id v in hist) [c addObject:couleur(niveauCPU(N(v, 0), cpu))];
    return c;
}

static inline NSArray<NSColor *> *couleursEtats(NSArray *etats) {
    NSMutableArray *c = [NSMutableArray arrayWithCapacity:etats.count];
    for (id e in etats) [c addObject:couleur(niveauDe(S(e)))];
    return c;
}

// MARK: - Textes

static inline NSString *fr(double v, int decimales) {
    return [[NSString stringWithFormat:@"%.*f", decimales, v] stringByReplacingOccurrencesOfString:@"."
                                                                                       withString:@","];
}

static inline NSString *milliers(double v) {
    static NSNumberFormatter *f = nil;
    if (!f) {
        f = [NSNumberFormatter new];
        f.numberStyle = NSNumberFormatterDecimalStyle;
        f.locale = [NSLocale localeWithLocaleIdentifier:@"fr_FR"];
        f.maximumFractionDigits = 0;
    }
    return [f stringFromNumber:@(round(v))];
}

static inline NSString *taille(double mo) {
    return mo >= 1024 ? [fr(mo / 1024, 1) stringByAppendingString:@" Go"]
                      : [NSString stringWithFormat:@"%ld Mo", lround(mo)];
}

static inline NSString *pourcent(double v) { return [NSString stringWithFormat:@"%ld %%", lround(v)]; }

/// « com.macpaw.CleanMyMac5.HealthMonitor » -> « CleanMyMac5 HealthMonitor »
static inline NSString *joliNom(NSString *nom) {
    NSArray *morceaux = [nom componentsSeparatedByString:@"."];
    if (![nom containsString:@" "] && morceaux.count >= 3 &&
        [@[@"com", @"org", @"net", @"io"] containsObject:morceaux[0]]) {
        return [[morceaux subarrayWithRange:NSMakeRange(2, morceaux.count - 2)] componentsJoinedByString:@" "];
    }
    return nom;
}

static inline NSString *tronquer(NSString *s, NSUInteger n) {
    if (s.length <= n) return s;
    NSRange r = [s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, n - 1)];
    return [[s substringWithRange:r] stringByAppendingString:@"…"];
}

static inline NSString *heure(double ts) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"HH:mm";
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]];
}

// MARK: - Petits graphiques en barres (icône, en-tête du menu)

/// Barres verticales alignées à droite, la plus récente à droite (contexte retourné : y vers le bas).
static inline void dessinerHistorique(NSArray *valeurs, NSArray<NSColor *> *couleurs, NSInteger nb, CGFloat x,
                                      CGFloat haut, CGFloat hauteur, CGFloat largeurBarre, CGFloat ecart) {
    NSInteger n = MIN((NSInteger)valeurs.count, nb);
    NSInteger debut = (NSInteger)valeurs.count - n, decalage = nb - n;
    for (NSInteger i = 0; i < n; i++) {
        double v = N(valeurs[debut + i], 0);
        CGFloat h = MAX(1.0, MIN(hauteur, v / 100.0 * hauteur));
        NSRect r = NSMakeRect(x + (i + decalage) * (largeurBarre + ecart), haut + hauteur - h, largeurBarre, h);
        NSColor *c = debut + i < (NSInteger)couleurs.count ? couleurs[debut + i] : NSColor.tertiaryLabelColor;
        [c setFill];
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:0.5 yRadius:0.5] fill];
    }
}

static inline NSArray *repetition(id objet, NSInteger n) {
    NSMutableArray *a = [NSMutableArray arrayWithCapacity:n];
    for (NSInteger i = 0; i < n; i++) [a addObject:objet];
    return a;
}

// MARK: - Symboles (jamais d'emoji : des symboles SF, teintés)

/// Symbole SF dans une couleur donnée. `taille` en points.
static inline NSImage *symbole(NSString *nom, NSColor *teinte, CGFloat taille, NSFontWeight poids) {
    NSImage *i = [NSImage imageWithSystemSymbolName:nom accessibilityDescription:nil];
    if (!i) i = [NSImage imageWithSystemSymbolName:@"circle" accessibilityDescription:nil];
    NSImageSymbolConfiguration *c = [NSImageSymbolConfiguration configurationWithPointSize:taille weight:poids];
    if (teinte) c = [c configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[teinte]]];
    NSImage *r = [i imageWithSymbolConfiguration:c];
    r.template = (teinte == nil);
    return r;
}

// MARK: - Lancer gardien.py, ouvrir, fermer

/// Ouvre un fichier avec une app donnée (« open -a »).
static inline void ouvrirAvec(NSString *app, NSString *fichier) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
    t.arguments = @[@"-a", app, fichier];
    [t launchAndReturnError:nil];
}

static inline NSDictionary *environnementGardien(void) {
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    env[@"PATH"] = @"/usr/bin:/bin:/usr/sbin:/sbin";
    env[@"GARDIEN_DOSSIER"] = DOSSIER;
    return env;
}

/// Lance une commande et rend sa sortie (synchrone ; pour les commandes rapides).
/// Les outils système (ps, lsof…) sont lancés en anglais : « 12.5 » et non « 12,5 », sinon la
/// lecture des nombres échoue quand le Mac est en français (comme gardien.py, qui force LC_ALL=C).
static inline NSString *sortieDe(NSString *programme, NSArray<NSString *> *arguments) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:programme];
    t.arguments = arguments;
    NSMutableDictionary *env = [environnementGardien() mutableCopy];
    if (![programme hasSuffix:@"python3"]) { env[@"LC_ALL"] = @"C"; env[@"LANG"] = @"C"; }
    t.environment = env;
    NSPipe *p = [NSPipe pipe];
    t.standardOutput = p;
    t.standardError = [NSFileHandle fileHandleWithNullDevice];
    if (![t launchAndReturnError:nil]) return nil;
    NSData *d = [p.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

/// « gardien reglages lire », de façon synchrone (moins d'une seconde).
static inline NSDictionary *lireReglages(void) {
    NSString *s = sortieDe(@"/usr/bin/python3", @[F_SCRIPT, @"reglages", @"lire"]);
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    return d ? D([NSJSONSerialization JSONObjectWithData:d options:0 error:nil]) : nil;
}

/// Ferme proprement : une app demande à quitter (comme Cmd+Q), sinon SIGTERM aux processus.
static inline void fermerProcessus(NSNumber *guiPid, NSArray<NSNumber *> *pids) {
    NSRunningApplication *app = guiPid ? [NSRunningApplication runningApplicationWithProcessIdentifier:guiPid.intValue] : nil;
    if (app) {
        [app terminate];
        return;
    }
    pid_t moi = getpid();
    for (NSNumber *p in pids) {
        if (![p isKindOfClass:NSNumber.class]) continue;
        pid_t pid = p.intValue;
        if (pid > 1 && pid != moi) kill(pid, SIGTERM);
    }
}

// MARK: - Le journal de Gardien

/// Une ligne de journal.log (« AAAA-MM-JJ HH:MM:SS  ▼ message ») ou des dernières actions
/// (« HH:MM:SS  message ») -> {date, heure, type, titre, sous, symbole, couleur}.
/// Types : ralenti, normal, plafonne, limite, ferme, question, pause, reprise, reglages, liste, info.
static inline NSDictionary *evenementJournal(NSString *ligne) {
    NSString *date = @"", *h = @"", *msg = ligne;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:
        @"^(?:(\\d{4}-\\d{2}-\\d{2}) )?(\\d{2}:\\d{2})(?::\\d{2})?  (.*)$" options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:ligne options:0 range:NSMakeRange(0, ligne.length)];
    if (m) {
        if ([m rangeAtIndex:1].location != NSNotFound) date = [ligne substringWithRange:[m rangeAtIndex:1]];
        h = [ligne substringWithRange:[m rangeAtIndex:2]];
        msg = [ligne substringWithRange:[m rangeAtIndex:3]];
    }
    BOOL simu = [msg hasPrefix:@"[simulation] "];
    if (simu) msg = [msg substringFromIndex:13];
    NSString *signe = msg.length ? [msg substringToIndex:[msg rangeOfComposedCharacterSequenceAtIndex:0].length] : @"";
    NSString *corps = msg.length > signe.length ? [[msg substringFromIndex:signe.length]
                       stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"";

    // « Nom (1234) reste » -> nom, reste
    NSString *nom = corps, *reste = @"";
    NSRegularExpression *rp = [NSRegularExpression regularExpressionWithPattern:@"^(.*?) \\((\\d+)\\) (.*)$" options:0 error:nil];
    NSTextCheckingResult *mp = [rp firstMatchInString:corps options:0 range:NSMakeRange(0, corps.length)];
    if (mp) {
        nom = [corps substringWithRange:[mp rangeAtIndex:1]];
        reste = [corps substringWithRange:[mp rangeAtIndex:3]];
    }
    NSString *apres = @"";                         // ce qui suit « : »
    NSRange dp = [reste rangeOfString:@" : "];
    if (dp.location != NSNotFound) apres = [reste substringFromIndex:NSMaxRange(dp)];

    NSString *type = @"info", *titre = msg, *sous = @"", *sym = @"info.circle.fill";
    NSColor *col = NSColor.systemGrayColor;
    if ([signe isEqualToString:@"▼"]) {
        type = @"ralenti"; titre = [nom stringByAppendingString:@" ralenti"]; sym = @"tortoise.fill"; col = NSColor.systemOrangeColor;
        NSRegularExpression *rc = [NSRegularExpression regularExpressionWithPattern:@"(\\d+) % CPU depuis (\\d+) s" options:0 error:nil];
        NSTextCheckingResult *mc = [rc firstMatchInString:apres options:0 range:NSMakeRange(0, apres.length)];
        sous = mc ? [NSString stringWithFormat:@"%@ %% de processeur pendant %@ s", [apres substringWithRange:[mc rangeAtIndex:1]],
                     [apres substringWithRange:[mc rangeAtIndex:2]]] : apres;
    } else if ([signe isEqualToString:@"▲"]) {
        type = @"normal"; titre = [nom stringByAppendingString:@" remis à la normale"]; sym = @"checkmark"; col = NSColor.systemGreenColor;
        sous = apres.length ? [[[apres substringToIndex:1] uppercaseString] stringByAppendingString:[apres substringFromIndex:1]] : @"";
    } else if ([signe isEqualToString:@"■"]) {
        type = @"plafonne"; titre = [nom stringByAppendingString:@" limité"]; sym = @"gauge.with.dots.needle.33percent"; col = NSColor.systemOrangeColor;
        sous = apres.length ? apres : reste;
    } else if ([signe isEqualToString:@"✗"]) {
        type = @"ferme"; sym = @"xmark"; col = NSColor.systemRedColor;
        NSRange deux = [corps rangeOfString:@" : "];
        titre = [(mp ? nom : (deux.location != NSNotFound ? [corps substringToIndex:deux.location] : corps)) stringByAppendingString:@" fermé"];
        sous = mp ? apres : (deux.location != NSNotFound ? [corps substringFromIndex:NSMaxRange(deux)] : @"");
    } else if ([signe isEqualToString:@"?"]) {
        type = @"question"; sym = @"questionmark"; col = NSColor.systemPurpleColor;
        titre = @"Question posée"; sous = corps;
    } else if ([signe isEqualToString:@"⏸"]) {
        type = @"pause"; sym = @"pause.fill"; col = NSColor.systemIndigoColor; titre = @"Gardien en pause";
        sous = [corps stringByReplacingOccurrencesOfString:@"surveillance en pause " withString:@""];
    } else if ([signe isEqualToString:@"▶"]) {
        type = @"reprise"; sym = @"play.fill"; col = NSColor.systemIndigoColor; titre = @"Surveillance reprise";
        sous = @"Fin de la pause";
    } else if ([signe isEqualToString:@"↻"] || [signe isEqualToString:@"↺"]) {
        type = @"reglages"; sym = @"arrow.clockwise"; col = NSColor.systemGrayColor;
        titre = [signe isEqualToString:@"↻"] ? @"Réglages modifiés" : @"Processus remis à la normale";
        sous = [signe isEqualToString:@"↻"] ? @"Gardien a rechargé ses réglages" : corps;
    } else if ([signe isEqualToString:@"+"]) {
        type = @"liste"; sym = @"plus"; col = NSColor.systemBlueColor; titre = corps;
        NSRange deux = [corps rangeOfString:@" : "];
        if (deux.location != NSNotFound) { titre = [corps substringToIndex:deux.location]; sous = [corps substringFromIndex:NSMaxRange(deux)]; }
    } else if ([signe isEqualToString:@"◆"]) {
        type = @"limite"; sym = @"gauge.with.dots.needle.33percent"; col = NSColor.systemOrangeColor;
        NSRange deux = [corps rangeOfString:@" : "];
        titre = deux.location != NSNotFound ? [corps substringToIndex:deux.location] : corps;
        sous = deux.location != NSNotFound ? [corps substringFromIndex:NSMaxRange(deux)] : @"";
        if (sous.length) sous = [[[sous substringToIndex:1] uppercaseString] stringByAppendingString:[sous substringFromIndex:1]];
    } else if ([signe isEqualToString:@"!"] || [signe isEqualToString:@"…"] || [signe isEqualToString:@"·"]) {
        type = @"info"; sym = [signe isEqualToString:@"!"] ? @"exclamationmark" : @"ellipsis"; col = NSColor.systemGrayColor;
        titre = corps;
    }
    return @{@"date": date, @"heure": h, @"type": type, @"titre": titre ?: @"", @"sous": sous ?: @"",
             @"symbole": sym, @"couleur": col, @"brut": ligne};
}
