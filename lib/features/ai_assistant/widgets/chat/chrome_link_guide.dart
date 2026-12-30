import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/dedicated_chrome.dart';
import 'package:brainiac_plus/core/browser/everyday_chrome.dart';
import 'package:brainiac_plus/core/browser/everyday_link.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/providers/chrome_link_provider.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';
import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';

import '../../models/interaction.dart';
import 'card_action_bar.dart';

/// «Collega il tuo Chrome» (spec 2026-12-30 browser-own-chrome): la stessa
/// guida nella card della chat e nel dialogo aperto dal globo, dalla scelta e
/// dalle impostazioni. Tre passi, un pulsante che ne fa due, e lo stato dal
/// vivo: quando la persona accende l'interruttore in Chrome se ne accorge da
/// sola.
class ChromeLinkGuide extends ConsumerStatefulWidget {
  final EverydayChrome choice;

  const ChromeLinkGuide({super.key, required this.choice});

  @override
  ConsumerState<ChromeLinkGuide> createState() => _ChromeLinkGuideState();
}

class _ChromeLinkGuideState extends ConsumerState<ChromeLinkGuide> {
  var _copied = false;
  String? _problem;

  Future<void> _copyAndOpen() async {
    await Clipboard.setData(const ClipboardData(text: kRemoteDebuggingPage));
    if (!mounted) return;
    setState(() {
      _copied = true;
      _problem = null;
    });
    try {
      await ref.read(everydayLinkProvider).open(widget.choice);
    } on DedicatedChromeException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } on Object catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final state = ref
        .watch(chromeLinkStateProvider(widget.choice.flavor))
        .valueOrNull;
    if (state?.linked ?? false) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassNotice(
            key: const ValueKey('chrome.link.done'),
            margin: const EdgeInsets.only(bottom: 14),
            icon: AppIcons.check,
            color: GlassInk.done,
            text: l.linkDone,
          ),
          const _GoodToKnow(),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Step(
          number: 1,
          title: l.linkStep1,
          text: l.linkStep1Text,
          done: _copied,
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const _Mono(kRemoteDebuggingPage),
              GlassButton(
                key: const ValueKey('chrome.link.copy'),
                label: _copied ? l.linkCopied : l.linkCopyOpen,
                icon: _copied ? AppIcons.check : AppIcons.copy,
                primary: !_copied,
                onPressed: _copyAndOpen,
              ),
            ],
          ),
        ),
        if (_problem case final problem?)
          GlassNotice(
            margin: const EdgeInsets.only(left: 40, bottom: 12),
            color: GlassInk.danger,
            text: problem,
          ),
        _Step(number: 2, title: l.linkStep2),
        _Step(number: 3, title: l.linkStep3, child: const _SwitchPicture()),
        Padding(
          padding: const EdgeInsets.only(left: 40, top: 2, bottom: 14),
          child: Row(
            children: [
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: GlassInk.warn,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l.linkWaiting,
                  key: const ValueKey('chrome.link.waiting'),
                  style: const TextStyle(color: GlassInk.warn, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
        const _GoodToKnow(),
      ],
    );
  }
}

/// Un passo: il numero nel vetro (la spunta quando è fatto), il titolo e
/// quello che serve per farlo.
class _Step extends StatelessWidget {
  final int number;
  final String title;
  final String? text;
  final bool done;
  final Widget? child;

  const _Step({
    required this.number,
    required this.title,
    this.text,
    this.done = false,
    this.child,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KitGlass(
          radius: 9,
          depth: 4,
          tone: done ? KitTone.done : KitTone.going,
          lit: true,
          child: SizedBox.square(
            dimension: 28,
            child: Center(
              child: done
                  ? const Icon(AppIcons.check, size: 15, color: GlassInk.done)
                  : Text(
                      '$number',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
              if (text case final text?)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    text,
                    style: TextStyle(
                      color: GlassInk.soft,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ),
              if (child case final child?)
                Padding(padding: const EdgeInsets.only(top: 9), child: child),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Mono extends StatelessWidget {
  final String text;

  const _Mono(this.text);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.28),
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
    ),
    child: SelectableText(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontFamily: 'monospace',
        fontSize: 12.5,
      ),
    ),
  );
}

/// Com'è la riga da accendere nella pagina di Chrome, che la scrive solo in
/// inglese: si riconosce dalla forma.
class _SwitchPicture extends StatelessWidget {
  const _SwitchPicture();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.28),
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 17,
          height: 17,
          decoration: BoxDecoration(
            color: const Color(0xFF1A73E8),
            borderRadius: BorderRadius.circular(4),
          ),
          child: const Icon(AppIcons.check, size: 13, color: Colors.white),
        ),
        const SizedBox(width: 10),
        const Flexible(
          child: Text(
            kRemoteDebuggingSwitch,
            style: TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ],
    ),
  );
}

