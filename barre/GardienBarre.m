// © 2026 itsj2D. Tous droits réservés.
// GardienBarre : l'icône de Gardien dans la barre des menus. La fenêtre « Gestionnaire » est dans Gestionnaire.m.
//
// Elle ne mesure ni le processeur ni la mémoire elle-même : elle lit ~/.gardien/statut.json,
// que gardien.py réécrit à chaque tour (toutes les 5 s), et passe par gardien.py pour modifier
// les réglages ou la pause. Deux exceptions :
//   - « Fermer » demande directement à l'application de quitter (comme Cmd+Q) ;
//   - la température et les ventilateurs sont lus ici, dans la puce SMC du Mac (sans droits admin).
//
// Construire : ~/.gardien/barre/construire.sh      Activer : gardien barre activer
// Vérifier le rendu sans l'écran : GardienBarre --apercu DOSSIER

#import <Cocoa/Cocoa.h>
#include <sys/sysctl.h>
#import "Outils.h"
#import "Securite.h"
#import "Barre.h"
#import "Gestionnaire.h"

// MARK: - L'icône (modèle A : CPU et RAM superposés + historique du processeur [+ température])

/// `temperature` : NAN pour ne pas l'afficher dans la barre.
static NSImage *imageBarre(NSDictionary *s, BOOL perime, BOOL alerte, BOOL enPause, double temperature) {
    const CGFloat h = 22;
    NSFont *fLab = [NSFont systemFontOfSize:8 weight:NSFontWeightBold];
    NSFont *fVal = [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightSemibold];
    NSFont *fTemp = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightSemibold];
    CGFloat largeurLab = MAX([@"CPU" sizeWithAttributes:@{NSFontAttributeName: fLab}].width,
                             [@"RAM" sizeWithAttributes:@{NSFontAttributeName: fLab}].width);
    CGFloat largeurVal = [pourcent(100) sizeWithAttributes:@{NSFontAttributeName: fVal}].width;
    const NSInteger nb = 17;
    const CGFloat lb = 2, ec = 1;
    CGFloat largeurGraph = nb * (lb + ec) - ec;
    NSImage *signe = alerte ? symbole(@"exclamationmark.triangle.fill", NSColor.systemOrangeColor, 10, NSFontWeightBold)
                            : (enPause ? symbole(@"pause.fill", NSColor.secondaryLabelColor, 9, NSFontWeightBold) : nil);
    CGFloat largeurSigne = signe ? 13 : 0;
    CGFloat blocTexte = largeurLab + 3 + largeurVal;
    BOOL avecTemp = !isnan(temperature);
    CGFloat largeurTemp = avecTemp ? [@"100°" sizeWithAttributes:@{NSFontAttributeName: fTemp}].width + 6 : 0;
    CGFloat w = ceil(largeurSigne + blocTexte + 5 + largeurGraph + largeurTemp + 1);

    NSImage *img = [NSImage imageWithSize:NSMakeSize(w, h) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        if (signe) {
            NSSize ts = signe.size;
            [signe drawInRect:NSMakeRect(0, (h - ts.height) / 2, ts.width, ts.height) fromRect:NSZeroRect
                    operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        }
        CGFloat x = largeurSigne;
        NSColor *gris = NSColor.tertiaryLabelColor;
        void (^ligne)(NSString *, NSString *, NSColor *, CGFloat) =
            ^(NSString *lab, NSString *val, NSColor *c, CGFloat y) {
                [lab drawAtPoint:NSMakePoint(x, y + fVal.ascender - fLab.ascender)
                  withAttributes:@{NSFontAttributeName: fLab,
                                   NSForegroundColorAttributeName: NSColor.labelColor}];
                NSDictionary *a = @{NSFontAttributeName: fVal, NSForegroundColorAttributeName: c};
                CGFloat largeur = [val sizeWithAttributes:a].width;
                [val drawAtPoint:NSMakePoint(x + blocTexte - largeur, y) withAttributes:a];
            };
        CGFloat xGraph = x + blocTexte + 5;
        if (s && !perime) {
            NSDictionary *cpu = D(s[@"cpu"]), *ram = D(s[@"ram"]);
            double total = N(cpu[@"total"], 0);
            ligne(@"CPU", pourcent(total), couleur(niveauCPU(total, cpu)), 0.5);
            ligne(@"RAM", pourcent(N(ram[@"pct"], 0)), couleur(niveauDe(S(ram[@"etat"]))), 10.5);
            NSArray *hist = A(cpu[@"hist"]);
            dessinerHistorique(hist, couleursCPU(hist, cpu), nb, xGraph, 3, 16, lb, ec);
        } else {
            ligne(@"CPU", @"–", gris, 0.5);
            ligne(@"RAM", @"–", gris, 10.5);
            dessinerHistorique(repetition(@6, nb), repetition(gris, nb), nb, xGraph, 3, 16, lb, ec);
        }
        if (avecTemp) {
            NSString *t = [NSString stringWithFormat:@"%ld°", lround(temperature)];
            NSDictionary *a = @{NSFontAttributeName: fTemp,
                                NSForegroundColorAttributeName: couleur(niveauTemperature(temperature, YES))};
            NSSize ts = [t sizeWithAttributes:a];
            [t drawAtPoint:NSMakePoint(w - 1 - ts.width, (h - ts.height) / 2) withAttributes:a];
        }
        return YES;
    }];
    img.template = NO;
    return img;
}

// MARK: - L'en-tête du menu : historiques longs, température, stockage

@interface VueEntete : NSView
@property(nonatomic, strong) NSDictionary *statut;
@property(nonatomic) BOOL perime;
@property(nonatomic, strong) NSArray<NSNumber *> *histTemp;
@property(nonatomic) double temperature;
@property(nonatomic) double ventilateur;
@end

@implementation VueEntete

- (BOOL)isFlipped { return YES; }

