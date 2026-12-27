import 'package:material_ui/material_ui.dart';

import '../app_update/app_update.dart';
import '../l10n/l10n.dart';
import '../services/close_reminder.dart';
import '../theme/app_icons.dart';
import '../widgets/cosmic/cosmic_backdrop.dart';
import '../widgets/main_news_card.dart';

/// Cosa sceglie la persona alla X: nascondere nella tray, uscire, o (con
/// una versione nuova installata dal dialogo) uscire e ripartire. Null (Esc,
/// un clic fuori, «Annulla»): la finestra resta com'è.
enum CloseChoice { hide, quit, update }

/// Il dialogo «Chiudere BrainiacPlus?» nel mondo «Neon cosmico»: vetro
/// scuro sopra lo spazio; in cima, se c'è una versione nuova, la card
/// «Aggiorna e riavvia»; poi una riga per ogni cosa che un'uscita ferma
/// (l'ascolto, i telefoni, i programmi collegati, il lavoro in corso) e tre
/// pulsanti che non si confondono: «Minimizza nella tray» pieno di neon (la
/// scelta che non perde niente, col focus), l'uscita con il bordo corallo e
/// il segno di spegnimento, «Annulla» di solo testo. In una riga se ci
/// stanno (Annulla a sinistra, le due scelte a destra); se no uno sotto
/// l'altro, tutti larghi uguali.
///
/// Disegna soltanto: cosa mostrare lo decide [LinuxWindowLifecycleService].
/// Un telefono o un programma collegato non è lavoro in corso: l'uscita
/// cambia nome («Esci e interrompi») e si riempie di corallo solo con
/// [work]. Mentre l'aggiornamento scarica o installa, gli altri pulsanti
/// si spengono e il dialogo non si chiude (si ferma solo lo scaricamento).
class CloseAppDialog extends StatelessWidget {
  const CloseAppDialog({
    super.key,
    this.phonesTitle,
    this.phoneCount = 0,
    this.clientsTitle,
    this.clientCount = 0,
    this.work = const [],
    this.update,
    this.currentVersion = '',
    this.onUpdate,
    this.onStopUpdate,
    this.onOpenRelease,
    this.channel = UpdateChannel.stable,
    this.onChooseBeta,
    this.onOpenMain,
  });

  /// Chi è collegato fra i telefoni ([linkedPhonesTitle]); null: nessuno.
  final String? phonesTitle;
  final int phoneCount;

  /// Chi è collegato al gateway ([connectedClientsTitle]); null: nessuno.
  final String? clientsTitle;
  final int clientCount;

  /// Il lavoro che un'uscita interrompe.
  final List<RunningWorkItem> work;

  /// L'aggiornamento conosciuto; null o non [AppUpdateState.offered]:
  /// nessuna card.
  final AppUpdateState? update;

  /// La versione che gira, per «Hai la 2.1.0».
  final String currentVersion;

  /// «Aggiorna e riavvia» e «Riprova».
  final VoidCallback? onUpdate;

  /// «Ferma» mentre scarica.
  final VoidCallback? onStopUpdate;

  /// «Novità» o, per una copia che non si aggiorna da sola, la pagina da
  /// cui scaricarla.
  final VoidCallback? onOpenRelease;

  /// Il canale scelto: dice come si arriva alle novità del main.
  final UpdateChannel channel;

  /// «Passa alla Beta», nella card delle novità del main.
  final VoidCallback? onChooseBeta;

  /// «Vedi su GitHub», nella stessa card.
  final VoidCallback? onOpenMain;

  /// Più righe di lavoro di queste e il dialogo è più alto della finestra.
  static const shownWork = 5;

  /// Il pulsante che esce: i test lo trovano qui.
  static const quitKey = ValueKey('close-app-quit');

  /// Il pulsante che nasconde nella tray.
  static const hideKey = ValueKey('close-app-hide');

  /// Il pulsante che rinuncia.
  static const cancelKey = ValueKey('close-app-cancel');

  /// «Aggiorna e riavvia» (e «Riprova» dopo un errore).
  static const updateKey = ValueKey('close-app-update');

  /// La card dell'aggiornamento.
  static const updateCardKey = ValueKey('close-app-update-card');

