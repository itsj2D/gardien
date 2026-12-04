// © 2026 itsj2D. Tous droits réservés.
// Gestionnaire.m : la fenêtre « Gestionnaire Gardien », avec la signature de l'iPhone :
// barre latérale façon Réglages de l'iPad, grands titres, listes en cartes arrondies, actions par
// glissement (deux doigts vers la gauche), interrupteurs verts, symboles SF (jamais d'emoji).
//
// Sources des données :
//   - Processus : `ps` (toutes les 5 s, fenêtre ouverte) ; disque par processus : proc_pid_rusage ;
//   - Performances : statut.json (gardien.py), historique de 24 h tenu par l'icône, puce SMC ;
//   - Ports : `lsof` (toutes les 5 s) ;
//   - Journal : journal.log ;
//   - Paramètres : « gardien reglages lire / ecrire ».

#import "Gestionnaire.h"
#import "Barre.h"
#import "Securite.h"
#import "Outils.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <fnmatch.h>
#include <libproc.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <sys/sysctl.h>

// MARK: - Couleurs de l'iPhone (sombre et clair)

static NSColor *rvb(uint32_t c, CGFloat a) {
    return [NSColor colorWithSRGBRed:((c >> 16) & 0xff) / 255.0 green:((c >> 8) & 0xff) / 255.0 blue:(c & 0xff) / 255.0 alpha:a];
}

static NSColor *dyn(uint32_t sombre, uint32_t clair, CGFloat alpha) {
    return [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *a) {
        BOOL noir = [[a bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
                     isEqualToString:NSAppearanceNameDarkAqua];
        return rvb(noir ? sombre : clair, alpha);
    }];
}

#define C_PAGE dyn(0x000000, 0xF2F2F7, 1)
#define C_CARTE dyn(0x1C1C1E, 0xFFFFFF, 1)
#define C_CARTE_APPUI dyn(0x2C2C2E, 0xE5E5EA, 1)
#define C_LATERAL dyn(0x1C1C1E, 0xF2F2F7, 1)
#define C_SEPARATEUR dyn(0x38383A, 0xC6C6C8, 1)
#define C_TEXTE2 dyn(0x98989F, 0x6C6C70, 1)
#define C_REMPLI dyn(0x767680, 0x767680, 0.24)
#define C_PISTE dyn(0x767680, 0x767680, 0.30)

static const CGFloat MARGE = 24;      // marge des cartes dans la page

// MARK: - Petites briques

static NSTextField *texte(NSString *s, CGFloat taille, NSFontWeight poids, NSColor *c) {
    NSTextField *t = [NSTextField labelWithString:s ?: @""];
    t.font = [NSFont systemFontOfSize:taille weight:poids];
    t.textColor = c ?: NSColor.labelColor;
    t.lineBreakMode = NSLineBreakByTruncatingTail;
    return t;
}

static NSFont *arrondie(CGFloat taille, NSFontWeight poids) {
    NSFont *f = [NSFont systemFontOfSize:taille weight:poids];
    NSFontDescriptor *d = [f.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
    return [NSFont fontWithDescriptor:d size:taille] ?: f;
}

/// Carré arrondi (Réglages) ou rond coloré, avec un symbole SF blanc au centre.
@interface Tuile : NSView
@property(nonatomic, strong) NSColor *fond;
@property(nonatomic, strong) NSImage *image;
@property(nonatomic) BOOL rond;
@end

@implementation Tuile
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)r {
    NSRect b = self.bounds;
    NSBezierPath *p = self.rond ? [NSBezierPath bezierPathWithOvalInRect:b]
                                : [NSBezierPath bezierPathWithRoundedRect:b xRadius:b.size.width * 0.23 yRadius:b.size.width * 0.23];
    [self.fond setFill];
    [p fill];
    if (self.image) {
        NSSize s = self.image.size;
        [self.image drawInRect:NSMakeRect((b.size.width - s.width) / 2, (b.size.height - s.height) / 2, s.width, s.height)
                      fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    }
}
@end

static Tuile *tuile(NSString *sym, NSColor *fond, BOOL rond, CGFloat cote) {
    Tuile *t = [[Tuile alloc] initWithFrame:NSMakeRect(0, 0, cote, cote)];
    t.fond = fond;
    t.rond = rond;
    t.image = symbole(sym, NSColor.whiteColor, cote * 0.5, NSFontWeightSemibold);
    return t;
}

/// Boutons − + en capsule (comme le Stepper de l'iPhone).
@interface PasAPas : NSView
@property(nonatomic, copy) void (^change)(int sens);
@end

@implementation PasAPas
- (instancetype)initAvec:(void (^)(int))change {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 94, 30)])) return nil;
    _change = change;
    NSButton *moins = [NSButton buttonWithImage:symbole(@"minus", NSColor.labelColor, 13, NSFontWeightSemibold) target:self action:@selector(moins:)];
    NSButton *plus = [NSButton buttonWithImage:symbole(@"plus", NSColor.labelColor, 13, NSFontWeightSemibold) target:self action:@selector(plus:)];
    for (NSButton *b in @[moins, plus]) { b.bordered = NO; b.imagePosition = NSImageOnly; }
    moins.frame = NSMakeRect(0, 0, 47, 30);
    plus.frame = NSMakeRect(47, 0, 47, 30);
    [self addSubview:moins];
    [self addSubview:plus];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)r {
    [C_REMPLI setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:8 yRadius:8] fill];
    [C_SEPARATEUR setFill];
    NSRectFill(NSMakeRect(47, 7, 1, 16));
}
- (void)moins:(id)s { if (self.change) self.change(-1); }
- (void)plus:(id)s { if (self.change) self.change(+1); }
@end

/// Interrupteur vert de l'iPhone.
@interface Interrupteur : NSControl
@property(nonatomic) BOOL actif;
@property(nonatomic, copy) void (^change)(BOOL actif);
@end

@implementation Interrupteur
- (instancetype)initActif:(BOOL)actif change:(void (^)(BOOL))change {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 46, 28)])) return nil;
    _actif = actif;
    _change = change;
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)r {
    NSRect b = self.bounds;
    [(self.actif ? NSColor.systemGreenColor : dyn(0x787880, 0x787880, 0.32)) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:14 yRadius:14] fill];
    NSRect bouton = NSMakeRect(self.actif ? b.size.width - 26 : 2, 2, 24, 24);
    NSShadow *o = [NSShadow new];
    o.shadowColor = [NSColor colorWithWhite:0 alpha:0.3];
    o.shadowOffset = NSMakeSize(0, -1);
    o.shadowBlurRadius = 3;
    [NSGraphicsContext saveGraphicsState];
    [o set];
    [NSColor.whiteColor setFill];
    [[NSBezierPath bezierPathWithOvalInRect:bouton] fill];
    [NSGraphicsContext restoreGraphicsState];
}
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)mouseDown:(NSEvent *)e {
    self.actif = !self.actif;
    self.needsDisplay = YES;
    if (self.change) self.change(self.actif);
}
@end

/// Rangée de pastilles de filtre (Tout, Ralentis, …) comme dans Photos ou Musique.
@interface Pastilles : NSControl
@property(nonatomic) BOOL egales;            // pastilles de même largeur sur toute la vue
@property(nonatomic, strong) NSColor *teinte; // couleur de la pastille choisie (sinon blanc/noir)
@property(nonatomic, copy) NSArray<NSString *> *titres;
@property(nonatomic) NSInteger choisie;
@property(nonatomic, copy) void (^change)(NSInteger);
@end

@implementation Pastilles
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (NSArray<NSValue *> *)cadres {
    NSMutableArray *res = [NSMutableArray array];
    if (self.egales && self.titres.count) {
        CGFloat w = (self.bounds.size.width - 6 * (self.titres.count - 1)) / self.titres.count;
        for (NSUInteger i = 0; i < self.titres.count; i++)
            [res addObject:[NSValue valueWithRect:NSMakeRect(i * (w + 6), 0, w, self.bounds.size.height)]];
        return res;
    }
    CGFloat x = 0;
    NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium]};
    for (NSString *t in self.titres) {
        CGFloat w = [t sizeWithAttributes:a].width + 26;
        [res addObject:[NSValue valueWithRect:NSMakeRect(x, 2, w, 28)]];
        x += w + 8;
    }
    return res;
}
- (void)drawRect:(NSRect)r {
    NSArray *cadres = [self cadres];
    for (NSUInteger i = 0; i < self.titres.count; i++) {
        NSRect c = [cadres[i] rectValue];
        BOOL on = (NSInteger)i == self.choisie;
        [(on ? (self.teinte ?: NSColor.labelColor) : C_REMPLI) setFill];
        CGFloat ray = MIN(14, c.size.height / 2);
        [[NSBezierPath bezierPathWithRoundedRect:c xRadius:ray yRadius:ray] fill];
        NSFont *police = [NSFont systemFontOfSize:self.egales ? 12 : 13 weight:self.egales ? NSFontWeightSemibold : NSFontWeightMedium];
        NSDictionary *a = @{NSFontAttributeName: police,
                            NSForegroundColorAttributeName: on ? (self.teinte ? NSColor.whiteColor : C_PAGE) : NSColor.labelColor};
        NSSize s = [self.titres[i] sizeWithAttributes:a];
        [self.titres[i] drawAtPoint:NSMakePoint(c.origin.x + (c.size.width - s.width) / 2, c.origin.y + (c.size.height - s.height) / 2)
                     withAttributes:a];
    }
}
- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSArray *cadres = [self cadres];
    for (NSUInteger i = 0; i < cadres.count; i++) {
        if (NSPointInRect(p, [cadres[i] rectValue])) {
            self.choisie = (NSInteger)i;
            self.needsDisplay = YES;
            if (self.change) self.change(self.choisie);
            return;
        }
    }
}
@end

/// Une vue dessinée par un bloc (cartes de widgets, graphiques) ; `disposition` place ses sous-vues.
@interface Dessin : NSView
@property(nonatomic, copy) void (^dessin)(NSRect bornes);
@property(nonatomic, copy) void (^disposition)(NSRect bornes);
@end

@implementation Dessin
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)r { if (self.dessin) self.dessin(self.bounds); }
- (void)setFrameSize:(NSSize)s { [super setFrameSize:s]; if (self.disposition) self.disposition(self.bounds); }
- (void)layout { [super layout]; if (self.disposition) self.disposition(self.bounds); }
@end

/// Bouton en capsule teintée (« Limiter… », « Fermer », « Libérer de l'espace »).
@interface Capsule : NSControl
@property(nonatomic, copy) NSString *titre;
@property(nonatomic, strong) NSColor *teinte;
@property(nonatomic, copy) void (^clic)(void);
@property(nonatomic) BOOL appui;
@end

@implementation Capsule
+ (instancetype)avec:(NSString *)titre teinte:(NSColor *)teinte clic:(void (^)(void))clic {
    Capsule *c = [[Capsule alloc] initWithFrame:NSZeroRect];
    c.titre = titre;
    c.teinte = teinte;
    c.clic = clic;
    NSSize s = [titre sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold]}];
    [c setFrameSize:NSMakeSize(ceil(s.width) + 24, 24)];
    return c;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)drawRect:(NSRect)r {
    [[self.teinte colorWithAlphaComponent:self.appui ? 0.34 : 0.18] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:12 yRadius:12] fill];
    NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold],
                        NSForegroundColorAttributeName: self.teinte};
    NSSize s = [self.titre sizeWithAttributes:a];
    [self.titre drawAtPoint:NSMakePoint((self.bounds.size.width - s.width) / 2, (self.bounds.size.height - s.height) / 2)
             withAttributes:a];
}
- (void)mouseDown:(NSEvent *)e {
    self.appui = YES;
    self.needsDisplay = YES;
    NSEvent *fin = [self.window nextEventMatchingMask:NSEventMaskLeftMouseUp];
    self.appui = NO;
    self.needsDisplay = YES;
    if (NSPointInRect([self convertPoint:fin.locationInWindow fromView:nil], self.bounds) && self.clic) self.clic();
}
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor]; }
@end

/// Grille des widgets de Performances : processeur (2 colonnes) et mémoire, puis 2 ou 3 cartes.
@interface Grille : NSView
@property(nonatomic, copy) NSArray<NSView *> *cartes;
@end

@implementation Grille
- (BOOL)isFlipped { return YES; }
- (void)setFrameSize:(NSSize)s { [super setFrameSize:s]; [self disposer]; }
- (void)layout { [super layout]; [self disposer]; }
- (void)disposer {
    NSUInteger k = self.cartes.count;
    if (k < 3) return;
    CGFloat w = self.bounds.size.width, e = 12, col = (w - 2 * e) / 3, h1 = 214, h2 = 204;
    self.cartes[0].frame = NSMakeRect(0, 0, 2 * col + e, h1);
    self.cartes[1].frame = NSMakeRect(2 * col + 2 * e, 0, col, h1);
    CGFloat col2 = (w - (k - 3) * e) / (k - 2);           // 2e rangée : largeur partagée
    for (NSUInteger i = 2; i < k; i++) self.cartes[i].frame = NSMakeRect((i - 2) * (col2 + e), h1 + e, col2, h2);
}
@end

/// Barre d'outils d'une page : contrôles posés de gauche à droite.
static NSView *barreOutils(NSArray<NSView *> *vues) {
    NSStackView *s = [NSStackView stackViewWithViews:vues];
    s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    s.alignment = NSLayoutAttributeCenterY;
    s.spacing = 10;
    NSView *c = [NSView new];
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [c addSubview:s];
    [NSLayoutConstraint activateConstraints:@[[s.leadingAnchor constraintEqualToAnchor:c.leadingAnchor],
                                              [s.centerYAnchor constraintEqualToAnchor:c.centerYAnchor]]];
    return c;
}

// MARK: - Dessins : courbes douces, anneaux, cadrans

/// Points -> courbe douce (Catmull-Rom vers Bézier).
static NSBezierPath *courbeDouce(NSArray<NSValue *> *pts) {
    NSBezierPath *p = [NSBezierPath bezierPath];
    if (!pts.count) return p;
    [p moveToPoint:pts[0].pointValue];
    for (NSUInteger i = 0; i + 1 < pts.count; i++) {
        NSPoint a = pts[i == 0 ? 0 : i - 1].pointValue, b = pts[i].pointValue, c = pts[i + 1].pointValue;
        NSPoint d = pts[MIN(i + 2, pts.count - 1)].pointValue;
        [p curveToPoint:c controlPoint1:NSMakePoint(b.x + (c.x - a.x) / 6, b.y + (c.y - a.y) / 6)
          controlPoint2:NSMakePoint(c.x - (d.x - b.x) / 6, c.y - (d.y - b.y) / 6)];
    }
    return p;
}

/// Courbe + aire dégradée + point « maintenant », valeurs 0..100, dans `r` (vue retournée).
static void dessinerCourbe(NSArray<NSNumber *> *vals, NSRect r, NSColor *c) {
    if (vals.count < 2) {
        NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:11], NSForegroundColorAttributeName: C_TEXTE2};
        [T(@"Mesures en cours…") drawAtPoint:NSMakePoint(r.origin.x, NSMidY(r) - 7) withAttributes:a];
        return;
    }
    [C_SEPARATEUR setStroke];
    for (int k = 1; k <= 3; k++) {
        NSBezierPath *g = [NSBezierPath bezierPath];
        CGFloat y = r.origin.y + r.size.height * k / 4.0;
        [g moveToPoint:NSMakePoint(r.origin.x, y)];
        [g lineToPoint:NSMakePoint(NSMaxX(r), y)];
        g.lineWidth = 0.5;
        [g stroke];
    }
    NSMutableArray *pts = [NSMutableArray array];
    for (NSUInteger i = 0; i < vals.count; i++) {
        double v = MAX(0, MIN(100, vals[i].doubleValue));
        [pts addObject:[NSValue valueWithPoint:NSMakePoint(r.origin.x + r.size.width * i / (vals.count - 1),
                                                           NSMaxY(r) - 4 - v / 100.0 * (r.size.height - 10))]];
    }
    NSBezierPath *ligne = courbeDouce(pts);
    NSBezierPath *aire = [ligne copy];
    [aire lineToPoint:NSMakePoint(NSMaxX(r), NSMaxY(r))];
    [aire lineToPoint:NSMakePoint(r.origin.x, NSMaxY(r))];
    [aire closePath];
    NSGradient *g = [[NSGradient alloc] initWithStartingColor:[c colorWithAlphaComponent:0.42]
                                                  endingColor:[c colorWithAlphaComponent:0.0]];
    [g drawInBezierPath:aire angle:90];
    [c setStroke];
    ligne.lineWidth = 2.2;
    ligne.lineCapStyle = NSLineCapStyleRound;
    [ligne stroke];
    NSPoint z = [pts.lastObject pointValue];
    NSBezierPath *pt = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(z.x - 5, z.y - 5, 10, 10)];
    [NSColor.whiteColor setFill];
    [pt fill];
    [c setStroke];
    pt.lineWidth = 2.5;
    [pt stroke];
}

/// Arc (anneau ou cadran) peint d'un dégradé : angles en degrés, 0 = droite, sens horaire à l'écran.
static void arcDegrade(NSPoint centre, CGFloat rayon, CGFloat epaisseur, CGFloat debut, CGFloat fin,
                       NSArray<NSColor *> *couleurs) {
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGMutablePathRef p = CGPathCreateMutable();
    int n = 64;
    for (int i = 0; i <= n; i++) {
        CGFloat a = (debut + (fin - debut) * i / n) * M_PI / 180;
        CGFloat x = centre.x + rayon * cos(a), y = centre.y + rayon * sin(a);
        if (i == 0) CGPathMoveToPoint(p, NULL, x, y); else CGPathAddLineToPoint(p, NULL, x, y);
    }
    CGPathRef contour = CGPathCreateCopyByStrokingPath(p, NULL, epaisseur, kCGLineCapRound, kCGLineJoinRound, 4);
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, contour);
    CGContextClip(ctx);
    NSGradient *g = [[NSGradient alloc] initWithColors:couleurs];
    [g drawFromPoint:NSMakePoint(centre.x - rayon - epaisseur, centre.y) toPoint:NSMakePoint(centre.x + rayon + epaisseur, centre.y)
             options:NSGradientDrawsBeforeStartingLocation | NSGradientDrawsAfterEndingLocation];
    CGContextRestoreGState(ctx);
    CGPathRelease(contour);
    CGPathRelease(p);
}

static void ecrire(NSString *s, NSPoint p, NSFont *f, NSColor *c) {
    [s drawAtPoint:p withAttributes:@{NSFontAttributeName: f, NSForegroundColorAttributeName: c ?: NSColor.labelColor}];
}

static void ecrireCentre(NSString *s, CGFloat cx, CGFloat y, NSFont *f, NSColor *c) {
    NSDictionary *a = @{NSFontAttributeName: f, NSForegroundColorAttributeName: c ?: NSColor.labelColor};
    [s drawAtPoint:NSMakePoint(cx - [s sizeWithAttributes:a].width / 2, y) withAttributes:a];
}

/// Texte sur plusieurs lignes dans un rectangle.
static void ecrireBloc(NSString *s, NSRect r, NSFont *f, NSColor *c) {
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.lineBreakMode = NSLineBreakByWordWrapping;
    [s drawWithRect:r options:NSStringDrawingUsesLineFragmentOrigin
         attributes:@{NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: ps}];
}

/// Fond et en-tête d'un widget (titre, tuile, étiquette à droite). Rend la zone de contenu.
static NSRect dessinerWidget(NSRect b, NSString *titre, NSString *sym, NSColor *fondSym, NSString *etiquette, NSColor *cEtiq) {
    [C_CARTE setFill];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:20 yRadius:20] fill];
    NSRect t = NSMakeRect(b.origin.x + 16, b.origin.y + 14, 22, 22);
    [fondSym setFill];
    [[NSBezierPath bezierPathWithRoundedRect:t xRadius:6 yRadius:6] fill];
    NSImage *i = symbole(sym, NSColor.whiteColor, 11, NSFontWeightBold);
    [i drawInRect:NSMakeRect(NSMidX(t) - i.size.width / 2, NSMidY(t) - i.size.height / 2, i.size.width, i.size.height)
         fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    ecrire(titre, NSMakePoint(NSMaxX(t) + 8, t.origin.y + 3), [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], nil);
    if (etiquette.length) {
        NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightMedium], NSForegroundColorAttributeName: cEtiq};
        NSSize s = [etiquette sizeWithAttributes:a];
        [etiquette drawAtPoint:NSMakePoint(NSMaxX(b) - 16 - s.width, t.origin.y + 3) withAttributes:a];
    }
    return NSMakeRect(b.origin.x + 16, b.origin.y + 46, b.size.width - 32, b.size.height - 60);
}

// MARK: - Actions à bloc (menus, glissements, liens)

#import <objc/runtime.h>
static char CLE_PORTEUR;
/// Garde en vie l'objet qui porte le bloc d'un contrôle.
static void pont(id objet, id porteur) {
    objc_setAssociatedObject(objet, &CLE_PORTEUR, porteur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

@interface ActionMenu : NSObject
@property(nonatomic, copy) void (^bloc)(void);
- (void)agir:(id)s;
@end
@implementation ActionMenu
- (void)agir:(id)s { if (self.bloc) self.bloc(); }
@end

static NSMenuItem *itemMenu(NSString *titre, NSString *sym, void (^bloc)(void)) {
    ActionMenu *a = [ActionMenu new];
    a.bloc = bloc;
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:titre action:@selector(agir:) keyEquivalent:@""];
    i.target = a;
    i.representedObject = a;          // garde l'action en vie
    if (sym) i.image = symbole(sym, nil, 13, NSFontWeightRegular);
    return i;
}

static NSTableViewRowAction *actionGlisse(NSString *titre, NSColor *c, BOOL destructive, void (^bloc)(void)) {
    NSTableViewRowAction *a = [NSTableViewRowAction rowActionWithStyle:destructive ? NSTableViewRowActionStyleDestructive
                                                                                   : NSTableViewRowActionStyleRegular
                                                                 title:titre
                                                               handler:^(NSTableViewRowAction *x, NSInteger row) { bloc(); }];
    a.backgroundColor = c;
    return a;
}

// MARK: - La liste en cartes (le moteur de toutes les pages)

typedef NS_ENUM(NSInteger, TypeElement) { ElTitre, ElVue, ElEntete, ElRang, ElPied, ElEspace };

@interface Element : NSObject
@property(nonatomic) TypeElement type;
@property(nonatomic, copy) NSString *titre, *sous, *valeur, *lien;
@property(nonatomic, strong) NSColor *couleurTitre, *couleurSous, *couleurValeur;
@property(nonatomic) BOOL valeurForte, chevron, premier, dernier, gras;
@property(nonatomic, strong) NSImage *icone;          // icône d'app
@property(nonatomic, copy) NSString *symbole;         // ou tuile à symbole SF
@property(nonatomic, strong) NSColor *couleurSymbole;
@property(nonatomic) BOOL rond;
@property(nonatomic) double barre;                    // mini-barre 0..1 (négatif : aucune)
@property(nonatomic, strong) NSColor *couleurBarre;
@property(nonatomic, strong) NSView *vue, *controle;
@property(nonatomic) CGFloat hauteur;
@property(nonatomic) NSInteger retrait;
@property(nonatomic, copy) void (^clic)(void);
@property(nonatomic, copy) void (^clicLien)(void);
@property(nonatomic, copy) NSArray<NSTableViewRowAction *> *(^actions)(void);
@property(nonatomic, copy) void (^menu)(NSMenu *m);
@end

@implementation Element
- (instancetype)init { if ((self = [super init])) _barre = -1; return self; }
@end

static Element *elTitre(NSString *t, NSString *s) {
    Element *e = [Element new]; e.type = ElTitre; e.titre = t; e.sous = s; return e;
}
static Element *elVue(NSView *v, CGFloat h) {
    Element *e = [Element new]; e.type = ElVue; e.vue = v; e.hauteur = h; return e;
}
static Element *elEntete(NSString *t) {
    Element *e = [Element new]; e.type = ElEntete; e.titre = t; return e;
}
static Element *elPied(NSString *t) {
    Element *e = [Element new]; e.type = ElPied; e.titre = t; return e;
}
static Element *elEspace(CGFloat h) {
    Element *e = [Element new]; e.type = ElEspace; e.hauteur = h; return e;
}
static Element *elRang(NSString *t, NSString *s) {
    Element *e = [Element new]; e.type = ElRang; e.titre = t; e.sous = s; return e;
}

/// Fond de carte d'une rangée : coins arrondis en haut du groupe et en bas, séparateur en retrait.
@interface RangeeCarte : NSTableRowView
@property(nonatomic, weak) Element *element;
@property(nonatomic) BOOL appui;
@end

@implementation RangeeCarte
- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    [C_PAGE setFill];
    NSRectFill(self.bounds);
    Element *e = self.element;
    if (e.type != ElRang) return;
    NSRect r = NSInsetRect(self.bounds, MARGE, 0);
    CGFloat rayon = 12;
    NSBezierPath *p = [NSBezierPath bezierPath];
    CGFloat x0 = NSMinX(r), x1 = NSMaxX(r), y0 = NSMinY(r), y1 = NSMaxY(r);
    CGFloat rh = e.premier ? rayon : 0, rb = e.dernier ? rayon : 0;   // vue retournée : y0 = haut
    [p moveToPoint:NSMakePoint(x0, y0 + rh)];
    if (rh) [p appendBezierPathWithArcFromPoint:NSMakePoint(x0, y0) toPoint:NSMakePoint(x0 + rh, y0) radius:rh];
    else [p lineToPoint:NSMakePoint(x0, y0)];
    if (rh) [p appendBezierPathWithArcFromPoint:NSMakePoint(x1, y0) toPoint:NSMakePoint(x1, y0 + rh) radius:rh];
    else [p lineToPoint:NSMakePoint(x1, y0)];
    if (rb) [p appendBezierPathWithArcFromPoint:NSMakePoint(x1, y1) toPoint:NSMakePoint(x1 - rb, y1) radius:rb];
    else [p lineToPoint:NSMakePoint(x1, y1)];
    if (rb) [p appendBezierPathWithArcFromPoint:NSMakePoint(x0, y1) toPoint:NSMakePoint(x0, y1 - rb) radius:rb];
    else [p lineToPoint:NSMakePoint(x0, y1)];
    [p closePath];
    [(self.appui ? C_CARTE_APPUI : C_CARTE) setFill];
    [p fill];
    if (!e.premier) {
        CGFloat retrait = (e.icone || e.symbole) ? 14 + 30 + 12 : 14;
        retrait += e.retrait * 22;
        [C_SEPARATEUR setFill];
        NSRectFill(NSMakeRect(x0 + retrait, y0, r.size.width - retrait, 0.5));
    }
}
- (BOOL)isFlipped { return YES; }
- (void)drawSelectionInRect:(NSRect)dirtyRect {}
@end