- (void)drawRect:(NSRect)dirtyRect {
    NSFont *fLab = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
    NSFont *fVal = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightSemibold];
    NSFont *fDet = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    const CGFloat xLab = 14, xGraph = 100, droite = self.bounds.size.width - 14;
    const CGFloat lignes[4] = {8, 34, 60, 86};   // processeur, température, mémoire, stockage
    NSColor *gris = NSColor.tertiaryLabelColor;

    void (^etiquette)(NSString *, CGFloat) = ^(NSString *t, CGFloat y) {
        [t drawAtPoint:NSMakePoint(xLab, y + 3)
            withAttributes:@{NSFontAttributeName: fLab, NSForegroundColorAttributeName: NSColor.labelColor}];
    };
    void (^valeur)(NSString *, NSColor *, NSString *, CGFloat) = ^(NSString *v, NSColor *c, NSString *detail, CGFloat y) {
        NSMutableAttributedString *s = [[NSMutableAttributedString alloc]
            initWithString:v attributes:@{NSFontAttributeName: fVal, NSForegroundColorAttributeName: c}];
        if (detail.length) {
            [s appendAttributedString:[[NSAttributedString alloc]
                initWithString:detail attributes:@{NSFontAttributeName: fDet,
                                                   NSForegroundColorAttributeName: NSColor.labelColor}]];
        }
        [s drawAtPoint:NSMakePoint(droite - s.size.width, y + 3)];
    };

    etiquette(T(@"Processeur"), lignes[0]);
    etiquette(T(@"Température"), lignes[1]);
    etiquette(T(@"Mémoire"), lignes[2]);
    etiquette(T(@"Stockage"), lignes[3]);

    // La température ne dépend pas de gardien.py : elle s'affiche même s'il ne répond pas.
    if (!isnan(self.temperature)) {
        NSMutableArray *hauteurs = [NSMutableArray array], *cols = [NSMutableArray array];
        for (NSNumber *t in self.histTemp) {
            [hauteurs addObject:@(echelleTemperature(t.doubleValue))];
            [cols addObject:couleur(niveauTemperature(t.doubleValue, NO))];
        }
        dessinerHistorique(hauteurs, cols, 40, xGraph, lignes[1], 20, 2, 1);
        valeur([NSString stringWithFormat:@"%ld °C", lround(self.temperature)],
               couleur(niveauTemperature(self.temperature, YES)),
               isnan(self.ventilateur) ? @"" : [NSString stringWithFormat:T(@" · %@ tr/min"), milliers(self.ventilateur)],
               lignes[1]);
    } else {
        valeur(@"–", gris, T(@"  indisponible"), lignes[1]);
    }

    NSDictionary *s = self.statut;
    if (!s || self.perime) {
        dessinerHistorique(repetition(@5, 40), repetition(gris, 40), 40, xGraph, lignes[0], 20, 2, 1);
        dessinerHistorique(repetition(@5, 40), repetition(gris, 40), 40, xGraph, lignes[2], 20, 2, 1);
        valeur(@"–", gris, @"", lignes[0]);
        valeur(@"–", gris, T(@"  Gardien ne répond pas"), lignes[2]);
        valeur(@"–", gris, @"", lignes[3]);
        return;
    }
    NSDictionary *cpu = D(s[@"cpu"]), *ram = D(s[@"ram"]), *disque = D(s[@"disque"]);
    NSArray *histCPU = A(cpu[@"hist"]), *histRAM = A(ram[@"hist"]);
    double total = N(cpu[@"total"], 0);
    dessinerHistorique(histCPU, couleursCPU(histCPU, cpu), 40, xGraph, lignes[0], 20, 2, 1);
    valeur(pourcent(total), couleur(niveauCPU(total, cpu)), @"", lignes[0]);

    dessinerHistorique(histRAM, couleursEtats(A(ram[@"hist_etat"])), 40, xGraph, lignes[2], 20, 2, 1);
    valeur(pourcent(N(ram[@"pct"], 0)), couleur(niveauDe(S(ram[@"etat"]))),
           [NSString stringWithFormat:T(@" · %@ / %@ Go"), decimales(N(ram[@"utilise_go"], 0), 1), decimales(N(ram[@"total_go"], 0), 0)],
           lignes[2]);

    NSRect piste = NSMakeRect(xGraph, lignes[3] + 6, 119, 8);
    [NSColor.quaternaryLabelColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:piste xRadius:4 yRadius:4] fill];
    NSNumber *libre = NumOuNil(disque[@"libre_go"]), *totalDisque = NumOuNil(disque[@"total_go"]);
    if (libre && totalDisque && totalDisque.doubleValue > 0) {
        Niveau n = niveauDe(S(disque[@"etat"]));
        NSRect plein = piste;
        plein.size.width = piste.size.width * MAX(0, MIN(1, 1 - libre.doubleValue / totalDisque.doubleValue));
        [couleur(n) setFill];
        [[NSBezierPath bezierPathWithRoundedRect:plein xRadius:4 yRadius:4] fill];
        valeur([NSString stringWithFormat:T(@"%@ Go"), decimales(libre.doubleValue, libre.doubleValue < 100 ? 1 : 0)], couleur(n),
               [NSString stringWithFormat:T(@" libres / %ld"), lround(totalDisque.doubleValue)], lignes[3]);
    } else {
        valeur(@"?", gris, @"", lignes[3]);
    }
}

@end

// MARK: - Cible d'une action (une app ou une question)

@interface Cible : NSObject
@property(nonatomic, copy) NSString *nom;
@property(nonatomic, copy) NSArray<NSNumber *> *pids;
@property(nonatomic, strong) NSNumber *guiPid;
@property(nonatomic, copy) NSString *cleQuestion;
@end

@implementation Cible
@end

static Cible *cibleDepuis(NSDictionary *d, NSString *cleQuestion) {
    Cible *c = [Cible new];
    c.nom = S(d[@"nom"]);
    c.pids = A(d[@"pids"]);
    c.guiPid = NumOuNil(d[@"gui_pid"]);
    c.cleQuestion = cleQuestion;
    return c;
}

// MARK: - L'application

@implementation Barre

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSString *ident = NSBundle.mainBundle.bundleIdentifier;
    pid_t moi = NSRunningApplication.currentApplication.processIdentifier;
    if (ident) {
        for (NSRunningApplication *a in [NSRunningApplication runningApplicationsWithBundleIdentifier:ident]) {
            if (a.processIdentifier != moi) exit(0);   // une icône est déjà affichée
        }
    }
    [self installerMenuPrincipal];
    [self chargerHistorique];
    [self preparerNotifications];
    [self verifierAuthenticite];
    self.ignorees = [NSMutableSet set];
    self.histTemp = [NSMutableArray array];
    self.temperature = NAN;
    self.ventilateur = NAN;
    self.perime = YES;
    self.entete = [[VueEntete alloc] initWithFrame:NSMakeRect(0, 0, 370, 112)];
    self.menu = [NSMenu new];
    self.menu.delegate = self;
    self.menu.autoenablesItems = NO;
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.item.menu = self.menu;
    self.item.button.imagePosition = NSImageOnly;
    [self echantillonnerTemperature];
    [self lire:YES];
    [self actualiserIcone];
    __weak Barre *faible = self;
    self.timer = [NSTimer timerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) { [faible tic]; }];
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];   // aussi menu ouvert
}

// MARK: À propos et authenticité

