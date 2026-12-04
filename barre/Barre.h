// © 2026 itsj2D. Tous droits réservés.
// Barre.h : l'app de la barre des menus (icône, menu), vue par la fenêtre du Gestionnaire.
#pragma once
#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>

@class VueEntete, Gestionnaire;

@interface Barre : NSObject <NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate>
@property(nonatomic, strong) NSStatusItem *item;
@property(nonatomic, strong) NSMenu *menu;
@property(nonatomic, strong) VueEntete *entete;
@property(nonatomic, strong) NSDictionary *statut;              // dernier statut.json lu
@property(nonatomic, strong) NSDate *dateLue;
@property(nonatomic) BOOL perime;                               // gardien.py ne répond plus
@property(nonatomic) BOOL menuOuvert;
@property(nonatomic, strong) NSMutableSet<NSString *> *ignorees; // questions laissées de côté
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *histTemp;
@property(nonatomic) double temperature, ventilateur;
@property(nonatomic, strong) NSDate *dateTemperature;
@property(nonatomic) BOOL temperatureDansBarre;
/// Une mesure par minute sur 24 h : {t, cpu, ram, temp, ventilo} (persisté dans historique.json).
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *historique;
@property(nonatomic, strong) Gestionnaire *gestionnaire;
/// Notifications de gardien.py (notifications.jsonl), affichées au nom de l'app, donc avec son logo.
@property(nonatomic) double derniereNotification;
@property(nonatomic) BOOL notificationsImpossibles;     // pas d'autorisation possible : repli sur AppleScript
@property(nonatomic) BOOL langueAChanger;               // config.json a changé de langue : à appliquer dès que possible
/// Relit la langue de config.json et, si elle a changé, refait l'icône et la fenêtre dans la nouvelle langue.
- (void)verifierLangue;
- (void)lancerGardien:(NSArray<NSString *> *)arguments ensuite:(void (^)(void))ensuite;
- (void)ouvrirGestionnaire:(NSString *)page;
- (void)fermerGestionnaire:(Gestionnaire *)g;
// utilisés aussi par l'aperçu
- (BOOL)lire:(BOOL)force;
- (BOOL)calculerPerime;
- (void)chargerHistorique;
- (void)echantillonnerTemperature;
@end