/// Contenu d'une rangée (icône, textes, valeur, mini-barre, contrôle, chevron).
@interface CelluleRang : NSView
@property(nonatomic, strong) Element *element;
@property(nonatomic, strong) NSView *icone;
@property(nonatomic, strong) NSTextField *titre, *sous, *valeur;
@property(nonatomic, strong) Dessin *barre;
@property(nonatomic, strong) NSImageView *chevron;
@property(nonatomic, strong) NSButton *lien;
@end

@implementation CelluleRang
- (BOOL)isFlipped { return YES; }
- (instancetype)initAvec:(Element *)e {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    _element = e;
    if (e.icone) {
        NSImageView *iv = [NSImageView imageViewWithImage:e.icone];
        iv.imageScaling = NSImageScaleProportionallyUpOrDown;
        _icone = iv;
    } else if (e.symbole) {
        _icone = tuile(e.symbole, e.couleurSymbole ?: NSColor.systemGrayColor, e.rond, 30);
    }
    if (_icone) [self addSubview:_icone];
    _titre = texte(e.titre, 14, e.gras ? NSFontWeightSemibold : NSFontWeightRegular, e.couleurTitre);
    [self addSubview:_titre];
    if (e.sous.length) {
        _sous = texte(e.sous, 12, NSFontWeightRegular, e.couleurSous ?: C_TEXTE2);
        [self addSubview:_sous];
    }
    if (e.valeur.length) {
        _valeur = texte(e.valeur, 14, e.valeurForte ? NSFontWeightSemibold : NSFontWeightRegular,
                        e.couleurValeur ?: (e.valeurForte ? NSColor.labelColor : C_TEXTE2));
        _valeur.font = [NSFont monospacedDigitSystemFontOfSize:14 weight:e.valeurForte ? NSFontWeightSemibold : NSFontWeightRegular];
        _valeur.alignment = NSTextAlignmentRight;
        [self addSubview:_valeur];
    }
    if (e.barre >= 0) {
        _barre = [Dessin new];
        double v = MIN(1, e.barre);
        NSColor *c = e.couleurBarre ?: NSColor.systemBlueColor;
        _barre.dessin = ^(NSRect b) {
            [C_PISTE setFill];
            [[NSBezierPath bezierPathWithRoundedRect:b xRadius:2.5 yRadius:2.5] fill];
            [c setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, MAX(b.size.height, b.size.width * v), b.size.height)
                                             xRadius:2.5 yRadius:2.5] fill];
        };
        [self addSubview:_barre];
    }
    if (e.lien.length) {
        _lien = [NSButton buttonWithTitle:e.lien target:self action:@selector(clicLien:)];
        _lien.bordered = NO;
        _lien.contentTintColor = NSColor.systemBlueColor;
        _lien.font = [NSFont systemFontOfSize:14];
        [self addSubview:_lien];
    }
    if (e.controle) [self addSubview:e.controle];
    if (e.chevron) {
        _chevron = [NSImageView imageViewWithImage:symbole(@"chevron.right", C_TEXTE2, 12, NSFontWeightSemibold)];
        [self addSubview:_chevron];
    }
    return self;
}
- (void)clicLien:(id)s { if (self.element.clicLien) self.element.clicLien(); }
- (void)setFrameSize:(NSSize)s {
    [super setFrameSize:s];
    self.needsLayout = YES;
}
- (void)layout {
    [super layout];
    NSRect b = self.bounds;
    CGFloat x = MARGE + 14 + self.element.retrait * 22, droite = NSMaxX(b) - MARGE - 14, h = b.size.height;
    if (self.icone) {
        self.icone.frame = NSMakeRect(x, (h - 30) / 2, 30, 30);
        x += 30 + 12;
    }
    if (self.chevron) {
        NSSize s = self.chevron.image.size;
        self.chevron.frame = NSMakeRect(droite - s.width, (h - s.height) / 2, s.width, s.height);
        droite -= s.width + 8;
    }
    if (self.element.controle) {
        NSSize s = self.element.controle.frame.size;
        if ([self.element.controle isKindOfClass:NSSlider.class]) s.width = 220;
        if ([self.element.controle isKindOfClass:NSControl.class] && ![self.element.controle isKindOfClass:NSSlider.class]) {
            NSSize f = self.element.controle.fittingSize;
            if (f.width > 0) s = NSMakeSize(MAX(s.width, f.width), MAX(s.height, f.height));
        }
        self.element.controle.frame = NSMakeRect(droite - s.width, (h - s.height) / 2, s.width, s.height);
        droite -= s.width + 10;
    }
    if (self.lien) {
        [self.lien sizeToFit];
        NSSize s = self.lien.frame.size;
        self.lien.frame = NSMakeRect(droite - s.width, (h - s.height) / 2, s.width, s.height);
        droite -= s.width + 10;
    }
    if (self.valeur) {
        CGFloat w = MIN(200, self.valeur.fittingSize.width + 2);
        self.valeur.frame = NSMakeRect(droite - w, (h - 18) / 2, w, 18);
        droite -= w + 8;
    }
    if (self.barre) {
        self.barre.frame = NSMakeRect(droite - 70, (h - 5) / 2, 70, 5);
        droite -= 70 + 10;
    }
    CGFloat largeur = MAX(40, droite - x);
    if (self.sous) {
        self.titre.frame = NSMakeRect(x, h / 2 - 19, largeur, 18);
        self.sous.frame = NSMakeRect(x, h / 2 + 1, largeur, 16);
    } else {
        self.titre.frame = NSMakeRect(x, (h - 18) / 2, largeur, 18);
    }
}
@end

@interface PageListe : NSScrollView <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>
@property(nonatomic, strong) NSTableView *table;
@property(nonatomic, copy) NSArray<Element *> *elements;
@property(nonatomic) BOOL enRemplacement;
- (void)remplacer:(NSArray<Element *> *)elements garderPosition:(BOOL)garder;
/// Le champ de recherche en cours de frappe (et le curseur), à noter AVANT de construire les nouveaux éléments :
/// les construire déplace déjà le champ dans une nouvelle barre d'outils, ce qui lui fait perdre la main.
- (NSSearchField *)champActif:(NSRange *)selection;
- (void)remplacer:(NSArray<Element *> *)elements garderPosition:(BOOL)garder champ:(NSSearchField *)focus selection:(NSRange)selection;
@end

@implementation PageListe

- (instancetype)initWithFrame:(NSRect)f {
    if (!(self = [super initWithFrame:f])) return nil;
    _table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, f.size.width, f.size.height)];
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    c.resizingMask = NSTableColumnAutoresizingMask;
    [_table addTableColumn:c];
    _table.headerView = nil;
    _table.style = NSTableViewStylePlain;
    _table.intercellSpacing = NSZeroSize;
    _table.gridStyleMask = NSTableViewGridNone;
    _table.backgroundColor = C_PAGE;
    _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.action = @selector(clic:);
    _table.menu = [NSMenu new];
    _table.menu.delegate = self;
    self.documentView = _table;
    self.hasVerticalScroller = YES;
    self.drawsBackground = YES;
    self.backgroundColor = C_PAGE;
    self.automaticallyAdjustsContentInsets = NO;
    self.contentInsets = NSEdgeInsetsMake(8, 0, 28, 0);
    return self;
}

- (void)tile {
    [super tile];
    NSTableColumn *c = self.table.tableColumns.firstObject;
    CGFloat w = self.contentView.bounds.size.width;
    if (c && w > 0 && fabs(c.width - w) > 0.5) c.width = w;
}

- (CGFloat)largeur {
    CGFloat w = self.contentView.bounds.size.width;
    return w > 0 ? w : self.frame.size.width;
}

- (NSSearchField *)champActif:(NSRange *)selection {
    NSResponder *fr = self.window.firstResponder;
    if ([fr isKindOfClass:NSTextView.class] && [(NSTextView *)fr isFieldEditor] &&
        [[(NSTextView *)fr delegate] isKindOfClass:NSSearchField.class]) {
        if (selection) *selection = [(NSTextView *)fr selectedRange];
        return (NSSearchField *)[(NSTextView *)fr delegate];
    }
    return nil;
}

- (void)remplacer:(NSArray<Element *> *)elements garderPosition:(BOOL)garder {
    NSRange selection = NSMakeRange(0, 0);
    NSSearchField *focus = [self champActif:&selection];
    [self remplacer:elements garderPosition:garder champ:focus selection:selection];
}

- (void)remplacer:(NSArray<Element *> *)elements garderPosition:(BOOL)garder champ:(NSSearchField *)focus selection:(NSRange)selection {
    [self tile];
    // positions dans les groupes (une suite de rangées = une carte)
    for (NSUInteger i = 0; i < elements.count; i++) {
        Element *e = elements[i];
        if (e.type != ElRang) continue;
        e.premier = i == 0 || elements[i - 1].type != ElRang;
        e.dernier = i + 1 == elements.count || elements[i + 1].type != ElRang;
    }
    NSPoint p = self.contentView.bounds.origin;
    self.elements = elements;
    self.enRemplacement = YES;           // le champ quitte un instant la fenêtre : ne pas relancer de recherche
    [self.table reloadData];
    if (focus) {
        // la rangée qui contient le champ est recréée tout de suite (sinon elle ne l'est qu'au prochain affichage,
        // et le champ, hors de la fenêtre, perdrait la main après chaque lettre tapée)
        for (NSUInteger i = 0; i < elements.count; i++) {
            NSView *v = elements[i].vue ?: elements[i].controle;
            if (v && [focus isDescendantOf:v]) { [self.table rowViewAtRow:(NSInteger)i makeIfNecessary:YES]; break; }
        }
        [self.table layoutSubtreeIfNeeded];
        if (focus.window) {
            [focus.window makeFirstResponder:focus];
            NSText *ed = focus.currentEditor;
            if (NSMaxRange(selection) <= ed.string.length) ed.selectedRange = selection;
        }
    }
    self.enRemplacement = NO;
    if (garder) [self.contentView scrollToPoint:p]; else [self.contentView scrollToPoint:NSMakePoint(0, -self.contentInsets.top)];
    [self reflectScrolledClipView:self.contentView];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return (NSInteger)self.elements.count; }

- (CGFloat)tableView:(NSTableView *)t heightOfRow:(NSInteger)row {
    Element *e = self.elements[row];
    switch (e.type) {
        case ElTitre: return e.sous.length ? 74 : 54;
        case ElVue: return e.hauteur;
        case ElEntete: return 38;
        case ElRang: return e.sous.length ? 54 : 46;
        case ElEspace: return e.hauteur;
        case ElPied: {
            CGFloat w = MAX(200, [self largeur] - 2 * (MARGE + 16));
            NSRect r = [e.titre boundingRectWithSize:NSMakeSize(w, 1000) options:NSStringDrawingUsesLineFragmentOrigin
                                          attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12]}];
            return ceil(r.size.height) + 14;
        }
    }
    return 44;
}

- (NSTableRowView *)tableView:(NSTableView *)t rowViewForRow:(NSInteger)row {
    RangeeCarte *r = [RangeeCarte new];
    r.element = self.elements[row];
    return r;
}

- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    Element *e = self.elements[row];
    switch (e.type) {
        case ElRang: return [[CelluleRang alloc] initAvec:e];
        case ElTitre: {
            NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, [self largeur], [self tableView:t heightOfRow:row])];
            NSTextField *a = texte(e.titre, 30, NSFontWeightBold, nil);
            a.frame = NSMakeRect(MARGE, e.sous.length ? 30 : 12, 700, 38);
            a.autoresizingMask = NSViewWidthSizable;
            [v addSubview:a];
            if (e.sous.length) {
                NSTextField *b = texte(e.sous, 14, NSFontWeightRegular, C_TEXTE2);
                b.frame = NSMakeRect(MARGE, 8, 700, 20);
                b.autoresizingMask = NSViewWidthSizable;
                [v addSubview:b];
            }
            return v;
        }
        case ElEntete: {
            NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, [self largeur], [self tableView:t heightOfRow:row])];
            NSTextField *a = texte(e.titre, 13, NSFontWeightRegular, C_TEXTE2);
            a.frame = NSMakeRect(MARGE + 16, 4, 600, 17);
            [v addSubview:a];
            if (e.lien.length) {
                NSButton *b = [NSButton buttonWithTitle:e.lien target:nil action:nil];
                b.bordered = NO;
                b.contentTintColor = NSColor.systemBlueColor;
                b.font = [NSFont systemFontOfSize:13];
                [b sizeToFit];
                CGFloat w = b.frame.size.width;
                b.frame = NSMakeRect([self largeur] - MARGE - 16 - w, 2, w, 20);
                b.autoresizingMask = NSViewMinXMargin;
                ActionMenu *porteur = [ActionMenu new];
                porteur.bloc = e.clicLien;
                b.target = porteur;
                b.action = @selector(agir:);
                pont(b, porteur);
                [v addSubview:b];
            }
            return v;
        }
        case ElPied: {
            CGFloat h = [self tableView:t heightOfRow:row];
            NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, [self largeur], h)];
            NSTextField *a = [NSTextField wrappingLabelWithString:e.titre];
            a.font = [NSFont systemFontOfSize:12];
            a.textColor = C_TEXTE2;
            a.selectable = NO;
            a.frame = NSMakeRect(MARGE + 16, 0, MAX(200, [self largeur] - 2 * (MARGE + 16)), h - 6);
            a.autoresizingMask = NSViewWidthSizable;
            [v addSubview:a];
            return v;
        }
        case ElVue: {
            NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, [self largeur], e.hauteur)];
            [e.vue removeFromSuperview];
            e.vue.frame = NSMakeRect(MARGE, 0, MAX(100, [self largeur] - 2 * MARGE), e.hauteur);
            e.vue.autoresizingMask = NSViewWidthSizable;
            [v addSubview:e.vue];
            return v;
        }
        case ElEspace: return [NSView new];
    }
    return nil;
}

- (BOOL)tableView:(NSTableView *)t shouldSelectRow:(NSInteger)row { return NO; }

- (void)clic:(id)sender {
    NSInteger row = self.table.clickedRow;
    if (row < 0 || row >= (NSInteger)self.elements.count) return;
    Element *e = self.elements[row];
    if (e.type != ElRang || !e.clic) return;
    RangeeCarte *rv = [self.table rowViewAtRow:row makeIfNecessary:NO];
    rv.appui = YES;
    rv.needsDisplay = YES;
    void (^bloc)(void) = e.clic;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        rv.appui = NO;
        rv.needsDisplay = YES;
        bloc();
    });
}

- (NSArray<NSTableViewRowAction *> *)tableView:(NSTableView *)t rowActionsForRow:(NSInteger)row edge:(NSTableRowActionEdge)edge {
    if (edge != NSTableRowActionEdgeTrailing || row >= (NSInteger)self.elements.count) return @[];
    Element *e = self.elements[row];
    return e.actions ? e.actions() : @[];
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    NSInteger row = self.table.clickedRow;
    if (row < 0 || row >= (NSInteger)self.elements.count) return;
    Element *e = self.elements[row];
    if (e.menu) e.menu(menu);
}

@end

// MARK: - Données : processus

@interface Processus : NSObject
@property(nonatomic) pid_t pid;
@property(nonatomic) uid_t uid;
@property(nonatomic) double cpu, ramMo, disque;      // disque : octets/s (NAN si inaccessible)
@property(nonatomic, copy) NSString *chemin, *nom;
@end
@implementation Processus
@end

@interface GroupeProcessus : NSObject
@property(nonatomic, copy) NSString *cle, *nom, *cheminApp;
@property(nonatomic, strong) NSMutableArray<Processus *> *procs;
@property(nonatomic) double cpu, ramMo, disque;
@property(nonatomic) BOOL systeme;
@property(nonatomic, strong) NSNumber *guiPid;
@property(nonatomic, copy) NSString *etat;          // ralenti, plafonne, protege, inutile, systeme ou nil
@end
@implementation GroupeProcessus
@end

static BOOL correspondA(NSString *nom, NSString *app, NSArray *motifs) {
    for (id m in motifs) {
        if (![m isKindOfClass:NSString.class]) continue;
        const char *mot = [m lowercaseString].UTF8String;
        if (nom && fnmatch(mot, nom.lowercaseString.UTF8String, 0) == 0) return YES;
        if (app && fnmatch(mot, app.lowercaseString.UTF8String, 0) == 0) return YES;
    }
    return NO;
}

/// « /Applications/Opera.app/Contents/…/Opera Helper » -> « /Applications/Opera.app »
static NSString *appDuChemin(NSString *chemin) {
    NSRange r = [chemin rangeOfString:@".app/"];
    if (r.location == NSNotFound) return [chemin hasSuffix:@".app"] ? chemin : nil;
    return [chemin substringToIndex:r.location + 4];
}

static NSString *nomLisible(NSString *chemin) {
    NSString *nom = chemin.lastPathComponent;
    // binaires rangés par version (ex. ~/.local/share/claude/versions/2.1.333) : le nom du logiciel
    NSCharacterSet *chiffres = [NSCharacterSet characterSetWithCharactersInString:@"0123456789."];
    if (nom.length && [nom stringByTrimmingCharactersInSet:chiffres].length == 0) {
        NSArray *parts = chemin.pathComponents;
        NSUInteger i = [parts indexOfObject:@"versions"];
        if (i != NSNotFound && i > 0) return parts[i - 1];
    }
    return nom;
}

static NSDictionary<NSString *, NSString *> *descriptionsMacOS(void) {
    return @{@"WindowServer": T(@"affichage de l'écran"), @"kernel_task": T(@"noyau de macOS"),
             @"mds_stores": T(@"indexation Spotlight"), @"mds": @"Spotlight", @"mdworker_shared": T(@"indexation Spotlight"),
             @"launchd": T(@"démarrage des services"), @"coreaudiod": T(@"son"), @"bluetoothd": @"Bluetooth",
             @"backupd": @"Time Machine", @"photoanalysisd": T(@"analyse des photos"), @"cloudd": @"iCloud",
             @"bird": @"iCloud Drive", @"softwareupdated": T(@"mises à jour"), @"trustd": T(@"certificats"),
             @"UsageTrackingAgent": T(@"Temps d'écran"), @"NotificationCenter": T(@"notifications"),
             @"Dock": @"Dock", @"Finder": @"Finder", @"SystemUIServer": T(@"barre des menus"),
             @"ControlCenter": T(@"centre de contrôle"), @"loginwindow": T(@"session"), @"mediasharingd": T(@"partage multimédia"),
             @"rapportd": T(@"Continuité, AirDrop"), @"sharingd": T(@"partage"), @"airportd": @"Wi-Fi",
             @"powerd": T(@"énergie"), @"syspolicyd": T(@"sécurité"), @"XprotectService": T(@"antivirus de macOS")};
}

// MARK: - La fenêtre

@interface Gestionnaire () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@property(nonatomic, weak) Barre *barre;
@property(nonatomic, strong) NSMutableDictionary *reglages;      // « gardien reglages lire »
@property(nonatomic, strong) NSMutableDictionary *enAttente;     // modifications pas encore envoyées
@property(nonatomic, strong) NSWindow *fenetre;
@property(nonatomic, strong) NSTableView *laterale;
@property(nonatomic, strong) NSArray<NSDictionary *> *entrees;   // barre latérale (filtrée)
@property(nonatomic, strong) PageListe *liste;
@property(nonatomic, copy) NSString *page;
@property(nonatomic, strong) NSTimer *minuteur;
// processus
@property(nonatomic, strong) NSArray<GroupeProcessus *> *groupes;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSArray *> *disquePrecedent;
@property(nonatomic, strong) NSMutableSet<NSString *> *deplies;
@property(nonatomic) NSInteger mesureProc;                       // 0 processeur, 1 mémoire, 2 disque
@property(nonatomic, strong) NSSegmentedControl *segProc, *segPerf, *segPorts, *segModeVentilo;
@property(nonatomic, strong) NSSearchField *rechProc, *rechPorts, *rechJournal, *rechLaterale;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *dernieresRecherches;
@property(nonatomic) NSInteger nbProcessus;
@property(nonatomic) BOOL lectureEnCours;
// ports
@property(nonatomic, strong) NSArray<NSDictionary *> *ports, *connexions;
// journal
@property(nonatomic, strong) NSArray<NSDictionary *> *evenements, *evenementsFiltres;
@property(nonatomic, strong) NSDate *dateJournal;
@property(nonatomic, strong) Pastilles *filtresJournal;
@property(nonatomic, strong) NSCache *icones;
// stockage
@property(nonatomic, strong) NSDictionary *analyse;
@property(nonatomic) BOOL analyseEnCours;
@property(nonatomic, strong) NSDate *dateAnalyse;
@property(nonatomic) BOOL suppressionEnCours;
@property(nonatomic) BOOL reanalyser;                      // une suppression a eu lieu pendant l'analyse
@property(nonatomic, copy) NSString *message;              // « 3,9 Go libérés », après une suppression
// limites
@property(nonatomic, strong) NSWindow *feuille;
@property(nonatomic, strong) PageListe *listeFeuille;
@property(nonatomic, strong) NSMutableDictionary *limiteEnCours;
@property(nonatomic, copy) NSDictionary *contexteFeuille;   // nom, icone, usage, existante
- (void)ouvrirLimite:(NSString *)nom icone:(NSImage *)icone usage:(NSString *)usage;
- (void)allerA:(NSString *)page;
- (void)analyserDisque:(BOOL)forcer;
- (NSImage *)iconeApp:(NSString *)chemin;
@end

@implementation Gestionnaire

- (instancetype)initAvecBarre:(Barre *)barre reglages:(NSDictionary *)reglages {
    if (!(self = [super init])) return nil;
    _barre = barre;
    _reglages = [self copieProfonde:reglages ?: @{}];
    _enAttente = [NSMutableDictionary dictionary];
    _deplies = [NSMutableSet set];
    _disquePrecedent = [NSMutableDictionary dictionary];
    _icones = [NSCache new];
    _groupes = @[];
    _ports = @[];
    _connexions = @[];
    _evenements = @[];
    return self;
}

- (NSMutableDictionary *)copieProfonde:(NSDictionary *)d {
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
    return j ? [NSJSONSerialization JSONObjectWithData:j options:NSJSONReadingMutableContainers error:nil]
             : [NSMutableDictionary dictionary];
}

- (NSMutableDictionary *)cfg { return self.reglages[@"reglages"]; }

// --- les entrées de la barre latérale
- (NSArray<NSDictionary *> *)toutesLesEntrees {
    NSArray *tout = [self entreesAvecVentilateurs];
    if (nombreVentilateurs() > 0) return tout;
    return [tout filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT (id == 'r-fan')"]];
}

- (NSArray<NSDictionary *> *)entreesAvecVentilateurs {
    return @[@{@"section": T(@"Surveillance")},
             @{@"id": @"proc", @"nom": T(@"Processus"), @"sym": @"cpu", @"c": NSColor.systemBlueColor},
             @{@"id": @"perf", @"nom": T(@"Performances"), @"sym": @"chart.xyaxis.line", @"c": NSColor.systemGreenColor},
             @{@"id": @"disque", @"nom": T(@"Stockage"), @"sym": @"internaldrive.fill", @"c": NSColor.systemGrayColor},
             @{@"id": @"ports", @"nom": @"Ports", @"sym": @"network", @"c": NSColor.systemIndigoColor},
             @{@"id": @"jour", @"nom": T(@"Journal"), @"sym": @"list.bullet", @"c": NSColor.systemOrangeColor},
             @{@"section": T(@"Paramètres")},
             @{@"id": @"r-cpu", @"nom": T(@"Processeur"), @"sym": @"cpu", @"c": NSColor.systemBlueColor},
             @{@"id": @"r-ram", @"nom": T(@"Mémoire"), @"sym": @"memorychip", @"c": NSColor.systemPurpleColor},
             @{@"id": @"r-fan", @"nom": T(@"Ventilateurs"), @"sym": @"fan", @"c": NSColor.systemTealColor},
             @{@"id": @"r-apps", @"nom": T(@"Applications"), @"sym": @"square.grid.2x2.fill", @"c": NSColor.systemPinkColor},
             @{@"id": @"r-gen", @"nom": T(@"Général"), @"sym": @"gearshape.fill", @"c": NSColor.systemGrayColor}];
}

// MARK: Fenêtre

- (void)construireFenetre {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1060, 740)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
                                                        NSWindowStyleMaskFullSizeContentView
                                                backing:NSBackingStoreBuffered defer:NO];
    w.title = @"Gardien";
    w.titleVisibility = NSWindowTitleHidden;
    w.titlebarAppearsTransparent = YES;
    w.minSize = NSMakeSize(900, 560);
    w.releasedWhenClosed = NO;
    w.delegate = self;
    w.backgroundColor = C_PAGE;

    NSView *racine = w.contentView;
    Dessin *fondPage = [[Dessin alloc] initWithFrame:racine.bounds];
    fondPage.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    fondPage.dessin = ^(NSRect b) { [C_PAGE setFill]; NSRectFill(b); };
    [racine addSubview:fondPage];
    // barre latérale
    NSView *cote = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 250, 740)];
    cote.wantsLayer = YES;
    cote.layer.backgroundColor = NSColor.clearColor.CGColor;
    Dessin *fondCote = [[Dessin alloc] initWithFrame:cote.bounds];
    fondCote.autoresizingMask = NSViewHeightSizable | NSViewWidthSizable;
    fondCote.dessin = ^(NSRect b) {
        [C_LATERAL setFill];
        NSRectFill(b);
        [C_SEPARATEUR setFill];
        NSRectFill(NSMakeRect(b.size.width - 0.5, 0, 0.5, b.size.height));
    };
    [cote addSubview:fondCote];

    self.rechLaterale = [[NSSearchField alloc] initWithFrame:NSMakeRect(12, 0, 226, 30)];
    self.rechLaterale.placeholderString = T(@"Rechercher");
    self.rechLaterale.delegate = self;
    self.rechLaterale.sendsSearchStringImmediately = YES;
    self.rechLaterale.target = self;
    self.rechLaterale.action = @selector(filtrerLaterale:);
    [cote addSubview:self.rechLaterale];

    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 250, 600)];
    self.laterale = [[NSTableView alloc] initWithFrame:sv.bounds];
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"l"];
    c.resizingMask = NSTableColumnAutoresizingMask;
    c.width = 226;
    [self.laterale addTableColumn:c];
    self.laterale.headerView = nil;
    self.laterale.style = NSTableViewStyleSourceList;
    self.laterale.backgroundColor = NSColor.clearColor;
    self.laterale.dataSource = self;
    self.laterale.delegate = self;
    self.laterale.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    sv.documentView = self.laterale;
    sv.drawsBackground = NO;
    sv.hasVerticalScroller = NO;
    [cote addSubview:sv];

    // contenu
    self.liste = [[PageListe alloc] initWithFrame:NSMakeRect(250, 0, 810, 740)];

    for (NSView *v in @[cote, self.liste, sv, self.rechLaterale]) v.translatesAutoresizingMaskIntoConstraints = NO;
    [racine addSubview:cote];
    [racine addSubview:self.liste];
    [NSLayoutConstraint activateConstraints:@[
        [cote.leadingAnchor constraintEqualToAnchor:racine.leadingAnchor],
        [cote.topAnchor constraintEqualToAnchor:racine.topAnchor],
        [cote.bottomAnchor constraintEqualToAnchor:racine.bottomAnchor],
        [cote.widthAnchor constraintEqualToConstant:250],
        [self.rechLaterale.topAnchor constraintEqualToAnchor:cote.topAnchor constant:44],
        [self.rechLaterale.leadingAnchor constraintEqualToAnchor:cote.leadingAnchor constant:12],
        [self.rechLaterale.trailingAnchor constraintEqualToAnchor:cote.trailingAnchor constant:-12],
        [sv.topAnchor constraintEqualToAnchor:self.rechLaterale.bottomAnchor constant:8],
        [sv.leadingAnchor constraintEqualToAnchor:cote.leadingAnchor],
        [sv.trailingAnchor constraintEqualToAnchor:cote.trailingAnchor],
        [sv.bottomAnchor constraintEqualToAnchor:cote.bottomAnchor],
        [self.liste.leadingAnchor constraintEqualToAnchor:cote.trailingAnchor],
        [self.liste.trailingAnchor constraintEqualToAnchor:racine.trailingAnchor],
        [self.liste.topAnchor constraintEqualToAnchor:racine.topAnchor constant:28],
        [self.liste.bottomAnchor constraintEqualToAnchor:racine.bottomAnchor],
    ]];
    self.entrees = [self toutesLesEntrees];
    [self.laterale reloadData];
    [w center];
    self.fenetre = w;
}

