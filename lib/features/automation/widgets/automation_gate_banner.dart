import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/models/autonomy_level.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/automation_controller.dart';
import '../controllers/automation_view_providers.dart'
    show automationListFocusRequestProvider;
import 'automation_feedback.dart';
import 'automation_ink.dart';

/// Cosa ferma tutte le automazioni pianificate, detto sopra la lista e
/// sbloccabile da lì in un gesto.
///
/// Prima le schede dicevano «Scheduled» anche con l'autonomia su «Solo su
/// richiesta», che le ferma tutte, e con le pianificazioni spente, che non
/// hanno più un interruttore da nessuna parte: sembravano pronte, e non
/// partiva niente.
///
/// Compare solo quando serve. I due blocchi sono indipendenti e possono
/// valere insieme: una riga per ognuno. L'area spenta (`kAutomationsEnabled`)
/// qui non si dice: con l'area spenta questa pagina non si apre.
///
/// Il gesto che toglie la sua riga, se aveva il fuoco della tastiera, lo
/// passa avanti: a quello che resta del banner, o alla lista sotto
/// ([automationListFocusRequestProvider]). Prima il fuoco ricadeva su
/// «Nuova automazione», sopra il banner, e la tastiera tornava indietro.
class AutomationGateBanner extends ConsumerStatefulWidget {
  /// Lo spazio intorno, solo quando il banner c'è: assente, non lascia un
  /// buco nella pagina.
  final EdgeInsetsGeometry padding;

  const AutomationGateBanner({super.key, this.padding = EdgeInsets.zero});

  /// Il filo del bordo: l'unico ambra del banner oltre ai glifi.
  static final Color edge = HudTheme.amber.withValues(alpha: 0.45);

  @override
  ConsumerState<AutomationGateBanner> createState() =>
      _AutomationGateBannerState();
}

class _AutomationGateBannerState extends ConsumerState<AutomationGateBanner> {
  /// Il fuoco dei gesti del banner: suo, perché sappia se un gesto lo aveva
  /// e a chi passarlo quando la sua riga se ne va.
  final _switchNode = FocusNode(debugLabel: 'auto.banner.switch.on');
  final _levelNodes = {
    for (final level in AutonomyLevel.values)
      level: FocusNode(debugLabel: 'auto.banner.autonomy.${level.name}'),
  };

  @override
  void dispose() {
    _switchNode.dispose();
    for (final node in _levelNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  bool get _holdsFocus =>
      _switchNode.hasFocus || _levelNodes.values.any((node) => node.hasFocus);

  /// Scrive l'impostazione con [write], e se il fuoco era nel banner lo
  /// passa avanti dopo il disegno, quando la riga del gesto non c'è più. Il
  /// fuoco si legge prima di scrivere: dopo, la riga può essere già andata.
  void _change(VoidCallback write) {
    final hadFocus = _holdsFocus;
    final container = ProviderScope.containerOf(context, listen: false);
    write();
    if (!hadFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final gate = container.read(automationGateProvider);
      // Prima quello che resta del banner: «Riaccendile», o la scelta di
      // adesso dell'autonomia.
      bool shown(FocusNode node) => node.context?.mounted ?? false;
      if (mounted && !gate.switchOn && shown(_switchNode)) {
        _switchNode.requestFocus();
        return;
      }
      if (mounted && !gate.autonomyAllows) {
        final level = container.read(extendedSettingsProvider).autonomyLevel;
        final node = _levelNodes[level]!;
        if (shown(node)) {
          node.requestFocus();
          return;
        }
      }
      // Poi la lista sotto, o «Nuova automazione» se la lista non ha niente.
      container.read(automationListFocusRequestProvider.notifier).state++;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final gate = ref.watch(automationGateProvider);
    final autonomy = !gate.autonomyAllows;
    final switchedOff = !gate.switchOn;
    if (!autonomy && !switchedOff) return const SizedBox.shrink();

    return Semantics(
      container: true,
      child: Container(
        key: const ValueKey('auto.banner'),
        margin: widget.padding,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          // La superficie delle righe della lista, la stessa: il tono sta
          // sul filo del bordo e sui glifi, le parole restano bianche. Prima
          // era un velo ambra, che sulla notte diventava marrone, con la
          // scelta accesa in un blocco bordeaux: il banner gridava più del
          // primario della pagina. Poi un pannello al 55 %, appena diverso
          // da quello delle righe al 62 % che stavano subito sotto.
          color: AutomationInk.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AutomationGateBanner.edge),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (autonomy) _AutonomyLine(nodes: _levelNodes, change: _change),
            if (autonomy && switchedOff)
              Divider(height: 1, thickness: 1, color: AutomationInk.hairline),
            if (switchedOff) _SwitchLine(node: _switchNode, change: _change),
          ],
        ),
      ),
    );
  }
}