/// Due cose che la persona deve sapere prima, non scoprire dopo.
class _GoodToKnow extends StatelessWidget {
  const _GoodToKnow();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Column(
        children: [
          for (final (icon, text) in [
            (AppIcons.shieldCheck, l.linkAllowNote),
            (AppIcons.globe, l.linkScopeNote),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 16, color: GlassInk.going),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(
                        color: GlassInk.body,
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// La guida in un dialogo.
Future<void> showChromeLinkDialog(
  BuildContext context,
  EverydayChrome choice,
) => showRoomDialog<void>(
  context,
  builder: (context) => RoomDialog(
    key: const ValueKey('chrome.link'),
    title: context.l10n.linkTitle,
    subtitle: context.l10n.linkIntro,
    icon: AppIcons.plug,
    size: RoomDialogSize.wide,
    maxHeight: 640,
    body: [
      Theme(
        data: glassTheme(Theme.of(context)),
        child: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: ChromeLinkGuide(choice: choice),
        ),
      ),
    ],
    cancel: RoomAction(
      key: const ValueKey('chrome.link.close'),
      label: context.l10n.commonClose,
      onPressed: () => Navigator.of(context).pop(),
    ),
  ),
);

/// La guida nella card della chat, mentre la run aspetta
/// (`browser_connect.dart`): appena Chrome risponde la card si chiude da sé.
class ChromeLinkCardBody extends StatelessWidget {
  final InteractionRequest request;
  final ValueChanged<InteractionAnswer> onAnswer;

  const ChromeLinkCardBody({
    super.key,
    required this.request,
    required this.onAnswer,
  });

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final link = request.chromeLink!;
    return Theme(
      data: glassTheme(Theme.of(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const ChromeGlyph(size: 24),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.linkTitle,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      l.linkIntro,
                      style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ChromeLinkGuide(
            choice: EverydayChrome(
              flavor:
                  ChromeFlavor.values.asNameMap()[link.flavor] ??
                  ChromeFlavor.chrome,
              directory: link.directory,
            ),
          ),
          const SizedBox(height: 14),
          CardActionBar(
            start: BackOffButton(
              key: const ValueKey('chrome.link.decline'),
              label: l.hoNotNow,
              icon: Icons.close_rounded,
              onPressed: () => onAnswer(
                InteractionAnswer(
                  choices: {
                    request.questions.first.question: const [
                      kChromeLinkDecline,
                    ],
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Il logo di Chrome, com'è (marchio di Google: solo per dire quale
/// programma è).
class ChromeGlyph extends StatelessWidget {
  final double size;

  const ChromeGlyph({super.key, required this.size});

  @override
  Widget build(BuildContext context) => Image.asset(
    ServiceLogo.chrome.asset,
    width: size,
    height: size,
    filterQuality: FilterQuality.medium,
    semanticLabel: ServiceLogo.chrome.label,
    errorBuilder: (_, _, _) => SizedBox.square(dimension: size),
  );
}

/// Una riga che dice se l'agente può usare Chrome adesso, con «Collega»
/// quando manca. Verde, ambra: anche col segno e con le parole.
class ChromeLinkStrip extends ConsumerWidget {
  final EverydayChrome choice;

  const ChromeLinkStrip({super.key, required this.choice});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final state = ref.watch(chromeLinkStateProvider(choice.flavor)).valueOrNull;
    if (state == null) return const SizedBox(height: 42);
    final (icon, color, text) = switch (state) {
      ChromeLinkState.ready => (
        AppIcons.check,
        GlassInk.done,
        l.linkStateReady,
      ),
      ChromeLinkState.asleep => (
        AppIcons.check,
        GlassInk.done,
        l.linkStateAsleep,
      ),
      ChromeLinkState.off => (AppIcons.plug, GlassInk.warn, l.linkStateOff),
      ChromeLinkState.missing => (
        AppIcons.warning,
        GlassInk.warn,
        l.linkStateMissing,
      ),
    };
    return GlassNotice(
      key: ValueKey('chrome.link.state.${state.name}'),
      margin: const EdgeInsets.only(bottom: 6),
      icon: icon,
      color: color,
      text: text,
      action: state == ChromeLinkState.off
          ? Padding(
              padding: const EdgeInsets.only(left: 10),
              child: GlassButton(
                key: const ValueKey('chrome.link.start'),
                label: l.linkConnect,
                icon: AppIcons.plug,
                onPressed: () => showChromeLinkDialog(context, choice),
              ),
            )
          : null,
    );
  }
}
