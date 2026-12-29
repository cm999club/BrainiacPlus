// The app-wide voice key has to stop Ctrl+M and Esc before the focused
// widget sees them (review P5, I1). A HardwareKeyboard handler cannot: Flutter
// calls the focus tree anyway. The key message handler can, and is still the
// only hook in front of the focus tree that a widget can set — the other place
// is MaterialApp.builder in lib/main.dart, which is locked.
// ignore_for_file: deprecated_member_use
import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/feature_flags.dart' show shelvedTabName;
import '../../core/navigation/navigation_service.dart';
import '../../core/services/notification_service.dart' show navigatorKey;
import '../../core/services/voice_input_service.dart';
import '../ai_assistant/controllers/ai_chat_controller.dart'
    show ComposeOrigin, aiChatControllerProvider;
import '../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import '../settings/providers/extended_settings_provider.dart';
import 'voice_router.dart';
import '../ai_assistant/controllers/voice_capture_controller.dart';
import '../../routes/app_routes.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import '../craft_apps/craft_suite.dart';
import '../craft_apps/craft_suite_provider.dart';
import '../craft_apps/craft_voice_commands.dart';
import 'voice_action_sets.dart';
import 'voice_actions.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// What happens to what was said (spec 2026-11-05, D11): the router —
/// pending question, command of the screen, else the chat of where you
/// are. Returns what to tell the person ('' for nothing).
typedef VoiceTranscriptHandler = Future<String> Function(String text);

final voiceTranscriptHandlerProvider = Provider<VoiceTranscriptHandler>((ref) {
  final container = ref.container;
  return (text) async {
    final out = await routeVoice(
      text,
      read: container.read,
      confirm: _confirmByClick,
      // Pressed on purpose: a typed request, the agent included (D11.4).
      send: (t) => container
          .read(aiChatControllerProvider.notifier)
          .sendComposed(t, origin: ComposeOrigin.voice, allowAgent: true),
    );
    return out.said;
  };
});

/// A destructive command asks with a click (D11): never by voice.
Future<bool> _confirmByClick(VoiceAction action) async {
  final context = navigatorKey.currentContext;
  if (context == null) return false;
  final yes = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(action.label),
      content: Text(context.l10n.vkConfirmByClick),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(context.l10n.vkConfirm),
        ),
      ],
    ),
  );
  return yes ?? false;
}

/// Ctrl+M in every section of the app (P5 v2, Task 2): a keyboard handler
/// for the whole application, so it works with nothing focused and on any
/// page pushed above the dashboard, which stays mounted under them. Esc
/// while listening cancels. A pill on the root overlay says what is
/// happening.
class VoiceKeyHost extends ConsumerStatefulWidget {
  const VoiceKeyHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<VoiceKeyHost> createState() => _VoiceKeyHostState();
}

class _VoiceKeyHostState extends ConsumerState<VoiceKeyHost> {
  OverlayEntry? _pill;
  late final VoiceActionRegistry _registry;

  /// The hosts mounted, the first one acting: home + a dashboard pushed on
  /// it must not toggle twice (review P5, I4).
  static final List<_VoiceKeyHostState> _hosts = [];

  /// The key handler in front of the focus tree, and the one it replaced.
  /// A HardwareKeyboard handler alone cannot stop a key from reaching the
  /// focused widget (review P5, I1): Ctrl+M would reach a terminal as ^M,
  /// Esc a panel with an unsaved draft.
  static KeyMessageHandler? _previous;

  /// Whether the capture in progress was started by this key: one started
  /// by the chat's mic button ends in the composer, for review, even when
  /// Ctrl+M stops it (review P5, I2).
  bool _startedByKey = false;

