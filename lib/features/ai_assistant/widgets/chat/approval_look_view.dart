import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../../connections/instagram/instagram_preview.dart'
    show InstagramAskedPost;
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/interaction.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import 'card_action_bar.dart';
import 'publish_ask_view.dart';

/// Un'approvazione col suo aspetto ([InteractionLook]): in testa l'icona di
/// cosa si approva, la riga «di cosa» e il livello di rischio; sotto il
/// titolo, il contenuto esatto disegnato per il suo tipo (un comando come in
/// un terminale con le parti pericolose in rosso, gli argomenti di un server
/// MCP come righe «campo → valore», un messaggio come una bolla) e la
/// spiegazione; in fondo pulsanti grandi, col colore del rischio.
///
/// Le parole che valgono restano quelle della richiesta: il titolo è lo
/// stesso «Posso …?», e niente del contenuto si taglia.
class ApprovalLookView extends StatefulWidget {
  final InteractionRequest request;
  final ValueChanged<ApprovalScope> onAnswer;

  const ApprovalLookView({
    super.key,
    required this.request,
    required this.onAnswer,
  });

  /// Il colore di un rischio.
  /// Il segno del tipo di approvazione: il logo MCP o l'icona.
  static Widget subjectIcon(
    InteractionSubject subject,
    Color tone, {
    double size = 18,
  }) => switch (subject) {
    InteractionSubject.mcp => ServiceMark(
      logos: const [ServiceLogo.mcp],
      size: size + 2,
    ),
    InteractionSubject.command => Icon(
      AppIcons.terminal,
      size: size,
      color: tone,
    ),
    InteractionSubject.package => Icon(
      AppIcons.aptPackage,
      size: size,
      color: tone,
    ),
    InteractionSubject.browserClick => Icon(
      AppIcons.mousePointer,
      size: size,
      color: tone,
    ),
    InteractionSubject.browserType => Icon(
      AppIcons.keyboard,
      size: size,
      color: tone,
    ),
    InteractionSubject.browserTabs => Icon(
      AppIcons.globe,
      size: size,
      color: tone,
    ),
    InteractionSubject.whatsapp => Icon(AppIcons.chat, size: size, color: tone),
    InteractionSubject.instagram => ServiceMark(
      logos: const [ServiceLogo.instagram],
      size: size + 2,
    ),
    InteractionSubject.publish => ServiceMark(
      logos: const [ServiceLogo.git],
      size: size + 2,
    ),
  };

  static Color riskColor(InteractionRisk risk) => switch (risk) {
    InteractionRisk.normal => HudTheme.ok,
    InteractionRisk.caution => HudTheme.amber,
    InteractionRisk.danger => HudTheme.danger,
  };

  @override
  State<ApprovalLookView> createState() => _ApprovalLookViewState();
}

class _ApprovalLookViewState extends State<ApprovalLookView> {
  // Gli argomenti MCP come righe; il JSON intero a un clic.
  var _rawJson = false;

