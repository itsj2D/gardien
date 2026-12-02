// © 2026 J2D_dev. Tous droits réservés.
// GardienVentilateurs : le programme d'aide qui règle la vitesse minimale des ventilateurs.
//
// macOS n'autorise que root à écrire dans la puce SMC. Ce programme est donc installé (une fois, avec
// le mot de passe administrateur) comme service système, depuis une copie root dans
// /Library/PrivilegedHelperTools. Il ne fait QUE ceci, toutes les 10 secondes :
//   - lire la section « ventilateurs » des réglages de Gardien ({"mode": "auto"|"manuel", "tr_min": N}) ;
//   - régler le minimum de chaque ventilateur, toujours entre le minimum d'Apple et le maximum du Mac.
// Il ne ralentit jamais un ventilateur sous ce que macOS décide (ce n'est qu'un minimum), il
// réapplique le réglage après une mise en veille, et remet les minimums d'Apple quand il s'arrête.
//
// Mac à puce Apple : si la puce SMC ignore le minimum (elle le remet à zéro, ou le ventilateur ne suit pas),
// le programme passe en « mode forcé » : ventilateur en manuel (F0Md = 1) à la vitesse voulue (F0Tg).
// macOS ne peut alors plus accélérer de lui-même ; d'où un garde-fou : au-delà de 85 °C, vitesse
// maximale jusqu'à ce que le processeur redescende sous 75 °C. À l'arrêt, tout est rendu à macOS.
//
//   GardienVentilateurs --service CONFIG.json   boucle (lancé par launchd, en root)
//   GardienVentilateurs --origine               enregistre les minimums d'Apple (root, à l'installation)
//   GardienVentilateurs --restaurer             remet les minimums d'Apple (root)
//   GardienVentilateurs --etat                  affiche les ventilateurs (tout utilisateur)

#import <Foundation/Foundation.h>
#include <signal.h>
#include <sys/stat.h>
#include "smc.h"

static volatile sig_atomic_t arret = 0;
static void signalArret(int s) { (void)s; arret = 1; }

static void journal(NSString *texte) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    printf("%s  %s\n", [f stringFromDate:NSDate.date].UTF8String, texte.UTF8String);
    fflush(stdout);
}

/// Enregistre les minimums et maximums actuels comme « origine » (sauf s'ils le sont déjà).
static const int MAX_V = 4;

static int sauverOrigine(void) {
    if (ventilateursOrigine()) return 0;
    int n = nombreVentilateurs();
    if (n <= 0) { journal(@"aucun ventilateur trouvé"); return 1; }
    NSMutableArray *mins = [NSMutableArray array], *maxs = [NSMutableArray array];
    for (int i = 0; i < n; i++) {
        double mn = ventilateur(i, "Mn"), mx = ventilateur(i, "Mx");
        if (isnan(mn) || isnan(mx) || mn < 0 || mx <= mn) { journal(@"valeurs de ventilateur illisibles"); return 1; }
        [mins addObject:@(mn)];
        [maxs addObject:@(mx)];
    }
    NSString *dossier = F_VENTILOS_ORIGINE.stringByDeletingLastPathComponent;
    [NSFileManager.defaultManager createDirectoryAtPath:dossier withIntermediateDirectories:YES
                                             attributes:@{NSFilePosixPermissions: @0755} error:nil];
    NSData *d = [NSJSONSerialization dataWithJSONObject:@{@"min": mins, @"max": maxs} options:0 error:nil];
    if (![d writeToFile:F_VENTILOS_ORIGINE atomically:YES]) { journal(@"impossible d'enregistrer l'origine"); return 1; }
    chmod(F_VENTILOS_ORIGINE.fileSystemRepresentation, 0644);
    journal([NSString stringWithFormat:@"minimums d'origine enregistrés : %@", [mins componentsJoinedByString:@", "]]);
    return 0;
}

// État de la méthode de réglage (voir l'en-tête).
static BOOL modeForce = NO;                 // puce Apple qui ignore le minimum
static BOOL deverrouille = NO;              // « Ftst » écrit à 1 (puces Apple récentes)
static BOOL chaud = NO;                     // garde-fou thermique en cours (mode forcé)
static BOOL ecrit[MAX_V];                   // minimum écrit au tour précédent
static int remis[MAX_V];                    // fois de suite où la puce a remis le minimum à zéro
static double tenuDepuis[MAX_V];            // depuis quand le minimum est en place (pour vérifier que le ventilateur suit)

