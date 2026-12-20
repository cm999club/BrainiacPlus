import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controllers/ai_chat_controller.dart' show activeProjectProvider;
import '../models/chat_composition.dart';
import '../mcp/mcp_providers.dart';
import '../services/project_context.dart';
import '../services/skill_catalog.dart';

/// The skills of the active project (its own and the prompts of connected
/// servers it may use), for the composer's `/` and `@` menus. Empty without
/// an active project. Files are read when the provider builds: the menu
/// refreshes it when it opens, so a skill saved a moment ago is there.
final skillCatalogProvider = Provider<List<SkillEntry>>((ref) {
  final project = ref.watch(activeProjectProvider);
  if (project == null) return const [];
  final registry = ref.watch(mcpConnectionProvider).valueOrNull;
  return projectSkillCatalog(project, registry?.prompts ?? const []);
});

/// One-shot handoff of a skill to the composer in front («Usa» in the
/// Skills panel): the composer adds its chip and resets this to null.
final composerSkillProvider = StateProvider<SkillEntry?>((ref) => null);

/// The chip of [entry]: a project skill carries its body; a prompt is
/// fetched by the composer when picked.
ChatAttachment skillChip(SkillEntry entry) =>
    ChatAttachment.skill(entry.name, body: entry.skill?.body);
