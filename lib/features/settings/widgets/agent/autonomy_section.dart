import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/config/feature_flags.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../automation/services/automation_gate.dart';
import '../../models/autonomy_level.dart';
import '../../providers/ambient_ear_toggle.dart';
import '../../providers/extended_settings_provider.dart';
import '../settings_radio.dart';

/// «Autonomia»: quanto fa da solo, scelto dalle impostazioni.
///
/// Fino a qui si cambiava solo dalla manopola della plancia
/// (`AutonomyDial`) e dal banner delle automazioni: chi la cercava fra le
/// impostazioni non la trovava. È la stessa scelta, non una copia: legge e
/// scrive `autonomyLevel` con la regola della manopola
/// (`copyWith(autonomyLevel: …)` sulle impostazioni di adesso), così
/// cambiata qui si vede là, e viceversa.
///
/// Sotto le tre scelte, quello che il codice fa davvero:
/// - con l'area delle automazioni accesa ([automationsEnabled]), da
///   «Assistito» in su le pianificate partono da sole, se anche le
///   pianificazioni (`automationEnabled`) sono accese: è la regola di
///   [AutomationGate]. Spente si riaccendono solo dal banner della pagina
///   Automazioni, e la frase lo dice;
/// - con l'orecchio aperto, cioè «Proattivo», dove torna l'autonomia
///   spegnendolo: [earToggleTarget], lo stesso calcolo dell'interruttore
///   della Voce. Il livello di prima, se l'orecchio l'ha alzato in questa
///   sessione ([levelBeforeEarProvider]); senza, «Assistito». La frase dice
///   dove torna, non «al livello di prima»: dopo un riavvio, o dopo un
///   cambio a mano con l'orecchio aperto, non sarebbe vero.
class AutonomySection extends ConsumerWidget {
  /// Se l'area delle automazioni è accesa: [kAutomationsEnabled]. Un campo
  /// e non la costante letta qui dentro, così un test prova anche l'area
  /// spenta.
  final bool automationsEnabled;

  const AutonomySection({
    super.key,
    this.automationsEnabled = kAutomationsEnabled,
  });

  /// Il colore delle righe quiete della sezione: le descrizioni dei livelli
  /// e le note sotto. Sulla notte del tema scuro il bianco al 60 % delle
  /// righe d'aiuto; sul vetro della card nel tema chiaro, con l'indaco e il
  /// viola sotto, quel 60 % resta sotto 4,5:1, e serve l'80 %.
  static Color quietInkOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Colors.white.withValues(alpha: 0.6)
      : Colors.white.withValues(alpha: 0.8);

  /// La regola della manopola della plancia, la stessa: il livello scelto,
  /// sopra le impostazioni di adesso.
  static void _choose(WidgetRef ref, AutonomyLevel level) {
    final current = ref.read(extendedSettingsProvider);
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(current.copyWith(autonomyLevel: level));
  }