- (void)aPropos:(id)sender {
    NSDictionary *s = signatureApp();
    NSNumber *py = gardienPyConforme(DOSSIER);
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.alignment = NSTextAlignmentCenter;
    ps.paragraphSpacing = 4;
    NSString *texte = [NSString stringWithFormat:T(@"Conçu et développé par %@\n\n%@\nCertificat SHA-256 :\n%@\n\ngardien.py : %@"),
                       AUTEUR_GARDIEN, texteSignature(s), [s[@"certificat"] length] ? s[@"certificat"] : T(@"aucun"),
                       !py ? T(@"empreinte inconnue") : py.boolValue ? T(@"conforme") : T(@"MODIFIÉ depuis l'installation")];
    NSAttributedString *credits = [[NSAttributedString alloc] initWithString:texte attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:11], NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
        NSParagraphStyleAttributeName: ps}];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp orderFrontStandardAboutPanelWithOptions:@{NSAboutPanelOptionApplicationName: @"Gardien",
                                                     @"Copyright": copyrightGardien(),      // sinon celui d'Info.plist (français)
                                                     NSAboutPanelOptionCredits: credits}];
}

/// Au démarrage : prévenir si l'app ou son script ont été modifiés après leur signature / installation.
- (void)verifierAuthenticite {
    Authenticite a = (Authenticite)[signatureApp()[@"etat"] integerValue];
    NSNumber *py = gardienPyConforme(DOSSIER);
    NSString *alerte = a == AuthModifiee ? T(@"L'app Gardien a été modifiée après sa signature par itsj2D. Réinstallez la version officielle.")
                     : a == AuthAutreSignataire ? T(@"Cette copie de Gardien n'est pas signée par itsj2D.")
                     : (py && !py.boolValue) ? T(@"Le script gardien.py a été modifié depuis l'installation. Réinstallez Gardien s'il ne s'agit pas de vous.")
                     : nil;
    if (!alerte) return;
    NSLog(@"Gardien : %@", alerte);
    __weak Barre *f = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [f notifier:T(@"Gardien : authenticité") texte:alerte];
    });
}

// MARK: Notifications (au nom de Gardien, avec son logo)

- (void)preparerNotifications {
    self.derniereNotification = NSDate.date.timeIntervalSince1970;     // pas de rattrapage des anciennes
    UNUserNotificationCenter *c = UNUserNotificationCenter.currentNotificationCenter;
    c.delegate = self;
    __weak Barre *f = self;
    [c requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                     completionHandler:^(BOOL accorde, NSError *e) {
        if (e) NSLog(@"Gardien : notifications indisponibles (%@), repli sur AppleScript", e.localizedDescription);
        dispatch_async(dispatch_get_main_queue(), ^{ f.notificationsImpossibles = (e != nil); });
    }];
}

/// Lit les notifications ajoutées par gardien.py depuis la dernière fois et les affiche.
- (void)afficherNotifications {
    NSString *chemin = [DOSSIER stringByAppendingPathComponent:@"notifications.jsonl"];
    NSDictionary *at = [NSFileManager.defaultManager attributesOfItemAtPath:chemin error:nil];
    if (!at || at.fileModificationDate.timeIntervalSince1970 <= self.derniereNotification - 1) return;
    NSString *contenu = [NSString stringWithContentsOfFile:chemin encoding:NSUTF8StringEncoding error:nil];
    for (NSString *l in [contenu componentsSeparatedByString:@"\n"]) {
        if (!l.length) continue;
        NSDictionary *n = D([NSJSONSerialization JSONObjectWithData:[l dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]);
        double t = N(n[@"t"], 0);
        if (t <= self.derniereNotification) continue;
        self.derniereNotification = t;
        [self notifier:S(n[@"titre"]) texte:S(n[@"texte"])];
    }
}

- (void)notifier:(NSString *)titre texte:(NSString *)texte {
    if (!titre.length && !texte.length) return;
    if (self.notificationsImpossibles) {             // l'ancienne méthode, au moins le message passe
        NSString *(^q)(NSString *) = ^NSString *(NSString *x) {
            return [[x stringByReplacingOccurrencesOfString:@"\\" withString:@""] stringByReplacingOccurrencesOfString:@"\"" withString:@"'"];
        };
        NSString *src = [NSString stringWithFormat:@"display notification \"%@\" with title \"%@\"", q(texte), q(titre)];
        [[[NSAppleScript alloc] initWithSource:src] executeAndReturnError:nil];
        return;
    }
    UNMutableNotificationContent *c = [UNMutableNotificationContent new];
    c.title = titre ?: @"Gardien";
    c.body = texte ?: @"";
    c.userInfo = @{@"page": @"jour"};
    UNNotificationRequest *r = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:c trigger:nil];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:r withCompletionHandler:^(NSError *e) {
        if (e) NSLog(@"Gardien : notification refusée (%@)", e.localizedDescription);
    }];
}

/// Aussi quand la fenêtre de Gardien est au premier plan.
- (void)userNotificationCenter:(UNUserNotificationCenter *)c willPresentNotification:(UNNotification *)n
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))fini {
    fini(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList);
}

/// Un clic sur la notification ouvre le Journal.
- (void)userNotificationCenter:(UNUserNotificationCenter *)c didReceiveNotificationResponse:(UNNotificationResponse *)r
         withCompletionHandler:(void (^)(void))fini {
    NSString *page = S(r.notification.request.content.userInfo[@"page"]);
    dispatch_async(dispatch_get_main_queue(), ^{ [self ouvrirGestionnaire:page.length ? page : @"jour"]; });
    fini();
}

/// Menu (invisible) qui donne Cmd+W, Cmd+C, Cmd+V… à la fenêtre de réglages. Ses titres ne s'affichent
/// jamais (l'app n'a pas de barre de menus) : ils ne sont pas traduits.
- (void)installerMenuPrincipal {
    NSMenu *principal = [NSMenu new];
    NSMenuItem *app = [NSMenuItem new];
    NSMenu *menuApp = [[NSMenu alloc] initWithTitle:@"Gardien"];
    [menuApp addItemWithTitle:@"Fermer la fenêtre" action:@selector(performClose:) keyEquivalent:@"w"];
    app.submenu = menuApp;
    [principal addItem:app];
    NSMenuItem *edition = [NSMenuItem new];
    NSMenu *menuEdition = [[NSMenu alloc] initWithTitle:@"Édition"];
    [menuEdition addItemWithTitle:@"Annuler" action:@selector(undo:) keyEquivalent:@"z"];
    [menuEdition addItemWithTitle:@"Couper" action:@selector(cut:) keyEquivalent:@"x"];
    [menuEdition addItemWithTitle:@"Copier" action:@selector(copy:) keyEquivalent:@"c"];
    [menuEdition addItemWithTitle:@"Coller" action:@selector(paste:) keyEquivalent:@"v"];
    [menuEdition addItemWithTitle:@"Tout sélectionner" action:@selector(selectAll:) keyEquivalent:@"a"];
    edition.submenu = menuEdition;
    [principal addItem:edition];
    NSApp.mainMenu = principal;
}

