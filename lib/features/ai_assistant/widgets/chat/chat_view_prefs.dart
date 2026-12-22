import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Come la chat mostra le risposte. Scelta della persona, salvata.
enum ChatViewMode {
  /// Le risposte lunghe (ricerche, resoconti) si chiudono a poche righe,
  /// il ragionamento e i file si riducono a una riga: la conversazione si
  /// scorre senza attraversare pagine di risultati.
  compact,

  /// Com'era: tutto aperto, il ragionamento chiuso nella sua riga.
  normal,

  /// Come «normale», col ragionamento del modello aperto in ogni risposta.
  reasoning;

  static ChatViewMode fromStorage(String? value) => values.firstWhere(
    (m) => m.name == value,
    orElse: () => ChatViewMode.normal,
  );
}

const kChatViewModePrefKey = 'chat_view_mode';

/// Dove sta il pannello dei file quando è agganciato.
enum ChatPanelSide { left, right }

/// La disposizione della chat a tutta pagina: ogni scheda si misura e si
/// sposta, e resta come la persona l'ha lasciata.
class ChatLayoutPrefs {
  /// La colonna delle conversazioni a sinistra.
  final bool sidebarVisible;
  final double sidebarWidth;

  /// Il pannello dei file agganciato: largo quanto (null: quasi metà
  /// finestra, come prima), da che parte.
  final double? panelWidth;
  final ChatPanelSide panelSide;

  /// Quanto è larga, al massimo, la colonna della conversazione: le righe
  /// lunghe si leggono male su uno schermo da 2560 px.
  final double readingWidth;

  const ChatLayoutPrefs({
    this.sidebarVisible = true,
    this.sidebarWidth = kDefaultSidebarWidth,
    this.panelWidth,
    this.panelSide = ChatPanelSide.right,
    this.readingWidth = kDefaultReadingWidth,
  });

  static const kDefaultSidebarWidth = 260.0;
  static const kMinSidebarWidth = 200.0;
  static const kMaxSidebarWidth = 440.0;
  static const kMinPanelWidth = 320.0;
  static const kMaxPanelWidth = 1100.0;

  /// Le larghezze della colonna di lettura fra cui si sceglie; l'ultima è
  /// «tutta la larghezza».
  static const readingWidths = [760.0, 920.0, double.infinity];
  static const kDefaultReadingWidth = 920.0;

  ChatLayoutPrefs copyWith({
    bool? sidebarVisible,
    double? sidebarWidth,
    double? panelWidth,
    ChatPanelSide? panelSide,
    double? readingWidth,
  }) => ChatLayoutPrefs(
    sidebarVisible: sidebarVisible ?? this.sidebarVisible,
    sidebarWidth: (sidebarWidth ?? this.sidebarWidth).clamp(
      kMinSidebarWidth,
      kMaxSidebarWidth,
    ),
    panelWidth: (panelWidth ?? this.panelWidth)?.clamp(
      kMinPanelWidth,
      kMaxPanelWidth,
    ),
    panelSide: panelSide ?? this.panelSide,
    readingWidth: readingWidth ?? this.readingWidth,
  );

  Map<String, Object?> toJson() => {
    'sidebarVisible': sidebarVisible,
    'sidebarWidth': sidebarWidth,
    'panelWidth': panelWidth,
    'panelSide': panelSide.name,
    'readingWidth': readingWidth.isFinite ? readingWidth : 'full',
  };

