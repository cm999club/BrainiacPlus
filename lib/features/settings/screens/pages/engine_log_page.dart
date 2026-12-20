import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/local_server_control.dart';
import '../../../../core/services/ollama_service_control.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/ds4_providers.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/local_server_providers.dart';
import '../../providers/ollama_service_providers.dart';
import '../../widgets/ai/collapsible_section.dart';
import '../../widgets/ai/ds4_binary_card.dart';
import '../../widgets/ai/ds4_log_panel.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_spacing.dart';
import '../../widgets/settings_text.dart';
import 'settings_subpage.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il motore in uso, quando ha un registro da mostrare qui; null altrimenti.
/// È la riga «Registro del motore» di Sistema a chiederlo.
///
/// Solo DS4 e Qwen, e solo quando il loro script di controllo è
/// raggiungibile (Linux, script in ~/ai/scripts): la regola di sempre, con
/// cui la scheda Motore mostrava i due pannelli in linea (`_showLocalLog` e
/// `_showQwenLog`). Il registro di Ollama, il journal del suo servizio, si
/// apre dalla sua card ([engineHasLog]).
///
/// Da chiamare in `build`. Qwen si rilegge a ogni costruzione: uno script
/// comparso a scheda aperta conta subito. DS4 no: vale com'era alla prima
/// lettura di [ds4ControlAvailableProvider], fino al riavvio dell'app — come
/// allora, e come la card di DS4 nella scheda Motore (`EngineCardActions`),
/// che legge lo stesso provider (lì «Script di controllo non trovato…»
/// resta fino al riavvio).
LocalAiBackend? engineLogOf(WidgetRef ref) {
  final preset = LocalAiPresets.parse(
    ref.watch(extendedSettingsProvider.select((s) => s.aiBackendPreset)),
  );
  return switch (preset) {
    LocalAiBackend.ds4 ||
    LocalAiBackend.llamacpp when engineHasLog(ref, preset) => preset,
    _ => null,
  };
}

/// Se [engine] ha un registro da leggere su questa macchina: DS4 col suo
/// `ds4ctl`, Qwen col suo `qwenctl`, Ollama col servizio `ollama.service`
/// (il suo registro è il journal di sistema). Personalizzato mai: è un
/// indirizzo, il suo server scrive dove gira.
///
/// Da chiamare in `build`: legge l'unità di Ollama, che finché non ha
/// risposto vale «non c'è».
bool engineHasLog(WidgetRef ref, LocalAiBackend engine) => switch (engine) {
  LocalAiBackend.ds4 => ref.watch(ds4ControlAvailableProvider),
  LocalAiBackend.llamacpp =>
    ref.watch(localServerControlProvider).isAvailable(LocalServer.qwen),
  LocalAiBackend.ollama =>
    ref.watch(ollamaUnitProvider).valueOrNull == OllamaUnit.present,
  LocalAiBackend.custom => false,
};

/// «Registro del motore»: quello che scrive il server di [engine].
///
/// Con DS4 il binario sul disco (quale gira, se è stato sostituito, gli
/// ultimi errori) e il log del suo server; con Qwen il log di `qwenctl`; con
/// Ollama il journal di `ollama.service`. Stavano in linea nella scheda
/// Motore, sotto l'instradamento, sempre aperti: con il registro di 400
/// righe allungavano la scheda per tutti, e il registro lo legge chi cerca
/// un problema.
///
/// La pagina mostra il motore con cui è stata aperta, qualunque sia quello
/// in uso: la card di un motore apre il suo registro anche mentre la chat
/// parla con un altro.
class EngineLogPage extends ConsumerWidget {
  const EngineLogPage({super.key, required this.engine});

  /// Di quale motore è il registro.
  final LocalAiBackend engine;

  /// Il nome della pagina, quello della riga che la apre.
  static const title = 'Registro del motore';