/// Scrive un'impostazione del banner: `_AutomationGateBannerState._change`.
typedef _Change = void Function(VoidCallback write);

/// L'autonomia «Solo su richiesta» ferma tutto quello che parte da solo: le
/// stesse tre scelte della plancia la cambiano da qui.
class _AutonomyLine extends ConsumerWidget {
  const _AutonomyLine({required this.nodes, required this.change});

  /// Il fuoco di ogni scelta, del banner.
  final Map<AutonomyLevel, FocusNode> nodes;
  final _Change change;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(
      extendedSettingsProvider.select((s) => s.autonomyLevel),
    );
    // Con le pianificazioni spente anche loro, «da sole» sarebbe falso:
    // l'autonomia giusta non basta, e la riga sotto dice cosa manca.
    final switchOn = ref.watch(
      automationGateProvider.select((gate) => gate.switchOn),
    );
    final t = context.l10n;
    final assisted = '«${AutonomyLevel.assisted.labelIn(t)}»';
    final restart = switchOn
        ? t.gateRestartOn(assisted)
        : t.gateRestartOff(assisted);
    return _BannerLine(
      key: const ValueKey('auto.banner.autonomy'),
      // Il glifo di «Ferma», quello delle righe che questa riga tiene ferme
      // e della riga delle pianificazioni spente. Prima era un triangolo,
      // che nella lista vuol dire «da sistemare».
      icon: kStoppedLook.icon,
      text: t.gateStopped(AutonomyLevel.onDemand.labelIn(t)),
      // Cosa apre «Proattivo» si legge prima di sceglierlo: un clic da qui,
      // per far ripartire le pianificazioni, apriva anche un microfono
      // sempre acceso, e lo diceva solo il tooltip.
      detail: t.gateMicDetail(restart, AutonomyLevel.proactive.labelIn(t)),
      action: Semantics(
        container: true,
        label: t.gateAutonomy,
        explicitChildNodes: true,
        child: Wrap(
          key: const ValueKey('auto.banner.autonomy.choice'),
          // A capo invece di debordare: con i caratteri grandi e la
          // finestra stretta tre scelte non stanno su una riga.
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final option in AutonomyLevel.values)
              _AutonomyChoice(
                key: ValueKey('auto.banner.autonomy.${option.name}'),
                level: option,
                selected: option == level,
                focusNode: nodes[option]!,
                onTap: () => _setAutonomy(context, ref, option),
              ),
          ],
        ),
      ),
    );
  }

  /// Lo stesso gesto del selettore della plancia, e un toast che dice cosa
  /// cambia, con «Annulla»: la riga sparisce, e senza una parola sembrerebbe
  /// un errore. «Proattivo» apre anche il microfono, e il toast lo dice:
  /// prima era scritto solo nel tooltip.
  void _setAutonomy(BuildContext context, WidgetRef ref, AutonomyLevel level) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    // Il contenitore e non `ref`: «Annulla» arriva quando questa riga se n'è
    // già andata, tolta dalla scelta stessa.
    final container = ProviderScope.containerOf(context, listen: false);
    final current = ref.read(extendedSettingsProvider);
    final previous = current.autonomyLevel;
    if (previous == level) return;
    final settings = ref.read(extendedSettingsProvider.notifier);
    change(() => settings.setSettings(current.copyWith(autonomyLevel: level)));
    if (messenger == null || !level.allowsScheduledWork) return;
    final mic = level.allowsAmbientListening;
    final t = context.l10n;
    final name = level.labelIn(t);
    showAutomationToast(
      messenger,
      current.automationEnabled
          ? (mic ? t.gateToastOnMic(name) : t.gateToastOn(name))
          : (mic ? t.gateToastOffMic(name) : t.gateToastOff(name)),
      actionLabel: t.commonCancel,
      onAction: () {
        final now = container.read(extendedSettingsProvider);
        container
            .read(extendedSettingsProvider.notifier)
            .setSettings(now.copyWith(autonomyLevel: previous));
      },
    );
  }
}

