import 'package:flutter/widgets.dart';

import '../../features/automation/services/automation_create_args.dart';
import 'navigation_service.dart';

/// Dove atterra la pagina delle automazioni.
enum AutomationView {
  /// La lista, dall'inizio della pagina.
  list,

  /// La galleria «Parti da un modello».
  models,

  /// L'editor di una nuova automazione, sopra la pagina.
  create,
}

/// Quello che si chiede alla pagina delle automazioni quando la si apre: la
/// lista, i modelli, o l'editor di una nuova automazione precompilato con
/// quello che una rotta o la chat hanno portato.
///
/// Prima era l'indice di una sotto-scheda (0 Attive, 1 Modelli, 2 Crea). La
/// pagina ora è una sola che scorre, e quegli indici, che rotte e stati
/// salvati portano ancora, diventano questo ([AutomationIntent.fromIndex]).
@immutable
class AutomationIntent {
  final AutomationView view;

  /// Cosa mettere nell'editor quando [view] è [AutomationView.create].
  final AutomationCreateArgs prefill;

  const AutomationIntent._(
    this.view, [
    this.prefill = AutomationCreateArgs.none,
  ]);

  static const list = AutomationIntent._(AutomationView.list);
  static const models = AutomationIntent._(AutomationView.models);

  /// Una nuova automazione, con [prefill] nei campi.
  const AutomationIntent.create([
    AutomationCreateArgs prefill = AutomationCreateArgs.none,
  ]) : this._(AutomationView.create, prefill);

  /// Il vecchio indice di sotto-scheda: 1 i modelli, 2 una nuova, tutto il
  /// resto la lista. Un indice fuori misura arrivava da uno stato salvato
  /// quando le schede erano quattro: non è un errore, è la lista.
  factory AutomationIntent.fromIndex(int? index) => switch (index) {
    AutomationNavigationService.tabTemplates => models,
    AutomationNavigationService.tabCreate => const AutomationIntent.create(),
    _ => list,
  };

  @override
  bool operator ==(Object other) =>
      other is AutomationIntent &&
      other.view == view &&
      other.prefill == prefill;

  @override
  int get hashCode => Object.hash(view, prefill);

  @override
  String toString() => 'AutomationIntent(${view.name})';
}

/// Il canale fra chi vuole la pagina delle automazioni in un certo punto e
/// la pagina stessa.
///
/// La pagina aperta si iscrive ([attach]) e riceve le intenzioni subito. Se
/// sta per aprirsi — la shell ha appena cambiato scheda e la costruirà al
/// prossimo frame — l'intenzione aspetta lì, e la pagina la trova
/// iscrivendosi. Un'intenzione che nessuna pagina raccoglie entro quel frame
/// scade: un salto rifiutato («Scartare le modifiche?» → «Annulla») non deve
/// aprire l'editor la volta dopo che apri le automazioni, magari un'ora più
/// tardi.
class AutomationNavigationService {
  static final AutomationNavigationService _instance =
      AutomationNavigationService._internal();
  factory AutomationNavigationService() => _instance;
  AutomationNavigationService._internal();

  /// Le pagine iscritte, l'ultima in cima: due shell (una spinta sopra
  /// l'altra) possono avere ognuna la sua, e quando la seconda se ne va la
  /// prima torna a ricevere.
  final List<void Function(AutomationIntent intent)> _pages = [];

  _Pending? _pending;

  /// Iscrive [page] e le consegna l'intenzione che la aspettava, se c'è.
  AutomationIntent? attach(void Function(AutomationIntent intent) page) {
    _pages.add(page);
    final pending = _pending;
    _pending = null;
    return pending?.intent;
  }

  /// Toglie [page] soltanto: una pagina non ne disiscrive un'altra.
  void detach(void Function(AutomationIntent intent) page) =>
      _pages.remove(page);

  /// Chiede [intent] alla pagina: subito se è aperta, al suo arrivo se sta
  /// per aprirsi (vedi la classe).
  void request(AutomationIntent intent) {
    if (_pages.isNotEmpty) {
      _pages.last(intent);
      return;
    }
    final pending = _pending = _Pending(intent);
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (identical(_pending, pending)) _pending = null;
    });
    binding.ensureVisualUpdate();
  }

  /// Dimentica pagine e attese: ogni test parte pulito.
  @visibleForTesting
  void reset() {
    _pages.clear();
    _pending = null;
  }

  /// Gli indici delle vecchie sotto-schede, come li portano ancora le rotte
  /// (`/automation` con un intero) e gli argomenti di `/` e `/dashboard`.
  static const int tabActive = 0;
  static const int tabTemplates = 1;
  static const int tabCreate = 2;
  // tabMarketplace è stato rimosso con la scheda: era un negozio finto
  // con prezzi cablati e un bottone «Compra» che non faceva nulla.
}

/// Un'attesa sola, riconoscibile per identità anche quando la stessa
/// intenzione costante viene chiesta due volte di fila.
class _Pending {
  final AutomationIntent intent;
  _Pending(this.intent);
}

/// Apre la pagina delle automazioni su [intent], dalla shell che c'è: niente
/// seconda DashboardScreen sopra la prima.
///
/// Prima cambia scheda, chiedendo alle pagine sopra la shell che hanno
/// qualcosa da perdere (`LeaveGuards`); poi consegna l'intenzione. Se una di
/// quelle pagine vuole restare, non succede niente: l'editor non si apre
/// sopra la pagina che ha appena detto «no».
Future<void> openAutomations(
  BuildContext context, [
  AutomationIntent intent = AutomationIntent.list,
]) async {
  final navigation = NavigationService();
  await navigation.navigateToTab(context, NavigationService.tabAutomation);
  final shellRoute = navigation.shell?.route();
  if (shellRoute != null && !shellRoute.isCurrent) return;
  AutomationNavigationService().request(intent);
}
