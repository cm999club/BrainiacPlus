import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/model_logo.dart';
import '../../../core/widgets/service_mark.dart';
import '../../settings/providers/cloud_engine_providers.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/ai_chat_controller.dart';
import '../controllers/chat_scope.dart' show chatTaskRunningProvider;

class AiChatScreen extends ConsumerStatefulWidget {
  const AiChatScreen({super.key});

  @override
  ConsumerState<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends ConsumerState<AiChatScreen> {
  @override
  Widget build(BuildContext context) {
    final chatController = ref.read(aiChatControllerProvider.notifier);
    final settings = ref.watch(extendedSettingsProvider);
    // A cloud project answers with its own engine: the subtitle says so.
    final cloud = ref.watch(
      projectCloudEngineProvider(ref.watch(activeProjectProvider)),
    );
    final cloudLogo = cloud == null ? null : cloudServiceLogo(cloud.provider);
    // Preset-aware label — raw ollamaModelName may be a stale custom value.
    final localName = LocalAiPresets.describe(
      ds4ModelId: settings.ds4ModelId,
      presetId: settings.aiBackendPreset,
      customEndpoint: settings.ollamaEndpoint,
      ollamaModel: settings.ollamaModelName,
      customModelName: settings.customModelName,
    );
    final modelName = cloud == null ? localName : '${cloud.model} · cloud';
    final model = settings.aiTarget.model;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    HudTheme.violet.withValues(alpha: 0.3),
                    HudTheme.indigo.withValues(alpha: 0.3),
                  ],
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(AppIcons.ai, color: Colors.white, size: 24),
            ),
            const SizedBox(width: 12),
            // Flexible: with the logo the subtitle can be wider than the
            // bar, and then it shortens instead of overflowing.
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'AI Assistant',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (cloud == null)
                        ModelMark(model: model, size: 14, gap: 6)
                      else if (cloudLogo != null) ...[
                        ServiceMark(logos: [cloudLogo], size: 14),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          modelName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(AppIcons.refresh),
            // Svuotare la chat sotto un compito che lavora ne perdeva il
            // resoconto: aspetta che finisca.
            onPressed: ref.watch(chatTaskRunningProvider)
                ? null
                : () {
                    chatController.clearChat();
                    HapticFeedback.mediumImpact();
                  },
            tooltip: ref.watch(chatTaskRunningProvider)
                ? context.l10n.chatTaskRunningSwitch
                : context.l10n.chatClear,
          ),
        ],
      ),
      body: const AiChatPanel(),
    );
  }
}