- (void)montrerPage:(NSString *)page {
    if (!self.fenetre) [self construireFenetre];
    [self allerA:page];
    [NSApp activateIgnoringOtherApps:YES];
    [self.fenetre makeKeyAndOrderFront:nil];
    if (!self.minuteur) {
        self.minuteur = [NSTimer timerWithTimeInterval:5 target:self selector:@selector(rafraichir) userInfo:nil repeats:YES];
        [NSRunLoop.mainRunLoop addTimer:self.minuteur forMode:NSRunLoopCommonModes];
    }
}

- (void)allerA:(NSString *)page {
    if (![page isEqualToString:self.page]) self.message = nil;
    self.page = page;
    for (NSUInteger i = 0; i < self.entrees.count; i++) {
        if ([self.entrees[i][@"id"] isEqualToString:page]) {
            [self.laterale selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
        }
    }
    if ([page isEqualToString:@"proc"] || [page isEqualToString:@"perf"]) [self lireProcessus];
    if ([page isEqualToString:@"perf"] || [page isEqualToString:@"disque"]) [self analyserDisque:NO];
    if ([page isEqualToString:@"ports"]) [self lirePorts];
    if ([page isEqualToString:@"jour"]) [self lireJournal:YES];
    [self.liste remplacer:[self elementsDe:page] garderPosition:NO];
}

- (void)rafraichir {
    if (!self.fenetre.isVisible || self.liste.table.rowActionsVisible) return;
    NSString *p = self.page;
    if ([p isEqualToString:@"proc"]) { [self lireProcessus]; return; }       // remplace la page une fois lu
    if ([p isEqualToString:@"ports"]) { [self lirePorts]; return; }
    if ([p isEqualToString:@"jour"]) { if ([self lireJournal:NO]) [self reconstruire]; return; }
    if ([p isEqualToString:@"perf"]) { [self lireProcessus]; return; }          // remplace la page une fois lu
    if ([p isEqualToString:@"r-fan"]) [self reconstruire];
}

- (void)reconstruire {
    NSRange selection = NSMakeRange(0, 0);
    NSSearchField *focus = [self.liste champActif:&selection];   // avant de construire : voir PageListe
    self.liste.enRemplacement = YES;
    NSArray *els = [self elementsDe:self.page];
    [self.liste remplacer:els garderPosition:YES champ:focus selection:selection];
    self.liste.enRemplacement = NO;
}

- (NSArray<Element *> *)elementsDe:(NSString *)p {
    if ([p isEqualToString:@"proc"]) return [self pageProcessus];
    if ([p isEqualToString:@"perf"]) return [self pagePerformances];
    if ([p isEqualToString:@"ports"]) return [self pagePorts];
    if ([p isEqualToString:@"disque"]) return [self pageStockage];
    if ([p isEqualToString:@"jour"]) return [self pageJournal];
    if ([p isEqualToString:@"r-cpu"]) return [self pageReglagesProcesseur];
    if ([p isEqualToString:@"r-ram"]) return [self pageReglagesMemoire];
    if ([p isEqualToString:@"r-fan"]) return [self pageVentilateurs];
    if ([p isEqualToString:@"r-apps"]) return [self pageApplications];
    return [self pageGeneral];
}

- (void)windowWillClose:(NSNotification *)n {
    [self appliquer];
    [self.minuteur invalidate];
    self.minuteur = nil;
    Barre *b = self.barre;
    Gestionnaire *moi = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [b fermerGestionnaire:moi]; });
}

// MARK: Barre latérale

- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return (NSInteger)self.entrees.count; }

- (CGFloat)tableView:(NSTableView *)t heightOfRow:(NSInteger)row {
    return self.entrees[row][@"section"] ? 32 : 36;
}

- (BOOL)tableView:(NSTableView *)t isGroupRow:(NSInteger)row { return self.entrees[row][@"section"] != nil; }

- (BOOL)tableView:(NSTableView *)t shouldSelectRow:(NSInteger)row { return self.entrees[row][@"id"] != nil; }

- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    NSDictionary *e = self.entrees[row];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, MAX(150, col.width), e[@"section"] ? 32 : 36)];
    if (e[@"section"]) {
        NSTextField *s = texte(e[@"section"], 12, NSFontWeightSemibold, C_TEXTE2);
        s.frame = NSMakeRect(8, 8, 200, 16);
        [v addSubview:s];
        return v;
    }
    Tuile *ti = tuile(e[@"sym"], e[@"c"], NO, 26);
    ti.frame = NSMakeRect(6, 5, 26, 26);
    [v addSubview:ti];
    NSTextField *n = texte(e[@"nom"], 14, NSFontWeightRegular, nil);
    n.frame = NSMakeRect(42, 9, 150, 18);
    [v addSubview:n];
    NSString *compte = [e[@"id"] isEqualToString:@"proc"] && self.nbProcessus ? milliers(self.nbProcessus)
                     : [e[@"id"] isEqualToString:@"ports"] && self.ports.count ? milliers(self.ports.count) : nil;
    if (compte) {
        NSTextField *c = texte(compte, 13, NSFontWeightRegular, C_TEXTE2);
        c.alignment = NSTextAlignmentRight;
        c.frame = NSMakeRect(v.frame.size.width - 76, 9, 60, 18);
        c.autoresizingMask = NSViewMinXMargin;
        [v addSubview:c];
    }
    return v;
}

- (void)tableViewSelectionDidChange:(NSNotification *)n {
    if (n.object != self.laterale) return;
    NSInteger r = self.laterale.selectedRow;
    if (r < 0 || r >= (NSInteger)self.entrees.count) return;
    NSString *id_ = self.entrees[r][@"id"];
    if (id_ && ![id_ isEqualToString:self.page]) [self allerA:id_];
}

- (void)filtrerLaterale:(NSSearchField *)s {
    NSString *q = s.stringValue.lowercaseString;
    if (!q.length) {
        self.entrees = [self toutesLesEntrees];
    } else {
        NSMutableArray *r = [NSMutableArray array];
        for (NSDictionary *e in [self toutesLesEntrees]) {
            if (e[@"id"] && [[e[@"nom"] lowercaseString] containsString:q]) [r addObject:e];
        }
        self.entrees = r;
    }
    [self.laterale reloadData];
    for (NSUInteger i = 0; i < self.entrees.count; i++) {
        if ([self.entrees[i][@"id"] isEqualToString:self.page]) {
            [self.laterale selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
        }
    }
}

// MARK: Outils de page

- (NSSearchField *)champRecherche:(NSString *)invite {
    NSSearchField *s = [NSSearchField new];
    s.placeholderString = invite;
    s.sendsSearchStringImmediately = YES;
    s.target = self;
    s.action = @selector(recherche:);
    [s.widthAnchor constraintEqualToConstant:250].active = YES;
    return s;
}

- (void)recherche:(id)s {
    if (self.liste.enRemplacement) return;
    if ([s isKindOfClass:NSSearchField.class]) {
        NSString *cle = [NSString stringWithFormat:@"%p", s], *texte = [(NSSearchField *)s stringValue];
        if (!self.dernieresRecherches) self.dernieresRecherches = [NSMutableDictionary dictionary];
        if ([self.dernieresRecherches[cle] isEqualToString:texte]) return;
        self.dernieresRecherches[cle] = texte;
    }
    [self reconstruire];
}

- (NSSegmentedControl *)segments:(NSArray<NSString *> *)titres choisi:(NSInteger)i action:(SEL)a {
    NSSegmentedControl *s = [NSSegmentedControl segmentedControlWithLabels:titres trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                     target:self action:a];
    s.selectedSegment = i;
    s.segmentStyle = NSSegmentStyleAutomatic;
    s.controlSize = NSControlSizeLarge;
    return s;
}

- (void)confirmer:(NSString *)message detail:(NSString *)detail bouton:(NSString *)bouton alors:(void (^)(void))alors {
    NSAlert *a = [NSAlert new];
    a.messageText = message;
    a.informativeText = detail ?: @"";
    [a addButtonWithTitle:bouton];
    [a addButtonWithTitle:T(@"Annuler")];
    if (self.fenetre.isVisible) {
        [a beginSheetModalForWindow:self.fenetre completionHandler:^(NSModalResponse r) {
            if (r == NSAlertFirstButtonReturn) alors();
        }];
    } else if ([a runModal] == NSAlertFirstButtonReturn) {
        alors();
    }
}

- (NSImage *)iconeApp:(NSString *)chemin {
    if (!chemin) return nil;
    NSImage *i = [self.icones objectForKey:chemin];
    if (!i) {
        i = [NSWorkspace.sharedWorkspace iconForFile:chemin];
        i.size = NSMakeSize(30, 30);
        [self.icones setObject:i forKey:chemin];
    }
    return i;
}

/// L'icône d'une app connue seulement par son nom (listes des paramètres).
- (NSImage *)iconeParNom:(NSString *)nom {
    if ([nom containsString:@"*"]) return nil;
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) {
        NSString *n = a.bundleURL.lastPathComponent.stringByDeletingPathExtension;
        if ([n caseInsensitiveCompare:nom] == NSOrderedSame || [a.localizedName caseInsensitiveCompare:nom] == NSOrderedSame) {
            return a.bundleURL ? [self iconeApp:a.bundleURL.path] : nil;
        }
    }
    for (NSString *dossier in @[@"/Applications", @"/System/Applications", @"/System/Applications/Utilities",
                                [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]]) {
        NSString *c = [[dossier stringByAppendingPathComponent:nom] stringByAppendingPathExtension:@"app"];
        if ([NSFileManager.defaultManager fileExistsAtPath:c]) return [self iconeApp:c];
    }
    return nil;
}

// MARK: - Processus

- (void)lireProcessus {
    if (self.lectureEnCours) return;
    self.lectureEnCours = YES;
    NSDictionary *statut = self.barre.statut ?: @{};
    NSMutableDictionary *gui = [NSMutableDictionary dictionary];          // pid -> app avec fenêtre
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) {
        if (a.activationPolicy == NSApplicationActivationPolicyRegular) gui[@(a.processIdentifier)] = a;
    }
    NSDictionary *disquePrec = [self.disquePrecedent copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *sortie = sortieDe(@"/bin/ps", @[@"-axo", @"pid=,uid=,pcpu=,rss=,comm="]) ?: @"";
        uid_t moi = getuid();
        double maintenant = NSDate.date.timeIntervalSince1970;
        NSMutableDictionary *nouveauDisque = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, GroupeProcessus *> *grp = [NSMutableDictionary dictionary];
        NSInteger total = 0;
        NSDictionary *freines = ({
            NSMutableDictionary *f = [NSMutableDictionary dictionary];
            for (id x in A(statut[@"freines"])) if (D(x)) f[@((int)N(x[@"pid"], -1))] = S(x[@"etat"]);
            f;
        });
        NSDictionary *listes = D(statut[@"listes"]);
        for (NSString *ligne in [sortie componentsSeparatedByString:@"\n"]) {
            NSScanner *sc = [NSScanner scannerWithString:ligne];
            int pid = 0, uid = 0;
            double cpu = 0, rss = 0;
            if (![sc scanInt:&pid] || ![sc scanInt:&uid] || ![sc scanDouble:&cpu] || ![sc scanDouble:&rss]) continue;
            NSString *chemin = [[ligne substringFromIndex:sc.scanLocation]
                                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!chemin.length) continue;
            total++;
            Processus *p = [Processus new];
            p.pid = pid; p.uid = uid; p.cpu = cpu; p.ramMo = rss / 1024.0; p.chemin = chemin;
            p.nom = nomLisible(chemin);
            p.disque = NAN;
            if (uid == (int)moi) {
                struct rusage_info_v2 ri;
                if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&ri) == 0) {
                    double octets = (double)(ri.ri_diskio_bytesread + ri.ri_diskio_byteswritten);
                    nouveauDisque[@(pid)] = @[@(octets), @(maintenant)];
                    NSArray *av = disquePrec[@(pid)];
                    if (av && maintenant > [av[1] doubleValue]) {
                        p.disque = MAX(0, (octets - [av[0] doubleValue]) / (maintenant - [av[1] doubleValue]));
                    }
                }
            }
            NSString *app = appDuChemin(chemin);
            BOOL apple = [chemin hasPrefix:@"/System/"] || [chemin hasPrefix:@"/usr/"] || [chemin hasPrefix:@"/sbin/"] ||
                         [chemin hasPrefix:@"/bin/"] || [chemin hasPrefix:@"/Library/Apple/"] || [p.nom hasPrefix:@"com.apple."];
            NSString *cle = app ?: [NSString stringWithFormat:@"pid:%d", pid];
            GroupeProcessus *g = grp[cle];
            if (!g) {
                g = [GroupeProcessus new];
                g.cle = cle;
                g.cheminApp = app;
                g.nom = app ? app.lastPathComponent.stringByDeletingPathExtension : p.nom;
                g.procs = [NSMutableArray array];
                g.systeme = uid != (int)moi || apple;
                grp[cle] = g;
            }
            [g.procs addObject:p];
            g.cpu += cpu;
            g.ramMo += p.ramMo;
            if (!isnan(p.disque)) g.disque += p.disque;
            if (uid != (int)moi) g.systeme = YES;
            if (!g.etat && freines[@(pid)]) g.etat = freines[@(pid)];
        }
        for (GroupeProcessus *g in grp.allValues) {
            for (Processus *p in g.procs) if (gui[@(p.pid)]) { g.guiPid = @(p.pid); break; }
            if (g.guiPid) g.systeme = NO;        // une app à fenêtre reste dans « Applications »
            if (!g.etat) {
                if (correspondA(g.procs.firstObject.nom, g.nom, A(listes[@"proteges"]))) g.etat = @"protege";
                else if (correspondA(g.procs.firstObject.nom, g.nom, A(listes[@"inutiles"]))) g.etat = @"inutile";
                else if (g.systeme) g.etat = @"systeme";
            }
        }
        NSArray *groupes = grp.allValues;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.lectureEnCours = NO;
            self.groupes = groupes;
            self.nbProcessus = total;
            [self.disquePrecedent removeAllObjects];
            [self.disquePrecedent addEntriesFromDictionary:nouveauDisque];
            [self.laterale reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.entrees.count)]
                                     columnIndexes:[NSIndexSet indexSetWithIndex:0]];
            if (([self.page isEqualToString:@"proc"] || [self.page isEqualToString:@"perf"]) && !self.liste.table.rowActionsVisible)
                [self reconstruire];
        });
    });
}

- (double)mesureDe:(GroupeProcessus *)g { return self.mesureProc == 0 ? g.cpu : (self.mesureProc == 1 ? g.ramMo : g.disque); }

- (NSString *)texteMesure:(double)v {
    if (self.mesureProc == 0) return [NSString stringWithFormat:T(@"%@ %%"), decimales(v, v < 10 ? 1 : 0)];
    if (self.mesureProc == 1) return taille(v);
    if (v < 1024) return v < 1 ? T(@"0 o/s") : [NSString stringWithFormat:T(@"%ld o/s"), lround(v)];
    if (v < 1048576) return [NSString stringWithFormat:T(@"%@ Ko/s"), decimales(v / 1024, 0)];
    return [NSString stringWithFormat:T(@"%@ Mo/s"), decimales(v / 1048576, 1)];
}

- (double)echelleMesure:(double)v {
    if (self.mesureProc == 0) return v / 100.0;
    if (self.mesureProc == 1) return v / MAX(1, N(D(self.barre.statut[@"ram"])[@"total_go"], 16) * 1024) * 4;
    return v / 5e6;
}

- (NSString *)sousTitreGroupe:(GroupeProcessus *)g couleur:(NSColor **)c {
    NSMutableArray *bouts = [NSMutableArray array];
    if (g.procs.count > 1) [bouts addObject:[NSString stringWithFormat:T(@"%lu processus"), (unsigned long)g.procs.count]];
    NSString *desc = g.procs.count == 1 ? descriptionsMacOS()[g.procs.firstObject.nom] : nil;
    if (desc && g.systeme) [bouts addObject:desc];
    *c = nil;
    NSDictionary *etats = @{@"ralenti": @[T(@"ralenti par Gardien"), NSColor.systemOrangeColor],
                            @"plafonne": @[T(@"limité par Gardien"), NSColor.systemOrangeColor],
                            @"protege": @[T(@"protégé"), NSColor.systemGreenColor],
                            T(@"inutile"): @[T(@"inutile"), NSColor.systemRedColor],
                            @"systeme": @[T(@"système"), C_TEXTE2],
                            @"limite": @[T(@"limité par vous"), NSColor.systemIndigoColor]};
    NSArray *e = [self limitePour:g.nom] && !g.systeme ? etats[@"limite"] : (g.etat ? etats[g.etat] : nil);
    if (e) { [bouts addObject:e[0]]; *c = e[1]; }
    if (self.mesureProc != 1 && g.ramMo >= 300) [bouts addObject:[NSString stringWithFormat:T(@"%@ de mémoire"), taille(g.ramMo)]];
    return [bouts componentsJoinedByString:@" · "];
}

- (Element *)rangGroupe:(GroupeProcessus *)g {
    NSColor *cs = nil;
    Element *e = elRang(joliNom(g.nom), [self sousTitreGroupe:g couleur:&cs]);
    e.couleurSous = cs;
    if (g.cheminApp) e.icone = [self iconeApp:g.cheminApp];
    else { e.symbole = g.systeme ? @"apple.logo" : @"gearshape.fill"; e.couleurSymbole = NSColor.systemGrayColor; }
    double v = [self mesureDe:g];
    e.valeur = isnan(v) ? @"–" : [self texteMesure:v];
    e.valeurForte = !isnan(v) && [self echelleMesure:v] >= 0.05;
    e.barre = isnan(v) ? -1 : [self echelleMesure:v];
    BOOL alerte = [g.etat isEqualToString:@"ralenti"] || [g.etat isEqualToString:@"plafonne"];
    e.couleurBarre = alerte ? NSColor.systemOrangeColor : NSColor.systemBlueColor;
    e.chevron = g.procs.count > 1;
    __weak Gestionnaire *f = self;
    NSString *cle = g.cle;
    if (g.procs.count > 1) e.clic = ^{
        if ([f.deplies containsObject:cle]) [f.deplies removeObject:cle]; else [f.deplies addObject:cle];
        [f reconstruire];
    };
    if (!g.systeme) {
        NSString *nom = g.nom;
        NSNumber *gp = g.guiPid;
        NSArray *pids = [g.procs valueForKey:@"pid"];
        NSString *cheminApp = g.cheminApp;
        NSString *usage = [NSString stringWithFormat:TN((long)g.procs.count, @"%@ processus · %@ de processeur · %@ de mémoire en ce moment", nil),
                           milliers(g.procs.count), pourcent(g.cpu), taille(g.ramMo)];
        e.actions = ^NSArray *{
            return @[actionGlisse(T(@"Limiter"), NSColor.systemIndigoColor, NO, ^{ [f ouvrirLimite:nom icone:[f iconeApp:cheminApp] usage:usage]; }),
                     actionGlisse(T(@"Protéger"), NSColor.systemOrangeColor, NO, ^{ [f.barre lancerGardien:@[@"proteger", nom] ensuite:nil]; }),
                     actionGlisse(T(@"Fermer"), NSColor.systemRedColor, YES, ^{ fermerProcessus(gp, pids); })];
        };
        e.menu = ^(NSMenu *m) {
            [m addItem:itemMenu(T(@"Limiter…"), @"gauge.with.dots.needle.33percent", ^{ [f ouvrirLimite:nom icone:[f iconeApp:cheminApp] usage:usage]; })];
            [m addItem:itemMenu([NSString stringWithFormat:T(@"Fermer %@"), joliNom(nom)], @"xmark.circle", ^{ fermerProcessus(gp, pids); })];
            [m addItem:itemMenu(T(@"Protéger"), @"checkmark.shield", ^{ [f.barre lancerGardien:@[@"proteger", nom] ensuite:nil]; })];
            [m addItem:itemMenu(T(@"Marquer inutile"), @"trash", ^{ [f.barre lancerGardien:@[@"inutile", nom] ensuite:nil]; })];
            if (cheminApp) {
                [m addItem:NSMenuItem.separatorItem];
                [m addItem:itemMenu(T(@"Afficher dans le Finder"), @"folder", ^{
                    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:cheminApp]]];
                })];
            }
        };
    }
    return e;
}

- (NSView *)graphiqueHeure {
    // la dernière heure en 20 barres de 3 minutes (historique de l'icône), sinon les dernières minutes
    NSArray *hist = self.barre.historique ?: @[];
    double maintenant = NSDate.date.timeIntervalSince1970;
    NSMutableArray<NSNumber *> *barres = [NSMutableArray array];
    NSString *titre = T(@"Processeur, dernière heure");
    NSArray *etiquettes;
    NSMutableArray *recents = [NSMutableArray array];
    for (NSDictionary *h in hist) if (maintenant - N(h[@"t"], 0) <= 3600 && NumOuNil(h[@"cpu"])) [recents addObject:h];
    if (recents.count >= 6) {
        for (int k = 0; k < 20; k++) {
            double debut = maintenant - 3600 + k * 180, somme = 0;
            int n = 0;
            for (NSDictionary *h in recents) {
                double t = N(h[@"t"], 0);
                if (t >= debut && t < debut + 180) { somme += N(h[@"cpu"], 0); n++; }
            }
            [barres addObject:n ? @(somme / n) : @(-1)];
        }
        etiquettes = @[heure(maintenant - 3600), heure(maintenant - 1800), heure(maintenant)];
    } else {
        titre = T(@"Processeur, dernières minutes");
        NSArray *h5 = A(D(self.barre.statut[@"cpu"])[@"hist"]);
        NSUInteger debut = h5.count > 20 ? h5.count - 20 : 0;
        for (NSUInteger i = debut; i < h5.count; i++) [barres addObject:@(N(h5[i], 0))];
        etiquettes = @[[NSString stringWithFormat:T(@"il y a %lu s"), (unsigned long)(h5.count - debut) * 5], @"", T(@"maintenant")];
    }
    double somme = 0;
    int n = 0;
    double pic = -1;
    for (NSNumber *b in barres) if (b.doubleValue >= 0) { somme += b.doubleValue; n++; pic = MAX(pic, b.doubleValue); }
    double moyenne = n ? somme / n : 0;
    double actuel = N(D(self.barre.statut[@"cpu"])[@"total"], NAN);
    Dessin *d = [Dessin new];
    d.dessin = ^(NSRect b) {
        [C_CARTE setFill];
        [[NSBezierPath bezierPathWithRoundedRect:b xRadius:12 yRadius:12] fill];
        ecrire(titre, NSMakePoint(16, 14), [NSFont systemFontOfSize:13 weight:NSFontWeightMedium], C_TEXTE2);
        NSString *gros = isnan(actuel) ? @"–" : pourcent(actuel);
        NSFont *fg = arrondie(28, NSFontWeightBold);
        ecrire(gros, NSMakePoint(16, 32), fg, nil);
        CGFloat wg = [gros sizeWithAttributes:@{NSFontAttributeName: fg}].width;
        ecrire(T(@"maintenant"), NSMakePoint(16 + wg + 6, 44), [NSFont systemFontOfSize:13 weight:NSFontWeightMedium], C_TEXTE2);
        NSRect zone = NSMakeRect(16, 78, b.size.width - 32, 92);
        CGFloat pas = zone.size.width / MAX(1, barres.count), larg = pas * 0.72;
        for (NSUInteger i = 0; i < barres.count; i++) {
            double v = barres[i].doubleValue;
            if (v < 0) continue;
            CGFloat h = MAX(3, MIN(1, v / 100.0) * zone.size.height);
            NSRect r = NSMakeRect(zone.origin.x + i * pas + (pas - larg) / 2, NSMaxY(zone) - h, larg, h);
            BOOL fort = v == pic && pic > moyenne * 1.6 && pic > 30;
            [(fort ? NSColor.systemOrangeColor : NSColor.systemBlueColor) setFill];
            [[NSBezierPath bezierPathWithRoundedRect:r xRadius:MIN(4, larg / 2) yRadius:MIN(4, larg / 2)] fill];
        }
        [C_SEPARATEUR setFill];
        NSRectFill(NSMakeRect(zone.origin.x, NSMaxY(zone), zone.size.width, 0.5));
        if (n) {
            CGFloat y = NSMaxY(zone) - moyenne / 100.0 * zone.size.height;
            NSBezierPath *m = [NSBezierPath bezierPath];
            [m moveToPoint:NSMakePoint(zone.origin.x, y)];
            [m lineToPoint:NSMakePoint(NSMaxX(zone), y)];
            CGFloat tirets[] = {4, 3};
            [m setLineDash:tirets count:2 phase:0];
            [[NSColor.labelColor colorWithAlphaComponent:0.4] setStroke];
            [m stroke];
            NSString *t = [NSString stringWithFormat:T(@"moyenne %@"), pourcent(moyenne)];
            NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:10.5], NSForegroundColorAttributeName: C_TEXTE2};
            NSSize ts = [t sizeWithAttributes:a];
            NSRect fondT = NSMakeRect(NSMaxX(zone) - ts.width - 8, y - ts.height - 4, ts.width + 8, ts.height + 2);
            [C_CARTE setFill];
            [[NSBezierPath bezierPathWithRoundedRect:fondT xRadius:4 yRadius:4] fill];
            [t drawAtPoint:NSMakePoint(fondT.origin.x + 4, fondT.origin.y + 1) withAttributes:a];
        }
        NSFont *fe = [NSFont systemFontOfSize:11];
        ecrire(etiquettes[0], NSMakePoint(zone.origin.x, NSMaxY(zone) + 5), fe, C_TEXTE2);
        ecrireCentre(etiquettes[1], NSMidX(zone), NSMaxY(zone) + 5, fe, C_TEXTE2);
        NSDictionary *a = @{NSFontAttributeName: fe};
        ecrire(etiquettes[2], NSMakePoint(NSMaxX(zone) - [etiquettes[2] sizeWithAttributes:a].width, NSMaxY(zone) + 5), fe, C_TEXTE2);
    };
    return d;
}

