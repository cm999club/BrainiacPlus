import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../dashboard/services/workspace_scanner.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_input.dart';
import '../../settings/widgets/settings_text.dart';
import 'automation_feedback.dart' show announceWhereUnspoken;
import 'automation_ink.dart'
    show
        AutomationInk,
        AutomationMenuItemFace,
        automationMenuTheme,
        kAgentSandboxPath;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// [path] con la home al posto di `~`: «~/sviluppo/rete7».
String homeRelative(String path) {
  final home = userHomeDir() ?? '';
  return home.isNotEmpty && (path == home || path.startsWith('$home/'))
      ? '~${path.substring(home.length)}'
      : path;
}

/// L'ultima cartella di [path]: «rete7».
String folderName(String path) =>
    path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? path;

/// Se la cartella [path] c'è, chiesto al disco. Una seam: i test la
/// sostituiscono, e nessuno guarda il disco vero.
final automationFolderExistsProvider = Provider.autoDispose
    .family<bool, String>((ref, path) => Directory(path).existsSync());

/// Se la cartella salvata di un'automazione non c'è più: allora l'agente
/// lavora nella sandbox, perché `resolveAgentWorkspace` ripiega lì.
///
/// Lo leggono il campo e il «Dove» del riepilogo, che prima dicevano due
/// cose diverse: il campo «non c'è più», il riepilogo «Nel progetto». Un
/// progetto che la plancia conosce c'è; per gli altri si chiede al disco
/// una volta, finché l'editor che lo guarda resta aperto.
final automationProjectMissingProvider = Provider.autoDispose
    .family<bool, String>((ref, path) {
      final known =
          ref.watch(workspaceProjectsProvider).valueOrNull ??
          const <WorkspaceProject>[];
      if (known.any((p) => p.path == path)) return false;
      return !ref.watch(automationFolderExistsProvider(path));
    });

/// «Su quale progetto»: un menu con i progetti che la plancia conosce
/// (`workspaceProjectsProvider`), e per prima la sandbox.
///
/// Prima il progetto si poteva dare a un'automazione solo dalla chat, e il
/// modulo non lo mostrava: chi la modificava non sapeva dove avrebbe
/// lavorato l'agente.
///
/// Il campo è un pulsante vestito da campo, e il menu si apre come il ⋯
/// delle righe ([showMenu], sotto il campo): col movimento ridotto o il
/// risparmio energia compare tutto e subito. Prima era il menu di
/// DropdownButtonFormField, che non ha un modo per spegnere l'animazione:
/// 300 ms e le voci una dopo l'altra, sempre, l'ultimo popup animato
/// dell'area.
///
/// Come il ⋯ anche nel resto: il menu si chiama col nome del campo, non
/// «Popup menu» in inglese; aperto dalla tastiera il fuoco va sulla scelta
/// di adesso, e su Linux, dove il nome della finestra non arriva a Orca, lo
/// si annuncia; la voce col fuoco ha l'anello dell'area, da solo
/// ([AutomationMenuItemFace]). Aperto col puntatore nessuna voce prende il
/// fuoco.
class ProjectField extends ConsumerStatefulWidget {
  const ProjectField({super.key, required this.value, required this.onChanged});

  /// La cartella scelta; null = la sandbox.
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  ConsumerState<ProjectField> createState() => _ProjectFieldState();
}

/// Il valore della voce che non si sceglie: la riga che dice perché la
/// lista è corta.
const _noteValue = '\u0000note';

class _ProjectFieldState extends ConsumerState<ProjectField> {
  final _focus = FocusNode(
    debugLabel: 'auto.editor.project',
    onKeyEvent: _heldKey,
  );
  bool _hovering = false;

