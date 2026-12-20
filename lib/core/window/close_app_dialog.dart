import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../services/close_reminder.dart';
import '../theme/app_icons.dart';
import '../widgets/cosmic/cosmic_backdrop.dart';

/// Cosa sceglie la persona alla X: nascondere nella tray o uscire. Null
/// (Esc, un clic fuori, «Annulla»): la finestra resta com'è.
enum CloseChoice { hide, quit }

/// Il dialogo «Chiudere BrainiacPlus?» nel mondo «Neon cosmico»: vetro
/// scuro sopra lo spazio, una riga per ogni cosa che un'uscita ferma
/// (l'ascolto, i telefoni, i programmi collegati, il lavoro in corso) e tre
/// pulsanti che non si confondono: «Minimizza nella tray» pieno di neon (la
/// scelta che non perde niente, col focus), l'uscita con il bordo corallo e
/// il segno di spegnimento, «Annulla» di solo testo.
///
/// Disegna soltanto: cosa mostrare lo decide [LinuxWindowLifecycleService].
/// Un telefono o un programma collegato non è lavoro in corso: l'uscita
/// cambia nome («Esci e interrompi») e si riempie di corallo solo con
/// [work].
class CloseAppDialog extends StatelessWidget {
  const CloseAppDialog({
    super.key,
    this.phonesTitle,
    this.phoneCount = 0,
    this.clientsTitle,
    this.clientCount = 0,
    this.work = const [],
  });

  /// Chi è collegato fra i telefoni ([linkedPhonesTitle]); null: nessuno.
  final String? phonesTitle;
  final int phoneCount;

  /// Chi è collegato al gateway ([connectedClientsTitle]); null: nessuno.
  final String? clientsTitle;
  final int clientCount;

  /// Il lavoro che un'uscita interrompe.
  final List<RunningWorkItem> work;

  /// Più righe di lavoro di queste e il dialogo è più alto della finestra.
  static const shownWork = 5;

  /// Il pulsante che esce: i test lo trovano qui.
  static const quitKey = ValueKey('close-app-quit');

  /// Il pulsante che nasconde nella tray.
  static const hideKey = ValueKey('close-app-hide');

  /// Il pulsante che rinuncia.
  static const cancelKey = ValueKey('close-app-cancel');

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final busy = work.isNotEmpty;
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        // Vetro scuro: sotto passa la pagina, che può essere chiara.
        child: NeonGlass(
          radius: 24,
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          tint: Neon.deep.withValues(alpha: 0.92),
          glow: Neon.violet,
          border: Neon.violet.withValues(alpha: 0.45),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(title: t.clTitle, subtitle: t.clSubtitle),
              const SizedBox(height: 18),
              // Tante righe sono più alte di una finestra piccola: le righe
              // scorrono, i pulsanti restano.
              Flexible(
                child: SingleChildScrollView(
                  // Sul desktop una vista che scorre è la primaria della
                  // route solo se lo si chiede: senza, PagGiù, PagSu e
                  // Ctrl+frecce non trovano niente da scorrere (il focus è su
                  // un pulsante, fuori dal testo).
                  primary: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      NeonEyebrow(t.clIfQuit),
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
              // In una riga se ci stanno; altrimenti uno sotto l'altro, la
              // scelta che non perde niente in cima.
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                overflowDirection: VerticalDirection.up,
                spacing: 8,
                overflowSpacing: 8,
                children: [
                  TextButton(
                    key: cancelKey,
                    style: _cancelStyle,
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(t.commonCancel),
                  ),
                  _QuitButton(
                    label: busy ? t.clQuitStop : t.clQuitReally,
                    strong: busy,
                    onPressed: () =>
                        Navigator.of(context).pop(CloseChoice.quit),
                  ),
                  _HideButton(
                    label: t.clHide,
                    onPressed: () =>
                        Navigator.of(context).pop(CloseChoice.hide),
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
  final VoidCallback onPressed;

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
  final VoidCallback onPressed;

  static const _gradient = LinearGradient(
    colors: [Neon.violet, Color(0xFFA63BE3)],
  );

  @override
  Widget build(BuildContext context) => DecoratedBox(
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        // Il carattere del tema, solo più pieno.
        textStyle: Theme.of(
          context,
        ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      icon: const Icon(AppIcons.shrink, size: 16),
      label: Text(label),
    ),
  );
}