- (NSArray<Element *> *)pageProcessus {
    NSMutableArray *els = [NSMutableArray array];
    NSInteger freines = 0;
    for (GroupeProcessus *g in self.groupes) {
        if ([g.etat isEqualToString:@"ralenti"] || [g.etat isEqualToString:@"plafonne"]) freines++;
    }
    NSString *sous = self.nbProcessus ? [NSString stringWithFormat:TN(self.nbProcessus, @"%@ processus%@", nil), milliers(self.nbProcessus),
                                         freines ? [NSString stringWithFormat:T(@" · Gardien en ralentit %ld"), (long)freines] : @""]
                                      : T(@"Lecture des processus…");
    [els addObject:elTitre(T(@"Processus"), sous)];
    if (!self.segProc) {
        self.segProc = [self segments:@[T(@"Processeur"), T(@"Mémoire"), T(@"Disque")] choisi:0 action:@selector(changerMesure:)];
        self.rechProc = [self champRecherche:T(@"Rechercher une app")];
    }
    [els addObject:elVue(barreOutils(@[self.segProc, self.rechProc]), 44)];
    [els addObject:elVue([self graphiqueHeure], 196)];

    NSString *q = self.rechProc.stringValue.lowercaseString;
    NSArray *tries = [self.groupes sortedArrayUsingComparator:^NSComparisonResult(GroupeProcessus *a, GroupeProcessus *b) {
        double va = [self mesureDe:a], vb = [self mesureDe:b];
        if (isnan(va)) va = -1;
        if (isnan(vb)) vb = -1;
        return va > vb ? NSOrderedAscending : (va < vb ? NSOrderedDescending : [a.nom compare:b.nom]);
    }];
    NSArray *sections = @[@[T(@"Applications"), @"app"], @[T(@"En arrière-plan"), @"fond"], @[@"macOS", @"sys"]];
    for (NSArray *sec in sections) {
        NSMutableArray *rangs = [NSMutableArray array];
        NSUInteger compte = 0;
        for (GroupeProcessus *g in tries) {
            NSString *type = g.guiPid ? @"app" : (g.systeme ? @"sys" : @"fond");
            if (![type isEqualToString:sec[1]]) continue;
            if (q.length && ![g.nom.lowercaseString containsString:q] && ![joliNom(g.nom).lowercaseString containsString:q]) continue;
            compte++;
            if ([sec[1] isEqualToString:@"sys"] && !q.length && compte > 12) continue;   // les plus actifs seulement
            if ([sec[1] isEqualToString:@"fond"] && !q.length && compte > 15) continue;
            [rangs addObject:[self rangGroupe:g]];
            if ([self.deplies containsObject:g.cle]) {
                NSArray *ps = [g.procs sortedArrayUsingComparator:^NSComparisonResult(Processus *a, Processus *b) {
                    double va = self.mesureProc == 0 ? a.cpu : (self.mesureProc == 1 ? a.ramMo : a.disque);
                    double vb = self.mesureProc == 0 ? b.cpu : (self.mesureProc == 1 ? b.ramMo : b.disque);
                    return (isnan(va) ? -1 : va) > (isnan(vb) ? -1 : vb) ? NSOrderedAscending : NSOrderedDescending;
                }];
                for (Processus *p in ps) {
                    Element *s = elRang(p.nom, [NSString stringWithFormat:@"PID %d", p.pid]);
                    s.retrait = 1;
                    double v = self.mesureProc == 0 ? p.cpu : (self.mesureProc == 1 ? p.ramMo : p.disque);
                    s.valeur = isnan(v) ? @"–" : [self texteMesure:v];
                    pid_t pid = p.pid;
                    s.actions = ^NSArray *{ return @[actionGlisse(T(@"Fermer"), NSColor.systemRedColor, YES, ^{ kill(pid, SIGTERM); })]; };
                    s.menu = ^(NSMenu *m) {
                        [m addItem:itemMenu(T(@"Fermer ce processus"), @"xmark.circle", ^{ kill(pid, SIGTERM); })];
                        [m addItem:itemMenu(T(@"Copier le PID"), @"doc.on.doc", ^{
                            [NSPasteboard.generalPasteboard clearContents];
                            [NSPasteboard.generalPasteboard setString:[NSString stringWithFormat:@"%d", pid] forType:NSPasteboardTypeString];
                        })];
                    };
                    [rangs addObject:s];
                }
            }
        }
        if (!rangs.count) continue;
        NSString *titre = [sec[1] isEqualToString:@"sys"] && compte > 12 && !q.length
            ? [NSString stringWithFormat:T(@"macOS : les 12 plus actifs sur %lu"), (unsigned long)compte]
            : [NSString stringWithFormat:@"%@ (%lu)", sec[0], (unsigned long)compte];
        [els addObject:elEntete(titre)];
        [els addObjectsFromArray:rangs];
    }
    if (self.groupes.count) {
        [els addObject:elPied(T(@"Glissez une ligne vers la gauche avec deux doigts pour fermer ou protéger l'app, ou faites un "
                                @"clic droit. Gardien ne touche jamais aux processus de macOS."))];
    }
    return els;
}

- (void)changerMesure:(NSSegmentedControl *)s {
    self.mesureProc = s.selectedSegment;
    [self reconstruire];
}

// MARK: - Performances

/// Série pour la période choisie : 0 maintenant (statut, 5 s), 1 une heure, 2 vingt-quatre heures (historique).
- (NSArray<NSNumber *> *)serie:(NSString *)cle periode:(NSInteger)periode {
    if (periode == 0) {
        if ([cle isEqualToString:@"cpu"]) return A(D(self.barre.statut[@"cpu"])[@"hist"]);
        if ([cle isEqualToString:@"ram"]) return A(D(self.barre.statut[@"ram"])[@"hist"]);
        if ([cle isEqualToString:@"temp"]) {
            NSMutableArray *r = [NSMutableArray array];
            for (NSNumber *t in self.barre.histTemp) [r addObject:@(echelleTemperature(t.doubleValue))];
            return r;
        }
    }
    double duree = periode == 1 ? 3600 : 86400, pas = periode == 1 ? 60 : 1800;
    double maintenant = NSDate.date.timeIntervalSince1970;
    NSMutableArray *r = [NSMutableArray array];
    for (double debut = maintenant - duree; debut < maintenant; debut += pas) {
        double s = 0;
        int n = 0;
        for (NSDictionary *h in self.barre.historique) {
            double t = N(h[@"t"], 0);
            NSNumber *v = NumOuNil(h[cle]);
            if (v && t >= debut && t < debut + pas) { s += v.doubleValue; n++; }
        }
        if (n) [r addObject:@([cle isEqualToString:@"temp"] ? echelleTemperature(s / n) : s / n)];
    }
    return r;
}

/// L'app (hors macOS et hors Gardien) qui consomme le plus de processeur, ou de mémoire.
- (GroupeProcessus *)plusGourmand:(BOOL)memoire {
    GroupeProcessus *m = nil;
    for (GroupeProcessus *g in self.groupes) {
        if (g.systeme || [g.cheminApp hasSuffix:@"/Gardien.app"] || [g.nom isEqualToString:@"GardienBarre"]) continue;
        double v = memoire ? g.ramMo : g.cpu, vm = memoire ? m.ramMo : m.cpu;
        if (!m || v > vm) m = g;
    }
    return m;
}

/// Ligne d'action en bas d'une carte : séparateur + texte (dessinés), la capsule est posée par `disposition`.
static void dessinerAction(NSRect b, NSAttributedString *texte, CGFloat largeurCapsule) {
    CGFloat y = b.size.height - 46;
    [C_SEPARATEUR setFill];
    NSRectFill(NSMakeRect(16, y, b.size.width - 32, 0.5));
    [texte drawWithRect:NSMakeRect(16, y + 13, b.size.width - 32 - largeurCapsule - 10, 18)
                options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine];
}

static NSAttributedString *phraseAction(NSString *avant, NSString *gras, NSString *apres) {
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:avant
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: C_TEXTE2}];
    if (gras.length) [t appendAttributedString:[[NSAttributedString alloc] initWithString:gras
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: NSColor.labelColor}]];
    if (apres.length) [t appendAttributedString:[[NSAttributedString alloc] initWithString:apres
        attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: C_TEXTE2}]];
    return t;
}

/// Variante pour les cartes étroites : texte sur toute la largeur, puis un bouton pleine largeur.
static void dessinerActionLarge(NSRect b, NSAttributedString *texte) {
    CGFloat y = b.size.height - 76;
    [C_SEPARATEUR setFill];
    NSRectFill(NSMakeRect(16, y, b.size.width - 32, 0.5));
    [texte drawWithRect:NSMakeRect(16, y + 9, b.size.width - 32, 18)
                options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine];
}

static void poserEnBasLarge(Dessin *d, NSView *v) {
    [d addSubview:v];
    d.disposition = ^(NSRect b) { v.frame = NSMakeRect(16, b.size.height - 42, b.size.width - 32, 28); };
}

static Dessin *carte(void (^dessin)(NSRect)) {
    Dessin *d = [Dessin new];
    d.dessin = dessin;
    return d;
}

static void poserEnBas(Dessin *d, NSView *v) {
    [d addSubview:v];
    d.disposition = ^(NSRect b) {
        NSSize s = v.frame.size;
        v.frame = NSMakeRect(b.size.width - 16 - s.width, b.size.height - 46 + (46 - s.height) / 2, s.width, s.height);
    };
}

- (NSView *)grilleWidgets {
    __weak Gestionnaire *f = self;
    NSDictionary *st = self.barre.statut ?: @{};
    BOOL perime = self.barre.perime;
    NSDictionary *cpu = D(st[@"cpu"]), *ram = D(st[@"ram"]), *disque = D(st[@"disque"]), *vent = D(st[@"ventilateurs"]);
    NSInteger periode = self.segPerf.selectedSegment;
    NSArray *sCpu = [self serie:@"cpu" periode:periode], *sRam = [self serie:@"ram" periode:periode];
    double total = perime ? NAN : N(cpu[@"total"], NAN);
    double temp = self.barre.temperature;
    double loads[3] = {0, 0, 0};
    getloadavg(loads, 3);
    double charge = loads[0];
    NSInteger nbProc = self.nbProcessus;
    NSFont *gros = arrondie(30, NSFontWeightBold), *unite = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    NSFont *phrase = [NSFont systemFontOfSize:12];
    GroupeProcessus *actif = [self plusGourmand:NO], *lourd = [self plusGourmand:YES];

    // processeur : anneau + courbe + « le plus actif » -> Limiter…
    Niveau nc = isnan(total) ? NiveauInconnu : niveauCPU(total, cpu);
    NSString *etat = nc == NiveauOk ? @"normal" : nc == NiveauHaut ? T(@"chargé") : nc == NiveauSature ? T(@"saturé") : @"";
    Capsule *limiter = nil;
    if (actif) {
        NSString *nom = actif.nom, *chemin = actif.cheminApp;
        NSString *usage = [NSString stringWithFormat:T(@"%@ de processeur · %@ de mémoire en ce moment"), pourcent(actif.cpu), taille(actif.ramMo)];
        limiter = [Capsule avec:T(@"Limiter…") teinte:NSColor.systemBlueColor clic:^{
            [f ouvrirLimite:nom icone:[f iconeApp:chemin] usage:usage];
        }];
    }
    CGFloat lLim = limiter.frame.size.width;
    Dessin *cCpu = carte(^(NSRect b) {
        NSRect z = dessinerWidget(b, T(@"Processeur"), @"cpu", NSColor.systemBlueColor, etat, couleur(nc));
        NSPoint c = NSMakePoint(z.origin.x + 50, z.origin.y + 48);
        NSColor *piste = [NSColor.systemBlueColor colorWithAlphaComponent:0.22];
        arcDegrade(c, 40, 12, 0, 360, @[piste, piste]);
        if (!isnan(total) && total > 0.5)
            arcDegrade(c, 40, 12, -90, -90 + 360 * MIN(100, total) / 100, @[NSColor.systemTealColor, NSColor.systemBlueColor]);
        ecrireCentre(isnan(total) ? @"–" : pourcent(total), c.x, c.y - 14, arrondie(22, NSFontWeightBold), nil);
        dessinerCourbe(sCpu, NSMakeRect(z.origin.x + 112, z.origin.y + 2, z.size.width - 112, 92), NSColor.systemBlueColor);
        ecrire([NSString stringWithFormat:TN(nbProc, @"%@ processus · charge moyenne %@", nil), nbProc ? milliers(nbProc) : @"–", decimales(charge, 2)],
               NSMakePoint(z.origin.x, z.origin.y + 104), phrase, C_TEXTE2);
        dessinerAction(b, actif ? phraseAction(T(@"Le plus actif : "), joliNom(actif.nom), [@" " stringByAppendingString:pourcent(actif.cpu)])
                                : phraseAction(T(@"Lecture des processus…"), nil, nil), lLim);
    });
    if (limiter) poserEnBas(cCpu, limiter);

    // mémoire : occupation + courbe + « la plus grosse » -> Fermer
    Capsule *fermer = nil;
    if (lourd) {
        NSString *nom = lourd.nom;
        NSNumber *gp = lourd.guiPid;
        NSArray *pids = [lourd.procs valueForKey:@"pid"];
        fermer = [Capsule avec:T(@"Fermer") teinte:NSColor.systemRedColor clic:^{
            [f confirmer:[NSString stringWithFormat:T(@"Fermer %@ ?"), joliNom(nom)]
                  detail:T(@"L'app peut vous proposer d'enregistrer avant de quitter.") bouton:T(@"Fermer")
                   alors:^{ fermerProcessus(gp, pids); }];
        }];
    }
    Dessin *cRam = carte(^(NSRect b) {
        NSRect z = dessinerWidget(b, T(@"Mémoire"), @"memorychip", NSColor.systemPurpleColor, nil, nil);
        NSString *occ = ram ? decimales(N(ram[@"utilise_go"], 0), 1) : @"–";
        ecrire(occ, NSMakePoint(z.origin.x, z.origin.y - 6), gros, nil);
        ecrire([NSString stringWithFormat:T(@"sur %@ Go"), decimales(N(ram[@"total_go"], 0), 0)],
               NSMakePoint(z.origin.x + [occ sizeWithAttributes:@{NSFontAttributeName: gros}].width + 6, z.origin.y + 8), unite, C_TEXTE2);
        dessinerCourbe(sRam, NSMakeRect(z.origin.x, z.origin.y + 36, z.size.width, 32), NSColor.systemPurpleColor);
        Niveau nr = niveauDe(S(ram[@"etat"]));
        NSString *pression = nr == NiveauSature ? T(@"élevée") : nr == NiveauHaut ? T(@"moyenne") : T(@"faible");
        NSMutableAttributedString *ph = [[NSMutableAttributedString alloc] initWithString:T(@"Pression ")
            attributes:@{NSFontAttributeName: phrase, NSForegroundColorAttributeName: C_TEXTE2}];
        [ph appendAttributedString:[[NSAttributedString alloc] initWithString:pression
            attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold], NSForegroundColorAttributeName: couleur(nr)}]];
        [ph drawAtPoint:NSMakePoint(z.origin.x, z.origin.y + 74)];
        dessinerActionLarge(b, lourd ? phraseAction(T(@"La plus grosse : "), joliNom(lourd.nom), [@" · " stringByAppendingString:taille(lourd.ramMo)])
                                     : phraseAction(T(@"Lecture des processus…"), nil, nil));
    });
    if (fermer) {
        fermer.titre = [NSString stringWithFormat:T(@"Fermer %@"), joliNom(lourd.nom)];
        poserEnBasLarge(cRam, fermer);
    }

    // température : cadran avec piste
    Dessin *cTemp = carte(^(NSRect b) {
        NSRect z = dessinerWidget(b, T(@"Température"), @"thermometer.medium", NSColor.systemOrangeColor, nil, nil);
        NSPoint ct = NSMakePoint(NSMidX(b), z.origin.y + 66);
        NSColor *piste = [NSColor.systemGrayColor colorWithAlphaComponent:0.25];
        arcDegrade(ct, 56, 11, 150, 390, @[piste, piste]);
        arcDegrade(ct, 56, 11, 150, 390, @[NSColor.systemGreenColor, NSColor.systemYellowColor, NSColor.systemOrangeColor, NSColor.systemRedColor]);
        if (!isnan(temp)) {
            double a = (150 + 240 * echelleTemperature(temp) / 100) * M_PI / 180;
            NSRect m = NSMakeRect(ct.x + 56 * cos(a) - 8.5, ct.y + 56 * sin(a) - 8.5, 17, 17);
            NSBezierPath *mp = [NSBezierPath bezierPathWithOvalInRect:m];
            [C_CARTE setFill];
            [mp fill];
            [NSColor.labelColor setStroke];
            mp.lineWidth = 3.5;
            [mp stroke];
        }
        ecrireCentre(isnan(temp) ? @"–" : [NSString stringWithFormat:@"%ld°", lround(temp)], ct.x, ct.y - 16, arrondie(28, NSFontWeightBold), nil);
        NSString *t = isnan(temp) ? T(@"Indisponible sur ce Mac.") : temp < 50 ? T(@"Frais.") : temp < 75 ? T(@"Tiède.") : temp < 90 ? T(@"Chaud.") : T(@"Très chaud.");
        ecrireCentre([t stringByAppendingString:isnan(temp) ? @"" : T(@" Le Mac se bride vers 100 °C.")], ct.x, b.size.height - 30, phrase, C_TEXTE2);
    });

    // ventilateurs : vitesse + Auto / Modéré / Fort / Max directement
    int nbVentilos = nombreVentilateurs();
    NSMutableArray *vitesses = [NSMutableArray array], *maxis = [NSMutableArray array];
    for (int i = 0; i < nbVentilos; i++) {
        [vitesses addObject:@(ventilateur(i, "Ac"))];
        [maxis addObject:@(ventilateur(i, "Mx"))];
    }
    BOOL installe = [vent[@"installe"] boolValue];
    BOOL manuel = [S(vent[@"mode"]) isEqualToString:@"manuel"] && installe;
    double trMin = N(vent[@"tr_min"], 0), vmin, vmax, modere, fort;
    limitesVentilateurs(&vmin, &vmax);
    paliersVentilateurs(&modere, &fort);
    NSView *commande = nil;
    if (nbVentilos && installe) {
        Pastilles *p = [Pastilles new];
        p.egales = YES;
        p.teinte = NSColor.systemTealColor;
        p.titres = @[@"Auto", T(@"Modéré"), T(@"Fort"), @"Max"];
        p.choisie = !manuel ? 0 : fabs(trMin - modere) < 1 ? 1 : fabs(trMin - fort) < 1 ? 2 : trMin >= vmax - 60 ? 3 : -1;
        NSArray *valeurs = @[@"auto", [NSString stringWithFormat:@"%ld", lround(modere)], [NSString stringWithFormat:@"%ld", lround(fort)],
                             [NSString stringWithFormat:@"%ld", lround(vmax)]];
        p.change = ^(NSInteger i) { [f.barre lancerGardien:@[@"ventilateurs", valeurs[i]] ensuite:nil]; };
        commande = p;
    } else if (nbVentilos) {
        commande = [Capsule avec:T(@"Installer le réglage…") teinte:NSColor.systemTealColor clic:^{ [f allerA:@"r-fan"]; }];
    }
    Dessin *cVent = carte(^(NSRect b) {
        NSRect z = dessinerWidget(b, T(@"Ventilateurs"), @"fan", NSColor.systemTealColor,
                                  nbVentilos ? (manuel ? T(@"manuel") : @"auto") : nil, NSColor.systemTealColor);
        if (!nbVentilos) {
            ecrireBloc(T(@"Ce Mac n'a pas de ventilateur."), NSMakeRect(z.origin.x, z.origin.y, z.size.width, 40), phrase, C_TEXTE2);
            return;
        }
        double maxi = 0;
        for (NSNumber *v in vitesses) maxi = MAX(maxi, v.doubleValue);
        NSString *nv = milliers(maxi);
        ecrire(nv, NSMakePoint(z.origin.x, z.origin.y - 6), gros, nil);
        ecrire(T(@"tr/min"), NSMakePoint(z.origin.x + [nv sizeWithAttributes:@{NSFontAttributeName: gros}].width + 6, z.origin.y + 8), unite, C_TEXTE2);
        for (int i = 0; i < nbVentilos; i++) {
            NSRect pr = NSMakeRect(z.origin.x, z.origin.y + 40 + i * 13, z.size.width, 6);
            [C_PISTE setFill];
            [[NSBezierPath bezierPathWithRoundedRect:pr xRadius:3 yRadius:3] fill];
            double fr_ = MAX(0.04, MIN(1, [vitesses[i] doubleValue] / MAX(1, [maxis[i] doubleValue])));
            [NSColor.systemTealColor setFill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(pr.origin.x, pr.origin.y, pr.size.width * fr_, 6) xRadius:3 yRadius:3] fill];
        }
        NSString *expl = manuel ? [NSString stringWithFormat:T(@"Au moins %@ tr/min."), milliers(trMin)] : T(@"Gérés par macOS.");
        ecrire(expl, NSMakePoint(z.origin.x, z.origin.y + 46 + nbVentilos * 13), phrase, C_TEXTE2);
    });
    if (commande) {
        [cVent addSubview:commande];
        NSView *cm = commande;
        cVent.disposition = ^(NSRect b) {
            if ([cm isKindOfClass:Pastilles.class]) cm.frame = NSMakeRect(16, b.size.height - 44, b.size.width - 32, 28);
            else cm.frame = NSMakeRect(16, b.size.height - 44, cm.frame.size.width, 24);
        };
    }

    // stockage : place libre + « libérable » -> page Stockage
    NSNumber *libre = NumOuNil(disque[@"libre_go"]), *tot = NumOuNil(disque[@"total_go"]);
    Niveau nd = niveauDe(S(disque[@"etat"]));
    double liberable = N(self.analyse[@"liberable"], -1);
    Capsule *liberer = [Capsule avec:T(@"Libérer de l'espace") teinte:NSColor.systemBlueColor clic:^{ [f allerA:@"disque"]; }];
    BOOL analyseEnCours = self.analyseEnCours;
    Dessin *cDisque = carte(^(NSRect b) {
        NSRect z = dessinerWidget(b, T(@"Stockage"), @"internaldrive", NSColor.systemGrayColor,
                                  nd == NiveauSature ? T(@"presque plein") : nd == NiveauHaut ? T(@"bientôt plein") : nil, couleur(nd));
        NSString *nl = libre ? decimales(libre.doubleValue, 0) : @"–";
        ecrire(nl, NSMakePoint(z.origin.x, z.origin.y - 6), gros, nil);
        ecrire(T(@"Go disponibles"), NSMakePoint(z.origin.x + [nl sizeWithAttributes:@{NSFontAttributeName: gros}].width + 6, z.origin.y + 8), unite, C_TEXTE2);
        NSRect pr = NSMakeRect(z.origin.x, z.origin.y + 42, z.size.width, 10);
        [C_PISTE setFill];
        [[NSBezierPath bezierPathWithRoundedRect:pr xRadius:5 yRadius:5] fill];
        if (libre && tot.doubleValue > 0) {
            double fr_ = MAX(0, MIN(1, 1 - libre.doubleValue / tot.doubleValue));
            NSGradient *gr = nd == NiveauOk ? [[NSGradient alloc] initWithStartingColor:NSColor.systemBlueColor endingColor:NSColor.systemTealColor]
                                            : [[NSGradient alloc] initWithStartingColor:NSColor.systemOrangeColor endingColor:NSColor.systemRedColor];
            [gr drawInBezierPath:[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(pr.origin.x, pr.origin.y, pr.size.width * fr_, 10) xRadius:5 yRadius:5] angle:0];
            ecrire([NSString stringWithFormat:T(@"%ld Go utilisés sur %ld"), lround(tot.doubleValue - libre.doubleValue), lround(tot.doubleValue)],
                   NSMakePoint(z.origin.x, z.origin.y + 60), phrase, C_TEXTE2);
        }
        NSAttributedString *t = liberable > 0.05 ? phraseAction(@"", [NSString stringWithFormat:T(@"%@ Go"), decimales(liberable, liberable < 10 ? 1 : 0)],
                                                                T(@" peuvent être libérés"))
                                                 : phraseAction(analyseEnCours ? T(@"Analyse du disque…") : T(@"Voir ce qui prend de la place"), nil, nil);
        dessinerActionLarge(b, t);
    });
    poserEnBasLarge(cDisque, liberer);

    Grille *g = [Grille new];
    g.cartes = nbVentilos ? @[cCpu, cRam, cTemp, cVent, cDisque] : @[cCpu, cRam, cTemp, cDisque];
    for (NSView *c in g.cartes) [g addSubview:c];
    return g;
}

