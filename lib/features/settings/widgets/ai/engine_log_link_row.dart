import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/ds4_providers.dart';
import '../../screens/pages/engine_log_page.dart';
import '../settings_card.dart';
import '../settings_link_row.dart';
import '../settings_warning.dart';
import 'model_params/model_params_text.dart' show engineShortName;

/// La riga «Registro del motore»: porta alla pagina con il log del server di
/// DS4 o di Qwen ([EngineLogPage]).
///
/// Da sola: legge lei il motore scelto e se il suo script c'è
/// ([engineLogOf]), e senza un registro da mostrare non disegna niente —
/// nemmeno lo spazio. Sta solo in Sistema → DIAGNOSTICA, senza che la
/// scheda debba sapere quando c'è: nella scheda Motore il registro di ogni
/// motore si apre da «Log» nella sua card (`EngineCardActions`), col
/// conteggio degli errori di DS4 sul pulsante.
///
/// A destra dice com'è il motore adesso, «DS4 acceso» o «Qwen spento»: le
/// parole della pillola delle card del motore (`engineStatePill`), lette da
/// [backendLiveStatusProvider], che si ri-sonda da sé.
///
/// Con [showProblems] dice anche cosa non va in DS4, senza aprire la pagina:
/// il binario sostituito mentre il server gira, in ambra sotto la riga, e
/// quanti errori ha la coda del suo log, accanto allo stato («DS4 acceso · 2
/// errori nel log»). Prima del registro in una pagina sua, la card «Binario
/// ds4» stava sempre aperta sotto il motore proprio per questo: il
/// 2026-09-16 il binario era stato sovrascritto con il server acceso, e
/// l'«out of memory» che spiegava tutto stava in fondo al log, dove nessuno
/// guarda finché non sa di doverlo fare. Il binario si rilegge a ogni
/// apertura della riga (da /proc, niente processi); il log una volta per
/// apertura (`ds4ctl log`), come leggeva quella card.
class EngineLogLinkRow extends ConsumerStatefulWidget {
  /// Lo spazio attorno alla riga quando c'è: lo stacco dalla card di sopra.
  /// Quando la riga non c'è, non resta neanche quello.
  final EdgeInsetsGeometry padding;

  /// Se la riga dice anche il binario sostituito e gli errori nel log di
  /// DS4. Sistema lo chiede: chi cerca un guasto in Diagnostica li vede
  /// senza aprire la pagina, come faceva la card «Binario ds4».
  final bool showProblems;

  const EngineLogLinkRow({
    super.key,
    this.padding = EdgeInsets.zero,
    this.showProblems = false,
  });

  @override
  ConsumerState<EngineLogLinkRow> createState() => _EngineLogLinkRowState();
}

class _EngineLogLinkRowState extends ConsumerState<EngineLogLinkRow> {
  @override
  void initState() {
    super.initState();
    // Chi sia il binario non si tiene in memoria: una ricompilazione lo
    // cambia sotto i piedi, e il provider (non autoDispose) avrebbe
    // ridetto il binario della prima volta che la riga è comparsa. Dal
    // container senza ascoltarlo: in initState `ref` non si può usare.
    if (widget.showProblems) {
      ProviderScope.containerOf(
        context,
        listen: false,
      ).invalidate(ds4BinaryInfoProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = engineLogOf(ref);
    if (engine == null) return const SizedBox.shrink();
    final problems = widget.showProblems && engine == LocalAiBackend.ds4;
    final replaced = problems ? ref.watch(ds4BinaryInfoProvider).warning : null;
    final errors = problems
        ? ref.watch(ds4RecentErrorsProvider).valueOrNull?.length ?? 0
        : 0;
    return Padding(
      padding: widget.padding,
      // Una card sua, senza rientro: l'onda della riga arriva al bordo, e
      // gli angoli la tagliano.
      child: SettingsCard(
        padding: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsLinkRow(
              key: const ValueKey('engine.logLink'),
              icon: AppIcons.terminal,
              title: context.l10n.lpEngineLogTitle,
              subtitle: engine == LocalAiBackend.ds4
                  ? context.l10n.llDs4Sub
                  : context.l10n.llQwenSub,
              summary: engineLogSummary(
                engine,
                ref.watch(backendLiveStatusProvider),
                logErrors: errors,
                l10n: context.l10n,
              ),
              onTap: () => EngineLogPage.open(context, engine),
            ),
            // Sotto la riga, allineato al titolo: in ambra come nella card
            // «Binario ds4», che ripete la frase sopra il log.
            if (replaced != null)
              Padding(
                key: const ValueKey('engine.logLink.replaced'),
                padding: const EdgeInsets.fromLTRB(48, 0, 16, 14),
                child: SettingsWarning(replaced),
              ),
          ],
        ),
      ),
    );
  }
}

/// «DS4 acceso», «Qwen spento», «Controllo…»: il motore e le parole della
/// pillola delle sue card (`engineStatePill`). Una sonda fallita è
/// «spento»; il rinfresco ogni tre secondi
/// tiene il valore di prima, mentre una sonda nuova (cambiato il motore)
/// dice «Controllo…» finché non risponde: il valore di prima era di un
/// altro motore. Con [logErrors] aggiunge quanti errori ha la coda del log,
/// le righe che la pagina mostra sotto «Errori nel log».
@visibleForTesting
String engineLogSummary(
  LocalAiBackend engine,
  AsyncValue<BackendLiveStatus> live, {
  int logErrors = 0,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final name = engineShortName(engine, t);
  final state = live.when(
    data: (s) => s == BackendLiveStatus.online ? t.llOn(name) : t.llOff(name),
    loading: () => t.esCheckingPill,
    error: (_, _) => t.llOff(name),
  );
  return logErrors == 0 ? state : t.llErrors(state, logErrors);
}