  /// Legge quello che [toJson] ha scritto; un valore strano torna al suo
  /// predefinito, mai un'eccezione.
  static ChatLayoutPrefs fromJson(Object? json) {
    if (json is! Map) return const ChatLayoutPrefs();
    double? num_(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
    final reading = json['readingWidth'] == 'full'
        ? double.infinity
        : num_(json['readingWidth']);
    return const ChatLayoutPrefs().copyWith(
      sidebarVisible: json['sidebarVisible'] is bool
          ? json['sidebarVisible'] as bool
          : null,
      sidebarWidth: num_(json['sidebarWidth']),
      panelWidth: num_(json['panelWidth']),
      panelSide: ChatPanelSide.values
          .where((s) => s.name == json['panelSide'])
          .firstOrNull,
      readingWidth: reading != null && readingWidths.contains(reading)
          ? reading
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ChatLayoutPrefs &&
      other.sidebarVisible == sidebarVisible &&
      other.sidebarWidth == sidebarWidth &&
      other.panelWidth == panelWidth &&
      other.panelSide == panelSide &&
      other.readingWidth == readingWidth;

  @override
  int get hashCode => Object.hash(
    sidebarVisible,
    sidebarWidth,
    panelWidth,
    panelSide,
    readingWidth,
  );
}

const kChatLayoutPrefKey = 'chat_layout_v1';

/// Una preferenza della chat salvata in `shared_preferences`: parte dal
/// predefinito e si allinea a quella salvata appena letta; una scelta
/// fatta intanto vince.
abstract class _SavedPref<T> extends StateNotifier<T> {
  _SavedPref(super.initial, this._prefs) {
    _load();
  }

  final Future<SharedPreferences> _prefs;
  bool _chosen = false;

  String get key;
  T decode(String raw);
  String encode(T value);

  Future<void> _load() async {
    try {
      final saved = (await _prefs).getString(key);
      if (saved != null && !_chosen && mounted) state = decode(saved);
    } catch (_) {
      // Illeggibile: resta il predefinito.
    }
  }

  Future<void> set(T value) async {
    _chosen = true;
    if (value == state) return;
    state = value;
    try {
      await (await _prefs).setString(key, encode(value));
    } catch (_) {
      // Non salvata: vale fino alla chiusura.
    }
  }
}

class ChatViewModeNotifier extends _SavedPref<ChatViewMode> {
  ChatViewModeNotifier({Future<SharedPreferences>? prefs})
    : super(ChatViewMode.normal, prefs ?? SharedPreferences.getInstance());

  @override
  String get key => kChatViewModePrefKey;
  @override
  ChatViewMode decode(String raw) => ChatViewMode.fromStorage(raw);
  @override
  String encode(ChatViewMode value) => value.name;
}

const kRunDetailsPrefKey = 'chat_run_details_v1';

/// Se la card del compito tiene aperti i dettagli (motore, contesto, GPU,
/// token, autopilota). Chiusi di serie: la card dice cosa succede e a che
/// punto è, i numeri li apre chi li vuole.
class RunDetailsNotifier extends _SavedPref<bool> {
  RunDetailsNotifier({bool open = false, Future<SharedPreferences>? prefs})
    : super(open, prefs ?? SharedPreferences.getInstance());

  @override
  String get key => kRunDetailsPrefKey;
  @override
  bool decode(String raw) => raw == 'true';
  @override
  String encode(bool value) => '$value';
}

final runDetailsOpenProvider = StateNotifierProvider<RunDetailsNotifier, bool>(
  (ref) => RunDetailsNotifier(),
);

class ChatLayoutNotifier extends _SavedPref<ChatLayoutPrefs> {
  ChatLayoutNotifier({Future<SharedPreferences>? prefs})
    : super(const ChatLayoutPrefs(), prefs ?? SharedPreferences.getInstance());

  @override
  String get key => kChatLayoutPrefKey;
  @override
  ChatLayoutPrefs decode(String raw) {
    try {
      return ChatLayoutPrefs.fromJson(jsonDecode(raw));
    } catch (_) {
      return const ChatLayoutPrefs();
    }
  }

  @override
  String encode(ChatLayoutPrefs value) => jsonEncode(value.toJson());

  void update(ChatLayoutPrefs Function(ChatLayoutPrefs) change) =>
      set(change(state));
}

final chatViewModeProvider =
    StateNotifierProvider<ChatViewModeNotifier, ChatViewMode>(
      (ref) => ChatViewModeNotifier(),
    );

final chatLayoutProvider =
    StateNotifierProvider<ChatLayoutNotifier, ChatLayoutPrefs>(
      (ref) => ChatLayoutNotifier(),
    );
