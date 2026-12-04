// © 2026 itsj2D. Tous droits réservés.
// Securite.h : authenticité de Gardien.
//   - signature de l'app et du programme d'aide (intacte ? signée par le certificat officiel d'itsj2D ?) ;
//   - intégrité de ~/.gardien/gardien.py, comparé à l'empreinte SHA-256 enregistrée dans l'app à sa construction
//     (Info.plist, clé GardienEmpreintes, elle-même scellée par la signature).
#pragma once
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import "Langue.h"

static NSString *const AUTEUR_GARDIEN = @"itsj2D";
/// « © 2026 itsj2D. Tous droits réservés. », dans la langue de l'app.
static inline NSString *copyrightGardien(void) { return T(@"© 2026 itsj2D. Tous droits réservés."); }
/// Empreinte SHA-256 du certificat de signature officiel d'itsj2D (barre/signature.sh empreinte).
static NSString *const EMPREINTE_OFFICIELLE =
    @"61:C7:A1:75:8E:D5:2F:75:88:01:17:75:B4:C5:BB:85:13:B5:5C:7E:C5:E9:AB:17:10:E9:5F:FB:72:40:F5:12";

typedef NS_ENUM(NSInteger, Authenticite) {
    AuthOfficielle,        // signée par itsj2D, intacte
    AuthLocale,            // signature locale (« ad hoc ») : construite ailleurs, non officielle
    AuthAutreSignataire,   // intacte, mais signée par un autre certificat
    AuthModifiee,          // signature cassée : modifiée après sa signature
    AuthInconnue
};

static inline NSString *hexa(const unsigned char *o, size_t n, NSString *sep, BOOL majuscules) {
    NSMutableArray *p = [NSMutableArray arrayWithCapacity:n];
    for (size_t i = 0; i < n; i++) [p addObject:[NSString stringWithFormat:majuscules ? @"%02X" : @"%02x", o[i]]];
    return [p componentsJoinedByString:sep];
}

/// SHA-256 d'un fichier en hexadécimal, nil s'il est illisible.
static inline NSString *sha256Fichier(NSString *chemin) {
    NSData *d = [NSData dataWithContentsOfFile:chemin options:NSDataReadingMappedIfSafe error:nil];
    if (!d) return nil;
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    return hexa(h, CC_SHA256_DIGEST_LENGTH, @"", NO);
}

/// {"etat": Authenticite, "signataire": "itsj2D", "certificat": "61:C7:…"} pour une app ou un programme.
static inline NSDictionary *signatureDe(NSURL *url) {
    NSMutableDictionary *r = [@{@"etat": @(AuthInconnue), @"signataire": @"", @"certificat": @""} mutableCopy];
    SecStaticCodeRef code = NULL;
    if (!url || SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &code) != errSecSuccess) return r;
    BOOL intacte = SecStaticCodeCheckValidity(code, kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode,
                                              NULL) == errSecSuccess;
    CFDictionaryRef info = NULL;
    if (SecCodeCopySigningInformation(code, kSecCSSigningInformation, &info) == errSecSuccess && info) {
        NSArray *certs = ((__bridge NSDictionary *)info)[(__bridge NSString *)kSecCodeInfoCertificates];
        if (certs.count) {
            SecCertificateRef c = (__bridge SecCertificateRef)certs[0];
            r[@"signataire"] = CFBridgingRelease(SecCertificateCopySubjectSummary(c)) ?: @"";
            NSData *der = CFBridgingRelease(SecCertificateCopyData(c));
            unsigned char h[CC_SHA256_DIGEST_LENGTH];
            CC_SHA256(der.bytes, (CC_LONG)der.length, h);
            r[@"certificat"] = hexa(h, CC_SHA256_DIGEST_LENGTH, @":", YES);
        }
        CFRelease(info);
    }
    CFRelease(code);
    Authenticite e = !intacte ? AuthModifiee
                   : ![r[@"certificat"] length] ? AuthLocale
                   : [r[@"certificat"] isEqualToString:EMPREINTE_OFFICIELLE] ? AuthOfficielle : AuthAutreSignataire;
    r[@"etat"] = @(e);
    return r;
}

/// Signature de cette app (calculée une fois).
static inline NSDictionary *signatureApp(void) {
    static NSDictionary *cache;
    static dispatch_once_t une;
    dispatch_once(&une, ^{ cache = signatureDe(NSBundle.mainBundle.bundleURL); });
    return cache;
}

static inline NSString *texteSignature(NSDictionary *s) {
    switch ((Authenticite)[s[@"etat"] integerValue]) {
        case AuthOfficielle: return [NSString stringWithFormat:T(@"Signée par %@ · intacte"), AUTEUR_GARDIEN];
        case AuthLocale: return T(@"Signature locale : copie non officielle");
        case AuthAutreSignataire: return [NSString stringWithFormat:T(@"Signée par « %@ », pas par %@"), s[@"signataire"], AUTEUR_GARDIEN];
        case AuthModifiee: return T(@"Signature invalide : modifiée après sa signature");
        default: return T(@"Signature illisible");
    }
}

/// Intégrité de ~/.gardien/gardien.py : @YES conforme, @NO modifié, nil inconnu (app construite sans empreinte).
static inline NSNumber *gardienPyConforme(NSString *dossier) {
    NSString *attendue = NSBundle.mainBundle.infoDictionary[@"GardienEmpreintes"][@"gardien.py"];
    if (![attendue isKindOfClass:NSString.class] || !attendue.length) return nil;
    NSString *reelle = sha256Fichier([dossier stringByAppendingPathComponent:@"gardien.py"]);
    return @([reelle isEqualToString:attendue]);
}

#define AIDE_VENTILOS_INSTALLEE @"/Library/PrivilegedHelperTools/local.gardien.ventilateurs"