// --- température (lue ici, toutes les ~5 s, même si gardien.py est arrêté)
- (void)echantillonnerTemperature {
    double t = temperatureCPU();
    self.temperature = t;
    self.ventilateur = ventilateurMax();
    self.dateTemperature = NSDate.date;
    if (!isnan(t)) {
        [self.histTemp addObject:@(t)];
        if (self.histTemp.count > 40) [self.histTemp removeObjectAtIndex:0];
    }
}

// --- lecture de statut.json
- (BOOL)lire:(BOOL)force {
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:F_STATUT error:nil];
    NSDate *date = attrs.fileModificationDate;
    if (!date) return NO;
    if (!force && [date isEqualToDate:self.dateLue]) return NO;
    NSData *data = [NSData dataWithContentsOfFile:F_STATUT];
    if (!data) return NO;
    NSError *erreur = nil;
    NSDictionary *s = D([NSJSONSerialization JSONObjectWithData:data options:0 error:&erreur]);
    if (!s || !NumOuNil(s[@"t"])) {
        fprintf(stderr, "statut.json illisible : %s\n", erreur.localizedDescription.UTF8String ?: "format inattendu");
        return NO;
    }
    self.statut = s;
    self.dateLue = date;
    NSNumber *t = NumOuNil(D(s[@"barre"])[@"temperature"]);
    if (t) self.temperatureDansBarre = t.boolValue;
    return YES;
}

- (BOOL)calculerPerime {
    if (!self.statut) return YES;
    double delai = MAX(20.0, 4.0 * N(self.statut[@"intervalle"], 5));
    return NSDate.date.timeIntervalSince1970 - N(self.statut[@"t"], 0) > delai;
}

- (BOOL)enPause { return !self.perime && D(self.statut[@"pause"]) != nil; }

- (NSString *)cleQuestion:(NSDictionary *)q {
    return [NSString stringWithFormat:@"%@|%@", S(q[@"cle"]), NumOuNil(q[@"depuis"])];
}

- (NSArray<NSDictionary *> *)questionsVisibles {
    if (!self.statut || self.perime) return @[];
    NSMutableArray *res = [NSMutableArray array];
    for (id q in A(self.statut[@"questions"])) {
        if (D(q) && ![self.ignorees containsObject:[self cleQuestion:q]]) [res addObject:q];
    }
    return res;
}

- (void)tic {
    [self verifierLangue];
    BOOL change = [self lire:NO];
    if (-[self.dateTemperature timeIntervalSinceNow] >= 4.5) {
        long avant = isnan(self.temperature) ? -1 : lround(self.temperature);
        [self echantillonnerTemperature];
        long apres = isnan(self.temperature) ? -1 : lround(self.temperature);
        if (self.temperatureDansBarre && avant != apres) change = YES;
    }
    [self noterHistorique];
    [self afficherNotifications];
    BOOL p = [self calculerPerime];
    if (change || p != self.perime) {
        self.perime = p;
        [self actualiserIcone];
    }
    if (self.menuOuvert) [self rafraichirEntete];
}

/// config.json a changé de langue (Paramètres › Général, « gardien langue », installeur) : l'icône, le menu et la
/// fenêtre passent dans la nouvelle langue, sans relancer l'app. Attend qu'aucune alerte ni feuille ne soit ouverte.
- (void)verifierLangue {
    if (actualiserLangue()) self.langueAChanger = YES;
    if (!self.langueAChanger || NSApp.modalWindow || self.gestionnaire.fenetre.attachedSheet || self.menuOuvert) return;
    self.langueAChanger = NO;
    [self actualiserIcone];                      // bulle d'aide ; le menu est refait à chaque ouverture
    Gestionnaire *ancien = self.gestionnaire;
    if (!ancien) return;
    NSString *page = ancien.page ?: @"proc";
    NSRect cadre = ancien.fenetre.frame;
    BOOL visible = ancien.fenetre.isVisible;
    self.gestionnaire = nil;
    [ancien.fenetre close];                      // enregistre ce qui restait à enregistrer
    if (!visible) return;
    [self ouvrirGestionnaire:page];
    [self.gestionnaire.fenetre setFrame:cadre display:YES];
}

- (void)rafraichirEntete {
    self.entete.statut = self.statut;
    self.entete.perime = self.perime;
    self.entete.histTemp = [self.histTemp copy];
    self.entete.temperature = self.temperature;
    self.entete.ventilateur = self.ventilateur;
    self.entete.needsDisplay = YES;
}

- (void)actualiserIcone {
    self.perime = [self calculerPerime];
    BOOL enPause = [self enPause];
    double tempBarre = self.temperatureDansBarre ? self.temperature : NAN;
    self.item.button.image = imageBarre(self.statut, self.perime, [self questionsVisibles].count > 0, enPause, tempBarre);
    NSMutableString *t;
    if (self.statut && !self.perime) {
        NSDictionary *cpu = D(self.statut[@"cpu"]), *ram = D(self.statut[@"ram"]), *disque = D(self.statut[@"disque"]);
        t = [NSMutableString stringWithFormat:T(@"Gardien · processeur %@ · mémoire %@"),
                                              pourcent(N(cpu[@"total"], 0)), pourcent(N(ram[@"pct"], 0))];
        NSNumber *libre = NumOuNil(disque[@"libre_go"]);
        if (libre) [t appendFormat:T(@" · %@ Go libres"), decimales(libre.doubleValue, 1)];
        if (enPause) [t appendString:T(@" · en pause")];
    } else {
        t = [NSMutableString stringWithString:T(@"Gardien ne répond pas")];
    }
    if (!isnan(self.temperature)) [t appendFormat:@" · %ld °C", lround(self.temperature)];
    self.item.button.toolTip = t;
}

// --- menu
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [self lire:YES];
    self.perime = [self calculerPerime];
    [self construireMenu];
}
- (void)menuWillOpen:(NSMenu *)menu { self.menuOuvert = YES; }
- (void)menuDidClose:(NSMenu *)menu { self.menuOuvert = NO; }

- (NSMenuItem *)entree:(NSString *)titre action:(SEL)action cible:(id)cible {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:titre action:action keyEquivalent:@""];
    i.target = self;
    i.representedObject = cible;
    return i;
}

