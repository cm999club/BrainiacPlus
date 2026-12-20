import 'package:material_ui/material_ui.dart';

/// Una sezione della plancia che l'utente può spostare o nascondere.
///
/// L'id è quello che finisce su disco: non va mai rinominato, o i layout
/// salvati perdono la sezione e la rimettono in fondo.
enum DashboardSection {
  ribbon('ribbon', 'Stato del Core', Icons.sensors),
  autonomy('autonomy', 'Autonomia', Icons.tune),
  recap('recap', 'Riepilogo del giorno', Icons.today_outlined),
  core('core', 'Core e voce', Icons.blur_circular),
  // «socials» è stato tolto il 2026-10-01 con i servizi collegati: un id
  // sconosciuto nei layout salvati viene scartato da fromJson.
  projects('projects', 'Progetti', Icons.folder_outlined);

  const DashboardSection(this.id, this.label, this.icon);

  final String id;
  final String label;
  final IconData icon;

  /// Il Core è l'ingresso alla conversazione: senza di lui la plancia non
  /// ha un posto dove parlare. Si sposta, non si nasconde.
  bool get hideable => this != DashboardSection.core;

  static DashboardSection? byId(Object? id) {
    for (final s in values) {
      if (s.id == id) return s;
    }
    return null;
  }
}

/// Ordine e visibilità delle sezioni. Immutabile: ogni modifica ne crea
/// uno nuovo, così il controller può confrontare e salvare.
@immutable
class DashboardLayout {
  final List<DashboardSection> order;
  final Set<DashboardSection> hidden;

  const DashboardLayout({
    this.order = DashboardSection.values,
    this.hidden = const {},
  });

  /// Le sezioni da mostrare, nell'ordine scelto.
  List<DashboardSection> get visible => [
    for (final s in order)
      if (!hidden.contains(s)) s,
  ];

  bool isHidden(DashboardSection s) => hidden.contains(s);

  bool get isDefault =>
      hidden.isEmpty && _sameOrder(order, DashboardSection.values);

  DashboardLayout toggle(DashboardSection s) {
    if (!s.hideable) return this;
    final next = {...hidden};
    if (!next.remove(s)) next.add(s);
    return DashboardLayout(order: order, hidden: next);
  }

  /// Sposta la sezione da [from] alla posizione finale [to] (semantica di
  /// `ReorderableListView.onReorderItem`).
  DashboardLayout move(int from, int to) {
    if (from < 0 || from >= order.length) return this;
    final list = [...order];
    final item = list.removeAt(from);
    list.insert(to.clamp(0, list.length), item);
    return DashboardLayout(order: list, hidden: hidden);
  }

  Map<String, dynamic> toJson() => {
    'order': [for (final s in order) s.id],
    'hidden': [for (final s in hidden) s.id],
  };

  /// Legge un layout salvato senza mai perdere sezioni: gli id sconosciuti
  /// (di una versione vecchia) si scartano, le sezioni nuove che il file
  /// non conosce si aggiungono in fondo, visibili.
  factory DashboardLayout.fromJson(Map<String, dynamic> json) {
    final order = <DashboardSection>[];
    final rawOrder = json['order'];
    if (rawOrder is List) {
      for (final id in rawOrder) {
        final s = DashboardSection.byId(id);
        if (s != null && !order.contains(s)) order.add(s);
      }
    }
    for (final s in DashboardSection.values) {
      if (!order.contains(s)) order.add(s);
    }
    final hidden = <DashboardSection>{};
    final rawHidden = json['hidden'];
    if (rawHidden is List) {
      for (final id in rawHidden) {
        final s = DashboardSection.byId(id);
        if (s != null && s.hideable) hidden.add(s);
      }
    }
    return DashboardLayout(order: order, hidden: hidden);
  }

  @override
  bool operator ==(Object other) =>
      other is DashboardLayout &&
      _sameOrder(order, other.order) &&
      hidden.length == other.hidden.length &&
      hidden.containsAll(other.hidden);

  @override
  int get hashCode => Object.hash(Object.hashAll(order), hidden.length);

  static bool _sameOrder(List<DashboardSection> a, List<DashboardSection> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