/// Ce qui s'est passé aujourd'hui, en phrases.
- (NSArray<Element *> *)apercuDuJour {
    [self lireJournal:NO];
    NSString *aujourdhui = ({ NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyy-MM-dd"; [f stringFromDate:NSDate.date]; });
    NSMutableDictionary<NSString *, NSNumber *> *parNom = [NSMutableDictionary dictionary];
    NSInteger ralentis = 0, fermes = 0;
    for (NSDictionary *e in self.evenements) {
        if (![e[@"date"] isEqualToString:aujourdhui]) continue;
        if ([e[@"type"] isEqualToString:@"ralenti"] || [e[@"type"] isEqualToString:@"plafonne"]) {
            ralentis++;
            NSString *n = [e[@"nom"] length] ? e[@"nom"] : e[@"titre"];
            parNom[n] = @(parNom[n].integerValue + 1);
        }
        if ([e[@"type"] isEqualToString:@"ferme"]) fermes++;
    }
    NSMutableArray *els = [NSMutableArray array];
    if (ralentis) {
        NSString *top = [parNom keysSortedByValueUsingSelector:@selector(compare:)].lastObject;
        Element *e = elRang([NSString stringWithFormat:TN(ralentis, @"Gardien a ralenti %ld fois un programme", nil), (long)ralentis],
                            [NSString stringWithFormat:TN(parNom[top].integerValue, @"Le plus souvent : %@ (%@ fois)", nil),
                             joliNom(top), parNom[top]]);
        e.symbole = @"tortoise.fill"; e.couleurSymbole = NSColor.systemOrangeColor; e.rond = YES;
        [els addObject:e];
    }
    if (fermes) {
        Element *e = elRang([NSString stringWithFormat:TN(fermes, @"%ld programme fermé", @"%ld programmes fermés"), (long)fermes],
                            T(@"Inutiles ou à votre demande"));
        e.symbole = @"xmark"; e.couleurSymbole = NSColor.systemRedColor; e.rond = YES;
        [els addObject:e];
    }
    // pic de processeur du jour (historique de l'icône)
    NSDateComponents *dc = [NSCalendar.currentCalendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:NSDate.date];
    double minuit = [NSCalendar.currentCalendar dateFromComponents:dc].timeIntervalSince1970;
    double pic = -1, quand = 0;
    for (NSDictionary *h in self.barre.historique) {
        if (N(h[@"t"], 0) >= minuit && N(h[@"cpu"], -1) > pic) { pic = N(h[@"cpu"], -1); quand = N(h[@"t"], 0); }
    }
    if (pic >= 40) {
        NSString *cause = nil;
        for (NSDictionary *e in self.evenements) {          // un ralentissement à moins de 3 min du pic ?
            if (![e[@"date"] isEqualToString:aujourdhui] || ![e[@"type"] isEqualToString:@"ralenti"]) continue;
            NSArray *hm = [e[@"heure"] componentsSeparatedByString:@":"];
            if (hm.count < 2) continue;
            double t = minuit + [hm[0] intValue] * 3600 + [hm[1] intValue] * 60;
            if (fabs(t - quand) <= 180) { cause = [e[@"nom"] length] ? e[@"nom"] : e[@"titre"]; break; }
        }
        Element *e = elRang([NSString stringWithFormat:T(@"Pic de processeur à %@ (%@)"), heure(quand), pourcent(pic)],
                            cause ? [NSString stringWithFormat:T(@"Gardien a ralenti %@ à ce moment-là"), cause] : T(@"Moyenne sur une minute"));
        e.symbole = @"chart.xyaxis.line"; e.couleurSymbole = NSColor.systemBlueColor; e.rond = YES;
        [els addObject:e];
    }
    Niveau nd = niveauDe(S(D(self.barre.statut[@"disque"])[@"etat"]));
    if (nd == NiveauSature || nd == NiveauHaut) {
        Element *e = elRang(nd == NiveauSature ? T(@"Votre disque est presque plein") : T(@"Votre disque se remplit"),
                            T(@"Libérer de la place rendrait le Mac plus réactif"));
        e.symbole = @"internaldrive"; e.couleurSymbole = NSColor.systemRedColor; e.rond = YES; e.chevron = YES;
        __weak Gestionnaire *fd = self;
        e.clic = ^{ [fd allerA:@"disque"]; };
        [els addObject:e];
    }
    if (!els.count) {
        Element *e = elRang(T(@"Rien à signaler aujourd'hui"), T(@"Gardien n'a eu à intervenir sur aucun programme"));
        e.symbole = @"checkmark"; e.couleurSymbole = NSColor.systemGreenColor; e.rond = YES;
        [els addObject:e];
    }
    return els;
}

- (NSArray<Element *> *)pagePerformances {
    if (!self.segPerf) self.segPerf = [self segments:@[T(@"Maintenant"), T(@"1 heure"), T(@"24 heures")] choisi:0 action:@selector(changerPeriode:)];
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(T(@"Performances"), self.barre.perime ? T(@"Gardien ne répond pas : mesures arrêtées")
                                                                                                    : T(@"Votre Mac en ce moment"))];
    [els addObject:elVue(barreOutils(@[self.segPerf]), 44)];
    [els addObject:elVue([self grilleWidgets], 430)];
    [els addObject:elEntete(T(@"Aujourd'hui"))];
    [els addObjectsFromArray:[self apercuDuJour]];
    return els;
}

- (void)changerPeriode:(id)s { [self reconstruire]; }

// MARK: - Ports

- (void)lirePorts {
    if (self.lectureEnCours) return;
    self.lectureEnCours = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *ecoute = [self lsof:@[@"-nP", @"-iTCP", @"-sTCP:LISTEN", @"-F", @"pcPn"] udp:NO];
        NSArray *udp = [self lsof:@[@"-nP", @"-iUDP", @"-F", @"pcPn"] udp:YES];
        NSArray *cnx = [self lsof:@[@"-nP", @"-iTCP", @"-sTCP:ESTABLISHED", @"-F", @"pcPn"] udp:NO];
        // un port par (protocole, port, programme), adresses IPv4/IPv6 réunies
        NSMutableDictionary *uniques = [NSMutableDictionary dictionary];
        for (NSDictionary *p in [ecoute arrayByAddingObjectsFromArray:udp]) {
            if (!p[@"port"]) continue;                      // socket connectée, pas un port en écoute
            NSString *cle = [NSString stringWithFormat:@"%@|%@|%@", p[@"proto"], p[@"port"], p[@"pid"]];
            NSMutableDictionary *u = uniques[cle];
            if (!u) { uniques[cle] = [p mutableCopy]; continue; }
            if ([p[@"reseau"] boolValue]) u[@"reseau"] = @YES;
            if (![u[@"adresse"] containsString:p[@"adresse"]]) u[@"adresse"] = [NSString stringWithFormat:@"%@, %@", u[@"adresse"], p[@"adresse"]];
        }
        NSArray *ports = [uniques.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"port"] compare:b[@"port"]];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.lectureEnCours = NO;
            self.ports = ports;
            self.connexions = cnx;
            [self.laterale reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.entrees.count)]
                                     columnIndexes:[NSIndexSet indexSetWithIndex:0]];
            if ([self.page isEqualToString:@"ports"] && !self.liste.table.rowActionsVisible) [self reconstruire];
        });
    });
}

/// lsof -F : p<pid> c<commande> P<protocole> n<adresse>.
- (NSArray<NSDictionary *> *)lsof:(NSArray *)args udp:(BOOL)udp {
    NSString *s = sortieDe(@"/usr/sbin/lsof", args) ?: @"";
    NSMutableArray *res = [NSMutableArray array];
    NSString *pid = nil, *cmd = nil, *proto = nil;
    for (NSString *l in [s componentsSeparatedByString:@"\n"]) {
        if (l.length < 2) continue;
        unichar k = [l characterAtIndex:0];
        NSString *v = [l substringFromIndex:1];
        if (k == 'p') { pid = v; cmd = nil; }
        else if (k == 'c') cmd = v;
        else if (k == 'P') proto = v;
        else if (k == 'n' && pid) {
            NSString *nom = cmd ?: @"?";
            char chemin[PROC_PIDPATHINFO_MAXSIZE];
            if (proc_pidpath(pid.intValue, chemin, sizeof chemin) > 0) nom = nomLisible(@(chemin));
            NSRange fleche = [v rangeOfString:@"->"];
            if (fleche.location != NSNotFound) {           // connexion établie
                NSString *local = [v substringToIndex:fleche.location], *distant = [v substringFromIndex:NSMaxRange(fleche)];
                [res addObject:@{@"pid": pid, @"nom": nom, @"proto": proto ?: @"TCP", @"local": local, @"distant": distant}];
                continue;
            }
            NSRange dp = [v rangeOfString:@":" options:NSBackwardsSearch];
            if (dp.location == NSNotFound) continue;
            NSString *hote = [v substringToIndex:dp.location], *port = [v substringFromIndex:dp.location + 1];
            if (udp && ([port isEqualToString:@"*"] || !port.integerValue)) continue;
            BOOL local = [hote hasPrefix:@"127."] || [hote isEqualToString:@"[::1]"] || [hote isEqualToString:@"localhost"];
            [res addObject:@{@"pid": pid, @"nom": nom, @"proto": proto ?: @"TCP", @"port": @(port.integerValue),
                             @"adresse": v, @"reseau": @(!local)}];
        }
    }
    return res;
}

- (NSString *)descriptionPort:(NSDictionary *)p {
    NSDictionary *connus = @{@"mediasharingd": T(@"Partage multimédia"), @"rapportd": T(@"Continuité, AirDrop"),
                             @"redis-server": T(@"base de données Redis"), @"postgres": T(@"base de données PostgreSQL"),
                             @"mysqld": T(@"base de données MySQL"), @"mongod": T(@"base de données MongoDB"),
                             @"node": T(@"serveur Node.js"), @"php": T(@"serveur PHP"), @"httpd": T(@"serveur web Apache"),
                             @"nginx": T(@"serveur web nginx"), @"ControlCenter": @"AirPlay", @"sharingd": T(@"partage"),
                             @"figma_agent": @"Figma", @"Spotify": @"Spotify", @"python3": T(@"programme Python"),
                             @"Python": T(@"programme Python"), @"mDNSResponder": @"Bonjour", @"com.docker.backend": @"Docker"};
    return connus[p[@"nom"]] ?: p[@"nom"];
}

- (void)libererPort:(NSDictionary *)p {
    NSString *nom = p[@"nom"];
    [self confirmer:[NSString stringWithFormat:T(@"Libérer le port %@ ?"), p[@"port"]]
             detail:[NSString stringWithFormat:T(@"%@ sera fermé. S'il s'agit d'une app, elle pourra vous proposer d'enregistrer."), nom]
             bouton:T(@"Libérer")
              alors:^{
                  pid_t pid = [p[@"pid"] intValue];
                  NSRunningApplication *a = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
                  fermerProcessus(a.activationPolicy == NSApplicationActivationPolicyRegular ? @(pid) : nil, @[@(pid)]);
              }];
}

- (Element *)rangPort:(NSDictionary *)p {
    BOOL reseau = [p[@"reseau"] boolValue];
    Element *e = elRang([NSString stringWithFormat:@"%@ · %@", p[@"port"], [self descriptionPort:p]],
                        [NSString stringWithFormat:@"%@ · %@ · %@ · %@", p[@"nom"], p[@"proto"],
                         reseau ? T(@"tout le réseau") : T(@"ce Mac seulement"), p[@"adresse"]]);
    e.symbole = reseau ? @"network" : @"laptopcomputer";
    e.couleurSymbole = reseau ? NSColor.systemOrangeColor : NSColor.systemGreenColor;
    e.rond = YES;
    __weak Gestionnaire *f = self;
    e.lien = T(@"Libérer");
    e.clicLien = ^{ [f libererPort:p]; };
    NSString *url = [NSString stringWithFormat:@"http://localhost:%@", p[@"port"]];
    BOOL tcp = [p[@"proto"] isEqualToString:@"TCP"];
    e.actions = ^NSArray *{
        NSMutableArray *a = [NSMutableArray array];
        if (tcp) [a addObject:actionGlisse(T(@"Ouvrir"), NSColor.systemBlueColor, NO, ^{ [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]]; })];
        [a addObject:actionGlisse(T(@"Libérer"), NSColor.systemRedColor, YES, ^{ [f libererPort:p]; })];
        return a;
    };
    e.menu = ^(NSMenu *m) {
        if (tcp) [m addItem:itemMenu(T(@"Ouvrir dans le navigateur"), @"safari", ^{ [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]]; })];
        [m addItem:itemMenu(T(@"Copier l'adresse"), @"doc.on.doc", ^{
            [NSPasteboard.generalPasteboard clearContents];
            [NSPasteboard.generalPasteboard setString:p[@"adresse"] forType:NSPasteboardTypeString];
        })];
        [m addItem:NSMenuItem.separatorItem];
        [m addItem:itemMenu(T(@"Libérer le port"), @"xmark.circle", ^{ [f libererPort:p]; })];
    };
    return e;
}

- (NSArray<Element *> *)pagePorts {
    if (!self.segPorts) {
        self.segPorts = [self segments:@[T(@"En écoute"), T(@"Connexions")] choisi:0 action:@selector(recherche:)];
        self.rechPorts = [self champRecherche:T(@"Port ou programme (ex. 3000)")];
    }
    NSUInteger reseau = 0;
    for (NSDictionary *p in self.ports) if ([p[@"reseau"] boolValue]) reseau++;
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(@"Ports",
        [NSString stringWithFormat:@"%@ · %@",
         [NSString stringWithFormat:TN((long)self.ports.count, @"%lu port ouvert", @"%lu ports ouverts"), (unsigned long)self.ports.count],
         [NSString stringWithFormat:TN((long)reseau, @"%lu visible sur le réseau", @"%lu visibles sur le réseau"), (unsigned long)reseau]])];
    [els addObject:elVue(barreOutils(@[self.segPorts, self.rechPorts]), 44)];
    NSString *q = self.rechPorts.stringValue.lowercaseString;
    if (self.segPorts.selectedSegment == 0) {
        for (NSNumber *surReseau in @[@YES, @NO]) {
            NSMutableArray *rangs = [NSMutableArray array];
            for (NSDictionary *p in self.ports) {
                if ([p[@"reseau"] boolValue] != surReseau.boolValue) continue;
                NSString *tout = [NSString stringWithFormat:@"%@ %@ %@", p[@"port"], p[@"nom"], [self descriptionPort:p]].lowercaseString;
                if (q.length && ![tout containsString:q]) continue;
                [rangs addObject:[self rangPort:p]];
            }
            if (!rangs.count) continue;
            [els addObject:elEntete(surReseau.boolValue ? T(@"Visibles sur le réseau") : T(@"Ce Mac seulement"))];
            [els addObjectsFromArray:rangs];
            if (surReseau.boolValue) [els addObject:elPied(T(@"D'autres appareils de votre réseau peuvent se connecter à ces ports."))];
        }
        if (self.ports.count == 0) [els addObject:elPied(self.lectureEnCours ? T(@"Lecture des ports…") : T(@"Aucun port ouvert par vos programmes."))];
        [els addObject:elPied(T(@"« Libérer » ferme le programme qui occupe le port, après confirmation. Les services de macOS lancés "
                                @"en administrateur n'apparaissent pas : il faudrait le mot de passe pour les voir."))];
    } else {
        NSMutableDictionary<NSString *, NSMutableArray *> *parProg = [NSMutableDictionary dictionary];
        for (NSDictionary *c in self.connexions) {
            NSString *tout = [NSString stringWithFormat:@"%@ %@ %@", c[@"nom"], c[@"distant"], c[@"local"]].lowercaseString;
            if (q.length && ![tout containsString:q]) continue;
            if (!parProg[c[@"nom"]]) parProg[c[@"nom"]] = [NSMutableArray array];
            [parProg[c[@"nom"]] addObject:c];
        }
        NSArray *noms = [parProg.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return parProg[a].count > parProg[b].count ? NSOrderedAscending : NSOrderedDescending;
        }];
        for (NSString *n in noms) {
            [els addObject:elEntete([NSString stringWithFormat:@"%@ (%lu)", joliNom(n), (unsigned long)parProg[n].count])];
            for (NSDictionary *c in parProg[n]) {
                NSString *distant = c[@"distant"];
                NSRange dp = [distant rangeOfString:@":" options:NSBackwardsSearch];
                NSString *port = dp.location != NSNotFound ? [distant substringFromIndex:dp.location + 1] : @"";
                NSString *service = [port isEqualToString:@"443"] ? T(@"web sécurisé") : [port isEqualToString:@"80"] ? @"web"
                                  : [port isEqualToString:@"993"] ? T(@"courriel") : [port isEqualToString:@"22"] ? @"SSH" : @"";
                Element *e = elRang([NSString stringWithFormat:T(@"vers %@"), distant],
                                    [NSString stringWithFormat:T(@"%@depuis %@"), service.length ? [service stringByAppendingString:@" · "] : @"", c[@"local"]]);
                e.symbole = @"arrow.up.right"; e.couleurSymbole = NSColor.systemBlueColor; e.rond = YES;
                e.menu = ^(NSMenu *m) {
                    [m addItem:itemMenu(T(@"Copier l'adresse"), @"doc.on.doc", ^{
                        [NSPasteboard.generalPasteboard clearContents];
                        [NSPasteboard.generalPasteboard setString:distant forType:NSPasteboardTypeString];
                    })];
                };
                [els addObject:e];
            }
        }
        if (!noms.count) [els addObject:elPied(T(@"Aucune connexion en cours."))];
    }
    return els;
}


// MARK: - Stockage : ce qui prend de la place, et ce qu'on peut libérer

static long long tailleDe(NSString *chemin) {
    if (![NSFileManager.defaultManager fileExistsAtPath:chemin]) return -1;
    NSString *s = sortieDe(@"/usr/bin/du", @[@"-sk", chemin]);
    long long k = s.longLongValue;
    return s.length ? k * 1024 : -1;
}

/// Place réellement occupée par un fichier (pas sa taille annoncée).
static long long allouee(NSString *chemin) {
    NSNumber *n = nil;
    [[NSURL fileURLWithPath:chemin] getResourceValue:&n forKey:NSURLTotalFileAllocatedSizeKey error:nil];
    return n ? n.longLongValue : -1;
}

static NSString *octets(long long o) {
    double go = o / 1e9;
    return go >= 1 ? [NSString stringWithFormat:T(@"%@ Go"), decimales(go, go < 10 ? 1 : 0)] : [NSString stringWithFormat:T(@"%ld Mo"), lround(o / 1e6)];
}

- (void)analyserDisque:(BOOL)forcer {
    if (self.analyseEnCours) return;
    if (!forcer && self.dateAnalyse && -[self.dateAnalyse timeIntervalSinceNow] < 600) return;
    self.analyseEnCours = YES;
    NSMutableDictionary *ouvertes = [NSMutableDictionary dictionary];   // bundle -> nom des apps ouvertes
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
        if (a.bundleIdentifier && a.activationPolicy == NSApplicationActivationPolicyRegular)
            ouvertes[a.bundleIdentifier.lowercaseString] = a.localizedName ?: a.bundleIdentifier;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *m = NSHomeDirectory();
        NSString *(^ici)(NSString *) = ^NSString *(NSString *c) { return [m stringByAppendingPathComponent:c]; };

        // catégories (barre colorée)
        NSArray *defs = @[@[@"Documents", @"Documents", NSColor.systemBlueColor], @[T(@"Bureau"), @"Desktop", NSColor.systemCyanColor],
                          @[T(@"Téléchargements"), @"Downloads", NSColor.systemPinkColor], @[T(@"Vidéos"), @"Movies", NSColor.systemRedColor],
                          @[T(@"Musique"), @"Music", NSColor.systemPurpleColor], @[T(@"Photos"), @"Pictures", NSColor.systemYellowColor],
                          @[@"Docker", @"Library/Containers/com.docker.docker", NSColor.systemIndigoColor],
                          @[@"Caches", @"Library/Caches", NSColor.systemOrangeColor], @[@"Android", @"Library/Android", NSColor.systemGreenColor]];
        NSMutableArray *categories = [NSMutableArray array];
        for (NSArray *d in defs) {
            long long t = tailleDe(ici(d[1]));
            if (t > 50e6) [categories addObject:@{@"nom": d[0], @"octets": @(t), @"couleur": d[2]}];
        }
        [categories sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"octets"] compare:a[@"octets"]]; }];

        NSMutableArray *recos = [NSMutableArray array];
        // 1. caches des apps (hors macOS et hors apps ouvertes)
        NSSet *servicesMacOS = [NSSet setWithArray:@[@"CloudKit", @"GeoServices", @"familycircled", @"FamilyCircle", @"GameKit",
                                                     @"PassKit", @"AudioUnitCache", @"askpermissiond", @"TemporaryItems", @"Metadata",
                                                     @"PFSceneTaxonomyData.index", @"storeassetd", @"SiriTTS", @"ssu", @"JetPackCache"]];
        NSMutableArray *caches = [NSMutableArray array], *aFermer = [NSMutableArray array];
        long long tCaches = 0;
        for (NSString *n in [fm contentsOfDirectoryAtPath:ici(@"Library/Caches") error:nil]) {
            if ([n hasPrefix:@"com.apple."] || [n hasPrefix:@"."] || [n.lowercaseString containsString:@"apple"] ||
                [servicesMacOS containsObject:n]) continue;
            NSString *c = [ici(@"Library/Caches") stringByAppendingPathComponent:n];
            long long t = tailleDe(c);
            if (t > 1e6) {
                [caches addObject:c];
                tCaches += t;
                if (ouvertes[n.lowercaseString]) [aFermer addObject:ouvertes[n.lowercaseString]];
            }
        }
        NSString *sousCaches = aFermer.count
            ? [NSString stringWithFormat:T(@"Fichiers temporaires que les apps recréent au besoin. %@ : fermé puis rouvert."),
               [aFermer componentsJoinedByString:@", "]]
            : T(@"Fichiers temporaires que les apps recréent au besoin.");
        if (tCaches > 50e6)
            [recos addObject:@{@"titre": T(@"Vider les caches des apps"), @"sous": sousCaches,
                               @"octets": @(tCaches), @"sym": @"arrow.clockwise", @"couleur": NSColor.systemOrangeColor,
                               @"action": @"corbeille", @"lien": T(@"Vider"), @"chemins": caches}];
        // 2. installation de Docker restée en cours
        NSString *dockerInst = ici(@"Library/Application Support/com.docker.install/in_progress");
        long long tDi = tailleDe(dockerInst);
        if (tDi > 50e6)
            [recos addObject:@{@"titre": T(@"Installation de Docker inachevée"), @"sous": T(@"Une copie de Docker restée en cours d'installation."),
                               @"octets": @(tDi), @"sym": @"xmark", @"couleur": NSColor.systemIndigoColor,
                               @"action": @"corbeille", @"lien": T(@"Supprimer"), @"chemins": @[dockerInst]}];
        // 3. restes des outils de mise à jour (anciennes versions d'Edge, cache de GoogleUpdater)
        NSMutableArray *restes = [NSMutableArray array];
        long long tRestes = 0;
        NSString *edge = ici(@"Library/Application Support/Microsoft/EdgeUpdater/apps");
        for (NSString *canal in [fm contentsOfDirectoryAtPath:edge error:nil]) {
            NSString *dc = [edge stringByAppendingPathComponent:canal];
            NSArray *versions = [[fm contentsOfDirectoryAtPath:dc error:nil] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
                return [a compare:b options:NSNumericSearch];
            }];
            for (NSUInteger i = 0; i + 1 < versions.count; i++) {                    // on garde la plus récente
                if (![versions[i] hasPrefix:@"."] && [versions[i] rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location == 0) {
                    NSString *v = [dc stringByAppendingPathComponent:versions[i]];
                    long long t = tailleDe(v);
                    if (t > 0) { [restes addObject:v]; tRestes += t; }
                }
            }
        }
        NSString *crx = ici(@"Library/Application Support/Google/GoogleUpdater/crx_cache");
        long long tCrx = tailleDe(crx);
        if (tCrx > 1e6) { [restes addObject:crx]; tRestes += tCrx; }
        if (tRestes > 50e6)
            [recos addObject:@{@"titre": T(@"Restes des mises à jour d'Edge et de Chrome"), @"sous": T(@"Anciennes versions et fichiers téléchargés gardés par leurs outils de mise à jour."),
                               @"octets": @(tRestes), @"sym": @"arrow.triangle.2.circlepath", @"couleur": NSColor.systemBlueColor,
                               @"action": @"corbeille", @"lien": T(@"Supprimer"), @"chemins": restes}];
        // 4. vieux installeurs dans Téléchargements (plus d'une semaine)
        NSMutableArray *inst = [NSMutableArray array];
        long long tInst = 0;
        NSDate *semaine = [NSDate dateWithTimeIntervalSinceNow:-7 * 86400];
        for (NSString *n in [fm contentsOfDirectoryAtPath:ici(@"Downloads") error:nil]) {
            NSString *ext = n.pathExtension.lowercaseString;
            if (![@[@"dmg", @"pkg", @"mpkg", @"iso"] containsObject:ext]) continue;
            NSString *c = [ici(@"Downloads") stringByAppendingPathComponent:n];
            NSDictionary *at = [fm attributesOfItemAtPath:c error:nil];
            if ([at.fileModificationDate compare:semaine] == NSOrderedDescending) continue;
            long long t = tailleDe(c);
            if (t > 0) { [inst addObject:c]; tInst += t; }
        }
        if (tInst > 50e6)
            [recos addObject:@{@"titre": [NSString stringWithFormat:TN((long)inst.count, @"%lu vieux installeur dans Téléchargements",
                                                                       @"%lu vieux installeurs dans Téléchargements"), (unsigned long)inst.count],
                               @"sous": T(@"Fichiers .dmg et .pkg de plus d'une semaine : les apps sont déjà installées."),
                               @"octets": @(tInst), @"sym": @"shippingbox", @"couleur": NSColor.systemPinkColor,
                               @"action": @"corbeille", @"lien": T(@"Supprimer"), @"chemins": inst}];
        // 5. émulateur Android (à vous de voir)
        NSString *android = ici(@"Library/Android/sdk/system-images");
        long long tAnd = tailleDe(android);
        if (tAnd > 500e6)
            [recos addObject:@{@"titre": T(@"Émulateur Android"), @"sous": T(@"À supprimer seulement si vous ne développez plus pour Android."),
                               @"octets": @(tAnd), @"sym": @"iphone", @"couleur": NSColor.systemGreenColor,
                               @"action": @"afficher", @"lien": T(@"Afficher"), @"chemins": @[android]}];
        // 6. disque de Docker : à nettoyer depuis Docker (sinon on perd les conteneurs)
        NSString *raw = ici(@"Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw");
        long long tRaw = allouee(raw);
        if (tRaw > 1e9)
            [recos addObject:@{@"titre": T(@"Disque de Docker"), @"sous": T(@"Nettoyez les images et conteneurs inutilisés depuis Docker (Troubleshoot › Clean / Purge data)."),
                               @"octets": @(tRaw), @"sym": @"externaldrive", @"couleur": NSColor.systemIndigoColor,
                               @"action": @"docker", @"lien": T(@"Ouvrir Docker"), @"chemins": @[raw]}];
        // 7. la Corbeille
        long long tCorb = tailleDe(ici(@".Trash"));
        if (tCorb > 20e6)
            [recos addObject:@{@"titre": T(@"Vider la Corbeille"), @"sous": T(@"Ce qui est dans la Corbeille occupe toujours le disque."),
                               @"octets": @(tCorb), @"sym": @"trash", @"couleur": NSColor.systemRedColor,
                               @"action": @"vider", @"lien": T(@"Vider"), @"chemins": @[ici(@".Trash")]}];
        [recos sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"octets"] compare:a[@"octets"]]; }];
        long long liberable = 0;
        for (NSDictionary *r in recos) if (![r[@"action"] isEqualToString:@"afficher"] && ![r[@"action"] isEqualToString:@"docker"]) liberable += [r[@"octets"] longLongValue];

        // fichiers les plus lourds de votre dossier (Spotlight), hors Bibliothèque et nuage
        NSMutableArray *fichiers = [NSMutableArray array];
        NSString *trouves = sortieDe(@"/usr/bin/mdfind", @[@"-onlyin", m, @"kMDItemFSSize > 300000000"]) ?: @"";
        for (NSString *c in [trouves componentsSeparatedByString:@"\n"]) {
            if (!c.length || [c containsString:@"/Library/"] || [c containsString:@"/.Trash/"] || [c containsString:@"/CloudStorage/"] ||
                [c containsString:@".app/"] || [c hasSuffix:@".app"]) continue;
            NSDictionary *at = [fm attributesOfItemAtPath:c error:nil];
            long long place = allouee(c);
            if (![at.fileType isEqualToString:NSFileTypeRegular] || place < 300e6) continue;
            [fichiers addObject:@{@"chemin": c, @"octets": @(place), @"date": at.fileModificationDate ?: NSDate.date}];
        }
        [fichiers sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"octets"] compare:a[@"octets"]]; }];
        if (fichiers.count > 15) [fichiers removeObjectsInRange:NSMakeRange(15, fichiers.count - 15)];

        NSDictionary *res = @{@"categories": categories, @"recommandations": recos, @"fichiers": fichiers, @"liberable": @(liberable / 1e9)};
        dispatch_async(dispatch_get_main_queue(), ^{
            self.analyseEnCours = NO;
            self.analyse = res;
            self.dateAnalyse = NSDate.date;
            if (self.reanalyser) {                     // résultats déjà dépassés : on recommence
                self.reanalyser = NO;
                [self analyserDisque:YES];
            }
            if ([self.page isEqualToString:@"disque"] || [self.page isEqualToString:@"perf"]) [self reconstruire];
        });
    });
}