/// `automationEnabled` spento: nessun interruttore lo riaccende più, se non
/// questo.
class _SwitchLine extends ConsumerWidget {
  const _SwitchLine({required this.node, required this.change});

  /// Il fuoco di «Riaccendile», del banner.
  final FocusNode node;
  final _Change change;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _BannerLine(
      key: const ValueKey('auto.banner.switch'),
      icon: AppIcons.power,
      text: context.l10n.gateSwitchOff,
      // Cosa resta: a mano parte lo stesso, perché l'esecuzione da «Esegui
      // ora» non guarda le pianificazioni. Prima la riga taceva, e sembrava
      // che si fermasse tutto; poi diceva «con un «Quando»», ma anche «Solo
      // a mano» è una scelta di «Quando».
      detail: context.l10n.gateSwitchDetail,
      // Il secondario dell'area, alto 40 come le scelte dell'autonomia qui
      // sopra. Prima aveva un filo suo, più chiaro (25 %), e il bianco
      // pieno: un terzo stile di secondario sulla stessa pagina.
      action: OutlinedButton.icon(
        key: const ValueKey('auto.banner.switch.on'),
        focusNode: node,
        onPressed: () => _switchOn(context, ref),
        icon: const Icon(AppIcons.power),
        label: Text(context.l10n.gateSwitchOn),
        style: AutomationInk.secondary(context),
      ),
    );
  }

  /// Con «Annulla»: è l'unico posto dove si accendono, quindi anche l'unico
  /// dove si torna indietro.
  void _switchOn(BuildContext context, WidgetRef ref) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final current = ref.read(extendedSettingsProvider);
    final settings = ref.read(extendedSettingsProvider.notifier);
    change(
      () => settings.setSettings(current.copyWith(automationEnabled: true)),
    );
    if (messenger == null) return;
    final t = context.l10n;
    showAutomationToast(
      messenger,
      // Ripartono le pianificate: quelle in pausa e quelle a mano no.
      current.autonomyLevel.allowsScheduledWork
          ? t.gateSwitchedOn
          : t.gateSwitchedOnStill(AutonomyLevel.onDemand.labelIn(t)),
      actionLabel: t.commonCancel,
      onAction: () {
        final now = container.read(extendedSettingsProvider);
        container
            .read(extendedSettingsProvider.notifier)
            .setSettings(now.copyWith(automationEnabled: false));
      },
    );
  }
}

/// Una riga del banner: il glifo ambra, la frase bianca e il gesto che la
/// toglie. Larga, il gesto sta a destra della frase; stretta, va sotto.
class _BannerLine extends StatelessWidget {
  const _BannerLine({
    super.key,
    required this.icon,
    required this.text,
    required this.action,
    this.detail,
  });