- (NSMenuItem *)info:(NSString *)texte heure:(NSString *)h {
    return [self info:texte heure:h image:nil];
}

- (NSMenuItem *)info:(NSString *)texte heure:(NSString *)h image:(NSImage *)image {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:texte action:nil keyEquivalent:@""];
    i.image = image;
    NSMutableAttributedString *s = [NSMutableAttributedString new];
    if (h) {
        [s appendAttributedString:[[NSAttributedString alloc]
            initWithString:[h stringByAppendingString:@"  "]
                attributes:@{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular],
                             NSForegroundColorAttributeName: NSColor.tertiaryLabelColor}]];
    }
    [s appendAttributedString:[[NSAttributedString alloc]
        initWithString:texte
            attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12],
                         NSForegroundColorAttributeName: NSColor.secondaryLabelColor}]];
    i.attributedTitle = s;
    i.enabled = NO;
    return i;
}

- (NSMenu *)sousMenuPour:(Cible *)c protege:(BOOL)protege laisser:(BOOL)laisser {
    NSMenu *m = [NSMenu new];
    m.autoenablesItems = NO;
    [m addItem:[self entree:[NSString stringWithFormat:T(@"Fermer %@"), joliNom(c.nom)] action:@selector(fermer:) cible:c]];
    if (protege) {
        [m addItem:[self info:T(@"Protégé : Gardien n'y touche pas") heure:nil]];
    } else {
        [m addItem:[self entree:T(@"Toujours fermer (marquer inutile)") action:@selector(toujoursFermer:) cible:c]];
        [m addItem:[self entree:T(@"Ne jamais y toucher (protéger)") action:@selector(proteger:) cible:c]];
    }
    if (laisser) {
        [m addItem:NSMenuItem.separatorItem];
        [m addItem:[self entree:T(@"Laisser ouverte") action:@selector(laisserOuverte:) cible:c]];
    }
    return m;
}

- (NSAttributedString *)ligneApp:(NSDictionary *)a {
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentRight location:262 options:@{}],
                    [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentRight location:328 options:@{}]];
    NSFont *police = [NSFont menuFontOfSize:0];
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc]
        initWithString:tronquer(joliNom(S(a[@"nom"])), 26)
            attributes:@{NSFontAttributeName: police, NSParagraphStyleAttributeName: ps}];
    NSString *categorie = S(a[@"categorie"]), *etat = S(a[@"etat"]), *etiquetteApp = nil;
    if ([categorie isEqualToString:@"protege"]) etiquetteApp = T(@"protégé");
    else if ([etat isEqualToString:@"plafonne"]) etiquetteApp = T(@"plafonné");
    else if ([etat isEqualToString:@"ralenti"]) etiquetteApp = T(@"ralenti");
    else if ([categorie isEqualToString:@"inutile"]) etiquetteApp = T(@"inutile");
    if (etiquetteApp) {
        [s appendAttributedString:[[NSAttributedString alloc]
            initWithString:[@"  " stringByAppendingString:etiquetteApp]
                attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:10.5], NSParagraphStyleAttributeName: ps}]];
    }
    [s appendAttributedString:[[NSAttributedString alloc]
        initWithString:[NSString stringWithFormat:@"\t%@\t%@", pourcent(N(a[@"cpu"], 0)), taille(N(a[@"ram_mo"], 0))]
            attributes:@{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:police.pointSize
                                                                                weight:NSFontWeightRegular],
                         NSParagraphStyleAttributeName: ps}]];
    return s;
}

- (void)construireMenu {
    NSMenu *menu = self.menu;
    [menu removeAllItems];
    [self rafraichirEntete];
    NSMenuItem *tete = [NSMenuItem new];
    tete.view = self.entete;
    [menu addItem:tete];

    NSDictionary *s = self.statut;
    if (!s || self.perime) {
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[self info:T(@"Gardien ne répond pas (il est peut-être arrêté).") heure:nil]];
        [menu addItem:[self entree:T(@"Relancer Gardien") action:@selector(relancer:) cible:nil]];
        [self ajouterBas:NO];
        return;
    }

    NSDictionary *pause = D(s[@"pause"]);
    if (pause) {
        NSNumber *jusqua = NumOuNil(pause[@"jusqua"]);
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[self info:jusqua ? [NSString stringWithFormat:T(@"En pause jusqu'à %@ : Gardien n'agit plus"),
                                                                     heure(jusqua.doubleValue)]
                                        : T(@"En pause : Gardien n'agit plus")
                           heure:nil image:symbole(@"pause.circle.fill", NSColor.systemIndigoColor, 14, NSFontWeightRegular)]];
        [menu addItem:[self entree:T(@"Reprendre la surveillance") action:@selector(reprendre:) cible:nil]];
    }

    NSArray *questions = [self questionsVisibles];
    if (questions.count) {
        [menu addItem:NSMenuItem.separatorItem];
        NSFont *gras = [NSFont boldSystemFontOfSize:[NSFont menuFontOfSize:0].pointSize];
        for (NSDictionary *q in questions) {
            NSString *titre = S(q[@"titre"]);
            NSMenuItem *i = [self entree:titre action:nil cible:nil];
            i.image = symbole(@"exclamationmark.triangle.fill", NSColor.systemOrangeColor, 14, NSFontWeightRegular);
            i.attributedTitle = [[NSAttributedString alloc] initWithString:titre attributes:@{NSFontAttributeName: gras}];
            i.submenu = [self sousMenuPour:cibleDepuis(q, [self cleQuestion:q]) protege:NO laisser:YES];
            [menu addItem:i];
        }
    }

    NSArray *apps = A(s[@"apps"]);
    if (apps.count) {
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[NSMenuItem sectionHeaderWithTitle:T(@"Plus gros consommateurs")]];
        for (id a in apps) {
            if (!D(a)) continue;
            NSMenuItem *i = [self entree:S(a[@"nom"]) action:nil cible:nil];
            i.attributedTitle = [self ligneApp:a];
            i.submenu = [self sousMenuPour:cibleDepuis(a, nil)
                                   protege:[S(a[@"categorie"]) isEqualToString:@"protege"]
                                   laisser:NO];
            [menu addItem:i];
        }
    }

    NSArray *recentes = A(s[@"recentes"]);
    if (recentes.count) {
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItem:[NSMenuItem sectionHeaderWithTitle:T(@"Dernières actions de Gardien")]];
        NSUInteger debut = recentes.count > 4 ? recentes.count - 4 : 0;
        for (NSUInteger k = debut; k < recentes.count; k++) {
            NSDictionary *ev = evenementJournal(S(recentes[k]));      // « HH:MM:SS  ▼ message »
            NSString *texte = [ev[@"sous"] length] ? [NSString stringWithFormat:T(@"%@ : %@"), ev[@"titre"], ev[@"sous"]] : ev[@"titre"];
            [menu addItem:[self info:tronquer(texte, 58) heure:[ev[@"heure"] length] ? ev[@"heure"] : nil
                               image:symbole(ev[@"symbole"], ev[@"couleur"], 12, NSFontWeightSemibold)]];
        }
    }
    [self ajouterBas:pause != nil];
}

