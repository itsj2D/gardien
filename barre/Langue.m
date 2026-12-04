// © 2026 itsj2D. Tous droits réservés.
// Langue.m : la langue de l'app (voir Langue.h) et la table de ses textes en anglais.
#import "Langue.h"
#include <stdatomic.h>

static atomic_int anglais = 0;            // lu par T(), parfois hors du fil principal (analyse du disque)
static NSDate *dateConfig = nil;           // config.json tel qu'il était à la dernière lecture
static BOOL dejaLue = NO;

static NSString *cheminConfig(void) {
    NSString *d = NSProcessInfo.processInfo.environment[@"GARDIEN_DOSSIER"];
    if (!d.length) d = [NSHomeDirectory() stringByAppendingPathComponent:@".gardien"];
    return [d stringByAppendingPathComponent:@"config.json"];
}

/// Français si la langue principale du Mac est le français, sinon anglais (comme gardien.py).
static BOOL macEnAnglais(void) {
    NSString *l = NSLocale.preferredLanguages.firstObject ?: @"";
    return ![l.lowercaseString hasPrefix:@"fr"];
}

static BOOL lireAnglais(BOOL actuel) {
    NSData *d = [NSData dataWithContentsOfFile:cheminConfig()];
    if (!d) return macEnAnglais();                                         // pas encore de réglages
    id o = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    // illisibles (en cours de modification à la main ?) : on garde la langue, sinon celle du Mac
    if (![o isKindOfClass:NSDictionary.class]) return dejaLue ? actuel : macEnAnglais();
    // "en" : anglais ; "fr" : français ; réglages d'avant le choix de la langue : la langue du Mac
    if ([o[@"langue"] isEqual:@"en"]) return YES;
    if ([o[@"langue"] isEqual:@"fr"]) return NO;
    return macEnAnglais();
}

BOOL actualiserLangue(void) {
    NSDate *m = [NSFileManager.defaultManager attributesOfItemAtPath:cheminConfig() error:nil].fileModificationDate;
    if (dejaLue && (m == dateConfig || [m isEqualToDate:dateConfig])) return NO;
    dateConfig = m;
    int avant = atomic_load(&anglais);
    atomic_store(&anglais, lireAnglais(avant == 1) ? 1 : 0);
    BOOL premiere = !dejaLue;
    dejaLue = YES;
    return !premiere && avant != atomic_load(&anglais);
}

static void premiereLecture(void) {
    static dispatch_once_t une;
    dispatch_once(&une, ^{ if (!dejaLue) actualiserLangue(); });
}

BOOL enAnglais(void) {
    premiereLecture();
    return atomic_load(&anglais) == 1;
}

NSString *langueGardien(void) { return enAnglais() ? @"en" : @"fr"; }

NSLocale *localeGardien(void) {
    return [NSLocale localeWithLocaleIdentifier:enAnglais() ? @"en_US" : @"fr_FR"];
}

static NSDictionary<NSString *, id> *tableAnglaise(void);

NSString *T(NSString *texte) {
    if (!texte || !enAnglais()) return texte;
    id t = tableAnglaise()[texte];
    if ([t isKindOfClass:NSArray.class]) return [t lastObject];
    return t ?: texte;
}

NSString *TN(long n, NSString *un, NSString *plusieurs) {
    if (!enAnglais()) return (n <= 1 || !plusieurs) ? un : plusieurs;
    id t = tableAnglaise()[un];
    if ([t isKindOfClass:NSArray.class]) return n == 1 ? [t firstObject] : [t lastObject];
    return t ?: un;
}

// MARK: - Les textes en anglais
// Clé : le texte français, tel qu'il est écrit dans le code (après concaténation des morceaux @"…" @"…").
// Valeur : le texte anglais, ou @[singulier, pluriel] pour les textes passés à TN().
// Les %… doivent être les mêmes, dans le même ordre (ou numérotés : %1$@, %2$@).