static void ecrireCle(const char *quoi, int i, double v) {
    char k[5];
    snprintf(k, sizeof k, "F%d%s", i, quoi);
    smcEcrireVitesse(k, v);
}

static double lireCle(const char *quoi, int i) {
    char k[5];
    snprintf(k, sizeof k, "F%d%s", i, quoi);
    double v;
    return smcLire(k, &v) ? v : NAN;
}

static void ecrireMode(int i, UInt8 m) {
    char k[5];
    snprintf(k, sizeof k, "F%dMd", i);
    double actuel;
    if (smcLire(k, &actuel) && lround(actuel) != m) smcEcrireOctet(k, m);
}

/// Rend les ventilateurs à macOS : mode automatique, minimums d'Apple.
static void rendreAMacOS(NSArray *mins, int n, BOOL bavard) {
    for (int i = 0; i < n; i++) {
        ecrireMode(i, 0);
        double mn = [mins[i] doubleValue], actuel = lireCle("Mn", i);
        if (isnan(actuel) || fabs(actuel - mn) > 20) {
            ecrireCle("Mn", i, mn);
            if (bavard) journal([NSString stringWithFormat:@"ventilateur %d : minimum d'Apple (%ld tr/min)", i + 1, lround(mn)]);
        }
        ecrit[i] = NO;
        remis[i] = 0;
        tenuDepuis[i] = 0;
    }
    if (deverrouille) {
        smcEcrireOctet("Ftst", 0);
        deverrouille = NO;
    }
    chaud = NO;
}

static void passerEnModeForce(NSArray *mins, int n, NSString *raison) {
    journal([NSString stringWithFormat:@"puce Apple : %@ ; passage en mode forcé (manuel + garde-fou à 85 °C)", raison]);
    rendreAMacOS(mins, n, NO);
    modeForce = YES;
}

/// Applique la consigne. `trMin` < 0 : automatique (tout est rendu à macOS).
static void appliquer(double trMin, BOOL bavard) {
    NSDictionary *o = ventilateursOrigine();
    if (!o) return;
    NSArray *mins = o[@"min"], *maxs = o[@"max"];
    int n = MIN(MAX_V, MIN(nombreVentilateurs(), (int)MIN(mins.count, maxs.count)));
    if (trMin < 0) { rendreAMacOS(mins, n, bavard); return; }
    double maintenant = NSDate.date.timeIntervalSince1970;

    if (!modeForce) {                         // 1. relever le minimum : macOS garde la main
        for (int i = 0; i < n; i++) {
            double mn = [mins[i] doubleValue], mx = [maxs[i] doubleValue];
            double cible = MIN(mx, MAX(mn, trMin));
            double actuel = lireCle("Mn", i);
            if (!isnan(actuel) && fabs(actuel - cible) <= 20) {
                remis[i] = 0;
                if (!tenuDepuis[i]) tenuDepuis[i] = maintenant;
                // puce Apple : le minimum est accepté mais le ventilateur ne suit pas
                double ac = lireCle("Ac", i);
                if (puceApple() && maintenant - tenuDepuis[i] > 40 && !isnan(ac) && ac < 0.8 * cible) {
                    passerEnModeForce(mins, n, [NSString stringWithFormat:@"le ventilateur %d reste à %ld tr/min malgré le minimum",
                                                                          i + 1, lround(ac)]);
                    break;
                }
                continue;
            }
            if (ecrit[i]) remis[i]++;             // remis à zéro depuis le tour précédent
            char k[5];
            snprintf(k, sizeof k, "F%dMn", i);
            BOOL ok = smcEcrireVitesse(k, cible);
            double relu = lireCle("Mn", i);
            ecrit[i] = YES;
            tenuDepuis[i] = 0;
            if (bavard || !ok) {
                journal([NSString stringWithFormat:@"ventilateur %d : minimum %ld tr/min%@", i + 1, lround(cible),
                                                   ok ? @"" : @" (refusé par la puce SMC)"]);
            }
            if (puceApple() && (!ok || isnan(relu) || fabs(relu - cible) > 20 || remis[i] >= 3)) {
                passerEnModeForce(mins, n, !ok ? @"minimum refusé" : remis[i] >= 3 ? @"minimum sans cesse remis à zéro"
                                                                                    : @"minimum non retenu");
                break;
            }
        }
        if (!modeForce) return;
    }

    // 2. mode forcé (puce Apple) : manuel + vitesse cible, avec garde-fou thermique
    double t = temperatureCPU();
    BOOL avant = chaud;
    if (!isnan(t)) chaud = chaud ? t >= 75 : t >= 85;
    else chaud = NO;
    if (chaud != avant) journal(chaud ? [NSString stringWithFormat:@"%ld °C : ventilateurs au maximum", lround(t)]
                                      : [NSString stringWithFormat:@"%ld °C : retour à la vitesse choisie", lround(t)]);
    if (!deverrouille && smcExiste("Ftst")) deverrouille = smcEcrireOctet("Ftst", 1);
    for (int i = 0; i < n; i++) {
        double mn = [mins[i] doubleValue], mx = [maxs[i] doubleValue];
        double cible = chaud ? mx : MIN(mx, MAX(mn, trMin));
        ecrireMode(i, 1);
        double tg = lireCle("Tg", i);
        if (isnan(tg) || fabs(tg - cible) > 20) {
            ecrireCle("Tg", i, cible);
            if (bavard) journal([NSString stringWithFormat:@"ventilateur %d : %ld tr/min (mode forcé)", i + 1, lround(cible)]);
        }
    }
}