  InteractionRequest get _r => widget.request;
  InteractionLook get _look => _r.look!;
  Color get _tone => ApprovalLookView.riskColor(_look.risk);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _header(context),
        const SizedBox(height: 10),
        Text(
          'Posso ${_r.title}?',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
        if (_content() case final content?) ...[
          const SizedBox(height: 10),
          content,
        ],
        // Of a publish the facts are already drawn, one by one.
        if (_look.note case final note?
            when _look.publish == null && note.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            note.trim(),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text(
          context.l10n.interactionNothingHappens,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.55),
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 14),
        _buttons(context),
      ],
    );
  }

  Widget _header(BuildContext context) => Row(
    children: [
      Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _tone.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: _tone.withValues(alpha: 0.5)),
        ),
        child: _subjectIcon(),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _look.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
            if (_r.askedBy case final job?)
              Text(
                context.l10n.coreAskedBy(job),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 12,
                ),
              ),
          ],
        ),
      ),
      if (_look.risk != InteractionRisk.normal) _riskPill(context),
    ],
  );

  Widget _subjectIcon() => switch (_look.publish) {
    final ask? => ServiceMark(logos: [publishLogo(ask)], size: 20),
    null => ApprovalLookView.subjectIcon(_look.subject, _tone),
  };

  Widget _riskPill(BuildContext context) {
    final danger = _look.risk == InteractionRisk.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: _tone.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: _tone.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            danger ? AppIcons.shieldAlert : AppIcons.warning,
            size: 12,
            color: _tone,
          ),
          const SizedBox(width: 4),
          Text(
            danger
                ? context.l10n.interactionRiskDanger
                : context.l10n.interactionRiskCaution,
            style: TextStyle(
              color: _tone,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  /// Il contenuto esatto, per tipo; null se non c'è.
  Widget? _content() {
    if (_look.instagram case (:final post, :final before)?) {
      return InstagramAskedPost(post: post, before: before, still: 150);
    }
    if (_look.publish case final ask?) return PublishAskView(ask);
    final code = _look.code;
    if (code == null || code.isEmpty) return null;
    return switch (_look.subject) {
      InteractionSubject.command ||
      InteractionSubject.publish => _terminal(code),
      InteractionSubject.mcp => _arguments(code),
      InteractionSubject.whatsapp => _bubble(code),
      InteractionSubject.package => _chip(code),
      _ => _quoted(code),
    };
  }

  /// Un comando come in un terminale: le parole che cancellano, alzano i
  /// permessi o eseguono quello che scaricano, in rosso.
  Widget _terminal(String command) => _box(
    key: const ValueKey('approval.terminal'),
    child: SelectableText.rich(
      TextSpan(
        style: const TextStyle(
          fontFamily: 'monospace',
          fontSize: 13,
          color: Colors.white,
          height: 1.4,
        ),
        children: [
          TextSpan(
            text: r'$ ',
            style: TextStyle(color: HudTheme.ok.withValues(alpha: 0.9)),
          ),
          for (final part in commandParts(command))
            TextSpan(
              text: part.text,
              style: part.risky
                  ? const TextStyle(
                      color: HudTheme.danger,
                      fontWeight: FontWeight.w700,
                    )
                  : null,
            ),
        ],
      ),
    ),
  );

  /// Gli argomenti di un server MCP: un oggetto JSON come righe, il resto
  /// com'è. Il JSON intero a un clic: si vede sempre tutto quello che esce.
  Widget _arguments(String text) {
    final rows = argumentRows(text);
    if (rows == null) return _box(child: _mono(text));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _box(
          key: const ValueKey('approval.arguments'),
          child: _rawJson
              ? _mono(
                  const JsonEncoder.withIndent('  ').convert(jsonDecode(text)),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (key, value) in rows)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 120,
                              child: Text(
                                key,
                                style: TextStyle(
                                  color: HudTheme.violetSoft,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: _mono(value)),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        TextButton(
          key: const ValueKey('approval.json'),
          onPressed: () => setState(() => _rawJson = !_rawJson),
          child: Text(
            _rawJson
                ? context.l10n.interactionShowRows
                : context.l10n.interactionShowJson,
          ),
        ),
      ],
    );
  }

  /// Un messaggio come una bolla di chat: il testo che parte, uguale.
  Widget _bubble(String text) => Align(
    alignment: Alignment.centerRight,
    child: Container(
      key: const ValueKey('approval.bubble'),
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      decoration: BoxDecoration(
        color: const Color(0xFF1F5C4A),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(9),
          topRight: Radius.circular(9),
          bottomLeft: Radius.circular(9),
          bottomRight: Radius.circular(4),
        ),
        border: Border.all(color: HudTheme.ok.withValues(alpha: 0.35)),
      ),
      child: SelectableText(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.35),
      ),
    ),
  );

  Widget _chip(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.3),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: _tone.withValues(alpha: 0.4)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.aptPackage, size: 14, color: _tone),
        const SizedBox(width: 6),
        SelectableText(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontFamily: 'monospace',
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  /// Il testo che l'agente scriverà, com'è.
  Widget _quoted(String text) => _box(child: _mono(text));

  Widget _box({Key? key, required Widget child}) => Container(
    key: key,
    width: double.infinity,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(6),
      border: Border(left: BorderSide(color: _tone, width: 3)),
    ),
    child: child,
  );

  Widget _mono(String text) => SelectableText(
    text,
    style: const TextStyle(
      color: Colors.white70,
      fontFamily: 'monospace',
      fontSize: 12.5,
      height: 1.35,
    ),
  );

  Widget _buttons(BuildContext context) => approvalActionBar(
    context,
    risk: _look.risk,
    offerAlways: _r.offerAlways,
    onAnswer: widget.onAnswer,
    // What the click does, and that it does it now.
    once: switch (_look.subject) {
      InteractionSubject.instagram => context.l10n.igConfirmGo,
      InteractionSubject.publish when _look.publish?.first ?? true =>
        context.l10n.publishAskGo,
      InteractionSubject.publish => context.l10n.publishAskPush,
      _ => null,
    },
  );
}