- (void)ajouterBas:(BOOL)enPause {
    NSMenu *menu = self.menu;
    [menu addItem:NSMenuItem.separatorItem];
    if (!enPause && !self.perime) {
        NSMenuItem *p = [self entree:T(@"Mettre Gardien en pause") action:nil cible:nil];
        NSMenu *m = [NSMenu new];
        m.autoenablesItems = NO;
        [m addItem:[self entree:T(@"15 minutes") action:@selector(pause:) cible:@"15"]];
        [m addItem:[self entree:T(@"1 heure") action:@selector(pause:) cible:@"60"]];
        [m addItem:[self entree:T(@"Jusqu'à ce que je reprenne") action:@selector(pause:) cible:nil]];
        p.submenu = m;
        [menu addItem:p];
    }
    NSDictionary *vent = D(self.statut[@"ventilateurs"]);
    if (vent && !self.perime && nombreVentilateurs() > 0) [menu addItem:[self menuVentilateurs:vent]];   // Mac sans ventilateur : rien
    NSMenuItem *g = [self entree:T(@"Gestionnaire Gardien…") action:@selector(ouvrirProcessus:) cible:nil];
    g.image = symbole(@"rectangle.stack", nil, 13, NSFontWeightRegular);
    [menu addItem:g];
    [menu addItem:[self entree:T(@"Journal complet…") action:@selector(ouvrirJournal:) cible:nil]];
    NSMenuItem *r = [self entree:T(@"Réglages…") action:@selector(ouvrirReglages:) cible:nil];
    r.keyEquivalent = @",";
    [menu addItem:r];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:[self entree:T(@"À propos de Gardien") action:@selector(aPropos:) cible:nil]];
    NSMenuItem *q = [self entree:T(@"Quitter") action:@selector(quitter:) cible:nil];
    q.keyEquivalent = @"q";
    [menu addItem:q];
}

- (NSMenuItem *)menuVentilateurs:(NSDictionary *)vent {
    NSMenuItem *vi = [self entree:T(@"Ventilateurs") action:nil cible:nil];
    NSMenu *vm = [NSMenu new];
    vm.autoenablesItems = NO;
    if (![vent[@"installe"] boolValue]) {
        [vm addItem:[self entree:T(@"Installer le réglage des ventilateurs…") action:@selector(ouvrirReglagesVentilos:) cible:nil]];
        vi.submenu = vm;
        return vi;
    }
    double mini, maxi, modere, fort;
    limitesVentilateurs(&mini, &maxi);
    paliersVentilateurs(&modere, &fort);
    BOOL manuel = [S(vent[@"mode"]) isEqualToString:@"manuel"];
    double tr = N(vent[@"tr_min"], 0);
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.tabStops = @[[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentRight location:200 options:@{}]];
    NSArray *choix = @[@[T(@"Automatique"), T(@"macOS décide"), @"auto"],
                       @[T(@"Modéré"), [NSString stringWithFormat:T(@"%@ tr/min"), milliers(modere)], [NSString stringWithFormat:@"%ld", lround(modere)]],
                       @[T(@"Fort"), [NSString stringWithFormat:T(@"%@ tr/min"), milliers(fort)], [NSString stringWithFormat:@"%ld", lround(fort)]],
                       @[T(@"Maximum"), [NSString stringWithFormat:T(@"%@ tr/min"), milliers(maxi)],
                         [NSString stringWithFormat:@"%ld", lround(maxi)]]];
    for (NSUInteger k = 0; k < choix.count; k++) {
        NSArray *c = choix[k];
        NSMenuItem *i = [self entree:c[0] action:@selector(choisirVentilos:) cible:c[2]];
        NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:c[0]
            attributes:@{NSFontAttributeName: [NSFont menuFontOfSize:0], NSParagraphStyleAttributeName: ps}];
        [t appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\t" stringByAppendingString:c[1]]
            attributes:@{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular],
                         NSParagraphStyleAttributeName: ps}]];
        i.attributedTitle = t;
        BOOL actif = k == 0 ? !manuel : (manuel && fabs(tr - [c[2] doubleValue]) < 1);
        i.state = actif ? NSControlStateValueOn : NSControlStateValueOff;
        [vm addItem:i];
        if (k == 0) [vm addItem:NSMenuItem.separatorItem];
    }
    [vm addItem:NSMenuItem.separatorItem];
    [vm addItem:[self entree:T(@"Réglage précis…") action:@selector(ouvrirReglagesVentilos:) cible:nil]];
    vi.submenu = vm;
    return vi;
}

// --- actions
- (void)choisirVentilos:(NSMenuItem *)sender {
    [self lancerGardien:@[@"ventilateurs", sender.representedObject] ensuite:nil];
}

- (void)ouvrirReglagesVentilos:(id)sender { [self ouvrirGestionnaire:@"r-fan"]; }
- (void)ouvrirProcessus:(id)sender { [self ouvrirGestionnaire:@"proc"]; }

- (void)fermerCible:(Cible *)c {
    NSRunningApplication *app = c.guiPid
        ? [NSRunningApplication runningApplicationWithProcessIdentifier:c.guiPid.intValue] : nil;
    if (app) {
        [app terminate];                 // comme Cmd+Q : l'app peut proposer d'enregistrer
    } else {
        pid_t moi = getpid();
        for (NSNumber *p in c.pids) {
            if (![p isKindOfClass:NSNumber.class]) continue;
            pid_t pid = p.intValue;
            if (pid > 1 && pid != moi) kill(pid, SIGTERM);
        }
    }
}

- (void)oublierQuestion:(Cible *)c {
    if (c.cleQuestion) [self.ignorees addObject:c.cleQuestion];
    [self actualiserIcone];
}

- (void)fermer:(NSMenuItem *)sender {
    Cible *c = sender.representedObject;
    [self fermerCible:c];
    [self oublierQuestion:c];
}

- (void)toujoursFermer:(NSMenuItem *)sender {
    Cible *c = sender.representedObject;
    [self oublierQuestion:c];
    __weak Barre *faible = self;
    [self lancerGardien:@[@"inutile", c.nom] ensuite:^{ [faible fermerCible:c]; }];
}