  /// La riga che dice com'è andato il controllo, senza niente da offrire.
  static const checkKey = ValueKey('close-app-update-check');

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final busy = work.isNotEmpty;
    final offer = update != null && update!.offered ? update : null;
    final updating =
        offer != null &&
        (offer.phase.busy || offer.phase == UpdatePhase.installed);
    return PopScope(
      // Mentre installa niente chiude il dialogo: Esc, un clic fuori.
      canPop: !updating,
      child: Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          // Vetro scuro: sotto passa la pagina, che può essere chiara.
          child: NeonGlass(
            radius: 24,
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            tint: Neon.deep.withValues(alpha: 0.94),
            glow: Neon.violet,
            border: Neon.violet.withValues(alpha: 0.45),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(
                  title: t.clTitle,
                  subtitle: busy ? t.clSubtitleBusy : t.clSubtitle,
                ),
                const SizedBox(height: 18),
                // Tante righe sono più alte di una finestra piccola: le
                // righe scorrono, i pulsanti restano.
                Flexible(
                  child: SingleChildScrollView(
                    // Sul desktop una vista che scorre è la primaria della
                    // route solo se lo si chiede: senza, PagGiù, PagSu e
                    // Ctrl+frecce non trovano niente da scorrere (il focus è
                    // su un pulsante, fuori dal testo).
                    primary: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (offer != null) ...[
                          _UpdateCard(
                            state: offer,
                            currentVersion: currentVersion,
                            onUpdate: onUpdate,
                            onStop: onStopUpdate,
                            onOpenRelease: onOpenRelease,
                          ),
                          const SizedBox(height: 16),
                        ] else if (update != null &&
                            update!.lastCheck != UpdateCheck.never) ...[
                          _CheckLine(
                            state: update!,
                            currentVersion: currentVersion,
                          ),
                          const SizedBox(height: 14),
                        ],
                        if (!updating &&
                            update?.main != null &&
                            !update!.main!.isEmpty) ...[
                          MainNewsCard(
                            news: update!.main!,
                            version: offer?.release?.version ?? currentVersion,
                            channel: channel,
                            onChooseBeta: onChooseBeta,
                            onOpen: onOpenMain,
                          ),
                          const SizedBox(height: 16),
                        ],
                        NeonEyebrow(
                          offer != null && offer.kind.selfUpdating
                              ? t.clIfQuitOrUpdate
                              : t.clIfQuit,
                        ),
                        const SizedBox(height: 8),
                        _Consequence(
                          icon: AppIcons.ear,
                          color: Neon.periwinkle,
                          title: t.clListenTitle,
                          caption: t.clListenCut,
                        ),
                        if (phonesTitle != null)
                          _Consequence(
                            icon: AppIcons.smartphone,
                            color: Neon.peach,
                            title: phonesTitle!,
                            caption: t.clPhoneCut(phoneCount),
                          ),
                        if (clientsTitle != null)
                          _Consequence(
                            icon: AppIcons.plug,
                            color: Neon.lilac,
                            title: clientsTitle!,
                            caption: t.clClientCut(clientCount),
                          ),
                        for (final w in work.take(shownWork))
                          _Consequence(
                            icon: AppIcons.activity,
                            color: Neon.coral,
                            title: w.label,
                            caption: t.clWorkCut(w.state),
                          ),
                        if (work.length > shownWork)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 6),
                            child: Text(
                              t.clMore(work.length - shownWork),
                              style: _note,
                            ),
                          ),
                        if (busy)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, top: 4),
                            child: Text(t.clReminder, style: _note),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _ChoiceBar(
                  cancel: TextButton(
                    key: cancelKey,
                    style: _cancelStyle,
                    onPressed: updating
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: Text(t.commonCancel),
                  ),
                  quit: _QuitButton(
                    label: busy ? t.clQuitStop : t.clQuitReally,
                    strong: busy,
                    onPressed: updating
                        ? null
                        : () => Navigator.of(context).pop(CloseChoice.quit),
                  ),
                  hide: _HideButton(
                    label: t.clHide,
                    onPressed: updating
                        ? null
                        : () => Navigator.of(context).pop(CloseChoice.hide),
                  ),
                  labels: [
                    t.commonCancel,
                    busy ? t.clQuitStop : t.clQuitReally,
                    t.clHide,
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// I tre pulsanti: in una riga se ci stanno (Annulla a sinistra, l'uscita e
/// la tray a destra), altrimenti uno sotto l'altro, larghi uguali, con la
/// tray in cima. La riga si misura sulle parole vere ([labels]: annulla,
/// uscita, tray), così una lingua più lunga va a capo invece di traboccare.
class _ChoiceBar extends StatelessWidget {
  const _ChoiceBar({
    required this.cancel,
    required this.quit,
    required this.hide,
    required this.labels,
  });

  final Widget cancel;
  final Widget quit;
  final Widget hide;
  final List<String> labels;

  /// Bordi, icona e spazio di un pulsante, oltre alle parole.
  static const _chrome = [24.0, 14 * 2 + 16 + 8 + 4, 16 * 2 + 16 + 8 + 4];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final style =
          (Theme.of(context).textTheme.labelLarge ??
                  const TextStyle(fontSize: 14))
              .copyWith(fontWeight: FontWeight.w600);
      final scaler = MediaQuery.textScalerOf(context);
      var need = 16.0 + 8 + 8; // spazio fra i pulsanti, e un margine
      for (var i = 0; i < labels.length; i++) {
        final tp = TextPainter(
          text: TextSpan(text: labels[i], style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        need += tp.width + _chrome[i];
        tp.dispose();
      }
      if (need <= box.maxWidth) {
        return Row(
          children: [
            cancel,
            const Spacer(),
            quit,
            const SizedBox(width: 8),
            hide,
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          hide,
          const SizedBox(height: 8),
          quit,
          const SizedBox(height: 4),
          cancel,
        ],
      );
    },
  );
}

/// Com'è andato il controllo quando non c'è un pacchetto nuovo: chi apre il
/// dialogo per aggiornare sa che l'app ha guardato, e cosa ha trovato.
class _CheckLine extends StatelessWidget {
  const _CheckLine({required this.state, required this.currentVersion});

  final AppUpdateState state;
  final String currentVersion;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final checking = state.lastCheck == UpdateCheck.checking;
    final text = switch (state.lastCheck) {
      UpdateCheck.checking => t.clUpdLooking,
      UpdateCheck.unreachable => t.updUnreachable,
      _ when state.main?.isEmpty ?? false => t.updHasEverything(currentVersion),
      _ => t.updUpToDate(currentVersion),
    };
    return Semantics(
      liveRegion: true,
      child: Row(
        key: CloseAppDialog.checkKey,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 1, right: 8),
            child: ExcludeSemantics(
              child: Icon(
                checking
                    ? AppIcons.refresh
                    : state.lastCheck == UpdateCheck.unreachable
                    ? AppIcons.info
                    : AppIcons.check,
                size: 14,
                color: _mint,
              ),
            ),
          ),
          Expanded(child: Text(text, style: _note)),
        ],
      ),
    );
  }
}

/// Il verde menta dell'aggiornamento: non è né la tray (viola) né l'uscita
/// (corallo).
const _mint = Color(0xFF34E0B5);

/// La card «Aggiorna e riavvia»: la versione nuova, cosa succede al clic e,
/// mentre lavora, a che punto è. Per una copia che non si aggiorna da sola
/// (costruita dal sorgente, macOS, Windows) dice la versione e porta alla
/// pagina da cui scaricarla.
class _UpdateCard extends StatelessWidget {
  const _UpdateCard({
    required this.state,
    required this.currentVersion,
    required this.onUpdate,
    required this.onStop,
    required this.onOpenRelease,
  });