  /// Invio e Spazio tenuti premuti: il campo apre il menu alla pressione, e
  /// la prima ripetizione arriva alla voce col fuoco, che lo chiude sulla
  /// stessa scelta (è Flutter, come col menu a tendina di prima). Le altre
  /// si fermano qui: prima riaprivano il menu, sei volte in dieci
  /// ripetizioni, e su Linux Orca sentiva ogni volta «Su quale progetto».
  /// Le frecce nel menu ripetono ancora, e il resto dell'editor pure.
  static KeyEventResult _heldKey(FocusNode node, KeyEvent event) {
    if (event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    return key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// La cartella salvata che la scansione non trova fra i progetti [known]
  /// (una radice tolta dalle impostazioni, un progetto spostato): resta
  /// scelta, col suo nome, perché sparire dal menu la cambierebbe in
  /// silenzio. Null se è fra quelli, o se non ce n'è una.
  String? _extra(List<WorkspaceProject> known) {
    final value = widget.value;
    return value != null && !known.any((p) => p.path == value) ? value : null;
  }

  /// Perché la lista dei [projects] è corta, se lo è: si leggono ancora,
  /// non si leggono, non ce ne sono.
  static String? _noteOf(
    AsyncValue<List<WorkspaceProject>> projects,
    AppLocalizations t,
  ) {
    final known = projects.valueOrNull ?? const <WorkspaceProject>[];
    return switch (projects) {
      AsyncLoading() when known.isEmpty => t.pfReading,
      AsyncError() => t.pfUnreadable,
      _ when known.isEmpty => t.pfNone,
      _ => null,
    };
  }

  /// Il menu, sotto il campo, con la scelta di adesso evidenziata; aperto
  /// dalla tastiera ([byKeys]: Invio, Spazio, o il lettore di schermo) col
  /// fuoco su di lei.
  Future<void> _openMenu({bool byKeys = false}) async {
    // Il riquadro del campo: quello del suo fuoco, non la colonna con la
    // riga d'aiuto sotto. È anche il contesto da cui il menu prende i temi:
    // quello senza il velo di Material sul fuoco ([automationMenuTheme]).
    final anchor = _focus.context;
    final field = anchor?.findRenderObject();
    if (anchor == null || field is! RenderBox || !field.hasSize) return;
    _focus.requestFocus();
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final below = Offset(0, field.size.height);
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        field.localToGlobal(below, ancestor: overlay),
        field.localToGlobal(
          field.size.bottomRight(Offset.zero) + below,
          ancestor: overlay,
        ),
      ),
      Offset.zero & overlay.size,
    );
    // Letto adesso, al gesto: il movimento ridotto del sistema o il
    // risparmio energia dell'app, come il ⋯ delle righe.
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.read(extendedSettingsProvider).powerSaveEnabled;
    final projects = ref.read(workspaceProjectsProvider);
    final known = projects.valueOrNull ?? const <WorkspaceProject>[];
    final extra = _extra(known);
    final note = _noteOf(projects, context.l10n);
    final current = widget.value ?? '';
    // La voce della scelta di adesso: lì va il fuoco, dalla tastiera.
    final chosen = GlobalKey(debugLabel: 'auto.editor.project.chosen');
    PopupMenuItem<String> item(String value, String key, Widget content) =>
        PopupMenuItem(
          key: ValueKey(key),
          value: value,
          // L'anello sta a 4 px dai bordi del menu, come nel ⋯ delle righe;
          // gli altri 8 del margine di Material li mette la voce.
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: AutomationMenuItemFace(
            key: value == current ? chosen : null,
            child: content,
          ),
        );
    final name = context.l10n.pfLabel;
    final menu = showMenu<String>(
      context: anchor,
      position: position,
      initialValue: current,
      // Il nome del campo, come il ⋯ dice di quale automazione: senza, il
      // menu si chiamava «Popup menu», in inglese.
      semanticLabel: name,
      color: HudTheme.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: AutomationInk.edge),
      ),
      // Largo quanto il campo, come il menu di prima; alto al più 360 px,
      // poi scorre.
      constraints: BoxConstraints(
        minWidth: field.size.width,
        maxWidth: field.size.width,
        maxHeight: 360,
      ),
      popUpAnimationStyle: reduced ? AnimationStyle.noAnimation : null,
      items: [
        item(
          '',
          'auto.editor.project.sandbox',
          _row(
            AppIcons.flaskConical,
            context.l10n.pfSandbox,
            kAgentSandboxPath,
          ),
        ),
        for (final p in known)
          item(
            p.path,
            'auto.editor.project.${p.path}',
            _row(AppIcons.folder, p.name, homeRelative(p.path)),
          ),
        if (extra != null)
          item(
            extra,
            'auto.editor.project.$extra',
            _row(AppIcons.folder, folderName(extra), homeRelative(extra)),
          ),
        if (note != null)
          // Una riga che dice perché la lista è corta: non si sceglie.
          PopupMenuItem(
            key: const ValueKey('auto.editor.project.note'),
            value: _noteValue,
            enabled: false,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: AutomationMenuItemFace(
              child: Text(note, style: SettingsText.helper),
            ),
          ),
      ],
    );
    if (byKeys) {
      // Come il ⋯ delle righe: dopo il primo disegno del menu, che prende
      // il fuoco per sé appena si apre, questa richiesta lo porta alla voce.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final face = chosen.currentContext;
        if (face == null) return;
        Focus.maybeOf(face, createDependency: false)?.requestFocus();
      });
      announceWhereUnspoken(context, name);
    }
    final picked = await menu;
    // Riscegliere quella di prima non cambia niente: il modulo non diventa
    // «da salvare».
    if (!mounted || picked == null || picked == _noteValue) return;
    if (picked == (widget.value ?? '')) return;
    widget.onChanged(picked.isEmpty ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(workspaceProjectsProvider);
    final known = projects.valueOrNull ?? const <WorkspaceProject>[];
    final value = widget.value;
    final extra = _extra(known);
    final missing =
        extra != null && ref.watch(automationProjectMissingProvider(extra));

    final String helper;
    if (value == null) {
      helper = context.l10n.pfHelperSandbox(kAgentSandboxPath);
    } else if (missing) {
      helper = context.l10n.pfHelperMissing(kAgentSandboxPath);
    } else {
      // La cartella la dice già il campo, accanto al nome.
      helper = context.l10n.pfHelperProject;
    }

    final name = value == null
        ? context.l10n.pfSandbox
        : known.where((p) => p.path == value).firstOrNull?.name ??
              folderName(value);

    // Il tema da cui il menu prende le voci, senza il velo di Material sul
    // fuoco: il campo non ne ha uno suo (InputDecorator non lo usa).
    return automationMenuTheme(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Il campo intero è il bersaglio: prima era un pulsante denso, alto
          // 24 px, dentro un campo da 48, e i 12 px sopra e sotto non
          // rispondevano. Il clic, il passaggio del mouse e il fuoco stanno
          // su tutto il riquadro; Invio e Spazio aprono il menu come il clic.
          //
          // Al lettore di schermo è un pulsante: l'etichetta del campo e,
          // come valore, la scelta. Su Linux ATK riceve proprio etichetta e
          // valore; senza l'etichetta il menu si annunciava con il solo nome
          // del progetto. Aperto da lui, come dai tasti, il fuoco va nel menu.
          Semantics(
            container: true,
            button: true,
            label: context.l10n.pfLabel,
            value: name,
            onTap: () => unawaited(_openMenu(byKeys: true)),
            child: FocusableActionDetector(
              key: const ValueKey('auto.editor.project'),
              focusNode: _focus,
              mouseCursor: SystemMouseCursors.click,
              actions: {
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    unawaited(_openMenu(byKeys: true));
                    return null;
                  },
                ),
              },
              onFocusChange: (_) => setState(() {}),
              onShowHoverHighlight: (hovering) =>
                  setState(() => _hovering = hovering),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () => unawaited(_openMenu()),
                child: ExcludeSemantics(
                  // Alto come i campi di testo accanto (48 px): la scelta,
                  // alta almeno 24, nel margine del campo. Il fuoco è quello
                  // dei campi dell'editor (`automationFieldDecoration`, che
                  // sta nel campo «Quando», che da qui non si importa):
                  // l'anello viola tenue, non il corallo delle impostazioni,
                  // che sembrava il rosso di un errore.
                  child: InputDecorator(
                    isFocused: _focus.hasPrimaryFocus,
                    isHovering: _hovering,
                    decoration: settingsInputDecoration().copyWith(
                      contentPadding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                      focusedBorder: _focused,
                      focusedErrorBorder: _focused,
                      // La freccia del menu di prima, al suo posto: 24 px e
                      // 12 d'aria dal bordo. Cresce col testo, come ogni
                      // glifo accanto alle sue parole: prima restava a 18
                      // col testo al doppio, accanto a parole di 28.
                      suffixIcon: const Padding(
                        padding: EdgeInsetsDirectional.only(end: 12),
                        child: Icon(
                          AppIcons.chevronDown,
                          size: 18,
                          color: Colors.white70,
                          applyTextScaling: true,
                        ),
                      ),
                      suffixIconConstraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 24,
                      ),
                    ),
                    // Il carattere del campo di prima (il titleMedium del
                    // tema), che il nome e la cartella completano con la loro
                    // misura e il loro colore.
                    child: DefaultTextStyle(
                      style:
                          Theme.of(context).textTheme.titleMedium ??
                          const TextStyle(),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 24),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _choice(value, name: name),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (missing) ...[
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(
                    AppIcons.triangleAlert,
                    size: 14,
                    color: HudTheme.amber,
                    applyTextScaling: true,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              // Il tono dell'avviso sta sul triangolo, le parole restano
              // bianche, un po' più chiare di una nota, come l'avviso di
              // «Cosa deve fare». Prima erano ambra: il tono sulle parole.
              Expanded(
                child: Text(
                  helper,
                  key: const ValueKey('auto.editor.project.helper'),
                  style: missing
                      ? SettingsText.helper.copyWith(color: AutomationInk.body)
                      : SettingsText.helper,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// La scelta com'è nel campo chiuso: il nome, poi la cartella più tenue.
  /// La sandbox senza cartella: la dice la riga sotto il campo.
  Widget _choice(String? path, {String? name}) => _row(
    path == null ? AppIcons.flaskConical : AppIcons.folder,
    path == null ? context.l10n.pfSandbox : (name ?? folderName(path)),
    path == null ? null : homeRelative(path),
  );

  /// Il fuoco del campo: l'anello viola tenue di 2 px dell'area.
  static final _focused = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: HudTheme.violetSoft, width: 2),
  );

  /// Una voce: il glifo davanti, che cresce col testo come le parole
  /// accanto, il nome, e la cartella più tenue.
  Widget _row(IconData icon, String name, String? path) => Row(
    children: [
      Icon(
        icon,
        size: 16,
        color: Colors.white.withValues(alpha: 0.75),
        applyTextScaling: true,
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            color: Colors.white.withValues(alpha: 0.92),
          ),
        ),
      ),
      if (path != null) ...[
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              color: Colors.white.withValues(alpha: 0.60),
            ),
          ),
        ),
      ],
    ],
  );
}