/// Les apps ouvertes qui utilisent ces fichiers : cache nommé d'après l'app, ou fichier ouvert (lsof).
static NSArray<NSRunningApplication *> *appsUtilisant(NSArray<NSString *> *chemins) {
    NSMutableDictionary<NSString *, NSRunningApplication *> *parBundle = [NSMutableDictionary dictionary];
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
        if (a.bundleIdentifier && a.activationPolicy == NSApplicationActivationPolicyRegular) parBundle[a.bundleIdentifier.lowercaseString] = a;
    NSMutableOrderedSet *res = [NSMutableOrderedSet orderedSet];
    NSMutableArray *fichiers = [NSMutableArray array];
    for (NSString *c in chemins) {
        NSRunningApplication *a = parBundle[c.lastPathComponent.lowercaseString];
        if (a) [res addObject:a];
        BOOL dossier = NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:c isDirectory:&dossier] && !dossier) [fichiers addObject:c];
    }
    if (fichiers.count) {
        NSString *pids = sortieDe(@"/usr/sbin/lsof", [@[@"-t", @"--"] arrayByAddingObjectsFromArray:fichiers]) ?: @"";
        for (NSString *l in [pids componentsSeparatedByString:@"\n"]) {
            NSRunningApplication *a = l.intValue > 0 ? [NSRunningApplication runningApplicationWithProcessIdentifier:l.intValue] : nil;
            if (a && a.activationPolicy == NSApplicationActivationPolicyRegular) [res addObject:a];
        }
    }
    NSMutableArray *propre = [NSMutableArray array];
    for (NSRunningApplication *a in res) {
        if ([a isEqual:NSRunningApplication.currentApplication] || [a.bundleIdentifier isEqualToString:@"com.apple.finder"]) continue;
        [propre addObject:a];
    }
    return propre;
}

/// Seuls des éléments situés dans votre dossier personnel peuvent être supprimés (jamais le dossier lui-même).
static BOOL suppressionPermise(NSString *c) {
    NSString *m = NSHomeDirectory(), *n = c.stringByStandardizingPath;
    return [n hasPrefix:[m stringByAppendingString:@"/"]] && ![n.pathComponents containsObject:@".."];
}

/// Retire de l'analyse affichée ce qui vient d'être supprimé, sans attendre la nouvelle analyse.
- (void)oublier:(NSArray<NSString *> *)partis {
    if (!partis.count || !self.analyse) return;
    NSSet *p = [NSSet setWithArray:partis];
    NSMutableArray *recos = [NSMutableArray array];
    double retire = 0;
    for (NSDictionary *r in A(self.analyse[@"recommandations"])) {
        NSArray *ch = A(r[@"chemins"]);
        BOOL touche = NO;
        for (NSString *c in ch) if ([p containsObject:c]) touche = YES;
        if (touche && ![r[@"action"] isEqualToString:@"afficher"] && ![r[@"action"] isEqualToString:@"docker"]) {
            retire += [r[@"octets"] doubleValue];
            continue;
        }
        [recos addObject:r];
    }
    NSMutableArray *fichiers = [NSMutableArray array];
    for (NSDictionary *f in A(self.analyse[@"fichiers"])) if (![p containsObject:f[@"chemin"]]) [fichiers addObject:f];
    NSMutableDictionary *a = [self.analyse mutableCopy];
    a[@"recommandations"] = recos;
    a[@"fichiers"] = fichiers;
    a[@"liberable"] = @(MAX(0, [a[@"liberable"] doubleValue] - retire / 1e9));
    self.analyse = a;
}

- (void)reanalyserApresSuppression {
    if (self.analyseEnCours) self.reanalyser = YES;
    else [self analyserDisque:YES];
}

/// Demande comment supprimer (définitivement ou à la corbeille), en annonçant les apps qui seront fermées.
- (void)supprimer:(NSArray<NSString *> *)chemins titre:(NSString *)titre {
    if (self.suppressionEnCours) return;
    NSMutableArray *permis = [NSMutableArray array];
    for (NSString *c in chemins) if (suppressionPermise(c)) [permis addObject:c];
    if (!permis.count) return;
    __weak Gestionnaire *f = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *apps = appsUtilisant(permis);
        dispatch_async(dispatch_get_main_queue(), ^{
            NSAlert *a = [NSAlert new];
            a.messageText = titre;
            NSMutableString *info = [NSMutableString stringWithString:T(@"« Supprimer définitivement » libère la place tout de suite. "
                                                                        @"« Mettre à la corbeille » permet de changer d'avis tant qu'elle n'est pas vidée.")];
            if (apps.count) {
                [info appendFormat:TN((long)apps.count, @"\n\n%@ utilise encore ces fichiers : elle sera fermée (de force si besoin), puis rouverte.",
                                      @"\n\n%@ utilisent encore ces fichiers : elles seront fermées (de force si besoin), puis rouvertes."),
                 [[apps valueForKey:@"localizedName"] componentsJoinedByString:@", "]];
            }
            a.informativeText = info;
            [a addButtonWithTitle:T(@"Supprimer définitivement")].hasDestructiveAction = YES;
            [a addButtonWithTitle:T(@"Mettre à la corbeille")];
            [a addButtonWithTitle:T(@"Annuler")].keyEquivalent = @"\033";
            [a beginSheetModalForWindow:f.fenetre completionHandler:^(NSModalResponse r) {
                if (r == NSAlertThirdButtonReturn) return;
                [f executerSuppression:permis definitif:(r == NSAlertFirstButtonReturn) apps:apps];
            }];
        });
    });
}

- (void)executerSuppression:(NSArray<NSString *> *)chemins definitif:(BOOL)definitif apps:(NSArray<NSRunningApplication *> *)apps {
    self.suppressionEnCours = YES;
    self.message = nil;
    [self reconstruire];
    NSMutableArray *aRouvrir = [NSMutableArray array];
    for (NSRunningApplication *a in apps) {
        if (a.bundleURL) [aRouvrir addObject:a.bundleURL];
        [a terminate];
    }
    __weak Gestionnaire *f = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // 8 s pour quitter proprement, puis on force
        for (int i = 0; i < 80; i++) {
            BOOL toutes = YES;
            for (NSRunningApplication *a in apps) if (!a.terminated) toutes = NO;
            if (toutes) break;
            usleep(100000);
        }
        for (NSRunningApplication *a in apps) if (!a.terminated) [a forceTerminate];
        if (apps.count) usleep(600000);
        NSFileManager *fm = NSFileManager.defaultManager;
        long long libere = 0;
        NSMutableArray *echecs = [NSMutableArray array], *partis = [NSMutableArray array];
        for (NSString *c in chemins) {
            if (![fm fileExistsAtPath:c]) { [partis addObject:c]; continue; }   // déjà parti (analyse en retard)
            long long t = tailleDe(c);
            NSError *e = nil;
            BOOL ok = definitif ? [fm removeItemAtPath:c error:&e]
                                : [fm trashItemAtURL:[NSURL fileURLWithPath:c] resultingItemURL:nil error:&e];
            if (!ok && [fm fileExistsAtPath:c]) {              // fichiers verrouillés : on les déverrouille et on réessaie
                sortieDe(@"/usr/bin/chflags", @[@"-R", @"nouchg,nouappnd", c]);
                e = nil;
                ok = definitif ? [fm removeItemAtPath:c error:&e]
                               : [fm trashItemAtURL:[NSURL fileURLWithPath:c] resultingItemURL:nil error:&e];
            }
            if (ok || ![fm fileExistsAtPath:c]) { libere += MAX(0, t); [partis addObject:c]; }
            else [echecs addObject:@{@"chemin": c, @"erreur": e.localizedFailureReason ?: e.localizedDescription ?: @""}];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSWorkspaceOpenConfiguration *cf = [NSWorkspaceOpenConfiguration configuration];
            cf.activates = NO;
            for (NSURL *u in aRouvrir) [NSWorkspace.sharedWorkspace openApplicationAtURL:u configuration:cf completionHandler:nil];
            f.suppressionEnCours = NO;
            if (libere > 0)
                f.message = definitif ? [NSString stringWithFormat:T(@"%@ libérés."), octets(libere)]
                                      : [NSString stringWithFormat:T(@"%@ mis à la corbeille : videz-la pour récupérer la place."), octets(libere)];
            [f oublier:partis];
            if (echecs.count) [f signalerEchecs:echecs];
            [f reanalyserApresSuppression];
            [f reconstruire];
        });
    });
}

- (void)signalerEchecs:(NSArray<NSDictionary *> *)echecs {
    NSUInteger n = echecs.count;
    NSAlert *a = [NSAlert new];
    a.messageText = n > 1 ? [NSString stringWithFormat:T(@"%lu éléments n'ont pas pu être supprimés"), (unsigned long)n]
                          : T(@"Un élément n'a pas pu être supprimé");
    NSMutableString *info = [NSMutableString string];
    for (NSUInteger i = 0; i < MIN(4, n); i++)
        [info appendFormat:T(@"• %@ : %@\n"), [echecs[i][@"chemin"] lastPathComponent], echecs[i][@"erreur"]];
    if (n > 4) [info appendFormat:T(@"• et %lu autres\n"), (unsigned long)(n - 4)];
    [info appendString:T(@"\nGardien peut forcer la suppression avec votre mot de passe administrateur (fichiers de votre dossier uniquement).")];
    a.informativeText = info;
    [a addButtonWithTitle:T(@"Forcer avec le mot de passe")].hasDestructiveAction = YES;
    [a addButtonWithTitle:T(@"Laisser")];
    __weak Gestionnaire *f = self;
    [a beginSheetModalForWindow:self.fenetre completionHandler:^(NSModalResponse r) {
        if (r != NSAlertFirstButtonReturn) return;
        NSMutableArray *bouts = [NSMutableArray array];
        for (NSDictionary *e in echecs) {
            NSString *c = e[@"chemin"];
            if (!suppressionPermise(c)) continue;
            [bouts addObject:[NSString stringWithFormat:@"quoted form of \"%@\"",
                              [[c stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]]];
        }
        if (!bouts.count) return;
        NSString *source = [NSString stringWithFormat:@"do shell script \"/usr/bin/chflags -R nouchg,nouappnd \" & %1$@ & \"; /bin/rm -rf \" & %1$@ with administrator privileges "
                                                      @"with prompt \"%2$@\"",
                            [bouts componentsJoinedByString:@" & \" \" & "],
                            T(@"Gardien a besoin de votre mot de passe pour supprimer des fichiers protégés.")];   // sans guillemets
        NSDictionary *err = nil;
        [[[NSAppleScript alloc] initWithSource:source] executeAndReturnError:&err];
        if (!err) {
            f.message = T(@"Fichiers protégés supprimés.");
            [f oublier:[echecs valueForKey:@"chemin"]];
        }
        [f reanalyserApresSuppression];
        [f reconstruire];
    }];
}

- (void)viderCorbeille {
    __weak Gestionnaire *f = self;
    [self confirmer:T(@"Vider la Corbeille ?") detail:T(@"Les éléments de la Corbeille seront supprimés définitivement.") bouton:T(@"Vider")
              alors:^{
                  f.suppressionEnCours = YES;
                  [f reconstruire];
                  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                      NSString *corbeille = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
                      long long avant = tailleDe(corbeille);
                      NSFileManager *fm = NSFileManager.defaultManager;
                      NSArray *contenu = [fm contentsOfDirectoryAtPath:corbeille error:nil];
                      BOOL reste = (contenu == nil);       // illisible : on passe par le Finder
                      for (NSString *n in contenu)
                          if (![fm removeItemAtPath:[corbeille stringByAppendingPathComponent:n] error:nil]) reste = YES;
                      dispatch_async(dispatch_get_main_queue(), ^{
                          if (reste)            // éléments verrouillés : le Finder sait les vider
                              [[[NSAppleScript alloc] initWithSource:@"tell application \"Finder\" to empty trash"] executeAndReturnError:nil];
                          f.suppressionEnCours = NO;
                          f.message = avant > 0 ? [NSString stringWithFormat:T(@"Corbeille vidée : %@ libérés."), octets(avant)] : T(@"Corbeille vidée.");
                          [f oublier:@[corbeille]];
                          [f reanalyserApresSuppression];
                          [f reconstruire];
                      });
                  });
              }];
}

- (void)agirRecommandation:(NSDictionary *)r {
    NSString *action = r[@"action"];
    NSArray *chemins = r[@"chemins"];
    if ([action isEqualToString:@"afficher"]) {
        NSMutableArray *urls = [NSMutableArray array];
        for (NSString *c in chemins) [urls addObject:[NSURL fileURLWithPath:c]];
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:urls];
    } else if ([action isEqualToString:@"docker"]) {
        NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.docker.docker"];
        if (app) [NSWorkspace.sharedWorkspace openURL:app];
        else [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:chemins.firstObject]]];
    } else if ([action isEqualToString:@"vider"]) {
        [self viderCorbeille];
    } else {
        [self supprimer:chemins titre:[NSString stringWithFormat:@"%@ (%@) ?", r[@"titre"], octets([r[@"octets"] longLongValue])]];
    }
}

- (NSView *)barreStockage {
    NSDictionary *disque = D(self.barre.statut[@"disque"]);
    double total = N(disque[@"total_go"], 0) * 1e9, libre = N(disque[@"libre_go"], 0) * 1e9;
    NSArray *cats = A(self.analyse[@"categories"]);
    Dessin *d = [Dessin new];
    d.dessin = ^(NSRect b) {
        NSRect barre = NSMakeRect(0, 4, b.size.width, 22);
        [C_PISTE setFill];
        [[NSBezierPath bezierPathWithRoundedRect:barre xRadius:6 yRadius:6] fill];
        if (total <= 0) return;
        [NSGraphicsContext saveGraphicsState];
        [[NSBezierPath bezierPathWithRoundedRect:barre xRadius:6 yRadius:6] addClip];
        CGFloat x = 0;
        double compte = 0;
        NSMutableArray *legende = [NSMutableArray array];
        for (NSDictionary *c in cats) {
            double o = [c[@"octets"] doubleValue];
            CGFloat w = barre.size.width * o / total;
            [(NSColor *)c[@"couleur"] setFill];
            NSRectFill(NSMakeRect(x, barre.origin.y, MAX(0, w - 2), barre.size.height));
            x += w;
            compte += o;
            [legende addObject:@[c[@"nom"], c[@"couleur"], @(o)]];
        }
        double autres = MAX(0, total - libre - compte);
        CGFloat w = barre.size.width * autres / total;
        [NSColor.systemGrayColor setFill];
        NSRectFill(NSMakeRect(x, barre.origin.y, MAX(0, w), barre.size.height));
        [NSGraphicsContext restoreGraphicsState];
        [legende addObject:@[cats.count ? T(@"macOS et autres") : T(@"Utilisé"), NSColor.systemGrayColor, @(autres)]];
        CGFloat lx = 0, ly = 36;
        NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: C_TEXTE2};
        for (NSArray *l in legende) {
            NSString *t = [NSString stringWithFormat:@"%@ %@", l[0], octets([l[2] longLongValue])];
            CGFloat tw = [t sizeWithAttributes:a].width + 14;
            if (lx + tw > b.size.width) { lx = 0; ly += 18; }
            [(NSColor *)l[1] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(lx, ly + 4, 8, 8)] fill];
            [t drawAtPoint:NSMakePoint(lx + 12, ly) withAttributes:a];
            lx += tw + 12;
        }
    };
    return d;
}

- (NSArray<Element *> *)pageStockage {
    __weak Gestionnaire *f = self;
    NSDictionary *disque = D(self.barre.statut[@"disque"]);
    NSString *sous = disque ? [NSString stringWithFormat:T(@"%@ Go disponibles sur %@ Go"), decimales(N(disque[@"libre_go"], 0), 0), decimales(N(disque[@"total_go"], 0), 0)]
                            : T(@"Espace disque");
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(T(@"Stockage"), sous)];
    [els addObject:elVue([self barreStockage], 80)];
    if (!self.analyse) {
        [els addObject:elPied(T(@"Analyse du disque en cours… La première fois, cela peut prendre une minute, et macOS peut vous "
                                @"demander d'autoriser Gardien à lire vos dossiers Documents, Bureau et Téléchargements."))];
        return els;
    }
    if (self.suppressionEnCours || self.message) {
        Element *m = elRang(self.suppressionEnCours ? T(@"Suppression en cours…") : self.message,
                            self.suppressionEnCours ? T(@"Les apps concernées sont fermées puis rouvertes") : nil);
        m.symbole = self.suppressionEnCours ? @"hourglass" : @"checkmark";
        m.couleurSymbole = self.suppressionEnCours ? NSColor.systemGrayColor : NSColor.systemGreenColor;
        m.rond = YES;
        [els addObject:elEspace(8)];
        [els addObject:m];
    }
    Element *t = elEntete(T(@"Recommandations"));
    t.lien = (self.analyseEnCours || self.suppressionEnCours) ? nil : T(@"Actualiser");
    t.clicLien = ^{ [f analyserDisque:YES]; [f reconstruire]; };
    [els addObject:t];
    NSArray *recos = A(self.analyse[@"recommandations"]);
    for (NSDictionary *r in recos) {
        Element *e = elRang(r[@"titre"], r[@"sous"]);
        e.symbole = r[@"sym"];
        e.couleurSymbole = r[@"couleur"];
        e.rond = YES;
        e.valeur = octets([r[@"octets"] longLongValue]);
        e.valeurForte = YES;
        if (!self.suppressionEnCours && !self.analyseEnCours) {      // pas de double clic pendant le travail
            e.lien = r[@"lien"];
            e.clicLien = ^{ [f agirRecommandation:r]; };
        }
        [els addObject:e];
    }
    if (!recos.count) [els addObject:elPied(T(@"Rien d'évident à supprimer : les gros fichiers sont listés ci-dessous."))];
    NSArray *fichiers = A(self.analyse[@"fichiers"]);
    if (fichiers.count) {
        [els addObject:elEntete(T(@"Fichiers les plus lourds de votre dossier"))];
        NSDateFormatter *mois = [NSDateFormatter new];
        mois.locale = localeGardien();
        mois.dateFormat = @"MMMM yyyy";
        for (NSDictionary *fi in fichiers) {
            NSString *c = fi[@"chemin"];
            NSString *dossier = [c.stringByDeletingLastPathComponent stringByReplacingOccurrencesOfString:NSHomeDirectory() withString:@"~"];
            Element *e = elRang(c.lastPathComponent, [NSString stringWithFormat:@"%@ · %@", dossier, [mois stringFromDate:fi[@"date"]]]);
            e.icone = [self iconeApp:c];
            e.valeur = octets([fi[@"octets"] longLongValue]);
            e.valeurForte = YES;
            e.chevron = YES;
            NSURL *u = [NSURL fileURLWithPath:c];
            NSString *nom = c.lastPathComponent;
            void (^corbeille)(void) = ^{ [f supprimer:@[c] titre:[NSString stringWithFormat:T(@"Supprimer « %@ » ?"), nom]]; };
            e.clic = ^{ [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[u]]; };
            e.actions = ^NSArray *{
                return @[actionGlisse(T(@"Afficher"), NSColor.systemBlueColor, NO, ^{ [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[u]]; }),
                         actionGlisse(T(@"Supprimer"), NSColor.systemRedColor, YES, corbeille)];
            };
            e.menu = ^(NSMenu *m) {
                [m addItem:itemMenu(T(@"Ouvrir"), @"arrow.up.forward.app", ^{ [NSWorkspace.sharedWorkspace openURL:u]; })];
                [m addItem:itemMenu(T(@"Afficher dans le Finder"), @"folder", ^{ [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[u]]; })];
                [m addItem:NSMenuItem.separatorItem];
                [m addItem:itemMenu(T(@"Supprimer…"), @"trash", corbeille)];
            };
            [els addObject:e];
        }
    }
    [els addObject:elPied(T(@"Gardien vous demande à chaque fois : supprimer définitivement (la place est libérée tout de suite) ou "
                            @"mettre à la corbeille. Les apps qui utilisent encore les fichiers sont fermées puis rouvertes. Gardien ne "
                            @"propose jamais les fichiers de macOS, ni ceux de votre Bibliothèque en dehors des cas listés ci-dessus."))];
    return els;
}

// MARK: - Journal

/// Relit journal.log s'il a changé. Rend YES si les événements ont changé.
- (BOOL)lireJournal:(BOOL)forcer {
    NSDate *d = [NSFileManager.defaultManager attributesOfItemAtPath:F_JOURNAL error:nil].fileModificationDate;
    if (!forcer && d && [d isEqualToDate:self.dateJournal]) return NO;
    self.dateJournal = d;
    NSMutableArray *ev = [NSMutableArray array];
    for (NSString *f in @[[F_JOURNAL stringByAppendingString:@".1"], F_JOURNAL]) {
        NSString *s = [NSString stringWithContentsOfFile:f encoding:NSUTF8StringEncoding error:nil];
        for (NSString *l in [s componentsSeparatedByString:@"\n"]) if (l.length > 20) [ev addObject:evenementJournal(l)];
    }
    self.evenements = ev.reverseObjectEnumerator.allObjects;
    return YES;
}

- (NSString *)titreJour:(NSString *)date {
    NSDateFormatter *in = [NSDateFormatter new];
    in.dateFormat = @"yyyy-MM-dd";
    NSDate *d = [in dateFromString:date];
    if (!d) return date;
    if ([NSCalendar.currentCalendar isDateInToday:d]) return T(@"Aujourd'hui");
    if ([NSCalendar.currentCalendar isDateInYesterday:d]) return T(@"Hier");
    NSDateFormatter *out = [NSDateFormatter new];
    out.locale = localeGardien();
    out.dateFormat = T(@"EEEE d MMMM");
    NSString *s = [out stringFromDate:d];
    return [[[s substringToIndex:1] uppercaseString] stringByAppendingString:[s substringFromIndex:1]];
}

- (NSArray<Element *> *)pageJournal {
    if (!self.filtresJournal) {
        self.filtresJournal = [Pastilles new];
        self.filtresJournal.titres = @[T(@"Tout"), T(@"Ralentis"), T(@"Fermés"), @"Questions", @"Pauses", T(@"Réglages")];
        __weak Gestionnaire *f = self;
        self.filtresJournal.change = ^(NSInteger i) { [f reconstruire]; };
        self.filtresJournal.translatesAutoresizingMaskIntoConstraints = NO;
        [self.filtresJournal.widthAnchor constraintEqualToConstant:NSMaxX([[self.filtresJournal cadres].lastObject rectValue])].active = YES;
        [self.filtresJournal.heightAnchor constraintEqualToConstant:32].active = YES;
        self.rechJournal = [self champRecherche:T(@"Rechercher")];
    }
    NSArray *filtres = @[@[], @[@"ralenti", @"plafonne", @"normal", @"limite"], @[@"ferme"], @[@"question"], @[@"pause", @"reprise"],
                         @[@"reglages", @"liste"]];
    NSArray *garder = filtres[self.filtresJournal.choisie];
    NSString *q = self.rechJournal.stringValue.lowercaseString;
    double semaine = NSDate.date.timeIntervalSince1970 - 7 * 86400;
    NSDateFormatter *fd = [NSDateFormatter new];
    fd.dateFormat = @"yyyy-MM-dd";
    NSInteger ralentisSemaine = 0;
    for (NSDictionary *e in self.evenements) {
        NSDate *d = [fd dateFromString:e[@"date"]];
        if (d && d.timeIntervalSince1970 >= semaine && [e[@"type"] isEqualToString:@"ralenti"]) ralentisSemaine++;
    }
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(T(@"Journal"),
        [NSString stringWithFormat:@"%@ · %@",
         [NSString stringWithFormat:TN((long)self.evenements.count, @"%@ événement", @"%@ événements"), milliers(self.evenements.count)],
         [NSString stringWithFormat:TN(ralentisSemaine, @"%ld ralentissement cette semaine", @"%ld ralentissements cette semaine"),
          (long)ralentisSemaine]])];
    [els addObject:elVue(barreOutils(@[self.filtresJournal, self.rechJournal]), 44)];
    NSString *jour = nil;
    NSUInteger affiches = 0, caches = 0;
    __weak Gestionnaire *f = self;
    NSMutableArray *gardes = [NSMutableArray array];
    for (NSDictionary *e in self.evenements) {
        if (garder.count && ![garder containsObject:e[@"type"]]) continue;
        if (q.length && ![[NSString stringWithFormat:@"%@ %@", e[@"titre"], e[@"sous"]].lowercaseString containsString:q]) continue;
        [gardes addObject:e];
        if (affiches >= 500) { caches++; continue; }
        if (![e[@"date"] isEqualToString:jour]) {
            jour = e[@"date"];
            Element *t = elEntete([self titreJour:jour]);
            if (affiches == 0) { t.lien = T(@"Exporter"); t.clicLien = ^{ [f exporter]; }; }
            [els addObject:t];
        }
        Element *r = elRang(e[@"titre"], [e[@"sous"] length] ? e[@"sous"] : nil);
        r.symbole = e[@"symbole"];
        r.couleurSymbole = e[@"couleur"];
        r.rond = YES;
        r.valeur = e[@"heure"];
        NSString *brut = e[@"brut"];
        r.menu = ^(NSMenu *m) {
            [m addItem:itemMenu(T(@"Copier la ligne"), @"doc.on.doc", ^{
                [NSPasteboard.generalPasteboard clearContents];
                [NSPasteboard.generalPasteboard setString:brut forType:NSPasteboardTypeString];
            })];
        };
        [els addObject:r];
        affiches++;
    }
    self.evenementsFiltres = gardes;
    if (!affiches) [els addObject:elPied(T(@"Aucun événement."))];
    if (caches) [els addObject:elPied([NSString stringWithFormat:T(@"%@ événements plus anciens ne sont pas affichés : utilisez la recherche ou « Exporter »."),
                                                                 milliers(caches)])];
    return els;
}

- (void)exporter {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.nameFieldStringValue = T(@"Journal Gardien.txt");
    p.allowedContentTypes = @[UTTypePlainText];
    NSArray *lignes = [[self.evenementsFiltres valueForKey:@"brut"] reverseObjectEnumerator].allObjects;
    [p beginSheetModalForWindow:self.fenetre completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        [[[lignes componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] writeToURL:p.URL atomically:YES
                                                                                    encoding:NSUTF8StringEncoding error:nil];
    }];
}

// MARK: - Paramètres : envoi des modifications

