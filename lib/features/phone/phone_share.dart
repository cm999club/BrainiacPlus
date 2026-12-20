import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../core/window/page_title.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import 'phone_session_client.dart';
import 'projects/phone_session_providers.dart';
import '../dashboard/widgets/hud/hud_contrast.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il testo che un'altra app ha condiviso con BrainiacPlus (foglio di
/// condivisione). Si ritira una volta: il canale lo svuota.
final phoneShareTakerProvider = Provider<Future<String?> Function()>(
  (_) =>
      () => const MethodChannel(
        'brainiac/phone',
      ).invokeMethod<String>('takeShare'),
);

/// Quando arriva un testo condiviso (all'avvio e a ogni ritorno in primo
/// piano) apre la pagina per mandarlo alla chat libera del PC. Niente parte da
/// solo: il testo si manda solo col pulsante.
class PhoneShareListener extends ConsumerStatefulWidget {
  final Widget child;

  const PhoneShareListener({super.key, required this.child});

  @override
  ConsumerState<PhoneShareListener> createState() => _PhoneShareListenerState();
}

class _PhoneShareListenerState extends ConsumerState<PhoneShareListener>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _take());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _take();
  }

  Future<void> _take() async {
    final String? text;
    try {
      text = await ref.read(phoneShareTakerProvider)();
    } catch (_) {
      return;
    }
    if (!mounted || text == null || text.trim().isEmpty) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PhoneSharePage(text: text!)),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Il testo condiviso, da mandare alla chat libera del PC.
class PhoneSharePage extends ConsumerStatefulWidget {
  final String text;

  const PhoneSharePage({super.key, required this.text});

  @override
  ConsumerState<PhoneSharePage> createState() => _PhoneSharePageState();
}

class _PhoneSharePageState extends ConsumerState<PhoneSharePage> {
  var _sending = false;
  String? _error;

  Future<void> _send() async {
    if (_sending) return;
    final t = context.l10n;
    setState(() {
      _sending = true;
      _error = null;
    });
    final client = ref.read(phoneSessionClientProvider);
    try {
      // Prima il collegamento: la condivisione può aprire l'app da sola, e
      // senza sessione dati ogni chiamata direbbe «non raggiungibile».
      await ref.read(phoneLinkProvider.notifier).refresh();
      final link = ref.read(phoneLinkProvider);
      if (!link.connected) {
        throw PhoneApiException('offline', link.reason ?? t.pshNoAnswer);
      }
      final chats = await client.call('chats.list', {'project': null});
      final id = chats['activeId']?.toString() ?? '';
      if (id.isEmpty) {
        throw PhoneApiException('noChat', t.pshNoChat);
      }
      await client.call('chat.send', {
        'project': null,
        'sessionId': id,
        'text': widget.text,
      });
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(t.pshSent)));
      Navigator.of(context).pop();
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _error = e.reason);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: HudTheme.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: PageTitle.inAppBar(child: Text(context.l10n.pshTitle)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text(
              context.l10n.pshNote,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: hudMuted(context, 0.7),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: HudTheme.panel.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(16),
            ),
            child: SelectableText(
              widget.text,
              key: const ValueKey('phone.share.text'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                _error!,
                style: const TextStyle(color: HudTheme.amber, fontSize: 14),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            key: const ValueKey('phone.share.send'),
            onPressed: _sending ? null : _send,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: HudTheme.accent,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(AppIcons.send, size: 20),
            label: Text(
              _sending ? context.l10n.pshSending : context.l10n.pshSend,
            ),
          ),
        ),
      ),
    );
  }
}