  @override
  void initState() {
    super.initState();
    _hosts.add(this);
    if (_hosts.length == 1) {
      final keys = ServicesBinding.instance.keyEventManager;
      _previous = keys.keyMessageHandler;
      keys.keyMessageHandler = _route;
    }
    // The sections, under every page's own commands (P5 v2, Task 3).
    _registry = ref.read(voiceActionRegistryProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) => _registerActions());
    // An app the Launcher installs becomes speakable without a restart.
    _catalogueSub = ref.listenManual(
      craftSuiteProvider.select((s) => s.catalogue),
      (_, _) => _registerActions(),
    );
  }

  ProviderSubscription<List<CraftApp>>? _catalogueSub;

  void _registerActions() {
    if (!mounted || !identical(_hosts.first, this)) return;
    _registry.register(this, [
      ...sectionVoiceActions(
        goTo: goToVoiceSection,
        shelved: isVoiceSectionShelved,
      ),
      // The ArtCraft apps by name, from anywhere (P5 v2, Task 4), with the
      // ones the Launcher brought.
      ...craftAppVoiceActions(
        launch: _launchCraft,
        apps: ref.read(craftSuiteProvider).catalogue,
      ),
    ]);
  }

  @override
  void dispose() {
    _catalogueSub?.close();
    _hosts.remove(this);
    if (_hosts.isEmpty) {
      ServicesBinding.instance.keyEventManager.keyMessageHandler = _previous;
      _previous = null;
    }
    _pill?.remove();
    final registry = _registry;
    Future.microtask(() => registry.unregister(this));
    super.dispose();
  }

  static bool _route(KeyMessage message) {
    final host = _hosts.isEmpty ? null : _hosts.first;
    if (host != null && message.events.any(host._onKey)) return true;
    return _previous?.call(message) ?? false;
  }

  Future<String> _launchCraft(CraftApp app, {String? file}) async {
    final result = await ref
        .read(craftSuiteProvider.notifier)
        .launch(app, file: file);
    return result.ok ? '' : result.message;
  }

  bool _onKey(KeyEvent event) {
    if (!mounted) return false;
    final isM = event.logicalKey == LogicalKeyboardKey.keyM;
    final isEsc = event.logicalKey == LogicalKeyboardKey.escape;
    if (!isM && !isEsc) return false;
    final keys = HardwareKeyboard.instance;
    // Ctrl+M, ⌘M on a Mac (the primary modifier, as the chat used).
    final primary = defaultTargetPlatform == TargetPlatform.macOS
        ? keys.isMetaPressed
        : keys.isControlPressed;
    if (isM && primary && !keys.isAltPressed && !keys.isShiftPressed) {
      // The down event acts, the repeat and up of the same press are ours
      // too: none of them reaches the focused widget.
      if (event is KeyDownEvent) unawaited(_toggle());
      return true;
    }
    if (isEsc &&
        ref.read(voiceCaptureProvider) == VoiceCaptureState.recording) {
      if (event is KeyDownEvent) {
        _startedByKey = false;
        unawaited(ref.read(voiceCaptureProvider.notifier).cancel());
      }
      return true;
    }
    return false;
  }

  Future<void> _toggle() async {
    final capture = ref.read(voiceCaptureProvider.notifier);
    final recording =
        ref.read(voiceCaptureProvider) == VoiceCaptureState.recording;
    // Someone else's capture (the mic button): finish it where it was going.
    if (recording && !_startedByKey) {
      await capture.toggle();
      return;
    }
    final result = await capture.toggle(toComposer: false);
    if (!mounted) return;
    switch (result) {
      case VoiceToggleResult.started:
        _startedByKey = true;
      case VoiceToggleResult.transcribed:
        _startedByKey = false;
        final text = capture.lastTranscript;
        if (text != null) {
          final said = await ref.read(voiceTranscriptHandlerProvider)(text);
          if (!mounted) return;
          _say(said);
          if (said.isNotEmpty &&
              ref.read(extendedSettingsProvider).voiceRepliesEnabled) {
            unawaited(ref.read(voiceOutputServiceProvider).speak(said));
          }
        }
      case VoiceToggleResult.missingTooling:
        _say(ref.read(voiceInputServiceProvider).detect().missingHint);
      case VoiceToggleResult.noMicrophone:
        _say(context.l10n.vkNoMic);
      case VoiceToggleResult.empty:
        _startedByKey = false;
        // A broken engine is not silence (review P5, I8).
        _say(
          ref.read(voiceInputServiceProvider).lastFailure ??
              context.l10n.vkHeardNothing,
        );
      case VoiceToggleResult.busy:
        break;
    }
  }

  void _say(String text) {
    if (text.isEmpty) return;
    final view = View.maybeOf(context);
    if (view != null) {
      unawaited(
        SemanticsService.sendAnnouncement(view, text, TextDirection.ltr),
      );
    }
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(text)));
  }

  void _showPill(VoiceCaptureState state) {
    _pill?.remove();
    _pill = null;
    if (state == VoiceCaptureState.idle) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final label = state == VoiceCaptureState.recording
        ? context.l10n.vkListening
        : context.l10n.vkTranscribing;
    _pill = OverlayEntry(
      builder: (_) => Positioned(
        top: 8,
        left: 0,
        right: 0,
        child: IgnorePointer(
          child: Center(child: _VoicePill(label: label)),
        ),
      ),
    );
    overlay.insert(_pill!);
    final view = View.maybeOf(context);
    if (view != null) {
      unawaited(
        SemanticsService.sendAnnouncement(view, label, TextDirection.ltr),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<VoiceCaptureState>(voiceCaptureProvider, (_, next) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showPill(next);
      });
    });
    // One host speaks, the one that acts on the key.
    ref.listen<VoiceCaptureEnded?>(voiceCaptureEndedProvider, (_, ended) {
      if (ended == null) return;
      _startedByKey = false;
      if (!identical(_hosts.first, this)) return;
      _say(
        [
          switch (ended.end) {
            VoiceCaptureEnd.limit => context.l10n.vkMicLimit(
              VoiceInputService.maxRecording.inMinutes,
            ),
            VoiceCaptureEnd.lost => context.l10n.vkMicLost,
          },
          ended.wordsInChat
              ? context.l10n.vkWordsInChat
              : context.l10n.vkHeardNothing,
        ].join(' '),
      );
    });
    return widget.child;
  }
}