- (void)modifier:(NSArray<NSString *> *)chemin valeur:(id)valeur {
    // copie locale (l'interface reflète tout de suite le changement)
    NSMutableDictionary *d = [self cfg];
    for (NSUInteger i = 0; i + 1 < chemin.count; i++) {
        if (![d[chemin[i]] isKindOfClass:NSMutableDictionary.class]) d[chemin[i]] = [NSMutableDictionary dictionary];
        d = d[chemin[i]];
    }
    d[chemin.lastObject] = valeur;
    // et ce qui partira vers gardien.py
    NSMutableDictionary *a = self.enAttente;
    for (NSUInteger i = 0; i + 1 < chemin.count; i++) {
        if (![a[chemin[i]] isKindOfClass:NSMutableDictionary.class]) a[chemin[i]] = [NSMutableDictionary dictionary];
        a = a[chemin[i]];
    }
    a[chemin.lastObject] = valeur;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(appliquer) object:nil];
    [self performSelector:@selector(appliquer) withObject:nil afterDelay:0.5];
}

- (void)appliquer { [self appliquerPuis:nil]; }

/// Envoie à gardien.py les réglages en attente, puis lance `ensuite` (tout de suite s'il n'y a rien à envoyer) :
/// deux écritures de config.json ne se croisent pas.
- (void)appliquerPuis:(void (^)(void))ensuite {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(appliquer) object:nil];
    NSData *json = self.enAttente.count ? [NSJSONSerialization dataWithJSONObject:self.enAttente options:0 error:nil] : nil;
    [self.enAttente removeAllObjects];
    if (json) [self.barre lancerGardien:@[@"reglages", @"ecrire", [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]]
                                ensuite:ensuite];
    else if (ensuite) ensuite();
}

- (void)relireReglagesPuis:(void (^)(void))ensuite {
    NSDictionary *d = lireReglages();
    if (d) self.reglages = [self copieProfonde:d];
    if (ensuite) ensuite();
}

- (double)nombre:(NSArray *)chemin { return N(valeurA([self cfg], chemin), 0); }

/// Rangée « libellé · valeur · − + ».
- (Element *)reglage:(NSString *)titre chemin:(NSArray *)chemin pas:(double)pas min:(double)mini max:(double)maxi
              facteur:(double)facteur format:(NSString *(^)(double))format {
    Element *e = elRang(titre, nil);
    double v = [self nombre:chemin] / facteur;
    e.valeur = format(v);
    __weak Gestionnaire *f = self;
    e.controle = [[PasAPas alloc] initAvec:^(int sens) {
        double nv = MIN(maxi, MAX(mini, round(([f nombre:chemin] / facteur + sens * pas) / pas) * pas));
        [f modifier:chemin valeur:@(nv * facteur)];
        [f reconstruire];
    }];
    return e;
}

/// Rangée avec curseur.
- (Element *)curseur:(NSString *)titre chemin:(NSArray *)chemin min:(double)mini max:(double)maxi format:(NSString *(^)(double))format {
    Element *e = elRang(titre, nil);
    double v = [self nombre:chemin];
    e.valeur = format(v);
    e.valeurForte = YES;
    NSSlider *s = [NSSlider sliderWithValue:v minValue:mini maxValue:maxi target:nil action:nil];
    s.continuous = YES;
    ActionMenu *a = [ActionMenu new];
    __weak Gestionnaire *f = self;
    __weak NSSlider *fs = s;
    a.bloc = ^{
        double nv = round(fs.doubleValue);
        [f modifier:chemin valeur:@(nv)];
        // mise à jour du chiffre sans tout reconstruire (le curseur reste « saisi »)
        CelluleRang *cel = (CelluleRang *)fs.superview;
        if ([cel isKindOfClass:CelluleRang.class]) {
            cel.valeur.stringValue = format(nv);
            cel.needsLayout = YES;
        }
    };
    s.target = a;
    s.action = @selector(agir:);
    pont(s, a);
    s.frame = NSMakeRect(0, 0, 220, 24);
    e.controle = s;
    return e;
}

- (Element *)interrupteur:(NSString *)titre sous:(NSString *)sous actif:(BOOL)actif change:(void (^)(BOOL))change {
    Element *e = elRang(titre, sous);
    e.controle = [[Interrupteur alloc] initActif:actif change:change];
    return e;
}

static NSString *(^const fPct)(double) = ^NSString *(double v) { return pourcent(v); };

// MARK: Paramètres : Processeur, Mémoire

- (NSArray<Element *> *)pageReglagesProcesseur {
    int ncpu = (int)N(self.reglages[@"ncpu"], 8);
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(T(@"Processeur"), T(@"Quand Gardien intervient sur un programme gourmand"))];
    [els addObject:elEntete(T(@"Un programme gourmand"))];
    [els addObject:[self reglage:T(@"Gourmand au-delà de") chemin:@[@"cpu", @"seuil_processus_pct"] pas:5 min:10 max:100 * ncpu facteur:1 format:fPct]];
    [els addObject:[self reglage:T(@"Pendant") chemin:@[@"cpu", @"duree_avant_action_s"] pas:5 min:5 max:600 facteur:1
                          format:^NSString *(double v) { return [NSString stringWithFormat:@"%ld s", lround(v)]; }]];
    [els addObject:elPied([NSString stringWithFormat:T(@"100 %% = un cœur entier. Votre Mac en a %d, donc %d %% au maximum. "
                                                       @"Gardien passe alors le programme en arrière-plan."), ncpu, 100 * ncpu])];
    [els addObject:elEntete(T(@"Quand le Mac entier est saturé"))];
    [els addObject:[self curseur:T(@"Saturé au-delà de") chemin:@[@"cpu", @"seuil_systeme_pct"] min:30 max:100 format:fPct]];
    [els addObject:[self reglage:T(@"Limiter le programme à") chemin:@[@"cpu", @"plafond_pct"] pas:5 min:5 max:100 facteur:1 format:fPct]];
    NSString *(^minutes)(double) = ^NSString *(double v) { return [NSString stringWithFormat:@"%@ min", decimales(v, fmod(v, 1) ? 1 : 0)]; };
    [els addObject:[self reglage:T(@"Pendant") chemin:@[@"cpu", @"duree_plafond_s"] pas:1 min:1 max:60 facteur:60 format:minutes]];
    [els addObject:elPied(T(@"C'est aussi le seuil du rouge dans la barre des menus. Gardien gèle le programme par petites tranches "
                            @"pour qu'il ne prenne pas plus que la limite."))];
    [els addObject:elEntete(T(@"Vous demander de le fermer"))];
    [els addObject:[self reglage:T(@"Après un abus cumulé de") chemin:@[@"cpu", @"question_apres_s"] pas:1 min:1 max:120 facteur:60 format:minutes]];
    [els addObject:elPied(T(@"La question apparaît dans le menu de l'icône, avec une notification."))];
    return els;
}

- (NSArray<Element *> *)pageReglagesMemoire {
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(T(@"Mémoire"), T(@"Quand la mémoire est saturée, et que faire"))];
    [els addObject:elEntete(T(@"Saturée"))];
    [els addObject:[self curseur:T(@"Quand il reste moins de") chemin:@[@"ram", @"seuil_libre_pct"] min:2 max:50
                          format:^NSString *(double v) { return [NSString stringWithFormat:T(@"%ld %% libre"), lround(v)]; }]];
    [els addObject:elPied(T(@"Ou quand macOS signale lui-même un manque de mémoire. C'est le seuil du rouge pour la RAM."))];
    [els addObject:elEntete(T(@"Que faire alors"))];
    [els addObject:[self reglage:T(@"Proposer de fermer au-delà de") chemin:@[@"ram", @"seuil_app_mo"] pas:0.5 min:0.5 max:32 facteur:1024
                          format:^NSString *(double v) { return [NSString stringWithFormat:T(@"%@ Go"), decimales(v, 1)]; }]];
    [els addObject:elPied(T(@"macOS ne permet pas de limiter la mémoire d'une app : Gardien vous propose de fermer la plus grosse, "
                            @"toutes ses parties comprises."))];
    return els;
}

// MARK: Paramètres : Ventilateurs

- (NSArray<Element *> *)pageVentilateurs {
    BOOL installe = [NSFileManager.defaultManager fileExistsAtPath:@"/Library/LaunchDaemons/local.gardien.ventilateurs.plist"];
    int n = nombreVentilateurs();
    NSMutableArray *vit = [NSMutableArray array];
    for (int i = 0; i < n; i++) [vit addObject:milliers(ventilateur(i, "Ac"))];
    NSString *sous = !n ? T(@"Aucun ventilateur sur ce Mac")
                        : [NSString stringWithFormat:TN(n, @"%d ventilateur · %@ tr/min en ce moment", @"%d ventilateurs · %@ tr/min en ce moment"),
                           n, [vit componentsJoinedByString:T(@" et ")]];
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(T(@"Ventilateurs"), sous)];
    __weak Gestionnaire *f = self;
    if (!n) return els;
    if (!installe) {
        [els addObject:elEspace(10)];
        Element *i = elRang(T(@"macOS protège les ventilateurs"), T(@"Un petit programme d'aide est nécessaire pour les régler"));
        i.symbole = @"lock.fill"; i.couleurSymbole = NSColor.systemGrayColor; i.rond = YES;
        [els addObject:i];
        Element *b = elRang(T(@"Installer le réglage des ventilateurs…"), nil);
        b.couleurTitre = NSColor.systemBlueColor;
        b.clic = ^{ [f.barre lancerGardien:@[@"ventilateurs", @"installer"] ensuite:^{ [f relireReglagesPuis:^{ [f reconstruire]; }]; }]; };
        [els addObject:b];
        [els addObject:elPied(T(@"Votre mot de passe administrateur est demandé une seule fois. Vous pourrez le retirer à tout moment : "
                                @"les ventilateurs reviennent alors en automatique."))];
        return els;
    }
    double mini, maxi;
    limitesVentilateurs(&mini, &maxi);
    BOOL manuel = [S(valeurA([self cfg], @[@"ventilateurs", @"mode"])) isEqualToString:@"manuel"];
    double voulu = [self nombre:@[@"ventilateurs", @"tr_min"]];
    double tr = MIN(maxi, MAX(mini, voulu > 0 ? voulu : 3500));

    if (!self.segModeVentilo) self.segModeVentilo = [self segments:@[T(@"Automatique"), T(@"Manuel")] choisi:0 action:@selector(changerModeVentilo:)];
    self.segModeVentilo.selectedSegment = manuel ? 1 : 0;
    self.segModeVentilo.controlSize = NSControlSizeRegular;
    [els addObject:elEspace(10)];
    Element *mode = elRang(@"Mode", nil);
    [self.segModeVentilo removeFromSuperview];
    [self.segModeVentilo sizeToFit];
    mode.controle = self.segModeVentilo;
    [els addObject:mode];

    // grande valeur + curseur, dans la même carte
    NSView *zone = [NSView new];
    Dessin *fond = [Dessin new];
    fond.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    fond.dessin = ^(NSRect b) {
        NSBezierPath *p = [NSBezierPath bezierPath];
        CGFloat r = 12;
        [p moveToPoint:NSMakePoint(0, 0)];
        [p lineToPoint:NSMakePoint(b.size.width, 0)];
        [p lineToPoint:NSMakePoint(b.size.width, b.size.height - r)];
        [p appendBezierPathWithArcFromPoint:NSMakePoint(b.size.width, b.size.height) toPoint:NSMakePoint(b.size.width - r, b.size.height) radius:r];
        [p lineToPoint:NSMakePoint(r, b.size.height)];
        [p appendBezierPathWithArcFromPoint:NSMakePoint(0, b.size.height) toPoint:NSMakePoint(0, b.size.height - r) radius:r];
        [p closePath];
        [C_CARTE setFill];
        [p fill];
        [C_SEPARATEUR setFill];
        NSRectFill(NSMakeRect(14, 0, b.size.width - 14, 0.5));
    };
    [zone addSubview:fond];
    NSTextField *gros = texte(manuel ? milliers(tr) : T(@"macOS décide"), 34, NSFontWeightBold, nil);
    gros.font = arrondie(34, NSFontWeightBold);
    gros.alignment = NSTextAlignmentCenter;
    gros.autoresizingMask = NSViewWidthSizable;
    NSTextField *legende = texte(manuel ? T(@"tours par minute, au minimum") : T(@"les ventilateurs tournent à la vitesse choisie par macOS"),
                                 13, NSFontWeightRegular, C_TEXTE2);
    legende.alignment = NSTextAlignmentCenter;
    legende.autoresizingMask = NSViewWidthSizable;
    NSSlider *s = [NSSlider sliderWithValue:tr minValue:mini maxValue:maxi target:nil action:nil];
    s.continuous = YES;
    s.autoresizingMask = NSViewWidthSizable;
    s.alphaValue = manuel ? 1 : 0.5;
    NSTextField *bas = texte(milliers(mini), 12, NSFontWeightRegular, C_TEXTE2);
    NSTextField *haut = texte(milliers(maxi), 12, NSFontWeightRegular, C_TEXTE2);
    haut.alignment = NSTextAlignmentRight;
    haut.autoresizingMask = NSViewMinXMargin;
    CGFloat W = 700;
    zone.frame = NSMakeRect(0, 0, W, 132);
    fond.frame = zone.bounds;
    gros.frame = NSMakeRect(0, 92, W, 40);
    legende.frame = NSMakeRect(0, 70, W, 18);
    bas.frame = NSMakeRect(16, 28, 60, 16);
    haut.frame = NSMakeRect(W - 76, 28, 60, 16);
    s.frame = NSMakeRect(80, 24, W - 160, 24);
    zone.subviews = @[fond, gros, legende, bas, haut, s];
    for (NSView *v in zone.subviews) if (v != fond && v != haut && v != s && v != bas) v.autoresizingMask = NSViewWidthSizable;
    ActionMenu *a = [ActionMenu new];
    __weak NSSlider *fs = s;
    __weak NSTextField *fg = gros, *fl = legende;
    a.bloc = ^{
        double v = round(fs.doubleValue / 50) * 50;
        if (f.segModeVentilo.selectedSegment != 1) {
            f.segModeVentilo.selectedSegment = 1;
            [f modifier:@[@"ventilateurs", @"mode"] valeur:@"manuel"];
            fs.alphaValue = 1;
            fl.stringValue = T(@"tours par minute, au minimum");
        }
        fg.stringValue = milliers(v);
        [f modifier:@[@"ventilateurs", @"tr_min"] valeur:@(v)];
    };
    s.target = a;
    s.action = @selector(agir:);
    pont(s, a);
    [els addObject:elVue(zone, 132)];
    [els addObject:elPied(puceApple()
        ? T(@"C'est un minimum : si le Mac chauffe, macOS peut toujours les faire tourner plus vite. Si la puce de ce Mac ignore ce "
            @"minimum, Gardien fixe la vitesse lui-même et passe au maximum dès 85 °C, jusqu'à ce que le Mac refroidisse.")
        : T(@"C'est un minimum : si le Mac chauffe, macOS peut toujours les faire tourner plus vite. Gardien ne les "
            @"ralentira jamais sous ce que macOS décide."))];
    [els addObject:elEspace(14)];
    Element *retirer = elRang(T(@"Désinstaller le réglage des ventilateurs"), nil);
    retirer.couleurTitre = NSColor.systemRedColor;
    retirer.clic = ^{
        [f confirmer:T(@"Retirer le réglage des ventilateurs ?") detail:T(@"Les ventilateurs seront de nouveau gérés uniquement par macOS. "
                                                                         @"Votre mot de passe administrateur sera demandé.")
              bouton:T(@"Retirer") alors:^{
                  [f appliquer];
                  [f.barre lancerGardien:@[@"ventilateurs", @"desinstaller"] ensuite:^{ [f reconstruire]; }];
              }];
    };
    [els addObject:retirer];
    return els;
}

- (void)changerModeVentilo:(NSSegmentedControl *)s {
    BOOL manuel = s.selectedSegment == 1;
    if (manuel) {
        double mini, maxi;
        limitesVentilateurs(&mini, &maxi);
        double tr = [self nombre:@[@"ventilateurs", @"tr_min"]];
        [self modifier:@[@"ventilateurs", @"tr_min"] valeur:@(MIN(maxi, MAX(mini, tr ?: 3500)))];
    }
    [self modifier:@[@"ventilateurs", @"mode"] valeur:manuel ? @"manuel" : @"auto"];
    [self reconstruire];
}


// MARK: - Limites par app (feuille « Limiter… »)

- (NSDictionary *)limitePour:(NSString *)nom {
    if (!nom.length) return nil;
    for (id l in A([self cfg][@"limites"])) {
        if (!D(l)) continue;
        NSString *n = S(l[@"nom"]);
        if ([n caseInsensitiveCompare:nom] == NSOrderedSame ||
            fnmatch(n.lowercaseString.UTF8String, nom.lowercaseString.UTF8String, 0) == 0) return l;
    }
    return nil;
}

- (NSString *)resumeLimite:(NSDictionary *)l {
    NSMutableArray *b = [NSMutableArray array];
    if (N(l[@"cpu_max"], 0) > 0) [b addObject:[NSString stringWithFormat:T(@"processeur %@ max"), pourcent(N(l[@"cpu_max"], 0))]];
    if ([l[@"priorite_basse"] boolValue]) [b addObject:T(@"priorité basse")];
    if (N(l[@"ram_max_mo"], 0) > 0)
        [b addObject:[NSString stringWithFormat:T(@"%@ au-delà de %@"), [S(l[@"ram_action"]) isEqualToString:@"fermer"] ? T(@"fermer") : T(@"prévenir"),
                                                taille(N(l[@"ram_max_mo"], 0))]];
    return [b componentsJoinedByString:@" · "];
}

- (void)ouvrirLimite:(NSString *)nom icone:(NSImage *)icone usage:(NSString *)usage {
    if (!self.fenetre || !nom.length) return;
    if (self.feuille) [self fermerFeuille];
    NSDictionary *ex = [self limitePour:nom];
    self.limiteEnCours = [(ex ?: @{@"nom": nom, @"priorite_basse": @NO, @"cpu_max": @0, @"ram_max_mo": @0, @"ram_action": @"prevenir"}) mutableCopy];
    self.contexteFeuille = @{@"nom": S(self.limiteEnCours[@"nom"]), @"icone": icone ?: (id)NSNull.null, @"usage": usage ?: @"",
                             @"existante": @(ex != nil)};
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 560, 620)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                                backing:NSBackingStoreBuffered defer:NO];
    w.titlebarAppearsTransparent = YES;
    w.titleVisibility = NSWindowTitleHidden;
    w.backgroundColor = C_PAGE;
    PageListe *pl = [[PageListe alloc] initWithFrame:NSMakeRect(0, 0, 560, 620)];
    pl.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    pl.contentInsets = NSEdgeInsetsMake(18, 0, 14, 0);
    [w.contentView addSubview:pl];
    self.feuille = w;
    self.listeFeuille = pl;
    [self rafraichirFeuille];
    [self.fenetre beginSheet:w completionHandler:nil];
}

- (void)rafraichirFeuille { [self.listeFeuille remplacer:[self elementsFeuille] garderPosition:YES]; }

- (void)fermerFeuille {
    if (self.feuille) [self.fenetre endSheet:self.feuille];
    [self.feuille orderOut:nil];
    self.feuille = nil;
    self.listeFeuille = nil;
}

- (void)enregistrerLimite:(NSDictionary *)lim retirer:(BOOL)retirer {
    NSMutableArray *liste = [NSMutableArray array];
    for (id l in A([self cfg][@"limites"]))
        if (D(l) && [S(l[@"nom"]) caseInsensitiveCompare:S(lim[@"nom"])] != NSOrderedSame) [liste addObject:l];
    BOOL utile = [lim[@"priorite_basse"] boolValue] || N(lim[@"cpu_max"], 0) > 0 || N(lim[@"ram_max_mo"], 0) > 0;
    if (!retirer && utile) [liste addObject:[lim copy]];
    [self modifier:@[@"limites"] valeur:liste];
    [self reconstruire];
}

- (NSButton *)bouton:(NSString *)titre touche:(NSString *)touche bloc:(void (^)(void))bloc {
    ActionMenu *a = [ActionMenu new];
    a.bloc = bloc;
    NSButton *b = [NSButton buttonWithTitle:titre target:a action:@selector(agir:)];
    b.keyEquivalent = touche ?: @"";
    b.controlSize = NSControlSizeLarge;
    pont(b, a);
    return b;
}

- (NSArray<Element *> *)elementsFeuille {
    __weak Gestionnaire *f = self;
    NSMutableDictionary *lim = self.limiteEnCours;
    NSDictionary *ctx = self.contexteFeuille;
    NSString *nom = ctx[@"nom"];
    NSImage *ic = [ctx[@"icone"] isKindOfClass:NSImage.class] ? ctx[@"icone"] : nil;
    int ncpu = (int)N(self.reglages[@"ncpu"], 8);
    NSMutableArray *els = [NSMutableArray array];

    Dessin *tete = [Dessin new];
    NSString *usage = ctx[@"usage"];
    tete.dessin = ^(NSRect b) {
        NSRect r = NSMakeRect(0, 6, 46, 46);
        if (ic) [ic drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
        else {
            [NSColor.systemGrayColor setFill];
            [[NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10] fill];
        }
        ecrire([NSString stringWithFormat:T(@"Limiter %@"), joliNom(nom)], NSMakePoint(60, 6), [NSFont systemFontOfSize:20 weight:NSFontWeightBold], nil);
        ecrireBloc(usage.length ? usage : @"", NSMakeRect(60, 34, b.size.width - 60, 34), [NSFont systemFontOfSize:12], C_TEXTE2);
    };
    [els addObject:elVue(tete, 72)];

    [els addObject:elEntete(T(@"Processeur"))];
    [els addObject:[self interrupteur:T(@"Priorité basse")
                                 sous:T(@"Processeur, disque et réseau seulement quand ils sont libres")
                                actif:[lim[@"priorite_basse"] boolValue] change:^(BOOL on) { lim[@"priorite_basse"] = @(on); }]];
    BOOL plafond = N(lim[@"cpu_max"], 0) > 0;
    [els addObject:[self interrupteur:T(@"Plafonner le processeur") sous:nil actif:plafond change:^(BOOL on) {
        lim[@"cpu_max"] = @(on ? 50 : 0);
        [f rafraichirFeuille];
    }]];
    if (plafond) {
        Element *e = elRang(T(@"Au maximum"), nil);
        e.valeur = pourcent(N(lim[@"cpu_max"], 50));
        e.controle = [[PasAPas alloc] initAvec:^(int sens) {
            lim[@"cpu_max"] = @(MIN(100 * ncpu, MAX(10, N(lim[@"cpu_max"], 50) + sens * 10)));
            [f rafraichirFeuille];
        }];
        [els addObject:e];
    }
    NSString *pied = [NSString stringWithFormat:T(@"100 %% = un cœur entier (votre Mac en a %d). Pour tenir la limite, Gardien gèle l'app par "
                                                  @"petites tranches : une vidéo ou un appel peut saccader."), ncpu];
    if (correspondA(nom, nom, A(valeurA([self cfg], @[@"sans_gel"]))))
        pied = [pied stringByAppendingString:T(@" Elle est dans « Jamais gelées » : votre limite passe quand même avant.")];
    [els addObject:elPied(pied)];

    [els addObject:elEntete(T(@"Mémoire"))];
    BOOL memoire = N(lim[@"ram_max_mo"], 0) > 0;
    [els addObject:[self interrupteur:T(@"Surveiller la mémoire") sous:nil actif:memoire change:^(BOOL on) {
        lim[@"ram_max_mo"] = @(on ? 4096 : 0);
        [f rafraichirFeuille];
    }]];
    if (memoire) {
        Element *e = elRang(T(@"Au-delà de"), nil);
        e.valeur = [NSString stringWithFormat:T(@"%@ Go"), decimales(N(lim[@"ram_max_mo"], 4096) / 1024, 1)];
        e.controle = [[PasAPas alloc] initAvec:^(int sens) {
            lim[@"ram_max_mo"] = @(MIN(65536, MAX(512, N(lim[@"ram_max_mo"], 4096) + sens * 512)));
            [f rafraichirFeuille];
        }];
        [els addObject:e];
        Element *a = elRang(T(@"Alors"), nil);
        NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithLabels:@[T(@"Me prévenir"), T(@"La fermer")]
                                                                    trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:nil];
        seg.selectedSegment = [S(lim[@"ram_action"]) isEqualToString:@"fermer"] ? 1 : 0;
        ActionMenu *porteur = [ActionMenu new];
        __weak NSSegmentedControl *fs = seg;
        porteur.bloc = ^{ lim[@"ram_action"] = fs.selectedSegment == 1 ? @"fermer" : @"prevenir"; };
        seg.target = porteur;
        seg.action = @selector(agir:);
        pont(seg, porteur);
        [seg sizeToFit];
        a.controle = seg;
        [els addObject:a];
    }
    [els addObject:elPied(T(@"macOS ne permet pas de plafonner la mémoire d'une app : Gardien vous prévient dans le menu de l'icône, "
                            @"ou la ferme proprement (elle peut proposer d'enregistrer)."))];

    NSStackView *boutons = [NSStackView new];
    boutons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    if ([ctx[@"existante"] boolValue]) {
        Capsule *ret = [Capsule avec:T(@"Retirer les limites") teinte:NSColor.systemRedColor clic:^{
            [f enregistrerLimite:lim retirer:YES];
            [f fermerFeuille];
        }];
        [ret.widthAnchor constraintEqualToConstant:ret.frame.size.width].active = YES;
        [ret.heightAnchor constraintEqualToConstant:24].active = YES;
        [boutons addView:ret inGravity:NSStackViewGravityLeading];
    }
    [boutons addView:[self bouton:T(@"Annuler") touche:@"\033" bloc:^{ [f fermerFeuille]; }] inGravity:NSStackViewGravityTrailing];
    [boutons addView:[self bouton:T(@"Appliquer") touche:@"\r" bloc:^{
        [f enregistrerLimite:lim retirer:NO];
        [f fermerFeuille];
    }] inGravity:NSStackViewGravityTrailing];
    NSView *rangee = [NSView new];
    boutons.translatesAutoresizingMaskIntoConstraints = NO;
    [rangee addSubview:boutons];
    [NSLayoutConstraint activateConstraints:@[[boutons.leadingAnchor constraintEqualToAnchor:rangee.leadingAnchor],
                                              [boutons.trailingAnchor constraintEqualToAnchor:rangee.trailingAnchor],
                                              [boutons.centerYAnchor constraintEqualToAnchor:rangee.centerYAnchor]]];
    [els addObject:elVue(rangee, 52)];
    return els;
}

