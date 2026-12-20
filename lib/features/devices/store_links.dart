/// Dove si prende BrainiacPlus per il telefono: i link che i QR di
/// Impostazioni → Telefoni portano.
///
/// Un negozio entra nei QR solo quando la sua pagina è pubblica ([live]):
/// prima un codice porterebbe a «pagina non trovata», che per chi inquadra
/// è peggio di «in arrivo». Quando Google Play pubblica la scheda, o
/// l'iPhone arriva sull'App Store, si accende qui.
enum AppStoreChannel {
  /// Il sito: sempre aperto, racconta l'app e porta ai negozi.
  site(url: 'https://cm999club.vercel.app', live: true),

  /// Android, id `com.cm999club.brainiacplus`, lo stesso dell'iPhone
  /// (scheda creata il 2026-12-02, ancora in bozza).
  googlePlay(
    url:
        'https://play.google.com/store/apps/details?id=com.cm999club.brainiacplus',
    live: false,
  ),

  /// BrainiacPlus per iPhone (`com.cm999club.brainiacplus`): nessuna
  /// scheda ancora, quindi nessun link.
  appStore(url: null, live: false);

  const AppStoreChannel({required this.url, required this.live});

  final String? url;
  final bool live;

  /// Il link da mettere in un QR, solo se la pagina c'è.
  String? get scannable => live ? url : null;
}