  /// Spinge la pagina di [engine] sopra le impostazioni: Esc e «Indietro»
  /// tornano lì.
  static Future<void> open(BuildContext context, LocalAiBackend engine) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => EngineLogPage(engine: engine)),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final has = engineHasLog(ref, engine);
    return SettingsSubpage(
      title: context.l10n.lpEngineLogTitle,
      subtitle: switch (engine) {
        LocalAiBackend.ds4 => context.l10n.lpDs4Sub,
        LocalAiBackend.llamacpp => context.l10n.lpQwenSub,
        LocalAiBackend.ollama => context.l10n.lpOllamaSub,
        LocalAiBackend.custom => context.l10n.lpCustomSub,
      },
      children: switch (engine) {
        LocalAiBackend.ds4 when has => [
          // La testata condivisa, aperta come nella scheda: gli errori che
          // porta a schermo servono proprio a chi non sa ancora di doverli
          // cercare.
          CollapsibleSection(
            key: ValueKey('Binario ds4'),
            collapsible: false,
            icon: AppIcons.binary,
            title: context.l10n.lpDs4Binary,
            subtitle: context.l10n.lpDs4BinarySub,
            child: Ds4BinaryCard(),
          ),
          SizedBox(height: SettingsSpacing.cardGap),
          Ds4LogPanel(
            key: const ValueKey('engine.log.ds4'),
            title: context.l10n.lpDs4Title,
          ),
        ],
        // Lo stesso pannello di DS4, che legge `qwenctl log` e il file del
        // log di Qwen.
        LocalAiBackend.llamacpp when has => [
          Ds4LogPanel(
            key: const ValueKey('engine.log.qwen'),
            engine: LocalAiBackend.llamacpp,
            title: context.l10n.lpQwenTitle,
            logFilePath: ref
                .read(localServerControlProvider)
                .logPath(LocalServer.qwen),
            readLog: (ref) =>
                ref.read(localServerControlProvider).tailLog(LocalServer.qwen),
          ),
        ],
        LocalAiBackend.ollama => [_OllamaJournal(unitPresent: has)],
        _ => [_NoLog(_noLogReason(engine, context.l10n))],
      },
    );
  }
}

/// Perché [engine] non ha un registro qui.
String _noLogReason(LocalAiBackend engine, AppLocalizations t) =>
    switch (engine) {
      LocalAiBackend.ds4 => t.lpNoDs4,
      LocalAiBackend.llamacpp => t.lpNoQwen,
      LocalAiBackend.ollama => t.lpNoOllama,
      LocalAiBackend.custom => t.lpNoCustom,
    };

/// Il registro di Ollama: il journal di `ollama.service`, che l'utente legge
/// senza password se è nel gruppo `adm` o `systemd-journal`. Se il journal
/// rifiuta lo dice, col comando da lanciare in un terminale.
class _OllamaJournal extends ConsumerWidget {
  const _OllamaJournal({required this.unitPresent});

  /// Se `ollama.service` c'è: senza, nessun journal da leggere.
  final bool unitPresent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!unitPresent) {
      // Finché l'unità non ha risposto non si sa ancora: «non c'è» sarebbe
      // una frase che cambia un attimo dopo.
      return ref.watch(ollamaUnitProvider).hasValue
          ? _NoLog(_noLogReason(LocalAiBackend.ollama, context.l10n))
          : _Note(context.l10n.lpReadingOllama);
    }
    final journal = ref.watch(ollamaJournalProvider).valueOrNull;
    if (journal == null) return _Note(context.l10n.lpReadingOllama);
    final refusal = journal.refusal;
    if (refusal != null) return _Refused(refusal);
    final empty = context.l10n.lpOllamaEmpty;
    return Ds4LogPanel(
      key: const ValueKey('engine.log.ollama'),
      engine: LocalAiBackend.ollama,
      title: context.l10n.lpOllamaTitle,
      // Il journal non è un file: niente percorso da copiare.
      logFilePath: null,
      readLog: (ref) async {
        final again = await ref.read(ollamaServiceControlProvider).journal();
        return again.refusal ?? (again.text.isEmpty ? empty : again.text);
      },
    );
  }
}

/// Il journal che non si lascia leggere da questo utente: perché, e come
/// leggerlo da un terminale.
class _Refused extends StatelessWidget {
  const _Refused(this.refusal);

  final String refusal;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      key: const ValueKey('engine.log.ollama.refused'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(refusal, style: _readable(context, SettingsText.helper)),
          const SizedBox(height: 10),
          Text('Da un terminale:', style: SettingsText.fieldLabel),
          const SizedBox(height: 4),
          const SelectableText(
            OllamaServiceControl.journalCommand,
            style: TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

/// Una riga d'attesa, senza rotella: la pagina resta ferma finché risponde.
class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      child: Text(text, style: _readable(context, SettingsText.helper)),
    );
  }
}

/// Il bianco al 60 % delle righe d'aiuto si legge sulla card del tema
/// scuro; su quella del tema chiaro, vetro sul gradiente indaco-viola, sta
/// sotto 4,5:1: lì bianco pieno.
TextStyle _readable(BuildContext context, TextStyle style) => style.copyWith(
  color: Theme.of(context).brightness == Brightness.dark ? null : Colors.white,
);

/// Perché qui non c'è un registro: [reason], detto per il motore della
/// pagina.
class _NoLog extends StatelessWidget {
  const _NoLog(this.reason);

  final String reason;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      key: const ValueKey('engine.log.none'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              AppIcons.info,
              size: AppIcons.smallSize,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(reason, style: _readable(context, SettingsText.helper)),
          ),
        ],
      ),
    );
  }
}
