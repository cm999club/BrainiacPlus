import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../ai_assistant/mcp/mcp_server_config.dart';
import '../../ai_assistant/models/work_kit.dart';
import '../controllers/automation_kit_options.dart';

// Le parole di quello che un'automazione può usare: una copia per il modulo,
// il riepilogo e la riga della lista. Dart puro.

/// «Tutti gli strumenti» o «3 strumenti».
String kitToolsLine(KitServer server, AppLocalizations t) =>
    server.tools == null ? t.akAllTools : t.akSomeTools(server.tools!.length);

String kitModeWord(KitServerMode mode, AppLocalizations t) => switch (mode) {
  KitServerMode.auto => t.akModeAuto,
  KitServerMode.ask => t.akModeAsk,
};

/// Le chat scelte: «Serate», «Casa» e altre 2.
String kitChatNames(KitWhatsapp whatsapp, AppLocalizations t) {
  final names = [
    for (final c in whatsapp.chats) '«${c.name.isEmpty ? c.id : c.name}»',
  ];
  return names.length <= 2
      ? names.join(', ')
      : t.akMore(names.take(2).join(', '), names.length - 2);
}

/// Perché [server] non si può usare adesso, o null. [options] sono i server
/// delle impostazioni.
String? kitServerProblem(
  KitServer server,
  List<KitServerOption> options,
  AppLocalizations t,
) {
  final now = options.where((o) => o.name == server.name).firstOrNull;
  return switch (now?.state) {
    null => t.akServerGone,
    KitServerState.off => t.akServerOff,
    KitServerState.down => t.akServerDown,
    // Fra un attimo si sa: non è un guasto.
    KitServerState.connecting => null,
    KitServerState.connected =>
      (server.tools ?? const []).every(
            (name) => now!.tools.any((tool) => tool.name == name),
          )
          ? null
          : t.akToolsGone,
  };
}

/// Perché una skill del server con questo [slug] non si può leggere adesso,
/// o null.
String? kitPromptProblem(
  String slug,
  List<KitServerOption> options,
  AppLocalizations t,
) => kitServerProblem(
  KitServer(
    name:
        options
            .where((o) => McpServerConfig.slugOf(o.name) == slug)
            .firstOrNull
            ?.name ??
        slug,
  ),
  options,
  t,
);

/// Quello che l'automazione fa senza chiedere, e quello che chiede: una
/// riga per cosa. [trusted] dice se un server è fra i fidati.
({List<String> alone, List<String> asks}) kitDuties(
  WorkKit kit,
  bool Function(String server) trusted,
  AppLocalizations t,
) {
  final alone = <String>[];
  final asks = <String>[];
  if (kit.whatsapp case final wa?) {
    if (wa.chats.isNotEmpty) alone.add(t.akAloneWa(kitChatNames(wa, t)));
    if (wa.write) asks.add(t.akAsksWa);
  }
  if (!kit.limitsServers) alone.add(t.akAloneDefault);
  for (final s in kit.servers) {
    if (s.mode == KitServerMode.auto) {
      alone.add(t.akAloneServer(s.name));
    } else if (trusted(s.name)) {
      alone.add(t.akAloneReads(s.name));
      asks.add(t.akAsksChange(s.name));
    } else {
      asks.add(t.akAsksAny(s.name));
    }
  }
  for (final s in kit.skills) {
    alone.add(t.akAloneSkill(s.name));
  }
  return (alone: alone, asks: asks);
}

/// I server che lavorano da soli mentre l'automazione legge i messaggi di
/// altre persone: il rischio che il riepilogo dice.
List<String> kitRisks(WorkKit? kit) => kit?.whatsapp == null
    ? const []
    : [
        for (final s in kit!.servers)
          if (s.mode == KitServerMode.auto) s.name,
      ];

/// Tutto quello che è stato scelto, in un rigo: «WhatsApp, Calendario,
/// estrai-serate».
String kitNames(WorkKit kit) => [
  if (kit.whatsapp != null) 'WhatsApp',
  for (final s in kit.servers) s.name,
  for (final s in kit.skills) s.name,
].join(', ');

/// «Magazzino: non collegato. Così non parte.»
String kitProblemLine(String name, String why, AppLocalizations t) =>
    t.akProblem(name, why[0].toLowerCase() + why.substring(1));