/// A section whose tab is shelved (feature flags): not a voice command.
bool isVoiceSectionShelved(VoiceSection section) {
  final tab = _tabOf(section);
  return tab != null && shelvedTabName(tab) != null;
}

int? _tabOf(VoiceSection section) => switch (section) {
  VoiceSection.dashboard => NavigationService.tabDashboard,
  VoiceSection.terminal => NavigationService.tabTerminal,
  VoiceSection.automations => NavigationService.tabAutomation,
  VoiceSection.files => NavigationService.tabFiles,
  VoiceSection.settings => NavigationService.tabSettings,
  VoiceSection.packages || VoiceSection.craftApps => null,
};

/// Goes to [section] like a click: the shell's tabs through the navigation
/// service (a page with unsaved edits asks first), the pages without a tab
/// pushed on the root navigator. False when nothing moved.
Future<bool> goToVoiceSection(VoiceSection section) async {
  final tab = switch (section) {
    VoiceSection.dashboard => NavigationService.tabDashboard,
    VoiceSection.terminal => NavigationService.tabTerminal,
    VoiceSection.automations => NavigationService.tabAutomation,
    VoiceSection.files => NavigationService.tabFiles,
    VoiceSection.settings => NavigationService.tabSettings,
    VoiceSection.packages || VoiceSection.craftApps => null,
  };
  if (tab != null) {
    if (shelvedTabName(tab) != null) return false;
    return NavigationService().navigateFromAnywhere(tab);
  }
  final nav = navigatorKey.currentState;
  if (nav == null) return false;
  unawaited(
    nav.pushNamed(
      section == VoiceSection.packages
          ? AppRoutes.packages
          : AppRoutes.craftApps,
    ),
  );
  return true;
}

class _VoicePill extends StatelessWidget {
  const _VoicePill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('voice.pill'),
    color: HudTheme.panel,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(Radius.circular(9)),
      side: BorderSide(color: HudTheme.violetSoft.withValues(alpha: 0.7)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.mic, size: 16, color: Colors.white),
          const SizedBox(width: 8),
          Text(label, style: const TextStyle(color: Colors.white)),
          const SizedBox(width: 8),
          Text(
            context.l10n.vkPillHint.withKeys,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 11,
            ),
          ),
        ],
      ),
    ),
  );
}
