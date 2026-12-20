import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/dashboard_layout.dart';

/// Ordine e visibilità delle sezioni della plancia, salvati tra un avvio e
/// l'altro.
///
/// Parte dal layout di default e lo sostituisce appena legge quello
/// salvato: la plancia non aspetta il disco per disegnarsi. Un file
/// illeggibile vale come «nessun file» — meglio il default che una plancia
/// vuota.
class DashboardLayoutController extends StateNotifier<DashboardLayout> {
  static const storageKey = 'dashboard_sections_v1';

  DashboardLayoutController() : super(const DashboardLayout()) {
    _load();
  }

  /// Vero dopo che il layout salvato è stato letto (o non c'era). Una
  /// modifica fatta prima non viene sovrascritta dal caricamento.
  bool _touched = false;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      if (raw == null || _touched || !mounted) return;
      final json = jsonDecode(raw);
      if (json is Map<String, dynamic>) {
        state = DashboardLayout.fromJson(json);
      }
    } catch (_) {
      // Layout corrotto: resta il default, e il prossimo salvataggio lo
      // riscrive pulito.
    }
  }

  Future<void> _set(DashboardLayout next) async {
    _touched = true;
    if (next == state) return;
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(storageKey, jsonEncode(next.toJson()));
    } catch (_) {
      // Il layout resta applicato per questa sessione anche se il disco
      // rifiuta: perderlo al riavvio è meno grave che non applicarlo.
    }
  }

  Future<void> toggle(DashboardSection section) => _set(state.toggle(section));

  Future<void> move(int from, int to) => _set(state.move(from, to));

  Future<void> reset() => _set(const DashboardLayout());
}

final dashboardLayoutProvider =
    StateNotifierProvider<DashboardLayoutController, DashboardLayout>(
      (ref) => DashboardLayoutController(),
    );
