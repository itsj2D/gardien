// © 2026 J2D_dev. Tous droits réservés.
// smc.h : lecture (et, pour le programme d'aide en root, écriture) de la puce SMC des Mac Intel :
// températures et ventilateurs. Partagé par GardienBarre.m et GardienVentilateurs.m.
#pragma once
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#include <math.h>

typedef struct { char major, minor, build, reserved[1]; UInt16 release; } SMCVers;
typedef struct { UInt16 version, length; UInt32 cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { UInt32 dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct {
    UInt32 key; SMCVers vers; SMCPLimit pLimitData; SMCKeyInfo keyInfo;
    char result, status, data8; UInt32 data32; unsigned char bytes[32];
} SMCData;

enum { SMC_LIRE_INFOS = 9, SMC_LIRE = 5, SMC_ECRIRE = 6, SMC_LIRE_INDEX = 8 };

static io_connect_t smcConnexion = 0;

static inline UInt32 fcc(const char *k) {
    return ((UInt32)k[0] << 24) | ((UInt32)k[1] << 16) | ((UInt32)k[2] << 8) | (UInt32)k[3];
}

static inline BOOL smcDisponible(void) {
    static BOOL essaye = NO;
    if (!essaye) {
        essaye = YES;
        io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
        if (s) {
            if (IOServiceOpen(s, mach_task_self(), 0, &smcConnexion) != kIOReturnSuccess) smcConnexion = 0;
            IOObjectRelease(s);
        }
    }
    return smcConnexion != 0;
}

static inline BOOL smcAppel(SMCData *in, SMCData *out) {
    size_t taille = sizeof(SMCData);
    memset(out, 0, sizeof(SMCData));
    return IOConnectCallStructMethod(smcConnexion, 2, in, sizeof(SMCData), out, &taille) == kIOReturnSuccess
           && out->result == 0;
}

/// Type (ex. 'fpe2') et taille d'une clé.
static inline BOOL smcInfos(const char *k, UInt32 *type, UInt32 *taille) {
    if (!smcDisponible() || strlen(k) != 4) return NO;
    SMCData in, out;
    memset(&in, 0, sizeof in);
    in.key = fcc(k);
    in.data8 = SMC_LIRE_INFOS;
    if (!smcAppel(&in, &out)) return NO;
    *type = out.keyInfo.dataType;
    *taille = out.keyInfo.dataSize;
    return YES;
}

static inline BOOL smcLire(const char *k, double *v) {
    UInt32 type, taille;
    if (!smcInfos(k, &type, &taille)) return NO;
    SMCData in, out;
    memset(&in, 0, sizeof in);
    in.key = fcc(k);
    in.keyInfo.dataSize = taille;
    in.data8 = SMC_LIRE;
    if (!smcAppel(&in, &out)) return NO;
    if (type == fcc("sp78")) *v = (signed char)out.bytes[0] + out.bytes[1] / 256.0;
    else if (type == fcc("fpe2")) *v = ((out.bytes[0] << 8) | out.bytes[1]) / 4.0;
    else if (type == fcc("flt ")) { float f; memcpy(&f, out.bytes, 4); *v = f; }
    else if (type == fcc("ui8 ")) *v = out.bytes[0];
    else if (type == fcc("ui16")) *v = (out.bytes[0] << 8) | out.bytes[1];
    else if (type == fcc("ui32"))
        *v = ((UInt32)out.bytes[0] << 24) | ((UInt32)out.bytes[1] << 16) | ((UInt32)out.bytes[2] << 8) | out.bytes[3];
    else return NO;
    return YES;
}

/// Nom de la clé numéro `index` (pour parcourir toutes les clés de la puce).
static inline BOOL smcCleIndex(UInt32 index, char cle[5]) {
    if (!smcDisponible()) return NO;
    SMCData in, out;
    memset(&in, 0, sizeof in);
    in.data8 = SMC_LIRE_INDEX;
    in.data32 = index;
    if (!smcAppel(&in, &out)) return NO;
    cle[0] = (char)(out.key >> 24); cle[1] = (char)(out.key >> 16); cle[2] = (char)(out.key >> 8);
    cle[3] = (char)out.key; cle[4] = 0;
    return YES;
}

static inline UInt32 smcNombreCles(void) {
    double n = 0;
    return smcLire("#KEY", &n) ? (UInt32)n : 0;
}

/// Écrit une vitesse (tr/min) dans une clé de ventilateur. Réservé à root : refusé sinon.
static inline BOOL smcEcrireVitesse(const char *k, double trMin) {
    UInt32 type, taille;
    if (!smcInfos(k, &type, &taille)) return NO;
    SMCData in, out;
    memset(&in, 0, sizeof in);
    in.key = fcc(k);
    in.keyInfo.dataSize = taille;
    in.data8 = SMC_ECRIRE;
    if (type == fcc("fpe2") && taille == 2) {
        UInt16 brut = (UInt16)(lround(trMin) << 2);
        in.bytes[0] = brut >> 8;
        in.bytes[1] = brut & 0xff;
    } else if (type == fcc("flt ") && taille == 4) {
        float f = (float)trMin;
        memcpy(in.bytes, &f, 4);
    } else {
        return NO;
    }
    return smcAppel(&in, &out);
}

/// Écrit un octet (clés « ui8 » : mode des ventilateurs F0Md, déverrouillage Ftst). Réservé à root.
static inline BOOL smcEcrireOctet(const char *k, UInt8 valeur) {
    UInt32 type, taille;
    if (!smcInfos(k, &type, &taille) || taille < 1 || taille > 4) return NO;
    SMCData in, out;
    memset(&in, 0, sizeof in);
    in.key = fcc(k);
    in.keyInfo.dataSize = taille;
    in.data8 = SMC_ECRIRE;
    in.bytes[0] = valeur;
    return smcAppel(&in, &out);
}

static inline BOOL smcExiste(const char *k) {
    UInt32 type, taille;
    return smcInfos(k, &type, &taille);
}

/// Les sondes du processeur, cherchées une fois :
///   - Mac Intel : « TC.. » (cœurs, puce) ;
///   - Mac à puce Apple : pas de nom fixe d'un modèle à l'autre (M1, M2, M3…), on garde toutes les
///     sondes des cœurs « Tp.. », « Te.. », « Tf.. » qui donnent une valeur plausible.
static inline NSArray<NSString *> *sondesProcesseur(void) {
    static NSArray *cache = nil;
    if (cache) return cache;
    NSMutableArray *res = [NSMutableArray array];
    double v;
    static const char *intel[] = {"TC0F", "TC0E", "TC0D", "TCXC", "TC1C", "TC2C", "TC3C", "TC4C",
                                  "TC5C", "TC6C", "TC7C", "TC8C", NULL};
    for (int i = 0; intel[i]; i++) {
        if (smcLire(intel[i], &v) && v > 0 && v < 130) [res addObject:@(intel[i])];
    }
    if (!res.count) {
        UInt32 n = MIN(smcNombreCles(), 6000u);
        for (UInt32 i = 0; i < n; i++) {
            char k[5];
            if (!smcCleIndex(i, k) || k[0] != 'T' || !(k[1] == 'p' || k[1] == 'e' || k[1] == 'f')) continue;
            if (smcLire(k, &v) && v > 10 && v < 130) [res addObject:@(k)];
        }
    }
    if (!res.count && smcLire("TC0P", &v) && v > 0 && v < 130) [res addObject:@"TC0P"];
    cache = [res copy];
    return cache;
}

/// Température du processeur en °C (la plus chaude des sondes), NAN si indisponible.
static inline double temperatureCPU(void) {
    double maxi = NAN, v;
    for (NSString *k in sondesProcesseur()) {
        if (smcLire(k.UTF8String, &v) && v > 0 && v < 130 && !(maxi >= v)) maxi = v;
    }
    return maxi;
}

static inline BOOL puceApple(void) {
#if defined(__arm64__)
    return YES;
#else
    return NO;
#endif
}

static inline int nombreVentilateurs(void) {
    if (getenv("GARDIEN_TEST_SANS_VENTILATEUR")) return 0;      // pour tester l'affichage d'un Mac sans ventilateur
    double n = 0;
    if (!smcLire("FNum", &n)) return 0;
    return (int)MIN(4, MAX(0, n));
}

/// Valeur d'une clé de ventilateur : quoi = "Ac" (vitesse actuelle), "Mn" (minimum), "Mx" (maximum).
static inline double ventilateur(int i, const char *quoi) {
    char k[5];
    snprintf(k, sizeof k, "F%d%s", i, quoi);
    double v;
    return smcLire(k, &v) ? v : NAN;
}

/// Vitesse du ventilateur le plus rapide (tr/min), NAN si indisponible.
static inline double ventilateurMax(void) {
    double maxi = NAN;
    for (int i = 0; i < nombreVentilateurs(); i++) {
        double v = ventilateur(i, "Ac");
        if (!isnan(v) && v >= 0 && !(maxi >= v)) maxi = v;
    }
    return maxi;
}

// Les minimums d'origine (ceux d'Apple), enregistrés par le programme d'aide avant toute modification.
#define F_VENTILOS_ORIGINE @"/Library/Application Support/Gardien/ventilateurs-origine.json"

/// {"min": [..], "max": [..]} d'origine, ou nil si le programme d'aide ne les a pas encore enregistrés.
static inline NSDictionary *ventilateursOrigine(void) {
    NSData *d = [NSData dataWithContentsOfFile:F_VENTILOS_ORIGINE];
    if (!d) return nil;
    id o = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![o isKindOfClass:NSDictionary.class]) return nil;
    if (![o[@"min"] isKindOfClass:NSArray.class] || ![o[@"max"] isKindOfClass:NSArray.class]) return nil;
    return o;
}