  final IconData icon;
  final String text;
  final String? detail;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: TextStyle(
            color: AutomationInk.title,
            fontSize: 14,
            height: 1.4,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (detail != null) ...[
          const SizedBox(height: 2),
          Text(
            detail!,
            style: TextStyle(
              color: AutomationInk.muted,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          // Il glifo cresce col testo, come le parole accanto.
          final scaler = MediaQuery.textScalerOf(context);
          final size = scaler.scale(18);
          final glyph = Icon(icon, size: size, color: HudTheme.amber);
          if (wide) {
            return Row(
              children: [
                glyph,
                const SizedBox(width: 12),
                Expanded(child: words),
                const SizedBox(width: 16),
                // Al più tre quinti del rigo: col testo grande le tre
                // scelte dell'autonomia vanno a capo fra loro, invece di
                // spingere la frase fuori dal riquadro (a 2× e 1100 px la
                // riga strabordava).
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.6,
                  ),
                  child: action,
                ),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // A metà della prima riga della frase (14 px, interlinea
              // 1,4), non del blocco.
              Padding(
                padding: EdgeInsets.only(
                  top: math.max(0, (scaler.scale(14) * 1.4 - size) / 2),
                ),
                child: glyph,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [words, const SizedBox(height: 12), action],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Una delle tre autonomie, come sulla plancia: la scelta di adesso è
/// segnata, non riempita (bordo corallo e velo bianco, come la scheda delle
/// Impostazioni), con le parole bianche.
///
/// Una per una, e non un `SegmentedButton`: lì il bordo si decide per tutto
/// il gruppo, e l'anello del fuoco circondava tutte e tre le scelte invece
/// di quella su cui sei. Qui ognuna ha il suo: anello di 2 px viola tenue e
/// velo bianco al 20 %, solo col fuoco da tastiera. Il tooltip dice la
/// conseguenza prima di sceglierla, e a voce la dice il nome; «Proattivo»,
/// che apre anche il microfono, lo dice anche senza puntatore: l'orecchio
/// davanti alla parola, e a voce nel nome.
class _AutonomyChoice extends StatefulWidget {
  const _AutonomyChoice({
    super.key,
    required this.level,
    required this.selected,
    required this.focusNode,
    required this.onTap,
  });

  final AutonomyLevel level;
  final bool selected;

  /// Il suo fuoco, del banner: lo passa avanti quando la scelta toglie la
  /// riga.
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  State<_AutonomyChoice> createState() => _AutonomyChoiceState();
}

class _AutonomyChoiceState extends State<_AutonomyChoice> {
  bool _focused = false;
  bool _highlight = false;
  bool _hovered = false;

  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) {
        widget.onTap();
        return null;
      },
    ),
  };

  static final _radius = BorderRadius.circular(10);

  @override
  Widget build(BuildContext context) {
    final on = widget.selected;
    final focusShown = _focused && _highlight;
    final listens = widget.level == AutonomyLevel.proactive;
    final word = Text(
      widget.level.labelIn(context.l10n),
      style: TextStyle(
        color: Colors.white.withValues(alpha: on ? 0.92 : 0.70),
        fontSize: 13,
        fontWeight: on ? FontWeight.w600 : FontWeight.w500,
      ),
    );
    return Tooltip(
      message: widget.level.descriptionIn(context.l10n),
      // Lo dice già il nome qui sotto.
      excludeFromSemantics: true,
      // Un pulsante di scelta (radio) segnato quando è quella di adesso: le
      // scelte del gruppo si escludono. Prima era un pulsante, e il motore
      // di Linux dice prima quello: Orca sentiva «Assistito, pulsante», senza
      // dire quale fosse scelta. La conseguenza sta nel nome, dopo la
      // parola: nel suggerimento, dov'era, su Linux non arriva.
      child: Semantics(
        container: true,
        checked: on,
        inMutuallyExclusiveGroup: true,
        focusable: true,
        focused: _focused,
        label: listens
            ? context.l10n.gateChoiceSpokenMic(
                widget.level.labelIn(context.l10n),
                widget.level.descriptionIn(context.l10n),
              )
            : context.l10n.gateChoiceSpoken(
                widget.level.labelIn(context.l10n),
                widget.level.descriptionIn(context.l10n),
              ),
        onTap: widget.onTap,
        excludeSemantics: true,
        child: FocusableActionDetector(
          focusNode: widget.focusNode,
          actions: _actions,
          mouseCursor: SystemMouseCursors.click,
          onFocusChange: (v) => setState(() => _focused = v),
          onShowFocusHighlight: (v) => setState(() => _highlight = v),
          onShowHoverHighlight: (v) => setState(() => _hovered = v),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              // Il fondo, dove stanno il segno della scelta e quello del
              // fuoco: i test li leggono da qui.
              key: const ValueKey('auto.banner.autonomy.surface'),
              constraints: const BoxConstraints(minHeight: 40),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: on ? Colors.white.withValues(alpha: 0.08) : null,
                borderRadius: _radius,
                border: Border.all(
                  color: on
                      ? HudTheme.accent.withValues(alpha: 0.55)
                      : Colors.white.withValues(alpha: 0.14),
                ),
              ),
              // Sopra il fondo e il testo, così il segno del fuoco non
              // sposta niente.
              foregroundDecoration: focusShown
                  ? BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.20),
                      borderRadius: _radius,
                      border: Border.all(color: HudTheme.violetSoft, width: 2),
                    )
                  : _hovered
                  ? BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: _radius,
                    )
                  : null,
              child: Center(
                widthFactor: 1,
                child: listens
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            AppIcons.ear,
                            size: 14,
                            // Cresce col testo, come la parola accanto.
                            applyTextScaling: true,
                            color: AutomationInk.body,
                          ),
                          const SizedBox(width: 6),
                          word,
                        ],
                      )
                    : word,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
