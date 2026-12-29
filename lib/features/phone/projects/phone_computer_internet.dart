import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/network/internet_status.dart';
import '../../../core/widgets/internet_globe.dart';
import '../home/phone_status_models.dart';
import '../phone_session_client.dart';
import 'phone_session_providers.dart';

/// Internet **del computer**, visto dal telefono: è lì che l'agente lavora e
/// apre il browser. La rete del telefono la dice già [PhoneLinkBanner],
/// quando il computer non si raggiunge. Si legge aprendo la chat e a ogni
/// ritorno del collegamento; i cambi li spinge il computer
/// (`internet.changed`). Scollegato non si sa.
final phoneComputerInternetProvider =
    NotifierProvider.autoDispose<PhoneComputerInternet, InternetStatus>(
      PhoneComputerInternet.new,
    );

class PhoneComputerInternet extends AutoDisposeNotifier<InternetStatus> {
  @override
  InternetStatus build() {
    if (!ref.watch(phoneLinkProvider.select((s) => s.connected))) {
      return InternetStatus.unknown;
    }
    final client = ref.read(phoneSessionClientProvider);
    var alive = true;
    // Un cambio arrivato durante la lettura è più fresco della lettura.
    var pushed = false;
    final events = client.events.listen((e) {
      if (e.event != 'internet.changed') return;
      pushed = true;
      state = InternetStatus.parse(e.data['internet']);
    });
    ref.onDispose(() {
      alive = false;
      events.cancel();
    });
    () async {
      try {
        final status = PhoneStatus.fromJson(await client.call('status.get'));
        if (alive && !pushed && status != null) state = status.internet;
      } on PhoneApiException {
        // Il pallino resta spento: lo riaccende il prossimo collegamento.
      }
    }();
    return InternetStatus.unknown;
  }
}

/// Il globo nella testata della chat del telefono. Non è un pulsante: un
/// tocco dice in parole quello che il pallino dice col colore.
class PhoneComputerInternetGlobe extends ConsumerStatefulWidget {
  const PhoneComputerInternetGlobe({super.key});

  @override
  ConsumerState<PhoneComputerInternetGlobe> createState() =>
      _PhoneComputerInternetGlobeState();
}

class _PhoneComputerInternetGlobeState
    extends ConsumerState<PhoneComputerInternetGlobe>
    with InternetDropState {
  String? _words(InternetStatus status) {
    final words = internetWords(status, context.l10n);
    return words == null ? null : context.l10n.internetOnComputer(words);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(phoneComputerInternetProvider, (before, now) {
      internetChanged(before ?? InternetStatus.unknown, now, _words(now));
    });
    final status = ref.watch(phoneComputerInternetProvider);
    final words = _words(status);
    if (words == null) return const SizedBox.shrink();
    return Tooltip(
      message: words,
      triggerMode: TooltipTriggerMode.tap,
      child: Semantics(
        key: const ValueKey('phone.chat.internet'),
        label: words,
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              InternetDropLabel(
                shown: internetDropShown,
                text: context.l10n.internetComputerOffline,
              ),
              InternetGlobe(status: status, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