- (void)proteger:(NSMenuItem *)sender {
    Cible *c = sender.representedObject;
    [self oublierQuestion:c];
    [self lancerGardien:@[@"proteger", c.nom] ensuite:nil];
}

- (void)laisserOuverte:(NSMenuItem *)sender { [self oublierQuestion:sender.representedObject]; }

- (void)pause:(NSMenuItem *)sender {
    NSString *minutes = sender.representedObject;
    [self lancerGardien:minutes ? @[@"pause", minutes] : @[@"pause"] ensuite:nil];
}

- (void)reprendre:(NSMenuItem *)sender { [self lancerGardien:@[@"reprendre"] ensuite:nil]; }
- (void)relancer:(NSMenuItem *)sender { [self lancerGardien:@[@"service", @"activer"] ensuite:nil]; }
- (void)ouvrirJournal:(NSMenuItem *)sender { [self ouvrirGestionnaire:@"jour"]; }
- (void)quitter:(NSMenuItem *)sender { [NSApp terminate:nil]; }

- (void)ouvrirReglages:(id)sender { [self ouvrirGestionnaire:@"r-cpu"]; }

- (void)ouvrirGestionnaire:(NSString *)page {
    if (!self.gestionnaire) {
        NSDictionary *d = lireReglages();
        if (!d) {
            NSAlert *a = [NSAlert new];
            a.messageText = T(@"Impossible de lire les réglages de Gardien");
            a.informativeText = [NSString stringWithFormat:T(@"Le fichier %@ est peut-être abîmé."), F_CONFIG];
            [a addButtonWithTitle:T(@"Ouvrir le fichier")];
            [a addButtonWithTitle:T(@"Annuler")];
            [NSApp activateIgnoringOtherApps:YES];
            if ([a runModal] == NSAlertFirstButtonReturn) ouvrirAvec(@"TextEdit", F_CONFIG);
            return;
        }
        self.gestionnaire = [[Gestionnaire alloc] initAvecBarre:self reglages:d];
    }
    [self.gestionnaire montrerPage:page];
}

/// La fenêtre `g` s'est fermée (sans effet si un autre Gestionnaire l'a déjà remplacée, ex. changement de langue).
- (void)fermerGestionnaire:(Gestionnaire *)g {
    if (self.gestionnaire == g) self.gestionnaire = nil;
}

/// Ouvrir l'app depuis le Finder ou le Dock (déjà lancée) : on montre le Gestionnaire.
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visibles {
    if (!visibles) [self ouvrirGestionnaire:@"proc"];
    return YES;
}

// --- historique de 24 h (une mesure par minute), pour le Gestionnaire
- (void)chargerHistorique {
    NSData *d = [NSData dataWithContentsOfFile:F_HISTORIQUE];
    NSArray *a = d ? A([NSJSONSerialization JSONObjectWithData:d options:0 error:nil]) : @[];
    double limite = NSDate.date.timeIntervalSince1970 - 86400;
    self.historique = [NSMutableArray array];
    for (id h in a) if (D(h) && N(h[@"t"], 0) >= limite) [self.historique addObject:h];
}

- (void)sauverHistorique {
    NSData *d = [NSJSONSerialization dataWithJSONObject:self.historique ?: @[] options:0 error:nil];
    [d writeToFile:F_HISTORIQUE atomically:YES];
}

- (void)noterHistorique {
    double t = NSDate.date.timeIntervalSince1970;
    if (self.historique.count && t - N(self.historique.lastObject[@"t"], 0) < 59) return;
    NSMutableDictionary *h = [NSMutableDictionary dictionaryWithObject:@(round(t)) forKey:@"t"];
    if (self.statut && !self.perime) {
        h[@"cpu"] = @(round(N(D(self.statut[@"cpu"])[@"total"], 0) * 10) / 10);
        h[@"ram"] = @(round(N(D(self.statut[@"ram"])[@"pct"], 0) * 10) / 10);
    }
    if (!isnan(self.temperature)) h[@"temp"] = @(round(self.temperature * 10) / 10);
    if (!isnan(self.ventilateur)) h[@"ventilo"] = @(round(self.ventilateur));
    [self.historique addObject:h];
    while (self.historique.count && t - N(self.historique.firstObject[@"t"], 0) > 86400) [self.historique removeObjectAtIndex:0];
    if (self.historique.count % 5 == 0) [self sauverHistorique];
}

- (void)applicationWillTerminate:(NSNotification *)n { [self sauverHistorique]; }

- (void)lancerGardien:(NSArray<NSString *> *)arguments ensuite:(void (^)(void))ensuite {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
    t.arguments = [@[F_SCRIPT] arrayByAddingObjectsFromArray:arguments];
    t.environment = environnementGardien();
    NSPipe *sortie = [NSPipe pipe];
    t.standardOutput = sortie;
    t.standardError = sortie;
    __weak Barre *faible = self;
    t.terminationHandler = ^(NSTask *tache) {
        NSData *data = [sortie.fileHandleForReading readDataToEndOfFile];
        NSString *texte = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        int code = tache.terminationStatus;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (code == 0) {
                if (ensuite) ensuite();
            } else {
                NSAlert *a = [NSAlert new];
                a.messageText = T(@"Gardien n'a pas pu le faire");
                a.informativeText = [texte stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                [NSApp activateIgnoringOtherApps:YES];
                [a runModal];
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [faible tic]; });
        });
    };
    NSError *erreur = nil;
    if (![t launchAndReturnError:&erreur]) {
        fprintf(stderr, "impossible de lancer gardien.py : %s\n", erreur.localizedDescription.UTF8String);
    }
}

@end

// MARK: - Aperçu (vérifier le rendu sans regarder l'écran)

static void ecrirePNG(NSView *v, NSString *chemin) {
    v.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [v layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:chemin atomically:YES];
}

static NSView *surFond(NSView *v, CGFloat gris, CGFloat marge) {
    NSView *fond = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, v.frame.size.width + 2 * marge,
                                                            v.frame.size.height + 2 * marge)];
    fond.wantsLayer = YES;
    fond.layer.backgroundColor = [NSColor colorWithWhite:gris alpha:1].CGColor;
    v.frameOrigin = NSMakePoint(marge, marge);
    [fond addSubview:v];
    return fond;
}