/// Menu des apps ouvertes, pour en choisir une.
- (void)menuAppsOuvertes:(void (^)(NSString *nom, NSString *chemin))choix {
    NSMenu *m = [NSMenu new];
    NSMutableArray *apps = [NSMutableArray array];
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
        if (a.activationPolicy == NSApplicationActivationPolicyRegular && a.bundleURL) [apps addObject:a];
    [apps sortUsingComparator:^NSComparisonResult(NSRunningApplication *a, NSRunningApplication *b) {
        return [a.localizedName localizedCaseInsensitiveCompare:b.localizedName];
    }];
    for (NSRunningApplication *a in apps) {
        NSString *nom = a.bundleURL.lastPathComponent.stringByDeletingPathExtension, *chemin = a.bundleURL.path;
        NSMenuItem *i = itemMenu(a.localizedName ?: nom, nil, ^{ choix(nom, chemin); });
        NSImage *ic = [a.icon copy];
        ic.size = NSMakeSize(16, 16);
        i.image = ic;
        [m addItem:i];
    }
    [m popUpMenuPositioningItem:nil atLocation:NSEvent.mouseLocation inView:nil];
}

// MARK: Paramètres : Applications

- (void)ajouter:(NSString *)nom liste:(NSArray<NSString *> *)chemin {
    nom = [nom stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!nom.length) return;
    NSMutableArray *l = [A(valeurA([self cfg], chemin)) mutableCopy];
    if (![l containsObject:nom]) [l addObject:nom];
    [self modifier:chemin valeur:l];
    // une app ne peut pas être à la fois protégée et inutile
    NSArray *opposee = [chemin isEqualToArray:@[@"proteges"]] ? @[@"inutiles", @"liste"]
                     : [chemin isEqualToArray:@[@"inutiles", @"liste"]] ? @[@"proteges"] : nil;
    if (opposee) {
        NSMutableArray *o = [A(valeurA([self cfg], opposee)) mutableCopy];
        if ([o containsObject:nom]) { [o removeObject:nom]; [self modifier:opposee valeur:o]; }
    }
    [self reconstruire];
}

- (void)retirer:(NSString *)nom liste:(NSArray<NSString *> *)chemin {
    NSMutableArray *l = [A(valeurA([self cfg], chemin)) mutableCopy];
    [l removeObject:nom];
    [self modifier:chemin valeur:l];
    [self reconstruire];
}

- (void)menuAjouter:(NSArray *)chemin titre:(NSString *)titreListe {
    NSMenu *m = [NSMenu new];
    NSMutableDictionary *ouvertes = [NSMutableDictionary dictionary];      // nom de dossier .app -> libellé
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) {
        if (a.activationPolicy != NSApplicationActivationPolicyRegular) continue;
        NSString *n = a.bundleURL.lastPathComponent.stringByDeletingPathExtension ?: a.localizedName;
        if (n.length) ouvertes[n] = a.localizedName.length ? a.localizedName : n;
    }
    NSMenuItem *sous = [[NSMenuItem alloc] initWithTitle:T(@"Une app ouverte en ce moment") action:nil keyEquivalent:@""];
    sous.image = symbole(@"macwindow", nil, 13, NSFontWeightRegular);
    NSMenu *sm = [NSMenu new];
    __weak Gestionnaire *f = self;
    for (NSString *n in [ouvertes keysSortedByValueUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
        NSString *lib = [ouvertes[n] isEqualToString:n] ? n : [NSString stringWithFormat:@"%@ (%@)", ouvertes[n], n];
        NSMenuItem *i = itemMenu(lib, nil, ^{ [f ajouter:n liste:chemin]; });
        NSImage *ic = [self iconeParNom:n];
        if (ic) { NSImage *c = [ic copy]; c.size = NSMakeSize(16, 16); i.image = c; }
        [sm addItem:i];
    }
    sous.submenu = sm;
    [m addItem:sous];
    [m addItem:itemMenu(T(@"Choisir une app dans Applications…"), @"folder", ^{
        NSOpenPanel *p = [NSOpenPanel openPanel];
        p.directoryURL = [NSURL fileURLWithPath:@"/Applications"];
        p.allowedContentTypes = @[UTTypeApplicationBundle];
        p.allowsMultipleSelection = YES;
        p.prompt = T(@"Ajouter");
        p.message = [NSString stringWithFormat:T(@"Choisissez les apps à ajouter à « %@ »"), titreListe];
        [p beginSheetModalForWindow:f.fenetre completionHandler:^(NSModalResponse r) {
            if (r != NSModalResponseOK) return;
            for (NSURL *u in p.URLs) [f ajouter:u.lastPathComponent.stringByDeletingPathExtension liste:chemin];
        }];
    })];
    [m addItem:NSMenuItem.separatorItem];
    [m addItem:itemMenu(T(@"Taper un nom (accepte *)…"), @"character.cursor.ibeam", ^{
        NSAlert *a = [NSAlert new];
        a.messageText = [NSString stringWithFormat:T(@"Ajouter à « %@ »"), titreListe];
        a.informativeText = T(@"Nom du programme ou de l'application. * remplace n'importe quels caractères (ex. Google*Update*).");
        NSTextField *champ = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
        a.accessoryView = champ;
        [a addButtonWithTitle:T(@"Ajouter")];
        [a addButtonWithTitle:T(@"Annuler")];
        a.window.initialFirstResponder = champ;
        [a beginSheetModalForWindow:f.fenetre completionHandler:^(NSModalResponse r) {
            if (r == NSAlertFirstButtonReturn) [f ajouter:champ.stringValue liste:chemin];
        }];
    })];
    [m popUpMenuPositioningItem:nil atLocation:NSEvent.mouseLocation inView:nil];
}

- (void)ajouterListe:(NSMutableArray *)els titre:(NSString *)titre chemin:(NSArray *)chemin pied:(NSString *)pied {
    [els addObject:elEntete(titre)];
    __weak Gestionnaire *f = self;
    NSArray *noms = A(valeurA([self cfg], chemin));
    for (id n in noms) {
        if (![n isKindOfClass:NSString.class]) continue;
        Element *e = elRang(n, nil);
        NSImage *ic = [self iconeParNom:n];
        if (ic) e.icone = ic;
        else { e.symbole = [n containsString:@"*"] ? @"asterisk" : @"app.dashed"; e.couleurSymbole = NSColor.systemGrayColor; }
        e.actions = ^NSArray *{ return @[actionGlisse(T(@"Retirer"), NSColor.systemRedColor, YES, ^{ [f retirer:n liste:chemin]; })]; };
        e.menu = ^(NSMenu *m) { [m addItem:itemMenu(T(@"Retirer de la liste"), @"minus.circle", ^{ [f retirer:n liste:chemin]; })]; };
        [els addObject:e];
    }
    Element *aj = elRang(T(@"Ajouter une app…"), nil);
    aj.couleurTitre = NSColor.systemBlueColor;
    aj.symbole = @"plus";
    aj.couleurSymbole = NSColor.systemGreenColor;
    aj.rond = YES;
    NSString *t = titre;
    aj.clic = ^{ [f menuAjouter:chemin titre:avantDeuxPoints(t)]; };          // « Protégées », « Protected »
    [els addObject:aj];
    if (pied) [els addObject:elPied(pied)];
}

- (NSArray<Element *> *)pageApplications {
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(T(@"Applications"), T(@"Ce que Gardien doit limiter, protéger, fermer, ou ne jamais geler"))];
    __weak Gestionnaire *f = self;
    [els addObject:elEntete(T(@"Limitées : ressources plafonnées par vous"))];
    for (id l in A(valeurA([self cfg], @[@"limites"]))) {
        if (!D(l)) continue;
        NSString *nom = S(l[@"nom"]);
        Element *e = elRang(nom, [self resumeLimite:l]);
        e.couleurSous = NSColor.systemIndigoColor;
        NSImage *ic = [self iconeParNom:nom];
        if (ic) e.icone = ic; else { e.symbole = @"app.dashed"; e.couleurSymbole = NSColor.systemGrayColor; }
        e.chevron = YES;
        e.clic = ^{ [f ouvrirLimite:nom icone:ic usage:T(@"Limites actuelles")]; };
        e.actions = ^NSArray *{ return @[actionGlisse(T(@"Retirer"), NSColor.systemRedColor, YES, ^{ [f enregistrerLimite:l retirer:YES]; })]; };
        e.menu = ^(NSMenu *m) {
            [m addItem:itemMenu(T(@"Modifier…"), @"slider.horizontal.3", ^{ [f ouvrirLimite:nom icone:ic usage:T(@"Limites actuelles")]; })];
            [m addItem:itemMenu(T(@"Retirer les limites"), @"minus.circle", ^{ [f enregistrerLimite:l retirer:YES]; })];
        };
        [els addObject:e];
    }
    Element *lim = elRang(T(@"Limiter une app…"), nil);
    lim.couleurTitre = NSColor.systemBlueColor;
    lim.symbole = @"plus";
    lim.couleurSymbole = NSColor.systemGreenColor;
    lim.rond = YES;
    lim.clic = ^{ [f menuAppsOuvertes:^(NSString *nom, NSString *chemin) { [f ouvrirLimite:nom icone:[f iconeApp:chemin] usage:nil]; }]; };
    [els addObject:lim];
    [els addObject:elPied(T(@"Les limites s'appliquent dès que l'app tourne, et à chaque relance. Elles passent avant les protégées et "
                            @"s'arrêtent pendant les pauses de Gardien."))];
    [self ajouterListe:els titre:T(@"Protégées : Gardien n'y touche jamais") chemin:@[@"proteges"] pied:nil];
    [self ajouterListe:els titre:T(@"Inutiles : fermées par Gardien") chemin:@[@"inutiles", @"liste"] pied:nil];
    // quand fermer les inutiles
    Element *quand = elRang(T(@"Fermer les inutiles"), nil);
    NSPopUpButton *pop = [NSPopUpButton new];
    NSArray *choix = @[@[T(@"seulement si elles consomment"), @"si_gourmand"], @[T(@"dès qu'elles apparaissent"), @"toujours"],
                       @[T(@"jamais"), @"jamais"]];
    NSString *actuel = S(valeurA([self cfg], @[@"inutiles", @"quand_terminer"]));
    for (NSArray *c in choix) {
        [pop addItemWithTitle:c[0]];
        pop.lastItem.representedObject = c[1];
        if ([c[1] isEqualToString:actuel]) [pop selectItem:pop.lastItem];
    }
    pop.target = self;
    pop.action = @selector(quandTerminer:);
    [pop sizeToFit];
    quand.controle = pop;
    [els addObject:elEspace(12)];
    [els addObject:quand];
    [els addObject:[self reglage:T(@"« Consommer » : plus de") chemin:@[@"inutiles", @"cpu_pct"] pas:5 min:1 max:800 facteur:1
                          format:^NSString *(double v) { return [NSString stringWithFormat:T(@"%ld %% CPU"), lround(v)]; }]];
    [els addObject:[self reglage:T(@"ou plus de") chemin:@[@"inutiles", @"ram_mo"] pas:50 min:10 max:65536 facteur:1
                          format:^NSString *(double v) { return taille(v); }]];
    [els addObject:elPied(T(@"L'un ou l'autre suffit. Les inutiles sont aussi fermées quand la mémoire est saturée."))];
    [self ajouterListe:els titre:T(@"Jamais gelées : visio, musique, navigateurs") chemin:@[@"sans_gel"]
                  pied:T(@"Elles peuvent être ralenties, mais jamais gelées : un appel ou une musique ne doit pas saccader. "
                         @"Glissez une ligne vers la gauche pour la retirer.")];
    return els;
}

/// « gardien langue fr|en » écrit le choix dans config.json ; l'icône refait alors cette fenêtre dans la nouvelle langue.
- (void)choisirLangue:(NSPopUpButton *)p {
    NSString *l = p.selectedItem.representedObject;
    if (!l || [l isEqualToString:langueGardien()]) return;
    Barre *b = self.barre;
    [self appliquerPuis:^{ [b lancerGardien:@[@"langue", l] ensuite:^{ [b verifierLangue]; }]; }];
}

- (void)quandTerminer:(NSPopUpButton *)p {
    NSString *c = p.selectedItem.representedObject;
    if (c) [self modifier:@[@"inutiles", @"quand_terminer"] valeur:c];
}

// MARK: Paramètres : Général

- (NSArray<Element *> *)pageGeneral {
    __weak Gestionnaire *f = self;
    NSMutableArray *els = [NSMutableArray arrayWithObject:elTitre(T(@"Général"), T(@"Démarrage, affichage et fichiers"))];
    [els addObject:elEspace(10)];
    // langue de Gardien (fenêtre, menu, notifications, commande gardien) : appliquée tout de suite
    Element *langue = elRang(T(@"Langue"), nil);
    NSPopUpButton *popLangue = [NSPopUpButton new];
    for (NSArray *l in @[@[@"Français", @"fr"], @[@"English", @"en"]]) {     // chaque langue écrite dans sa langue
        [popLangue addItemWithTitle:l[0]];
        popLangue.lastItem.representedObject = l[1];
        if ([l[1] isEqualToString:langueGardien()]) [popLangue selectItem:popLangue.lastItem];
    }
    popLangue.target = self;
    popLangue.action = @selector(choisirLangue:);
    [popLangue sizeToFit];
    langue.controle = popLangue;
    [els addObject:langue];
    [els addObject:elEspace(14)];
    [els addObject:[self interrupteur:T(@"Surveiller le Mac automatiquement") sous:T(@"Gardien démarre avec le Mac")
                                actif:[self.reglages[@"service_actif"] boolValue] change:^(BOOL on) {
        f.reglages[@"service_actif"] = @(on);
        if (on) { [f.barre lancerGardien:@[@"service", @"activer"] ensuite:nil]; return; }
        [f confirmer:T(@"Arrêter la surveillance automatique ?")
              detail:T(@"Gardien ne freinera et ne fermera plus rien, et ne démarrera plus avec le Mac.")
              bouton:T(@"Arrêter") alors:^{ [f.barre lancerGardien:@[@"service", @"desactiver"] ensuite:nil]; }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [f relireReglagesPuis:^{ [f reconstruire]; }]; });
    }]];
    [els addObject:[self interrupteur:T(@"Icône dans la barre des menus") sous:nil
                                actif:[self.reglages[@"barre_active"] boolValue] change:^(BOOL on) {
        if (on) return;
        [f confirmer:T(@"Retirer l'icône de la barre des menus ?")
              detail:T(@"Cette fenêtre se fermera aussi. Pour retrouver l'icône, ouvrez Gardien depuis le dossier Applications.")
              bouton:T(@"Retirer") alors:^{ [f appliquer]; [f.barre lancerGardien:@[@"barre", @"desactiver"] ensuite:nil]; }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [f reconstruire]; });
    }]];
    [els addObject:[self interrupteur:T(@"Température dans la barre des menus") sous:T(@"Toujours visible dans le menu")
                                actif:[valeurA([self cfg], @[@"barre", @"temperature_dans_la_barre"]) boolValue] change:^(BOOL on) {
        [f modifier:@[@"barre", @"temperature_dans_la_barre"] valeur:@(on)];
    }]];
    [els addObject:[self reglage:T(@"Mesurer toutes les") chemin:@[@"intervalle_s"] pas:1 min:2 max:60 facteur:1
                          format:^NSString *(double v) { return [NSString stringWithFormat:@"%ld s", lround(v)]; }]];
    [els addObject:elPied(T(@"Plus souvent : plus réactif, mais Gardien consomme un peu plus."))];
    [els addObject:elEspace(14)];
    Element *fichier = elRang(T(@"Fichier de réglages"), T(@"Pour les experts"));
    fichier.chevron = YES;
    fichier.clic = ^{ ouvrirAvec(@"TextEdit", F_CONFIG); };
    [els addObject:fichier];
    Element *brut = elRang(T(@"Journal brut"), T(@"Toutes les actions, en texte"));
    brut.chevron = YES;
    brut.clic = ^{ ouvrirAvec(@"Console", F_JOURNAL); };
    [els addObject:brut];
    [els addObject:elEspace(14)];
    Element *origine = elRang(T(@"Revenir aux réglages d'origine"), nil);
    origine.couleurTitre = NSColor.systemRedColor;
    origine.clic = ^{
        [f confirmer:T(@"Revenir aux réglages d'origine ?")
              detail:T(@"Tous les seuils et les trois listes reprennent leurs valeurs de départ. Vos réglages actuels sont gardés dans config.json.ancien.")
              bouton:T(@"Revenir aux réglages d'origine") alors:^{
                  [f.enAttente removeAllObjects];
                  [f.barre lancerGardien:@[@"reglages", @"origine"] ensuite:^{ [f relireReglagesPuis:^{ [f reconstruire]; }]; }];
              }];
    };
    [els addObject:origine];
    [els addObject:elPied(T(@"Efface aussi vos listes d'applications. Une copie des réglages actuels est gardée."))];
    [els addObjectsFromArray:[self sectionAPropos]];
    return els;
}

/// Version, droits d'auteur, signature itsj2D et intégrité des éléments installés.
- (NSArray<Element *> *)sectionAPropos {
    NSMutableArray *els = [NSMutableArray array];
    [els addObject:elEntete(T(@"À propos"))];
    Element *v = elRang([NSString stringWithFormat:@"Gardien %@", NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @""],
                        copyrightGardien());
    v.symbole = @"gauge.with.dots.needle.67percent"; v.couleurSymbole = NSColor.systemBlueColor; v.rond = YES;
    [els addObject:v];

    void (^ajouter)(NSString *, NSDictionary *) = ^(NSString *quoi, NSDictionary *s) {
        Authenticite a = (Authenticite)[s[@"etat"] integerValue];
        Element *e = elRang([NSString stringWithFormat:T(@"%@ : %@"), quoi, texteSignature(s)],
                            [s[@"certificat"] length] == 95
                                ? [NSString stringWithFormat:T(@"Certificat SHA-256 %@ … %@"), [s[@"certificat"] substringToIndex:11],
                                   [s[@"certificat"] substringFromIndex:84]]
                                : T(@"Pas de certificat"));
        e.symbole = a == AuthOfficielle ? @"checkmark.seal.fill" : a == AuthModifiee ? @"exclamationmark.triangle.fill" : @"seal";
        e.couleurSymbole = a == AuthOfficielle ? NSColor.systemGreenColor : a == AuthModifiee ? NSColor.systemRedColor : NSColor.systemOrangeColor;
        e.rond = YES;
        [els addObject:e];
    };
    ajouter(@"App", signatureApp());
    if ([NSFileManager.defaultManager fileExistsAtPath:AIDE_VENTILOS_INSTALLEE])
        ajouter(T(@"Programme d'aide"), signatureDe([NSURL fileURLWithPath:AIDE_VENTILOS_INSTALLEE]));

    NSNumber *py = gardienPyConforme(DOSSIER);
    Element *g = elRang(!py ? T(@"Script de surveillance : empreinte inconnue")
                            : py.boolValue ? T(@"Script de surveillance : conforme") : T(@"Script de surveillance : modifié"),
                        !py ? T(@"Cette app a été construite sans empreinte")
                            : py.boolValue ? T(@"gardien.py correspond à l'empreinte SHA-256 enregistrée dans l'app")
                                           : T(@"gardien.py ne correspond plus à l'empreinte SHA-256 de cette version"));
    g.symbole = !py ? @"questionmark" : py.boolValue ? @"checkmark.shield.fill" : @"exclamationmark.shield.fill";
    g.couleurSymbole = !py ? NSColor.systemGrayColor : py.boolValue ? NSColor.systemGreenColor : NSColor.systemRedColor;
    g.rond = YES;
    [els addObject:g];

    Element *l = elRang(T(@"Licence"), T(@"Conditions d'utilisation de Gardien"));
    l.chevron = YES;
    l.clic = ^{       // la traduction anglaise (LICENSE.en.txt), sinon le texte français, qui fait foi
        NSString *en = enAnglais() ? [NSBundle.mainBundle pathForResource:@"LICENSE.en" ofType:@"txt"] : nil;
        ouvrirAvec(@"TextEdit", en ?: [NSBundle.mainBundle pathForResource:@"LICENSE" ofType:@"txt"]);
    };
    [els addObject:l];
    [els addObject:elPied(T(@"Les versions officielles sont signées par itsj2D. Une signature invalide veut dire que l'app a "
                            @"été modifiée après sa publication : réinstallez-la depuis le paquet officiel."))];
    return els;
}

// MARK: - Aperçu

static NSEvent *souris(NSEventType type, NSPoint p, NSWindow *w) {
    return [NSEvent mouseEventWithType:type location:p modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}

+ (int)essaiRecherche:(Barre *)barre {
    Gestionnaire *g = [[Gestionnaire alloc] initAvecBarre:barre reglages:lireReglages()];
    [g construireFenetre];
    [g.fenetre setContentSize:NSMakeSize(1060, 900)];
    g.fenetre.alphaValue = 0;                                  // invisible, et jamais cliquable à la souris
    g.fenetre.ignoresMouseEvents = YES;
    [g.fenetre orderFrontRegardless];
    [g.fenetre makeKeyWindow];
    [g lireJournal:YES];
    g.lectureEnCours = NO;
    [g lireProcessus];
    for (int i = 0; i < 60 && g.lectureEnCours; i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    [g lirePorts];
    for (int i = 0; i < 60 && g.lectureEnCours; i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    int erreurs = 0;
    NSArray *cas = @[@[@"proc", @"rechProc", @"opera"], @[@"ports", @"rechPorts", @"5"], @[@"jour", @"rechJournal", @"opera"]];
    for (NSArray *c in cas) {
        [g allerA:c[0]];
        [g.fenetre.contentView layoutSubtreeIfNeeded];
        [g.liste.table layoutSubtreeIfNeeded];
        NSSearchField *champ = [g valueForKey:c[1]];
        NSUInteger avant = g.liste.elements.count;
        if (!champ.window) { printf("%s : champ absent de la fenêtre\n", [c[0] UTF8String]); erreurs++; continue; }
        NSRect r = [champ convertRect:champ.bounds toView:nil];
        NSPoint p = NSMakePoint(NSMidX(r), NSMidY(r));
        NSEvent *bas = souris(NSEventTypeLeftMouseDown, p, g.fenetre);
        NSView *touchee = [g.fenetre.contentView.superview hitTest:p];
        printf("  %s : fenêtre active %s, vue sous le clic : %s\n", [c[0] UTF8String], g.fenetre.isKeyWindow ? "oui" : "non",
               NSStringFromClass(touchee.class).UTF8String);
        BOOL accepte = [g.liste.table validateProposedFirstResponder:champ forEvent:bas];
        [NSApp postEvent:souris(NSEventTypeLeftMouseUp, p, g.fenetre) atStart:NO];
        [g.fenetre sendEvent:bas];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        NSResponder *fr = g.fenetre.firstResponder;
        BOOL focus = [fr isKindOfClass:NSTextView.class] && [(NSTextView *)fr delegate] == (id)champ;
        for (NSUInteger i = 0; i < [c[2] length]; i++) {
            NSString *ch = [c[2] substringWithRange:NSMakeRange(i, 1)];
            NSEvent *k = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
                                         timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:g.fenetre.windowNumber
                                           context:nil characters:ch charactersIgnoringModifiers:ch isARepeat:NO keyCode:0];
            [g.fenetre sendEvent:k];
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        }
        BOOL texte = [champ.stringValue isEqualToString:c[2]];
        NSUInteger apres = g.liste.elements.count;
        // le focus doit survivre à un rafraîchissement (toutes les 5 s)
        [g reconstruire];
        fr = g.fenetre.firstResponder;
        BOOL garde = [fr isKindOfClass:NSTextView.class] && [(NSTextView *)fr delegate] == (id)champ;
        BOOL ok = accepte && focus && texte && apres < avant && garde;
        if (!ok) erreurs++;
        printf("%-6s clic accepté %s, focus %s, texte « %s », lignes %lu -> %lu, focus après rafraîchissement %s : %s\n",
               [c[0] UTF8String], accepte ? "oui" : "NON", focus ? "oui" : "NON", champ.stringValue.UTF8String,
               (unsigned long)avant, (unsigned long)apres, garde ? "oui" : "NON", ok ? "OK" : "ÉCHEC");
        champ.stringValue = @"";
    }
    [g.fenetre orderOut:nil];
    printf(erreurs ? "ÉCHEC\n" : "TOUT OK\n");
    return erreurs ? 1 : 0;
}

+ (void)apercuDans:(NSString *)dossier barre:(Barre *)barre {
    Gestionnaire *g = [[Gestionnaire alloc] initAvecBarre:barre reglages:lireReglages()];
    [g construireFenetre];
    g.fenetre.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [g lireJournal:YES];
    // lectures synchrones pour l'aperçu
    g.lectureEnCours = NO;
    [g analyserDisque:YES];
    for (int i = 0; i < 1800 && g.analyseEnCours; i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    for (NSString *p in @[@"proc", @"perf", @"disque", @"ports", @"jour", @"r-cpu", @"r-ram", @"r-fan", @"r-apps", @"r-gen"]) {
        if ([p isEqualToString:@"proc"] || [p isEqualToString:@"perf"]) {
            [g lireProcessus];
            for (int i = 0; i < 40 && g.lectureEnCours; i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        }
        if ([p isEqualToString:@"ports"]) {
            [g lirePorts];
            for (int i = 0; i < 60 && g.lectureEnCours; i++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        }
        g.page = p;
        [g.liste remplacer:[g elementsDe:p] garderPosition:NO];
        for (NSUInteger i = 0; i < g.entrees.count; i++) {
            if ([g.entrees[i][@"id"] isEqualToString:p]) [g.laterale selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
        }
        [g.fenetre setContentSize:NSMakeSize(1060, 900)];
        [g.fenetre.contentView layoutSubtreeIfNeeded];
        [g.liste.table layoutSubtreeIfNeeded];
        NSView *v = g.fenetre.contentView;
        NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
        [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
            writeToFile:[dossier stringByAppendingPathComponent:[NSString stringWithFormat:@"gestionnaire-%@.png", p]] atomically:YES];
    }
    // la feuille « Limiter… », rendue seule
    GroupeProcessus *top = [g plusGourmand:NO];
    g.limiteEnCours = [@{@"nom": top.nom ?: @"Opera", @"priorite_basse": @YES, @"cpu_max": @50, @"ram_max_mo": @4096,
                         @"ram_action": @"prevenir"} mutableCopy];
    g.contexteFeuille = @{@"nom": top.nom ?: @"Opera", @"icone": [g iconeApp:top.cheminApp] ?: (id)NSNull.null,
                          @"usage": [NSString stringWithFormat:TN(25, @"%@ processus · %@ de processeur · %@ de mémoire en ce moment", nil),
                                     milliers(25), pourcent(30), taille(6246)], @"existante": @YES};
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 560, 620) styleMask:NSWindowStyleMaskTitled
                                                backing:NSBackingStoreBuffered defer:NO];
    w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    PageListe *pl = [[PageListe alloc] initWithFrame:NSMakeRect(0, 0, 560, 620)];
    pl.contentInsets = NSEdgeInsetsMake(18, 0, 14, 0);
    w.contentView = pl;
    [pl remplacer:[g elementsFeuille] garderPosition:NO];
    [pl layoutSubtreeIfNeeded];
    NSBitmapImageRep *rep = [pl bitmapImageRepForCachingDisplayInRect:pl.bounds];
    [pl cacheDisplayInRect:pl.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[dossier stringByAppendingPathComponent:@"gestionnaire-limiter.png"] atomically:YES];
}

@end
