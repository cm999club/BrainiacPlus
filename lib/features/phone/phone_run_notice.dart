import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_session_client.dart';
import 'projects/phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il PC ha finito una risposta (`chat.done`): il telefono lo dice una volta,
/// in una riga che TalkBack annuncia. Solo lettura: nessuna approvazione
/// passa da qui, e il telefono non apre niente da solo.
final phoneRunDoneProvider = StreamProvider<PhoneEvent>(
  (ref) => ref
      .watch(phoneSessionClientProvider)
      .events
      .where((e) => e.event == 'chat.done'),
);

class PhoneRunNotice extends ConsumerWidget {
  final Widget child;

  const PhoneRunNotice({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(phoneRunDoneProvider, (_, next) {
      if (!next.hasValue) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          key: ValueKey('phone.run.done'),
          content: Text(context.l10n.prnDone),
        ),
      );
    });
    return child;
  }
}