static NSDictionary<NSString *, id> *tableAnglaise(void) {
    static NSDictionary *table;
    static dispatch_once_t une;
    dispatch_once(&une, ^{
        table = @{
        // TABLE_DEBUT
        // --- Formats communs (Outils.h)
        @"%@ Go": @"%@ GB",
        @"%ld Mo": @"%ld MB",
        @"%ld %%": @"%ld%%",
        @"%@ %%": @"%@%%",
        @"%@ : %@": @"%@: %@",
        // --- Journal : titres refaits par l'app (Outils.h)
        @"%@ ralenti": @"%@ slowed down",
        @"%@ %% de processeur pendant %@ s": @"%@%% CPU for %@ s",
        @"%@ remis à la normale": @"%@ back to normal",
        @"%@ limité": @"%@ limited",
        @"%@ fermé": @"%@ closed",
        @"Question posée": @"Question asked",
        @"Gardien en pause": @"Gardien paused",
        @"Surveillance reprise": @"Monitoring resumed",
        @"Fin de la pause": @"Pause over",
        @"Réglages modifiés": @"Settings changed",
        @"Processus remis à la normale": @"Processes back to normal",
        @"Gardien a rechargé ses réglages": @"Gardien reloaded its settings",
        // --- Authenticité (Securite.h)
        @"© 2026 itsj2D. Tous droits réservés.": @"© 2026 itsj2D. All rights reserved.",
        @"Signée par %@ · intacte": @"Signed by %@ · intact",
        @"Signature locale : copie non officielle": @"Local signature: unofficial copy",
        @"Signée par « %@ », pas par %@": @"Signed by “%@”, not by %@",
        @"Signature invalide : modifiée après sa signature": @"Invalid signature: modified after signing",
        @"Signature illisible": @"Unreadable signature",
        // --- L'icône et son menu (GardienBarre.m)
        @"Processeur": @"CPU",
        @"Température": @"Temperature",
        @"Mémoire": @"Memory",
        @"Stockage": @"Storage",
        @" · %@ tr/min": @" · %@ rpm",
        @"  indisponible": @"  unavailable",
        @"  Gardien ne répond pas": @"  Gardien isn’t responding",
        @" · %@ / %@ Go": @" · %@ / %@ GB",
        @" libres / %ld": @" free / %ld",
        @"Conçu et développé par %@\n\n%@\nCertificat SHA-256 :\n%@\n\ngardien.py : %@": @"Designed and developed by %@\n\n%@\nSHA-256 certificate:\n%@\n\ngardien.py: %@",
        @"aucun": @"none",
        @"empreinte inconnue": @"unknown fingerprint",
        @"conforme": @"verified",
        @"MODIFIÉ depuis l'installation": @"MODIFIED since installation",
        @"L'app Gardien a été modifiée après sa signature par itsj2D. Réinstallez la version officielle.": @"The Gardien app was modified after being signed by itsj2D. Reinstall the official version.",
        @"Cette copie de Gardien n'est pas signée par itsj2D.": @"This copy of Gardien isn’t signed by itsj2D.",
        @"Le script gardien.py a été modifié depuis l'installation. Réinstallez Gardien s'il ne s'agit pas de vous.": @"The gardien.py script has been modified since installation. Reinstall Gardien if you didn’t do it yourself.",
        @"Gardien : authenticité": @"Gardien: authenticity",
        @"Gardien · processeur %@ · mémoire %@": @"Gardien · CPU %@ · memory %@",
        @" · %@ Go libres": @" · %@ GB free",
        @" · en pause": @" · paused",
        @"Gardien ne répond pas": @"Gardien isn’t responding",
        @"Fermer %@": @"Quit %@",
        @"Protégé : Gardien n'y touche pas": @"Protected: Gardien leaves it alone",
        @"Toujours fermer (marquer inutile)": @"Always Quit (Mark as Unwanted)",
        @"Ne jamais y toucher (protéger)": @"Never Touch (Protect)",
        @"Laisser ouverte": @"Leave Open",
        @"protégé": @"protected",
        @"plafonné": @"capped",
        @"ralenti": @"slowed",
        @"inutile": @"unwanted",
        @"Gardien ne répond pas (il est peut-être arrêté).": @"Gardien isn’t responding (it may have stopped).",
        @"Relancer Gardien": @"Restart Gardien",
        @"En pause jusqu'à %@ : Gardien n'agit plus": @"Paused until %@: Gardien isn’t taking action",
        @"En pause : Gardien n'agit plus": @"Paused: Gardien isn’t taking action",
        @"Reprendre la surveillance": @"Resume Monitoring",
        @"Plus gros consommateurs": @"Top Consumers",
        @"Dernières actions de Gardien": @"Gardien’s Latest Actions",
        @"Mettre Gardien en pause": @"Pause Gardien",
        @"15 minutes": @"15 Minutes",
        @"1 heure": @"1 Hour",
        @"Jusqu'à ce que je reprenne": @"Until I Resume",
        @"Gestionnaire Gardien…": @"Gardien Manager…",
        @"Journal complet…": @"Full Log…",
        @"Réglages…": @"Settings…",
        @"À propos de Gardien": @"About Gardien",
        @"Quitter": @"Quit",
        @"Ventilateurs": @"Fans",
        @"Installer le réglage des ventilateurs…": @"Install Fan Control…",
        @"Automatique": @"Automatic",
        @"macOS décide": @"macOS decides",
        @"Modéré": @"Medium",
        @"%@ tr/min": @"%@ rpm",
        @"Fort": @"High",
        @"Maximum": @"Maximum",
        @"Réglage précis…": @"Custom Speed…",
        @"Impossible de lire les réglages de Gardien": @"Can’t read Gardien’s settings",
        @"Le fichier %@ est peut-être abîmé.": @"The file %@ may be damaged.",
        @"Ouvrir le fichier": @"Open File",
        @"Annuler": @"Cancel",
        @"Gardien n'a pas pu le faire": @"Gardien couldn’t do that",
        // --- Fenêtre : barre latérale et éléments communs (Gestionnaire.m)
        @"Surveillance": @"Monitoring",
        @"Processus": @"Processes",
        @"Performances": @"Performance",
        @"Journal": @"Log",
        @"Paramètres": @"Settings",
        @"Applications": @"Apps",
        @"Général": @"General",
        @"Rechercher": @"Search",
        @"Mesures en cours…": @"Measuring…",
        @"Limiter": @"Limit",
        @"Protéger": @"Protect",
        @"Fermer": @"Quit",
        @"Limiter…": @"Limit…",
        @"Marquer inutile": @"Mark as Unwanted",
        @"Afficher dans le Finder": @"Show in Finder",
        @"Fermer %@ ?": @"Quit %@?",
        @"L'app peut vous proposer d'enregistrer avant de quitter.": @"The app may offer to save your work before quitting.",
        // --- Processus
        @"affichage de l'écran": @"screen display",
        @"noyau de macOS": @"macOS kernel",
        @"indexation Spotlight": @"Spotlight indexing",
        @"démarrage des services": @"service launcher",
        @"son": @"sound",
        @"analyse des photos": @"photo analysis",
        @"mises à jour": @"software updates",
        @"certificats": @"certificates",
        @"Temps d'écran": @"Screen Time",
        @"notifications": @"notifications",
        @"barre des menus": @"menu bar",
        @"centre de contrôle": @"Control Center",
        @"session": @"login session",
        @"partage multimédia": @"media sharing",
        @"Continuité, AirDrop": @"Continuity, AirDrop",
        @"partage": @"sharing",
        @"énergie": @"power management",
        @"sécurité": @"security",
        @"antivirus de macOS": @"macOS antivirus",
        @"0 o/s": @"0 B/s",
        @"%ld o/s": @"%ld B/s",
        @"%@ Ko/s": @"%@ KB/s",
        @"%@ Mo/s": @"%@ MB/s",
        @"%lu processus": @[@"%lu process", @"%lu processes"],
        @"ralenti par Gardien": @"slowed down by Gardien",
        @"limité par Gardien": @"capped by Gardien",
        @"système": @"system",
        @"limité par vous": @"limited by you",
        @"%@ de mémoire": @"%@ of memory",
        @"%@ processus · %@ de processeur · %@ de mémoire en ce moment": @[@"%@ process · %@ CPU · %@ of memory right now", @"%@ processes · %@ CPU · %@ of memory right now"],
        @"Processeur, dernière heure": @"CPU, last hour",
        @"Processeur, dernières minutes": @"CPU, last few minutes",
        @"il y a %lu s": @"%lu s ago",
        @"maintenant": @"now",
        @"moyenne %@": @"average %@",
        @"%@ processus%@": @[@"%@ process%@", @"%@ processes%@"],
        @" · Gardien en ralentit %ld": @" · Gardien is slowing down %ld",
        @"Lecture des processus…": @"Reading processes…",
        @"Disque": @"Disk",
        @"Rechercher une app": @"Search for an app",
        @"En arrière-plan": @"Background",
        @"Fermer ce processus": @"Quit This Process",
        @"Copier le PID": @"Copy PID",
        @"macOS : les 12 plus actifs sur %lu": @"macOS: the 12 most active of %lu",
        @"Glissez une ligne vers la gauche avec deux doigts pour fermer ou protéger l'app, ou faites un clic droit. Gardien ne touche jamais aux processus de macOS.": @"Swipe left on a row with two fingers to quit or protect the app, or right-click it. Gardien never touches macOS processes.",
        // --- Performances
        @"chargé": @"busy",
        @"saturé": @"saturated",
        @"%@ de processeur · %@ de mémoire en ce moment": @"%@ CPU · %@ of memory right now",
        @"%@ processus · charge moyenne %@": @[@"%@ process · load average %@", @"%@ processes · load average %@"],
        @"Le plus actif : ": @"Most active: ",
        @"sur %@ Go": @"of %@ GB",
        @"élevée": @"high",
        @"moyenne": @"medium",
        @"faible": @"low",
        @"Pression ": @"Pressure ",
        @"La plus grosse : ": @"Largest: ",
        @"Indisponible sur ce Mac.": @"Unavailable on this Mac.",
        @"Frais.": @"Cool.",
        @"Tiède.": @"Warm.",
        @"Chaud.": @"Hot.",
        @"Très chaud.": @"Very hot.",
        @" Le Mac se bride vers 100 °C.": @" The Mac throttles near 100 °C.",
        @"Installer le réglage…": @"Install Fan Control…",
        @"manuel": @"manual",
        @"Ce Mac n'a pas de ventilateur.": @"This Mac has no fans.",
        @"tr/min": @"rpm",
        @"Au moins %@ tr/min.": @"At least %@ rpm.",
        @"Gérés par macOS.": @"Managed by macOS.",
        @"Libérer de l'espace": @"Free Up Space",
        @"presque plein": @"almost full",
        @"bientôt plein": @"filling up",
        @"Go disponibles": @"GB available",
        @"%ld Go utilisés sur %ld": @"%ld GB used of %ld",
        @" peuvent être libérés": @" can be freed",
        @"Analyse du disque…": @"Analyzing disk…",
        @"Voir ce qui prend de la place": @"See what takes up space",
        @"Gardien a ralenti %ld fois un programme": @[@"Gardien slowed down a program %ld time", @"Gardien slowed down programs %ld times"],
        @"Le plus souvent : %@ (%@ fois)": @[@"Most often: %@ (%@ time)", @"Most often: %@ (%@ times)"],
        @"%ld programme fermé": @[@"%ld program closed", @"%ld programs closed"],
        @"Inutiles ou à votre demande": @"Unwanted, or at your request",
        @"Pic de processeur à %@ (%@)": @"CPU peak at %@ (%@)",
        @"Gardien a ralenti %@ à ce moment-là": @"Gardien slowed down %@ at that time",
        @"Moyenne sur une minute": @"One-minute average",
        @"Votre disque est presque plein": @"Your disk is almost full",
        @"Votre disque se remplit": @"Your disk is filling up",
        @"Libérer de la place rendrait le Mac plus réactif": @"Freeing up space would make your Mac more responsive",
        @"Rien à signaler aujourd'hui": @"Nothing to report today",
        @"Gardien n'a eu à intervenir sur aucun programme": @"Gardien didn’t have to step in on any program",
        @"Maintenant": @"Now",
        @"24 heures": @"24 Hours",
        @"Gardien ne répond pas : mesures arrêtées": @"Gardien isn’t responding: measurements stopped",
        @"Votre Mac en ce moment": @"Your Mac right now",
        @"Aujourd'hui": @"Today",
        // --- Ports
        @"Partage multimédia": @"Media sharing",
        @"base de données Redis": @"Redis database",
        @"base de données PostgreSQL": @"PostgreSQL database",
        @"base de données MySQL": @"MySQL database",
        @"base de données MongoDB": @"MongoDB database",
        @"serveur Node.js": @"Node.js server",
        @"serveur PHP": @"PHP server",
        @"serveur web Apache": @"Apache web server",
        @"serveur web nginx": @"nginx web server",
        @"programme Python": @"Python program",
        @"Libérer le port %@ ?": @"Release port %@?",
        @"%@ sera fermé. S'il s'agit d'une app, elle pourra vous proposer d'enregistrer.": @"%@ will be quit. If it’s an app, it may offer to save your work.",
        @"Libérer": @"Release",
        @"tout le réseau": @"whole network",
        @"ce Mac seulement": @"this Mac only",
        @"Ouvrir": @"Open",
        @"Ouvrir dans le navigateur": @"Open in Browser",
        @"Copier l'adresse": @"Copy Address",
        @"Libérer le port": @"Release Port",
        @"En écoute": @"Listening",
        @"Connexions": @"Connections",
        @"Port ou programme (ex. 3000)": @"Port or program (e.g. 3000)",
        @"%lu port ouvert": @[@"%lu open port", @"%lu open ports"],
        @"%lu visible sur le réseau": @[@"%lu visible on the network", @"%lu visible on the network"],
        @"Visibles sur le réseau": @"Visible on the network",
        @"Ce Mac seulement": @"This Mac only",
        @"D'autres appareils de votre réseau peuvent se connecter à ces ports.": @"Other devices on your network can connect to these ports.",
        @"Lecture des ports…": @"Reading ports…",
        @"Aucun port ouvert par vos programmes.": @"No ports opened by your programs.",
        @"« Libérer » ferme le programme qui occupe le port, après confirmation. Les services de macOS lancés en administrateur n'apparaissent pas : il faudrait le mot de passe pour les voir.": @"“Release” quits the program using the port, after confirmation. macOS services running as administrator don’t appear: seeing them would require your password.",
        @"web sécurisé": @"secure web",
        @"courriel": @"email",
        @"vers %@": @"to %@",
        @"%@depuis %@": @"%@from %@",
        @"Aucune connexion en cours.": @"No active connections.",
        // --- Stockage
        @"Bureau": @"Desktop",
        @"Téléchargements": @"Downloads",
        @"Vidéos": @"Movies",
        @"Musique": @"Music",
        @"Photos": @"Pictures",
        @"Fichiers temporaires que les apps recréent au besoin. %@ : fermé puis rouvert.": @"Temporary files that apps recreate when needed. %@: quit, then reopened.",
        @"Fichiers temporaires que les apps recréent au besoin.": @"Temporary files that apps recreate when needed.",
        @"Vider les caches des apps": @"Empty app caches",
        @"Vider": @"Empty",
        @"Installation de Docker inachevée": @"Unfinished Docker installation",
        @"Une copie de Docker restée en cours d'installation.": @"A copy of Docker left halfway through installation.",
        @"Supprimer": @"Delete",
        @"Restes des mises à jour d'Edge et de Chrome": @"Leftovers from Edge and Chrome updates",
        @"Anciennes versions et fichiers téléchargés gardés par leurs outils de mise à jour.": @"Old versions and downloaded files kept by their update tools.",
        @"%lu vieux installeur dans Téléchargements": @[@"%lu old installer in Downloads", @"%lu old installers in Downloads"],
        @"Fichiers .dmg et .pkg de plus d'une semaine : les apps sont déjà installées.": @".dmg and .pkg files older than a week: the apps are already installed.",
        @"Émulateur Android": @"Android emulator",
        @"À supprimer seulement si vous ne développez plus pour Android.": @"Delete only if you no longer develop for Android.",
        @"Afficher": @"Show",
        @"Disque de Docker": @"Docker disk",
        @"Nettoyez les images et conteneurs inutilisés depuis Docker (Troubleshoot › Clean / Purge data).": @"Clean up unused images and containers from Docker (Troubleshoot › Clean / Purge data).",
        @"Ouvrir Docker": @"Open Docker",
        @"Vider la Corbeille": @"Empty Trash",
        @"Ce qui est dans la Corbeille occupe toujours le disque.": @"Items in the Trash still take up disk space.",
        @"« Supprimer définitivement » libère la place tout de suite. « Mettre à la corbeille » permet de changer d'avis tant qu'elle n'est pas vidée.": @"“Delete Immediately” frees the space right away. “Move to Trash” lets you change your mind until the Trash is emptied.",
        @"\n\n%@ utilise encore ces fichiers : elle sera fermée (de force si besoin), puis rouverte.": @[@"\n\n%@ is still using these files: it will be quit (forcibly if needed), then reopened.", @"\n\n%@ are still using these files: they will be quit (forcibly if needed), then reopened."],
        @"Supprimer définitivement": @"Delete Immediately",
        @"Mettre à la corbeille": @"Move to Trash",
        @"%@ libérés.": @"%@ freed.",
        @"%@ mis à la corbeille : videz-la pour récupérer la place.": @"%@ moved to the Trash: empty it to get the space back.",
        @"%lu éléments n'ont pas pu être supprimés": @"%lu items couldn’t be deleted",
        @"Un élément n'a pas pu être supprimé": @"One item couldn’t be deleted",
        @"• %@ : %@\n": @"• %@: %@\n",
        @"• et %lu autres\n": @"• and %lu more\n",
        @"\nGardien peut forcer la suppression avec votre mot de passe administrateur (fichiers de votre dossier uniquement).": @"\nGardien can force the deletion with your administrator password (files in your home folder only).",
        @"Forcer avec le mot de passe": @"Force with Password",
        @"Laisser": @"Leave",
        @"Gardien a besoin de votre mot de passe pour supprimer des fichiers protégés.": @"Gardien needs your password to delete protected files.",
        @"Fichiers protégés supprimés.": @"Protected files deleted.",
        @"Vider la Corbeille ?": @"Empty the Trash?",
        @"Les éléments de la Corbeille seront supprimés définitivement.": @"The items in the Trash will be deleted permanently.",
        @"Corbeille vidée : %@ libérés.": @"Trash emptied: %@ freed.",
        @"Corbeille vidée.": @"Trash emptied.",
        @"macOS et autres": @"macOS and other",
        @"Utilisé": @"Used",
        @"%@ Go disponibles sur %@ Go": @"%@ GB available of %@ GB",
        @"Espace disque": @"Disk space",
        @"Analyse du disque en cours… La première fois, cela peut prendre une minute, et macOS peut vous demander d'autoriser Gardien à lire vos dossiers Documents, Bureau et Téléchargements.": @"Analyzing your disk… The first time, this can take a minute, and macOS may ask you to allow Gardien to read your Documents, Desktop and Downloads folders.",
        @"Suppression en cours…": @"Deleting…",
        @"Les apps concernées sont fermées puis rouvertes": @"The apps involved are quit, then reopened",
        @"Recommandations": @"Recommendations",
        @"Actualiser": @"Refresh",
        @"Rien d'évident à supprimer : les gros fichiers sont listés ci-dessous.": @"Nothing obvious to delete: the largest files are listed below.",
        @"Fichiers les plus lourds de votre dossier": @"Largest files in your home folder",
        @"Supprimer « %@ » ?": @"Delete “%@”?",
        @"Supprimer…": @"Delete…",
        @"Gardien vous demande à chaque fois : supprimer définitivement (la place est libérée tout de suite) ou mettre à la corbeille. Les apps qui utilisent encore les fichiers sont fermées puis rouvertes. Gardien ne propose jamais les fichiers de macOS, ni ceux de votre Bibliothèque en dehors des cas listés ci-dessus.": @"Gardien asks you every time: delete immediately (the space is freed right away) or move to the Trash. Apps still using the files are quit, then reopened. Gardien never suggests macOS files, nor files in your Library other than the cases listed above.",
        // --- Journal
        @"Hier": @"Yesterday",
        @"EEEE d MMMM": @"EEEE, MMMM d",
        @"Tout": @"All",
        @"Ralentis": @"Slowed",
        @"Fermés": @"Closed",
        @"Réglages": @"Settings",
        @"%@ événement": @[@"%@ event", @"%@ events"],
        @"%ld ralentissement cette semaine": @[@"%ld slowdown this week", @"%ld slowdowns this week"],
        @"Exporter": @"Export",
        @"Copier la ligne": @"Copy Line",
        @"Aucun événement.": @"No events.",
        @"%@ événements plus anciens ne sont pas affichés : utilisez la recherche ou « Exporter ».": @"%@ older events aren’t shown: use search or “Export”.",
        @"Journal Gardien.txt": @"Gardien Log.txt",
        // --- Paramètres : Processeur et Mémoire
        @"Quand Gardien intervient sur un programme gourmand": @"When Gardien steps in on a greedy program",
        @"Un programme gourmand": @"A greedy program",
        @"Gourmand au-delà de": @"Greedy above",
        @"Pendant": @"For",
        @"100 %% = un cœur entier. Votre Mac en a %d, donc %d %% au maximum. Gardien passe alors le programme en arrière-plan.": @"100%% = one full core. Your Mac has %d, so %d%% at most. Gardien then moves the program to the background.",
        @"Quand le Mac entier est saturé": @"When the whole Mac is saturated",
        @"Saturé au-delà de": @"Saturated above",
        @"Limiter le programme à": @"Limit the program to",
        @"C'est aussi le seuil du rouge dans la barre des menus. Gardien gèle le programme par petites tranches pour qu'il ne prenne pas plus que la limite.": @"This is also the red threshold in the menu bar. Gardien freezes the program in short slices so it doesn’t use more than the limit.",
        @"Vous demander de le fermer": @"Ask you to quit it",
        @"Après un abus cumulé de": @"After a cumulative overuse of",
        @"La question apparaît dans le menu de l'icône, avec une notification.": @"The question appears in the menu bar icon’s menu, with a notification.",
        @"Quand la mémoire est saturée, et que faire": @"When memory is full, and what to do",
        @"Saturée": @"Full",
        @"Quand il reste moins de": @"When less than",
        @"%ld %% libre": @"%ld%% free",
        @"Ou quand macOS signale lui-même un manque de mémoire. C'est le seuil du rouge pour la RAM.": @"Or when macOS itself reports a memory shortage. This is the red threshold for RAM.",
        @"Que faire alors": @"What to do then",
        @"Proposer de fermer au-delà de": @"Offer to quit above",
        @"macOS ne permet pas de limiter la mémoire d'une app : Gardien vous propose de fermer la plus grosse, toutes ses parties comprises.": @"macOS can’t limit an app’s memory: Gardien offers to quit the largest one, all its parts included.",
        // --- Paramètres : Ventilateurs
        @"Aucun ventilateur sur ce Mac": @"No fans on this Mac",
        @"%d ventilateur · %@ tr/min en ce moment": @[@"%d fan · %@ rpm right now", @"%d fans · %@ rpm right now"],
        @" et ": @" and ",
        @"macOS protège les ventilateurs": @"macOS protects the fans",
        @"Un petit programme d'aide est nécessaire pour les régler": @"A small helper is needed to adjust them",
        @"Votre mot de passe administrateur est demandé une seule fois. Vous pourrez le retirer à tout moment : les ventilateurs reviennent alors en automatique.": @"Your administrator password is asked for only once. You can remove it at any time: the fans then go back to automatic.",
        @"Manuel": @"Manual",
        @"tours par minute, au minimum": @"revolutions per minute, at least",
        @"les ventilateurs tournent à la vitesse choisie par macOS": @"the fans run at the speed macOS chooses",
        @"C'est un minimum : si le Mac chauffe, macOS peut toujours les faire tourner plus vite. Si la puce de ce Mac ignore ce minimum, Gardien fixe la vitesse lui-même et passe au maximum dès 85 °C, jusqu'à ce que le Mac refroidisse.": @"This is a minimum: if the Mac heats up, macOS can always spin them faster. If this Mac’s chip ignores the minimum, Gardien sets the speed itself and switches to maximum from 85 °C until the Mac cools down.",
        @"C'est un minimum : si le Mac chauffe, macOS peut toujours les faire tourner plus vite. Gardien ne les ralentira jamais sous ce que macOS décide.": @"This is a minimum: if the Mac heats up, macOS can always spin them faster. Gardien will never slow them below what macOS decides.",
        @"Désinstaller le réglage des ventilateurs": @"Uninstall Fan Control",
        @"Retirer le réglage des ventilateurs ?": @"Remove fan control?",
        @"Les ventilateurs seront de nouveau gérés uniquement par macOS. Votre mot de passe administrateur sera demandé.": @"The fans will be managed by macOS alone again. Your administrator password will be required.",
        @"Retirer": @"Remove",
        // --- Paramètres : Applications et limites
        @"processeur %@ max": @"CPU %@ max",
        @"priorité basse": @"low priority",
        @"%@ au-delà de %@": @"%@ above %@",
        @"fermer": @"quit",
        @"prévenir": @"warn",
        @"Limiter %@": @"Limit %@",
        @"Priorité basse": @"Low Priority",
        @"Processeur, disque et réseau seulement quand ils sont libres": @"CPU, disk and network only when they’re free",
        @"Plafonner le processeur": @"Cap CPU",
        @"Au maximum": @"At most",
        @"100 %% = un cœur entier (votre Mac en a %d). Pour tenir la limite, Gardien gèle l'app par petites tranches : une vidéo ou un appel peut saccader.": @"100%% = one full core (your Mac has %d). To enforce the limit, Gardien freezes the app in short slices: a video or a call may stutter.",
        @" Elle est dans « Jamais gelées » : votre limite passe quand même avant.": @" It’s in “Never frozen”: your limit still comes first.",
        @"Surveiller la mémoire": @"Watch Memory",
        @"Au-delà de": @"Above",
        @"Alors": @"Then",
        @"Me prévenir": @"Warn Me",
        @"La fermer": @"Quit It",
        @"macOS ne permet pas de plafonner la mémoire d'une app : Gardien vous prévient dans le menu de l'icône, ou la ferme proprement (elle peut proposer d'enregistrer).": @"macOS can’t cap an app’s memory: Gardien warns you in the menu bar icon’s menu, or quits the app cleanly (it may offer to save your work).",
        @"Retirer les limites": @"Remove Limits",
        @"Appliquer": @"Apply",
        @"Une app ouverte en ce moment": @"An App That’s Open Now",
        @"Choisir une app dans Applications…": @"Choose an App in Applications…",
        @"Ajouter": @"Add",
        @"Choisissez les apps à ajouter à « %@ »": @"Choose the apps to add to “%@”",
        @"Taper un nom (accepte *)…": @"Type a Name (Accepts *)…",
        @"Ajouter à « %@ »": @"Add to “%@”",
        @"Nom du programme ou de l'application. * remplace n'importe quels caractères (ex. Google*Update*).": @"Name of the program or application. * matches any characters (e.g. Google*Update*).",
        @"Retirer de la liste": @"Remove from List",
        @"Ajouter une app…": @"Add an App…",
        @"Ce que Gardien doit limiter, protéger, fermer, ou ne jamais geler": @"What Gardien should limit, protect, quit, or never freeze",
        @"Limitées : ressources plafonnées par vous": @"Limited: resources capped by you",
        @"Limites actuelles": @"Current limits",
        @"Modifier…": @"Edit…",
        @"Limiter une app…": @"Limit an App…",
        @"Les limites s'appliquent dès que l'app tourne, et à chaque relance. Elles passent avant les protégées et s'arrêtent pendant les pauses de Gardien.": @"Limits apply as soon as the app runs, and every time it relaunches. They take precedence over protected apps and stop during Gardien’s pauses.",
        @"Protégées : Gardien n'y touche jamais": @"Protected: Gardien never touches them",
        @"Inutiles : fermées par Gardien": @"Unwanted: quit by Gardien",
        @"Fermer les inutiles": @"Quit unwanted apps",
        @"seulement si elles consomment": @"only when they use resources",
        @"dès qu'elles apparaissent": @"as soon as they appear",
        @"jamais": @"never",
        @"« Consommer » : plus de": @"“Using resources”: more than",
        @"%ld %% CPU": @"%ld%% CPU",
        @"ou plus de": @"or more than",
        @"L'un ou l'autre suffit. Les inutiles sont aussi fermées quand la mémoire est saturée.": @"Either one is enough. Unwanted apps are also quit when memory is full.",
        @"Jamais gelées : visio, musique, navigateurs": @"Never frozen: video calls, music, browsers",
        @"Elles peuvent être ralenties, mais jamais gelées : un appel ou une musique ne doit pas saccader. Glissez une ligne vers la gauche pour la retirer.": @"They can be slowed down, but never frozen: a call or music must not stutter. Swipe left on a row to remove it.",
        // --- Paramètres : Général et À propos
        @"Démarrage, affichage et fichiers": @"Startup, display and files",
        @"Langue": @"Language",
        @"Surveiller le Mac automatiquement": @"Monitor the Mac automatically",
        @"Gardien démarre avec le Mac": @"Gardien starts with the Mac",
        @"Arrêter la surveillance automatique ?": @"Stop automatic monitoring?",
        @"Gardien ne freinera et ne fermera plus rien, et ne démarrera plus avec le Mac.": @"Gardien won’t slow down or quit anything anymore, and won’t start with the Mac.",
        @"Arrêter": @"Stop",
        @"Icône dans la barre des menus": @"Icon in the menu bar",
        @"Retirer l'icône de la barre des menus ?": @"Remove the icon from the menu bar?",
        @"Cette fenêtre se fermera aussi. Pour retrouver l'icône, ouvrez Gardien depuis le dossier Applications.": @"This window will close too. To get the icon back, open Gardien from the Applications folder.",
        @"Température dans la barre des menus": @"Temperature in the menu bar",
        @"Toujours visible dans le menu": @"Always visible in the menu",
        @"Mesurer toutes les": @"Measure every",
        @"Plus souvent : plus réactif, mais Gardien consomme un peu plus.": @"More often: more responsive, but Gardien uses a bit more.",
        @"Fichier de réglages": @"Settings file",
        @"Pour les experts": @"For experts",
        @"Journal brut": @"Raw log",
        @"Toutes les actions, en texte": @"All actions, as text",
        @"Revenir aux réglages d'origine": @"Restore Default Settings",
        @"Revenir aux réglages d'origine ?": @"Restore default settings?",
        @"Tous les seuils et les trois listes reprennent leurs valeurs de départ. Vos réglages actuels sont gardés dans config.json.ancien.": @"All thresholds and the three lists go back to their original values. Your current settings are kept in config.json.ancien.",
        @"Efface aussi vos listes d'applications. Une copie des réglages actuels est gardée.": @"This also clears your app lists. A copy of the current settings is kept.",
        @"À propos": @"About",
        @"Certificat SHA-256 %@ … %@": @"SHA-256 certificate %@ … %@",
        @"Pas de certificat": @"No certificate",
        @"Programme d'aide": @"Helper",
        @"Script de surveillance : empreinte inconnue": @"Monitoring script: unknown fingerprint",
        @"Script de surveillance : conforme": @"Monitoring script: verified",
        @"Script de surveillance : modifié": @"Monitoring script: modified",
        @"Cette app a été construite sans empreinte": @"This app was built without a fingerprint",
        @"gardien.py correspond à l'empreinte SHA-256 enregistrée dans l'app": @"gardien.py matches the SHA-256 fingerprint stored in the app",
        @"gardien.py ne correspond plus à l'empreinte SHA-256 de cette version": @"gardien.py no longer matches the SHA-256 fingerprint of this version",
        @"Licence": @"License",
        @"Conditions d'utilisation de Gardien": @"Gardien’s terms of use",
        @"Les versions officielles sont signées par itsj2D. Une signature invalide veut dire que l'app a été modifiée après sa publication : réinstallez-la depuis le paquet officiel.": @"Official versions are signed by itsj2D. An invalid signature means the app was modified after it was published: reinstall it from the official package.",
        // TABLE_FIN
        };
    });
    return table;
}
