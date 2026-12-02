// © 2026 J2D_dev. Tous droits réservés.
// Gestionnaire.h : la fenêtre « Gestionnaire Gardien » (Processus, Performances, Ports, Journal, Paramètres).
#pragma once
#import <Cocoa/Cocoa.h>

@class Barre;

@interface Gestionnaire : NSObject <NSWindowDelegate>
/// `reglages` : résultat de « gardien reglages lire ».
- (instancetype)initAvecBarre:(Barre *)barre reglages:(NSDictionary *)reglages;
/// Pages : proc, perf, ports, jour, r-cpu, r-ram, r-fan, r-apps, r-gen.
- (void)montrerPage:(NSString *)page;
/// Dessine chaque page en PNG dans `dossier` (vérification sans écran).
+ (void)apercuDans:(NSString *)dossier barre:(Barre *)barre;
/// Essai sans écran : clic dans le champ de recherche de chaque page, frappe, et vérification du filtre.
+ (int)essaiRecherche:(Barre *)barre;
@end
