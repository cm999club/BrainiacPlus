import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/platform/user_home.dart';
import '../../../core/services/git/safe_git.dart' show threadWorktreeRoot;
import '../../../core/services/github/gh_publisher.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/whatsapp/send_order.dart';
import '../../connections/instagram/instagram_chat.dart'
    show instagramChatProvider;
import '../../connections/instagram/instagram_providers.dart'
    show instagramLinkProvider;
import '../../connections/seo/seo_providers.dart' show seoMachineProvider;
import '../../connections/whatsapp/whatsapp_providers.dart'
    show whatsappDeskProvider, whatsappOutboxVersionProvider;
import '../models/ai_message.dart';
import '../models/background_task.dart';
import '../models/publish_ask.dart' show ConfirmPublish;
import '../models/task_origin.dart';
import '../models/work_kit.dart';
import '../services/agent_tool_executor.dart' show McpConfirmation;
import '../services/cancellation_signal.dart';
import '../services/chat_confirmations.dart';
import '../services/chat_history_store.dart';
import '../services/instagram_tool.dart' show InstagramToolHost;
import '../services/outgoing_scrub.dart';
import '../services/seo_tool.dart';
import '../services/task_interactions.dart';
import '../services/whatsapp_aftermath.dart';
import '../services/whatsapp_tool.dart';
import 'interaction_broker_provider.dart';

/// How long a background job holds the queue for a WhatsApp card before it
/// goes on and leaves the card waiting.
const kBackgroundWhatsappPatience = Duration(minutes: 2);

/// The connectors of one background job the person started, and the cards
/// they ask with (spec 2026-12-30-background-connector-approvals). Before, a
/// job off the chat had none of them: asked to write on WhatsApp it ended
/// «completato» with nothing sent and nobody asked.
///
/// Not here: the browser and the hands of the Core (they work on the screen
/// the person is using), packages and the app's own state.
class BackgroundConnectors {
  BackgroundConnectors._({
    this.whatsapp,
    this.instagram,
    this.seo,
    this.ghPublisher,
    this.confirmMcpCall,
    this.confirmPublish,
  });

  /// What a job a program started gets: nothing, as always.
  static final none = BackgroundConnectors._();

  final WhatsappToolHost? whatsapp;
  final InstagramToolHost? instagram;
  final SeoToolHost? seo;
  final GhPublisher? ghPublisher;
  final McpConfirmation? confirmMcpCall;
  final ConfirmPublish? confirmPublish;

  /// Someone can be asked: publications are then the card's to allow.
  bool get reachable => confirmPublish != null || whatsapp != null;

  factory BackgroundConnectors.of(
    Ref ref,
    BackgroundTask task, {
    required bool cloudEngine,
    required String engineUrl,
    required CancellationSignal signal,
    required List<WhatsappDelivery> ledger,
    List<String>? unanswered,
  }) {
    if (task.kit case final kit?) {
      return BackgroundConnectors._forKit(
        ref,
        task,
        kit,
        cloudEngine: cloudEngine,
        engineUrl: engineUrl,
        signal: signal,
        ledger: ledger,
        unanswered: unanswered,
      );
    }
    if (task.origin != TaskOrigin.person) return none;
    final cards = TaskInteractions(
      ref.read(interactionBrokerProvider),
      askedBy: taskTitle(task),
      onAsk: (r) => ref
          .read(notificationServiceProvider)
          .notifyAsked(r.title, job: taskTitle(task)),
    );
    signal.onCancel(cards.cancelAll);
    String session() => '';
    // A thread works in its own copy and never pushes: «Rivedi e unisci» is
    // the person's (spec 2026-12-02-project-threads).
    final home = userHomeDir() ?? '';
    final path = task.projectPath;
    final inThread = path != null && p.isWithin(threadWorktreeRoot(home), path);
    return BackgroundConnectors._(
      whatsapp: whatsappToolFor(
        desk: ref.read(whatsappDeskProvider),
        cloudEngine: cloudEngine,
        engineUrl: engineUrl,
        confirm: whatsappSendConfirmationVia(cards, sessionKey: session),
        isClean: (text) => scrubOutgoing(text, projectPath: path) == text,
        patience: kBackgroundWhatsappPatience,
        ledger: ledger,
        onLate: (delivery) {
          ref.read(whatsappOutboxVersionProvider.notifier).state++;
          ref.read(taskChatProvider)(task, whatsappLine(delivery));
        },
        // Asked for by name: what is missing is said, not left out.
        sayWhyNot: SendOrder.asksToSend(task.order?.words ?? ''),
      ),
      instagram: ref.read(instagramLinkProvider).connected
          ? ref.read(instagramChatProvider)(
              instagramPostConfirmationVia(cards, sessionKey: session),
            )
          : null,
      seo: seoToolFor(ref.read(seoMachineProvider)),
      ghPublisher: inThread ? null : GhPublisher.system(),
      confirmMcpCall: mcpConfirmationVia(
        cards,
        projectPath: () => path,
        sessionKey: session,
        fallbackDialog: (_, _, _) async => false,
      ),
      confirmPublish: inThread
          ? null
          : publishConfirmationVia(
              cards,
              sessionKey: session,
              fallbackDialog: (_, _) async => false,
            ),
    );
  }

