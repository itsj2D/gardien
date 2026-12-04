// © 2026 itsj2D. Tous droits réservés.
// Langue.h : la langue de l'app, français ou anglais.
//
// Elle est choisie dans ~/.gardien/config.json (clé « langue » : "fr" ou "en"), comme pour gardien.py :
// à l'installation, dans Paramètres › Général, ou avec « gardien langue en ». Sans choix enregistré :
// français si config.json existe déjà (installation d'avant le choix de la langue), sinon la langue du Mac.
//
// Les textes sont écrits en français dans le code et passent par T() ; la table anglaise (une seule, dans
// Langue.m) est indexée par le texte français. barre/verifier-textes.py vérifie qu'aucun texte n'est oublié.
#pragma once
#import <Foundation/Foundation.h>

/// « fr » ou « en ».
NSString *langueGardien(void);
/// YES si l'app est en anglais.
BOOL enAnglais(void);
/// Relit la langue si config.json a changé ; rend YES si elle a changé depuis la dernière lecture.
BOOL actualiserLangue(void);
/// Le texte dans la langue de l'app (le français sert de clé). Le compilateur vérifie les formats
/// (%@, %ld…) du texte français ; verifier-textes.py, que la traduction a les mêmes.
NSString *T(NSString *texte) NS_FORMAT_ARGUMENT(1);
/// Singulier ou pluriel selon n : français, 0 et 1 au singulier ; anglais, 1 seulement.
/// `plusieurs` peut être nil quand le français ne change pas (« %ld processus ») : la table anglaise
/// donne alors les deux formes, @[singulier, pluriel].
NSString *TN(long n, NSString *un, NSString *plusieurs) NS_FORMAT_ARGUMENT(2);
/// Pour les dates et les nombres : fr_FR ou en_US.
NSLocale *localeGardien(void);
