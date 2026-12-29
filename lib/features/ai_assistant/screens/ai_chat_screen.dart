import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import '../../../core/widgets/bar/island_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/model_logo.dart';
import '../../../core/widgets/service_mark.dart';
import '../../settings/providers/cloud_engine_providers.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/model_namer_provider.dart';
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
    final model = ref.watch(engineModelNameProvider);
    final localName = engineAndModel(
      settings,
      model,
      noModel: context.l10n.chatNoModel,
    );
    final modelName = cloud == null ? localName : '${cloud.model} · cloud';

    final working = ref.watch(chatTaskRunningProvider);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            IslandBar(
              title: context.l10n.barChat,
              subtitle: modelName,
              leading: cloud == null
                  ? ModelMark(model: model, size: 20)
                  : cloudLogo == null
                  ? const Icon(AppIcons.ai)
                  : ServiceMark(logos: [cloudLogo], size: 20),
              actions: [
                IconButton(
                  icon: const Icon(AppIcons.refresh, size: 18),
                  // Svuotare la chat sotto un compito che lavora ne perdeva
                  // il resoconto: aspetta che finisca.
                  onPressed: working
                      ? null
                      : () {
                          chatController.clearChat();
                          HapticFeedback.mediumImpact();
                        },
                  tooltip: working
                      ? context.l10n.chatTaskRunningSwitch
                      : context.l10n.chatClear,
                ),
              ],
            ),
            const Expanded(child: AiChatPanel()),
          ],
        ),
      ),
    );
  }
}
