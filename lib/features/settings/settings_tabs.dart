/// Gli indici delle schede delle impostazioni, con un nome.
///
/// Le rotte `/settings/ai` & co. portavano numeri scritti a mano: togliere
/// una scheda li faceva puntare a quella sbagliata senza un errore, solo
/// aprendo il pannello sbagliato. Stesso patto delle costanti di
/// NavigationService per le schede principali.
///
/// Sei schede, ognuna una domanda (spec
/// docs/superpowers/specs/2026-11-19-settings-ia-design.md, «Macro-categorie»).
class SettingsTab {
  SettingsTab._();

  /// Motore: con cosa ragiona. Motore, modelli, immagini, parametri.
  static const int engine = 0;

  /// Agente: quanto fa da solo e cosa chiede. Autopilota, motore
  /// decisioni, modelli per agente.
  static const int agent = 1;

  /// Strumenti: cosa può usare. Browser, ricerca, server MCP, vault.
  static const int tools = 2;

  /// Voce: come ascolta e come parla. Microfono, trascrizione, voce del
  /// Core, orecchio sempre aperto.
  static const int voice = 3;

  /// Telefoni: quali telefoni sono collegati e cosa fanno, anche come
  /// microfono dell'orecchio.
  static const int devices = 4;

  /// Sistema: aspetto, notifiche, avvio, diagnostica, informazioni.
  static const int system = 5;

  static const int count = 6;

  /// Nome di prima per [engine], quando la scheda si chiamava «AI»: resta
  /// per chi lo usa ancora (legacy). Il codice nuovo scrive [engine].
  static const int ai = engine;

  /// Nome di prima per [system], quando la scheda si chiamava «Generali»:
  /// resta per chi lo usa ancora (legacy). Il codice nuovo scrive [system].
  static const int general = system;

  /// Riporta [value] dentro l'intervallo valido.
  static int sanitize(int value) {
    if (value < engine) return engine;
    if (value > system) return system;
    return value;
  }
}