  /// An automation with its own tools (spec 2026-12-30-automation-kit): the
  /// chosen WhatsApp chats and the cards of the servers set to ask. Nothing
  /// else, and no message ever goes out without a yes: an automation's text
  /// is not an order.
  factory BackgroundConnectors._forKit(
    Ref ref,
    BackgroundTask task,
    WorkKit kit, {
    required bool cloudEngine,
    required String engineUrl,
    required CancellationSignal signal,
    required List<WhatsappDelivery> ledger,
    required List<String>? unanswered,
  }) {
    final cards = TaskInteractions(
      ref.read(interactionBrokerProvider),
      askedBy: taskTitle(task),
      onAsk: (r) => ref
          .read(notificationServiceProvider)
          .notifyAsked(r.title, job: taskTitle(task)),
      onUnanswered: (r) => unanswered?.add(r.title),
    );
    signal.onCancel(cards.cancelAll);
    String session() => '';
    final path = task.projectPath;
    final whatsapp = kit.whatsapp;
    return BackgroundConnectors._(
      whatsapp: whatsapp == null
          ? null
          : whatsappToolFor(
              desk: ref.read(whatsappDeskProvider),
              cloudEngine: cloudEngine,
              engineUrl: engineUrl,
              confirm: whatsappSendConfirmationVia(cards, sessionKey: session),
              isClean: (text) => scrubOutgoing(text, projectPath: path) == text,
              patience: kBackgroundWhatsappPatience,
              ledger: ledger,
              onLate: (_) =>
                  ref.read(whatsappOutboxVersionProvider.notifier).state++,
              sayWhyNot: true,
              only: {for (final c in whatsapp.chats) c.id: c.name},
              mayWrite: whatsapp.write,
            ),
      confirmMcpCall: mcpConfirmationVia(
        cards,
        projectPath: () => path,
        sessionKey: session,
        fallbackDialog: (_, _, _) async => false,
        everyTime: true,
      ),
    );
  }
}

/// The job in the person's words, on one line, for the cards and notices:
/// an automation by its name.
String taskTitle(BackgroundTask task) {
  final owner = task.kit?.owner ?? '';
  final flat = (owner.isNotEmpty ? owner : task.order?.words ?? task.prompt)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return flat.length > 90 ? '${flat.substring(0, 89)}…' : flat;
}

/// Tells the conversation that handed a job over how it went: open or not,
/// the line is there when the person looks. Nothing for a job no chat
/// started.
final taskChatProvider =
    Provider<Future<void> Function(BackgroundTask task, String text)>(
      (ref) => (task, text) async {
        final session = task.chatSession;
        if (session == null || !isSafeChatSessionId(session)) return;
        final name = chatHistoryFileName(task.projectPath, sessionId: session);
        await JsonFileChatHistoryStore(() async {
          final dir = await getApplicationSupportDirectory();
          return File('${dir.path}/$name');
        }).appendIfThere([
          AiMessage(
            id: newMessageId(),
            role: 'assistant',
            content: text,
            timestamp: DateTime.now(),
            agentId: 'coordinator',
            intent: 'action',
          ),
        ]);
      },
    );

/// How a finished job reads in its conversation; null when there is nothing
/// to say (the person stopped it).
String? taskEndLine(BackgroundTask task) {
  String cut(String? s) {
    final t = s?.trim() ?? '';
    return t.length > 1500 ? '${t.substring(0, 1499)}…' : t;
  }

  return switch (task.status) {
    TaskStatus.completed =>
      '**Lavoro in background finito.**\n\n${cut(task.summary)}'.trim(),
    TaskStatus.failed =>
      '**Lavoro in background non riuscito.**\n\n${cut(task.error)}'.trim(),
    TaskStatus.needsInput =>
      '**Il lavoro in background si è fermato: serve te.**\n\n'
              '${cut(task.summary)}\n\nRispondi dal pannello degli agenti in '
              'background.'
          .trim(),
    _ => null,
  };
}
