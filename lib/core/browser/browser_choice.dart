import 'dart:convert';
import 'dart:io';

import 'chrome_profiles.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Dove lavora lo strumento `browser` per una chat o un progetto: il Chrome
/// di tutti i giorni, in un suo profilo. È l'unico che la persona sceglie
/// (spec 2026-12-30 browser-own-chrome).
///
/// [BrainiacChrome] resta come riserva dove il Chrome della persona non può
/// rispondere (dal telefono, o senza nessuno davanti); [AppWebviewChoice]
/// resta per leggere le scelte salvate prima.
sealed class BrowserChoice {
  const BrowserChoice();

  Map<String, Object?> toJson();

  /// null se [json] non descrive una scelta valida.
  static BrowserChoice? fromJson(Object? json) {
    if (json is! Map) return null;
    switch (json['mode']) {
      case 'everyday':
        final flavor = ChromeFlavor.values
            .where((f) => f.name == json['flavor'])
            .firstOrNull;
        final dir = json['directory'];
        if (flavor == null || dir is! String) return null;
        if (!EverydayChrome.isValidDirectory(dir)) return null;
        return EverydayChrome(flavor: flavor, directory: dir);
      case 'brainiac':
        final id = json['profile'];
        if (id is! String || !BrainiacChrome.isValidId(id)) return null;
        return BrainiacChrome(profileId: id);
      case 'webview':
        return const AppWebviewChoice();
    }
    return null;
  }
}

/// Perché il browser non si può usare: la frase torna all'agente, che la
/// dice alla persona.
class BrowserUnavailable implements Exception {
  final String message;
  const BrowserUnavailable(this.message);

  @override
  String toString() => message;
}

/// Se una scelta salvata vale ancora: solo il Chrome della persona (utente,
/// 2026-12-30). La finestra e il Chrome di BrainiacPlus non si scelgono più:
/// chi li aveva salvati sceglie di nuovo, e la risposta li sostituisce.
bool browserChoiceUsable(BrowserChoice choice) => choice is EverydayChrome;

/// La finestra web di BrainiacPlus (spec 2026-12-04 webview dell'agente):
/// una finestra WebKitGTK dell'app, niente Chrome da avviare o collegare.
/// I login durano finché l'app è aperta.
final class AppWebviewChoice extends BrowserChoice {
  const AppWebviewChoice();

  @override
  Map<String, Object?> toJson() => {'mode': 'webview'};

  @override
  bool operator ==(Object other) => other is AppWebviewChoice;

  @override
  int get hashCode => (AppWebviewChoice).hashCode;
}

/// Il Chrome di tutti i giorni, con login e schede già aperti.
final class EverydayChrome extends BrowserChoice {
  final ChromeFlavor flavor;

  /// La sottocartella del profilo (`Default`, `Profile 1`, …).
  final String directory;

  const EverydayChrome({required this.flavor, required this.directory});

  /// Una sola cartella, senza separatori né risalite.
  static bool isValidDirectory(String dir) =>
      dir.isNotEmpty &&
      dir.length <= 64 &&
      !dir.contains('/') &&
      !dir.contains('..');

  @override
  Map<String, Object?> toJson() => {
    'mode': 'everyday',
    'flavor': flavor.name,
    'directory': directory,
  };

  @override
  bool operator ==(Object other) =>
      other is EverydayChrome &&
      other.flavor == flavor &&
      other.directory == directory;

  @override
  int get hashCode => Object.hash(flavor, directory);
}

/// Un Chrome che BrainiacPlus avvia da sé, con i dati in
/// `~/.brainiac/browser/<profileId>`.
final class BrainiacChrome extends BrowserChoice {
  /// Diventa il nome di una cartella: solo minuscole, cifre e trattini.
  final String profileId;

  const BrainiacChrome({required this.profileId});

  static final _id = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,38}[a-z0-9])?$');

  static bool isValidId(String id) => _id.hasMatch(id);

  /// Un id valido ricavato da un'email o da un nome: `mario@gmail.com` →
  /// `mario-gmail-com`. Vuoto o tutto simboli → `profilo`.
  static String idFrom(String text) {
    final slug = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (slug.isEmpty) return 'profilo';
    final cut = slug.length > 40 ? slug.substring(0, 40) : slug;
    return cut.replaceAll(RegExp(r'-+$'), '');
  }

  @override
  Map<String, Object?> toJson() => {'mode': 'brainiac', 'profile': profileId};

  @override
  bool operator ==(Object other) =>
      other is BrainiacChrome && other.profileId == profileId;

  @override
  int get hashCode => profileId.hashCode;
}

/// Le scelte salvate, fuori da ogni progetto: `~/.brainiac/browser.json` =
/// `{ "schema": 1, "choices": { "<percorso>" | "@chat": {...} } }`.
///
/// Mai dentro il progetto: lì un agente o un repo clonato potrebbero
/// scriverla e spostare l'agente su un altro account (stessa regola di
/// `approvals.json`). Un file che non si legge vale «nessuna scelta»: la
/// card ricompare, che è la direzione sicura.
class BrowserChoiceStore {
  static const schemaVersion = 1;

  /// La chiave della chat libera, che non ha un progetto.
  static const freeChatKey = '@chat';

  /// La home dell'utente; null = `$HOME`.
  final String? home;

  const BrowserChoiceStore({this.home});

  File get file =>
      File('${home ?? userHomeDir() ?? ''}/.brainiac/browser.json');

  /// La chiave di [projectPath]; null = chat libera.
  static String keyFor(String? projectPath) =>
      projectPath == null || projectPath.isEmpty ? freeChatKey : projectPath;

  Map<String, BrowserChoice> _readAll() {
    try {
      if (!file.existsSync()) return {};
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map || json['schema'] != schemaVersion) return {};
      final choices = json['choices'];
      if (choices is! Map) return {};
      return {
        for (final e in choices.entries)
          if (e.key is String && BrowserChoice.fromJson(e.value) != null)
            e.key as String: BrowserChoice.fromJson(e.value)!,
      };
    } catch (_) {
      return {};
    }
  }

  /// La scelta di [projectPath] (null = chat libera), se c'è.
  BrowserChoice? read(String? projectPath) => _readAll()[keyFor(projectPath)];

  /// Salva [choice] per [projectPath]; false se il file non si è potuto
  /// scrivere (la scelta vale per questa volta, la prossima si richiede).
  bool write(String? projectPath, BrowserChoice choice) =>
      _save(_readAll()..[keyFor(projectPath)] = choice);

  /// Dimentica la scelta di [projectPath]: alla prossima la card ricompare.
  bool forget(String? projectPath) =>
      _save(_readAll()..remove(keyFor(projectPath)));

  bool _save(Map<String, BrowserChoice> all) {
    try {
      file.parent.createSync(recursive: true);
      final keys = all.keys.toList()..sort();
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'schema': schemaVersion,
          'choices': {for (final k in keys) k: all[k]!.toJson()},
        }),
      );
      tmp.renameSync(file.path);
      return true;
    } catch (_) {
      return false;
    }
  }
}
