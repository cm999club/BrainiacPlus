/// Il colore di ogni app della suite, in un file a parte e puro: niente
/// widget, solo [Color] di dart:ui, così la scelta si prova senza schermo.
///
/// Ordine: il colore del catalogo del Launcher ([CraftApp.color], quando
/// il Launcher l'ha letto), poi la tabella qui sotto (dati, non grafica:
/// nessun logo finisce nel repo), poi l'accento dell'HUD.
library;

import 'dart:ui' show Color;

import 'craft_suite.dart';

/// Colori di catalogo delle app della suite, ARGB opaco.
const Map<String, int> kCraftCatalogueColours = {
  'photocraft': 0xFF2F7BF5,
  'vectorcraft': 0xFFE8573F,
  'filmcraft': 0xFF8B5CF6,
  'lightcraft': 0xFFF2A516,
  'pdfcraft': 0xFFE8204F,
  'effectcraft': 0xFFE0368F,
  'designcraft': 0xFF7BB51C,
  'wordcraft': 0xFF3F5FE0,
  'soundcraft': 0xFF1FA5C9,
  'deckcraft': 0xFFF07A1E,
  'cadcraft': 0xFF3EA6E8,
  'gridcraft': 0xFF1F9D55,
};

/// L'accento dell'HUD (`HudTheme.accent`), per le app che non hanno né un
/// colore dal Launcher né una voce in tabella. Scritto qui per non tirare
/// dentro il tema un file puro.
const int kCraftFallbackArgb = 0xFFF4634E;

/// Il colore di [app]: quello del catalogo se c'è, poi la tabella, poi
/// l'accento.
Color craftAppColor(CraftApp app) =>
    Color(app.color ?? kCraftCatalogueColours[app.id] ?? kCraftFallbackArgb);
