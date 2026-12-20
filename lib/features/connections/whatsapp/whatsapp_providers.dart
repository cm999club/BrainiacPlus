import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/whatsapp/io/openwa_container.dart';
import '../../../core/whatsapp/openwa_client.dart';
import '../../../core/whatsapp/whatsapp_desk.dart';
import '../../../core/whatsapp/whatsapp_link.dart';
import '../../../core/whatsapp/whatsapp_outbox.dart';
import '../../../core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

String _home() => userHomeDir() ?? '';

/// The one [WhatsappLink] of this machine: the personal OpenWA container,
/// the keys in `~/.brainiac/whatsapp`, a client per key. A seam: the tests
/// hand in a fake.
final whatsappLinkProvider = Provider<WhatsappLink>((ref) {
  final home = _home();
  return WhatsappLink(
    container: OpenWaContainerControl.onThisMachine(home: home),
    store: WhatsappStore(home),
    clientFor: (key) => OpenWaClient(apiKey: key),
  );
});

/// Where the personal WhatsApp is, read once for the Connessioni menu (the
/// card reads it again by itself). «collegato» only when OpenWA says the
/// session is ready, never because the keys exist.
final whatsappHubStepProvider = FutureProvider.autoDispose<WhatsappStep>(
  (ref) async => (await ref.read(whatsappLinkProvider).read()).step,
);

/// The linked WhatsApp, for the chat's `whatsapp` tool and the WhatsApp
/// page.
final whatsappDeskProvider = Provider<WhatsappDesk>((ref) {
  final home = _home();
  return WhatsappDesk(
    store: WhatsappStore(home),
    outbox: WhatsappOutbox(home),
    clientFor: (key) => OpenWaClient(apiKey: key),
  );
});

/// Bumped after every change of the outbox, so the page reads it again.
final whatsappOutboxVersionProvider = StateProvider<int>((ref) => 0);

/// How often due scheduled sends are looked for.
const kWhatsappSchedulerEvery = Duration(seconds: 30);

/// Sends the scheduled messages when their time comes, while the app runs
/// (kept alive by the dashboard). Every one was confirmed by the person
/// when they asked for it; nothing is sent without that. One pass at a
/// time; a pass with nothing due costs one file read.
final whatsappSchedulerProvider = Provider<void>((ref) {
  var running = false;
  Future<void> tick() async {
    if (running) return;
    running = true;
    try {
      final desk = ref.read(whatsappDeskProvider);
      final now = DateTime.now();
      if (desk.outbox.scheduled().any((s) => !s.at.isAfter(now))) {
        await desk.sendDue();
        ref.read(whatsappOutboxVersionProvider.notifier).state++;
      }
    } catch (_) {
      // A file that cannot be read: the next pass tries again. A failed
      // send is already in the log, with its reason, for the page.
    } finally {
      running = false;
    }
  }

  final timer = Timer.periodic(kWhatsappSchedulerEvery, (_) => tick());
  ref.onDispose(timer.cancel);
});

/// The key «Apri WhatsApp» signs in with: the sending key limited to the
/// personal session (read here, so the card never touches a key). Null
/// when there is none yet: the page then asks for one itself.
final whatsappWebKeyProvider = Provider<String? Function()>((ref) {
  return () => WhatsappStore(_home()).readKey(WhatsappStore.operatorKeyFile);
});