/// GardienBarre --apercu DOSSIER : icône (4 variantes), en-tête du menu et les 4 pages de réglages, en PNG.
static int apercu(NSString *sortie) {
    NSDictionary *s = D([NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:F_STATUT] ?: [NSData data]
                                                        options:0 error:nil]);
    double t = temperatureCPU();
    NSArray *cas = @[@[@"icone-normale.png", @NO, @NO, @NO], @[@"icone-alerte.png", @YES, @NO, @NO],
                     @[@"icone-pause.png", @NO, @YES, @NO], @[@"icone-temperature.png", @NO, @NO, @YES]];
    for (NSArray *c in cas) {
        NSImage *img = imageBarre(s, NO, [c[1] boolValue], [c[2] boolValue], [c[3] boolValue] ? t : NAN);
        NSImageView *iv = [NSImageView imageViewWithImage:img];
        iv.frame = NSMakeRect(0, 0, img.size.width, 22);
        ecrirePNG(surFond(iv, 0.14, 4), [sortie stringByAppendingPathComponent:c[0]]);
    }
    VueEntete *e = [[VueEntete alloc] initWithFrame:NSMakeRect(0, 0, 370, 112)];
    e.statut = s;
    e.temperature = t;
    e.ventilateur = ventilateurMax();
    NSMutableArray *h = [NSMutableArray array];
    for (int i = 0; i < 40; i++) [h addObject:@(t - 8 + (i % 7) * 2)];
    e.histTemp = h;
    ecrirePNG(surFond(e, 0.17, 0), [sortie stringByAppendingPathComponent:@"entete.png"]);

    Barre *b = [Barre new];                       // vraies données, sans icône ni minuterie
    b.histTemp = [NSMutableArray array];
    [b echantillonnerTemperature];
    [b lire:YES];
    b.perime = [b calculerPerime];
    [b chargerHistorique];
    [Gestionnaire apercuDans:sortie barre:b];
    return 0;
}

/// GardienBarre --diagnostic FICHIER : ce que ce Mac donne à lire (sondes, ventilateurs), pour adapter Gardien.
/// Rapport technique destiné au développeur : il reste en français, quelle que soit la langue de l'app.
static int diagnostic(NSString *chemin) {
    NSMutableString *r = [NSMutableString string];
    char modele[128] = "?";
    size_t t = sizeof modele;
    sysctlbyname("hw.model", modele, &t, NULL, 0);
    NSArray *etats = @[@"normal", @"un peu chaud", @"chaud (bridé)", @"critique"];
    NSInteger etat = NSProcessInfo.processInfo.thermalState;
    [r appendFormat:@"Gardien : diagnostic du %@\n\n", NSDate.date];
    [r appendFormat:@"Modèle : %s\nProcesseur : %@\nmacOS : %@\nÉtat thermique selon macOS : %@\n",
                    modele, puceApple() ? @"puce Apple (arm64)" : @"Intel (x86_64)",
                    NSProcessInfo.processInfo.operatingSystemVersionString,
                    etat >= 0 && etat < (NSInteger)etats.count ? etats[etat] : @"?"];
    [r appendFormat:@"Puce SMC accessible : %@\n\n", smcDisponible() ? @"oui" : @"non"];
    double temp = temperatureCPU();
    [r appendFormat:@"Température du processeur retenue : %@\nSondes utilisées : %@\n\n",
                    isnan(temp) ? @"indisponible" : [NSString stringWithFormat:@"%.1f °C", temp],
                    [sondesProcesseur() componentsJoinedByString:@", "]];
    int n = nombreVentilateurs();
    [r appendFormat:@"Ventilateurs : %d\n", n];
    for (int i = 0; i < n; i++) {
        double md = NAN, tg = NAN;
        char k[5];
        snprintf(k, sizeof k, "F%dMd", i); smcLire(k, &md);
        snprintf(k, sizeof k, "F%dTg", i); smcLire(k, &tg);
        [r appendFormat:@"  %d : actuel %.0f, minimum %.0f, maximum %.0f, mode %.0f, cible %.0f tr/min\n", i + 1,
                        ventilateur(i, "Ac"), ventilateur(i, "Mn"), ventilateur(i, "Mx"), md, tg];
    }
    UInt32 total = smcNombreCles();
    [r appendFormat:@"\nToutes les sondes de température (clés T…) et de ventilateurs (F…), sur %u clés :\n", total];
    for (UInt32 i = 0; i < MIN(total, 6000u); i++) {
        char k[5];
        double v;
        if (!smcCleIndex(i, k) || (k[0] != 'T' && k[0] != 'F')) continue;
        if (smcLire(k, &v)) [r appendFormat:@"  %s = %.2f\n", k, v];
    }
    NSDictionary *sig = signatureApp();
    NSNumber *py = gardienPyConforme(DOSSIER);
    [r appendFormat:@"\nGardien %@ · %@\nSignature : %@ (certificat %@)\ngardien.py : %@\n",
                    NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"], copyrightGardien(), texteSignature(sig),
                    [sig[@"certificat"] length] ? sig[@"certificat"] : @"aucun",
                    !py ? @"empreinte inconnue" : py.boolValue ? @"conforme" : @"modifié"];
    // journal du programme d'aide des ventilateurs (méthode utilisée sur puce Apple, erreurs de la puce SMC)
    NSString *jv = [NSString stringWithContentsOfFile:@"/Library/Logs/GardienVentilateurs.log" encoding:NSUTF8StringEncoding error:nil];
    if (jv.length) {
        NSArray *lignes = [jv componentsSeparatedByString:@"\n"];
        NSUInteger d = lignes.count > 40 ? lignes.count - 40 : 0;
        [r appendFormat:@"\nRéglage des ventilateurs (dernières lignes du journal) :\n%@\n",
                        [[lignes subarrayWithRange:NSMakeRange(d, lignes.count - d)] componentsJoinedByString:@"\n"]];
    } else {
        [r appendString:@"\nRéglage des ventilateurs : non installé\n"];
    }
    NSError *e = nil;
    if (![r writeToFile:chemin atomically:YES encoding:NSUTF8StringEncoding error:&e]) {
        fprintf(stderr, "impossible d'écrire %s : %s\n", chemin.UTF8String, e.localizedDescription.UTF8String);
        return 1;
    }
    printf("Diagnostic écrit dans %s\n", chemin.UTF8String);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        if (argc == 3 && strcmp(argv[1], "--apercu") == 0) return apercu(@(argv[2]));
        if (argc == 3 && strcmp(argv[1], "--diagnostic") == 0) return diagnostic(@(argv[2]));
        if (argc == 2 && strcmp(argv[1], "--essai-recherche") == 0) {
            Barre *b = [Barre new];
            b.histTemp = [NSMutableArray array];
            [b lire:YES];
            [b chargerHistorique];
            return [Gestionnaire essaiRecherche:b];
        }
        Barre *delegue = [Barre new];
        app.delegate = delegue;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
    return 0;
}