  final AppUpdateState state;
  final String currentVersion;
  final VoidCallback? onUpdate;
  final VoidCallback? onStop;
  final VoidCallback? onOpenRelease;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final version = state.release!.version;
    final phase = state.phase;
    final deb = state.kind == InstallKind.deb;
    final pct = state.progress == null
        ? null
        : (state.progress!.clamp(0, 1) * 100).round();
    final caption = switch (phase) {
      UpdatePhase.downloading =>
        pct == null
            ? t.clUpdDownloading(version)
            : t.clUpdDownloadingPct(version, pct),
      UpdatePhase.verifying => t.clUpdVerifying,
      UpdatePhase.installing => deb ? t.clUpdInstallingDeb : t.clUpdInstalling,
      UpdatePhase.installed => t.clUpdInstalled,
      UpdatePhase.failed => state.error ?? t.clUpdFailed,
      UpdatePhase.available || UpdatePhase.none => switch (state.kind) {
        InstallKind.deb => t.clUpdHowDeb(currentVersion),
        InstallKind.userTarball => t.clUpdHowTar(currentVersion),
        InstallKind.androidApk ||
        InstallKind.manual => t.clUpdHowManual(currentVersion),
      },
    };
    final failed = phase == UpdatePhase.failed;
    final working = phase.busy || phase == UpdatePhase.installed;
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        key: CloseAppDialog.updateCardKey,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _mint.withValues(alpha: 0.16),
              Neon.blue.withValues(alpha: 0.10),
            ],
          ),
          border: Border.all(color: _mint.withValues(alpha: 0.55)),
          boxShadow: [
            BoxShadow(color: _mint.withValues(alpha: 0.18), blurRadius: 18),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _mint.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(
                        AppIcons.update,
                        size: 19,
                        color: _mint,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.clUpdTitle(version),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          caption,
                          style: failed
                              ? const TextStyle(
                                  color: Color(0xFFFFB4A8),
                                  fontSize: 12.5,
                                  height: 1.35,
                                )
                              : _note,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (working) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: phase == UpdatePhase.downloading
                        ? state.progress
                        : (phase == UpdatePhase.installed ? 1 : null),
                    minHeight: 6,
                    color: _mint,
                    backgroundColor: Colors.white.withValues(alpha: 0.10),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onOpenRelease != null &&
                      (state.kind.selfUpdating ? !working : true))
                    TextButton.icon(
                      onPressed: onOpenRelease,
                      style: _cancelStyle,
                      icon: const Icon(AppIcons.externalLink, size: 15),
                      label: Text(
                        state.kind.selfUpdating ? t.clUpdNotes : t.clUpdGetIt,
                      ),
                    ),
                  if (phase == UpdatePhase.downloading && onStop != null)
                    TextButton(
                      onPressed: onStop,
                      style: _cancelStyle,
                      child: Text(t.clUpdStop),
                    ),
                  if (state.kind.selfUpdating && !working)
                    _MintButton(
                      key: CloseAppDialog.updateKey,
                      label: failed ? t.clUpdRetry : t.clUpdButton,
                      onPressed: onUpdate,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «Aggiorna e riavvia»: pieno di menta, testo scuro (sul menta il bianco
/// resta sotto il 4,5:1).
class _MintButton extends StatelessWidget {
  const _MintButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: onPressed,
    style: FilledButton.styleFrom(
      backgroundColor: _mint,
      foregroundColor: const Color(0xFF06261D),
      disabledBackgroundColor: _mint.withValues(alpha: 0.35),
      minimumSize: const Size(0, 40),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
    ),
    icon: const Icon(AppIcons.refresh, size: 16),
    label: Text(label),
  );
}

final _note = TextStyle(
  color: Colors.white.withValues(alpha: 0.72),
  fontSize: 12.5,
  height: 1.35,
);

final _cancelStyle = TextButton.styleFrom(
  foregroundColor: Colors.white.withValues(alpha: 0.82),
  minimumSize: const Size(0, 44),
  padding: const EdgeInsets.symmetric(horizontal: 12),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
);

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      const ExcludeSemantics(
        child: NeonIconBadge(icon: AppIcons.power, color: Neon.violet),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.72),
                fontSize: 13.5,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// Una conseguenza dell'uscita: il segno sul suo colore, cosa è e cosa gli
/// succede. Orca la legge come una frase sola.
class _Consequence extends StatelessWidget {
  const _Consequence({
    required this.icon,
    required this.color,
    required this.title,
    required this.caption,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String caption;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: MergeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 16, color: color),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: _note,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// L'uscita: bordo corallo e segno di spegnimento, parole bianche (il
/// corallo come testo sulla notte resta sotto il 4,5:1). Con lavoro in corso
/// si riempie di un velo corallo: interrompe qualcosa.
class _QuitButton extends StatelessWidget {
  const _QuitButton({
    required this.label,
    required this.strong,
    required this.onPressed,
  });

  final String label;
  final bool strong;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: CloseAppDialog.quitKey,
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      backgroundColor: strong
          ? Neon.coral.withValues(alpha: 0.22)
          : Colors.transparent,
      overlayColor: Neon.coral,
      side: const BorderSide(color: Neon.coral, width: 1.5),
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    icon: const Icon(AppIcons.power, size: 16, color: Neon.coral),
    label: Text(label),
  );
}

/// La scelta che non perde niente: piena di neon, col focus (Invio la
/// sceglie).
class _HideButton extends StatelessWidget {
  const _HideButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  static const _gradient = LinearGradient(
    colors: [Neon.violet, Color(0xFFA63BE3)],
  );

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onPressed == null ? 0.45 : 1,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: _gradient,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(color: Neon.violet.withValues(alpha: 0.4), blurRadius: 16),
        ],
      ),
      child: FilledButton.icon(
        key: CloseAppDialog.hideKey,
        autofocus: true,
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          shadowColor: Colors.transparent,
          minimumSize: const Size(0, 44),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          // Il carattere del tema, solo più pieno.
          textStyle: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        icon: const Icon(AppIcons.shrink, size: 16),
        label: Text(label),
      ),
    ),
  );
}