/// Lit la vitesse voulue dans les réglages de Gardien. -1 = automatique.
static double lireConsigne(NSString *chemin) {
    struct stat st;
    // un fichier ordinaire, raisonnable, jamais un lien : sinon on reste en automatique
    if (lstat(chemin.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size > 1000000) return -1;
    NSData *d = [NSData dataWithContentsOfFile:chemin];
    id cfg = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    id v = [cfg isKindOfClass:NSDictionary.class] ? cfg[@"ventilateurs"] : nil;
    if (![v isKindOfClass:NSDictionary.class]) return -1;
    id mode = v[@"mode"], tr = v[@"tr_min"];
    if (![mode isKindOfClass:NSString.class] || ![mode isEqualToString:@"manuel"]) return -1;
    if (![tr isKindOfClass:NSNumber.class]) return -1;
    double t = [tr doubleValue];
    return (t > 0 && t < 20000) ? t : -1;
}

static int service(NSString *config) {
    signal(SIGTERM, signalArret);
    signal(SIGINT, signalArret);
    signal(SIGHUP, signalArret);
    if (!smcDisponible()) { journal(@"puce SMC inaccessible"); return 1; }
    if (sauverOrigine() != 0) return 1;
    journal([NSString stringWithFormat:@"démarré (%@, %d ventilateur%@), réglages lus dans %@",
             puceApple() ? @"puce Apple" : @"Intel", nombreVentilateurs(), nombreVentilateurs() > 1 ? @"s" : @"", config]);
    double precedente = -2;
    while (!arret) {
        double consigne = lireConsigne(config);
        appliquer(consigne, consigne != precedente);   // réapplique aussi après une mise en veille
        if (consigne != precedente) {
            journal(consigne < 0 ? @"mode automatique (minimums d'Apple)"
                                 : [NSString stringWithFormat:@"mode manuel : %ld tr/min au minimum", lround(consigne)]);
            precedente = consigne;
        }
        for (int i = 0; i < 10 && !arret; i++) usleep(500000);
    }
    appliquer(-1, YES);
    journal(@"arrêté : ventilateurs rendus à macOS");
    return 0;
}

static int etat(void) {
    NSDictionary *o = ventilateursOrigine();
    int n = nombreVentilateurs();
    NSMutableArray *liste = [NSMutableArray array];
    for (int i = 0; i < n; i++) {
        [liste addObject:@{@"actuel": @(lround(ventilateur(i, "Ac"))), @"minimum": @(lround(ventilateur(i, "Mn"))),
                           @"maximum": @(lround(ventilateur(i, "Mx"))),
                           @"minimum_apple": o && i < (int)[o[@"min"] count] ? o[@"min"][i] : [NSNull null]}];
    }
    double t = temperatureCPU();
    NSData *d = [NSJSONSerialization dataWithJSONObject:@{@"ventilateurs": liste, @"puce_apple": @(puceApple()),
                                                          @"temperature": isnan(t) ? [NSNull null] : @(round(t))}
                                                options:0 error:nil];
    printf("%s\n", [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding].UTF8String);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 3 && !strcmp(argv[1], "--service")) return service(@(argv[2]));
        if (argc == 2 && !strcmp(argv[1], "--origine")) return sauverOrigine();
        if (argc == 2 && !strcmp(argv[1], "--restaurer")) { appliquer(-1, YES); return 0; }
        if (argc == 2 && !strcmp(argv[1], "--etat")) return etat();
        fprintf(stderr, "usage : %s --service CONFIG | --origine | --restaurer | --etat\n", argv[0]);
        return 2;
    }
}
