import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/whatsapp/openwa_client.dart';
import '../../ai_assistant/mcp/mcp_providers.dart';
import '../../ai_assistant/models/work_kit.dart';
import '../../ai_assistant/services/project_skills_service.dart';
import '../../connections/whatsapp/whatsapp_providers.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';

// Cosa si può scegliere per un'automazione (spec
// 2026-12-30-automation-kit-design): i server MCP delle impostazioni con i
// loro strumenti, le chat WhatsApp, le skill dei progetti e dei server. Si
// legge soltanto; la scelta sta nella bozza dell'editor.

/// Com'è adesso un server delle impostazioni.
enum KitServerState { connected, connecting, off, down }

/// Un server MCP che si può scegliere. [tools] solo quelli che il suo
/// elenco dei permessi lascia usare; vuoto finché non è collegato.
typedef KitServerOption = ({
  String name,
  KitServerState state,
  bool trusted,
  List<({String name, String description})> tools,
});

final kitServerOptionsProvider = Provider.autoDispose<List<KitServerOption>>((
  ref,
) {
  final servers = ref.watch(
    extendedSettingsProvider.select((s) => s.mcpServers),
  );
  if (servers.isEmpty) return const [];
  final connection = ref.watch(mcpConnectionProvider);
  final tools = connection.valueOrNull?.toolsByServer ?? const {};
  return [
    for (final s in servers)
      (
        name: s.name,
        trusted: s.trusted,
        state: !s.enabled
            ? KitServerState.off
            : tools.containsKey(s.name)
            ? KitServerState.connected
            : connection.isLoading
            ? KitServerState.connecting
            : KitServerState.down,
        tools: [
          for (final t in tools[s.name] ?? const [])
            if (t.shown) (name: t.name, description: t.description),
        ],
      ),
  ];
});

/// Se WhatsApp è collegato: le chiavi e la sessione ci sono.
final kitWhatsappLinkedProvider = Provider.autoDispose<bool>(
  (ref) => ref.watch(whatsappDeskProvider).canRead,
);

/// Le chat da scegliere, persone e gruppi, com'è l'elenco di WhatsApp.
final kitChatsProvider = FutureProvider.autoDispose<List<WaChat>>((ref) async {
  final all = await ref.watch(whatsappDeskProvider).chats(limit: 200);
  return [
    for (final c in all)
      if (c.canReceive) c,
  ];
});

/// Una skill che si può scegliere, con quello che serve a riconoscerla.
/// [from]: il nome del progetto, o del server.
typedef KitSkillOption = ({KitSkill skill, String description, String from});

/// Le skill di ogni progetto della plancia, poi i prompt dei server MCP
/// che non chiedono argomenti: un'automazione non ha nessuno che li scriva.
final kitSkillOptionsProvider =
    FutureProvider.autoDispose<List<KitSkillOption>>((ref) async {
      final projects = await ref.watch(workspaceProjectsProvider.future);
      const service = ProjectSkillsService();
      final servers = ref.watch(
        extendedSettingsProvider.select((s) => s.mcpServers),
      );
      final prompts = servers.isNotEmpty
          ? ref.watch(mcpConnectionProvider).valueOrNull?.prompts ?? const []
          : const [];
      return [
        for (final p in projects)
          for (final s in service.list(p.path))
            (
              skill: KitSkill.project(s.name, p.path),
              description: s.description,
              from: p.name,
            ),
        for (final p in prompts)
          if (p.prompt.requiredArguments.isEmpty)
            (
              skill: KitSkill.prompt(p.prompt.name, p.server),
              description: p.prompt.description ?? '',
              from:
                  servers.where((s) => s.slug == p.server).firstOrNull?.name ??
                  p.server,
            ),
      ];
    });

/// Se il file di una skill scelta non c'è più, chiesto al disco una volta
/// finché chi lo guarda resta aperto.
final kitSkillFileGoneProvider = Provider.autoDispose.family<bool, String>(
  (ref, path) => !File(path).existsSync(),
);

/// Il percorso del file di [skill], null per il prompt di un server.
String? kitSkillFile(KitSkill skill) {
  final project = skill.projectPath;
  return project == null
      ? null
      : '${const ProjectSkillsService().skillsDir(project).path}'
            '/${skill.name}.md';
}