  /// [tile], la scelta [option]; ai due capi del gruppo, la freccia che
  /// porterebbe fuori non fa niente.
  ///
  /// [RadioGroup] gira in tondo: dalla prima scelta la freccia in su (o a
  /// sinistra) sceglie l'ultima, e dall'ultima la freccia in giù (o a
  /// destra) la prima. Qui un tasto solo portava da «Solo su richiesta» a
  /// «Proattivo», che apre l'orecchio sempre acceso e fa partire le
  /// automazioni pianificate, senza chiedere niente. Le scorciatoie della
  /// scelta stanno sotto quelle del gruppo, quindi arrivano prima; il tasto
  /// lo consumano ([DoNothingIntent]), così non lo riceve nemmeno chi sta
  /// sopra, la finestra compresa.
  static Widget _stopAtTheEnds(AutonomyLevel option, Widget tile) {
    const levels = AutonomyLevel.values;
    final keys = [
      if (option == levels.first) ...[
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowLeft,
      ],
      if (option == levels.last) ...[
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowRight,
      ],
    ];
    if (keys.isEmpty) return tile;
    return Shortcuts(
      shortcuts: {
        for (final key in keys) SingleActivator(key): const DoNothingIntent(),
      },
      includeSemantics: false,
      child: tile,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(
      extendedSettingsProvider.select((s) => s.autonomyLevel),
    );
    final schedulesOn = ref.watch(
      extendedSettingsProvider.select((s) => s.automationEnabled),
    );
    final beforeEar = ref.watch(levelBeforeEarProvider);
    final quiet = quietInkOf(context);
    final radioInk = SettingsRadio.fillOf(context);

    final automations = automationsEnabled
        ? _automationsLine(schedulesOn: schedulesOn, t: context.l10n)
        : null;
    // L'orecchio è aperto quando il livello lo ammette: è derivato, non un
    // interruttore a parte (ExtendedAppSettings.ambientListeningEnabled).
    final ear = level.allowsAmbientListening
        ? _earLine(
            context.l10n,
            earToggleTarget(on: false, current: level, before: beforeEar),
          )
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Un gruppo di scelte che si escludono, che va come ogni gruppo di
        // scelte: il lettore di schermo sente «pulsante di scelta,
        // selezionato» su quella di adesso; Tab entra sulla scelta di adesso
        // ed esce dal gruppo; le frecce passano alla prossima e la scelgono;
        // Spazio e Invio scelgono quella col fuoco. Le frecce però non
        // girano in tondo: ai due capi si fermano (_stopAtTheEnds).
        RadioGroup<AutonomyLevel>(
          groupValue: level,
          onChanged: (value) {
            if (value != null) _choose(ref, value);
          },
          child: Column(
            children: [
              for (final option in AutonomyLevel.values)
                _stopAtTheEnds(
                  option,
                  RadioListTile<AutonomyLevel>(
                    key: ValueKey('autonomy.${option.name}'),
                    value: option,
                    contentPadding: EdgeInsets.zero,
                    fillColor: radioInk,
                    title: Text(option.label, style: SettingsRadio.title),
                    // Non il nome, ma cosa comporta: le stesse parole della
                    // manopola, che le scrive sotto la scelta di adesso.
                    subtitle: Text(
                      option.description,
                      style: TextStyle(
                        color: quiet,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (automations != null) ...[
          const SizedBox(height: 8),
          _Note(
            key: const ValueKey('autonomy.automations'),
            icon: AppIcons.automation,
            text: automations,
            ink: quiet,
          ),
        ],
        if (ear != null) ...[
          const SizedBox(height: 8),
          _Note(
            key: const ValueKey('autonomy.ear'),
            icon: AppIcons.ear,
            text: ear,
            ink: quiet,
          ),
        ],
      ],
    );
  }

  /// Le pianificate e l'autonomia, con la regola di [AutomationGate] letta
  /// per «Assistito»: area accesa, autonomia che le ammette e pianificazioni
  /// accese.
  String _automationsLine({
    required bool schedulesOn,
    required AppLocalizations t,
  }) {
    final gate = AutomationGate(
      featureEnabled: automationsEnabled,
      autonomyAllows: AutonomyLevel.assisted.allowsScheduledWork,
      switchOn: schedulesOn,
    );
    final from = t.auFrom(AutonomyLevel.assisted.labelIn(t));
    if (gate.allowsScheduledWork) return t.auFromOn(from);
    return t.auFromOff(from);
  }

  /// Dove torna l'autonomia spegnendo l'orecchio: [back], quello che
  /// farebbe adesso l'interruttore della Voce.
  static String _earLine(AppLocalizations t, AutonomyLevel back) =>
      t.auEar(back.labelIn(t));
}

/// Una nota sotto le scelte: l'icona della cosa di cui parla e la frase.
class _Note extends StatelessWidget {
  const _Note({
    super.key,
    required this.icon,
    required this.text,
    required this.ink,
  });

  final IconData icon;
  final String text;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 14, color: ink),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: ink, fontSize: 12.5, height: 1.4),
          ),
        ),
      ],
    );
  }
}