/// La barra di un'approvazione: «Non consentire» a sinistra, «Consenti
/// sempre» (scudo e lucchetto) al centro dove la scelta si ricorda,
/// «Consenti una volta» a destra ([once] al suo posto, dove il clic ha un
/// nome più chiaro), rosso se il rischio è alto.
Widget approvalActionBar(
  BuildContext context, {
  required InteractionRisk risk,
  required bool offerAlways,
  required ValueChanged<ApprovalScope> onAnswer,
  String? once,
}) {
  final l10n = context.l10n;
  return CardActionBar(
    start: BackOffButton(
      key: const ValueKey('approval.never'),
      label: l10n.interactionDeny,
      icon: Icons.close_rounded,
      onPressed: () => onAnswer(ApprovalScope.never),
    ),
    center: offerAlways
        ? AlwaysAllowButton(
            key: const ValueKey('approval.project'),
            label: l10n.interactionAllowAlways,
            scope: l10n.interactionAllowAlwaysScope,
            onPressed: () => onAnswer(ApprovalScope.project),
          )
        : null,
    end: ForwardButton(
      key: const ValueKey('approval.once'),
      label: once ?? l10n.interactionAllowOnce,
      color: risk == InteractionRisk.danger ? HudTheme.danger : HudTheme.accent,
      arrow: Icons.check_rounded,
      onPressed: () => onAnswer(ApprovalScope.once),
    ),
  );
}

/// Un pezzo di un comando, con il segno se è una parola pericolosa.
typedef CommandPart = ({String text, bool risky});

/// Le parole che la card di un comando mette in rosso: cancellano, alzano i
/// permessi, scrivono sui dischi, eseguono quello che scaricano o
/// riscrivono la storia di git. Solo aspetto: chi decide resta la guardia.
const _riskyWords = {
  'rm',
  'rmdir',
  'sudo',
  'pkexec',
  'su',
  'dd',
  'mkfs',
  'shred',
  'chmod',
  'chown',
  'kill',
  'killall',
  'pkill',
  'reboot',
  'shutdown',
  'truncate',
  'wipefs',
  'fdisk',
  'parted',
  'sh',
  'bash',
  'eval',
  'xargs',
};

const _riskyFlags = {
  '-rf',
  '-fr',
  '-r',
  '-R',
  '--force',
  '-f',
  '--hard',
  '--no-preserve-root',
  '-9',
  '--delete',
  '-D',
};

const _riskyOperators = {'>', '>>', '|', '&&', ';', '||'};

/// [command] in pezzi, spazi compresi, ognuno col segno se è pericoloso.
/// Unendo i pezzi torna il comando, carattere per carattere.
List<CommandPart> commandParts(String command) {
  final parts = <CommandPart>[];
  for (final m in RegExp(r'\s+|[^\s]+').allMatches(command)) {
    final t = m.group(0)!;
    final word = t.trim();
    final base = word.contains('/') ? word.split('/').last : word;
    final risky =
        word.isNotEmpty &&
        (_riskyWords.contains(base) ||
            _riskyFlags.contains(word) ||
            _riskyOperators.contains(word) ||
            word.startsWith('/dev/'));
    parts.add((text: t, risky: risky));
  }
  return parts;
}

/// Gli argomenti come righe «campo → valore» se [text] è un oggetto JSON;
/// un valore che non è testo resta JSON. null: non è un oggetto.
List<(String, String)>? argumentRows(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (json is! Map || json.isEmpty) return null;
  return [
    for (final e in json.entries)
      ('${e.key}', e.value is String ? e.value as String : jsonEncode(e.value)),
  ];
}
