import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../widgets/ai/collapsible_section.dart';
import '../../widgets/ai/model_params/engine_advanced.dart';
import '../../widgets/ai/model_params/model_params_section.dart';
import '../../widgets/ai/model_params/model_params_text.dart';
import '../../widgets/ai/model_params/param_probe_panel.dart';
import '../../widgets/ai/model_params/profile_editor.dart';
import '../../widgets/ai/model_params/profile_summary.dart';
import '../../widgets/ai/model_params/request_preview.dart';
import '../../widgets/settings_spacing.dart';
import 'settings_subpage.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Parametri del modello»: il profilo di ogni uso da cambiare, le opzioni
/// che solo un motore capisce, la richiesta che parte e una prova vera.
///
/// Stavano nella scheda Motore, nel gruppo PARAMETRI DEL MODELLO, a tutta
/// larghezza: l'editor ha una riga di controlli per campo, e con le tre
/// sezioni chiuse sotto allungava la scheda per tutti. Lì resta il
/// riepilogo, «Come risponde, uso per uso»: un tocco su una sua riga sceglie
/// quel profilo e apre questa pagina già scesa sull'editor ([toEditor]); la
/// pagina si apre sempre sul profilo scelto ([selectedModelProfileProvider]).
///
/// Qui le stesse righe sono la scelta del profilo, la sola: l'editor aveva
/// anche una sua fila di cinque segmenti, un secondo selettore per la stessa
/// scelta, tagliato a metà parola con il testo grande. Un tocco su una riga
/// sceglie il profilo e, se dell'editor non si vede l'inizio, lo porta in
/// cima alla pagina: a 800×600 l'editor stava tutto sotto la piega, e il
/// tocco spostava solo il bordo della riga.
///
/// Cambia solo dove stanno gli editor, non come si salvano né come si
/// leggono: ogni modifica passa da `updateModelProfile` nelle impostazioni,
/// e le chiamate al modello le rileggono a ogni chiamata.
class ModelParamsPage extends ConsumerStatefulWidget {
  const ModelParamsPage({super.key, this.toEditor = false});

  /// Si apre già scesa sull'editor del profilo: la apre così un tocco su una
  /// riga del riepilogo della scheda, che viene per quel profilo. La riga
  /// «Parametri del modello» la apre dall'alto, sulla scelta.
  final bool toEditor;

  /// Il nome della pagina, quello della riga che la apre: l'ultimo pezzo di
  /// Impostazioni → Motore → Parametri del modello (`kSettingsModelParams`).
  static const title = 'Parametri del modello';

  /// Spinge la pagina sopra le impostazioni, sul profilo scelto adesso: chi
  /// la apre da una riga del riepilogo lo sceglie prima, e passa [toEditor].
  /// Esc e «Indietro» tornano alla scheda.
  static Future<void> open(BuildContext context, {bool toEditor = false}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ModelParamsPage(toEditor: toEditor),
        ),
      );

  @override
  ConsumerState<ModelParamsPage> createState() => _ModelParamsPageState();
}

class _ModelParamsPageState extends ConsumerState<ModelParamsPage> {
  /// La sezione dell'editor del profilo: dove scendere.
  final _editor = GlobalKey();

  static const _gap = SizedBox(height: SettingsSpacing.cardGap);

  /// Quanto dell'editor deve vedersi perché non serva scendere: la sua
  /// testata, la riga che dice a cosa serve il profilo e i suoi pulsanti.
  static const _editorInView = 240.0;

  @override
  void initState() {
    super.initState();
    if (widget.toEditor) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showEditor(animate: false),
      );
    }
  }

  /// Porta l'editor in cima alla pagina, se non se ne vede già l'inizio.
  ///
  /// Lo si misura invece di scendere sempre: su una finestra alta l'editor è
  /// già lì sotto le righe, e la pagina non deve saltare a ogni tocco.
  void _showEditor({bool animate = true}) {
    final editor = _editor.currentContext;
    if (!mounted || editor == null) return;
    final box = editor.findRenderObject();
    final viewport = Scrollable.maybeOf(editor)?.context.findRenderObject();
    if (box is! RenderBox || viewport is! RenderBox || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    if (top >= 0 && top <= viewport.size.height - _editorInView) return;
    Scrollable.ensureVisible(
      editor,
      duration: animate && !MediaQuery.disableAnimationsOf(context)
          ? const Duration(milliseconds: 250)
          : Duration.zero,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(selectedModelProfileProvider);
    return SettingsSubpage(
      title: context.l10n.pgParamsTitle,
      subtitle: context.l10n.pgParamsSub,
      children: [
        // La scelta del profilo: le righe del riepilogo della scheda, qui
        // senza pagina da aprire, perché l'editor è subito sotto.
        CollapsibleSection(
          key: const ValueKey('Come risponde, uso per uso'),
          collapsible: false,
          icon: AppIcons.slidersHorizontal,
          title: context.l10n.aiResponse,
          subtitle: context.l10n.pgTapUse,
          child: ProfileSummary(asChoice: true, onOpen: (_) => _showEditor()),
        ),
        _gap,
        // Il titolo porta il nome del profilo, la chiave no: cambiare
        // profilo non ricrea la sezione né ne perde lo stato. Non si chiude:
        // un tocco sul riepilogo deve mostrare il profilo scelto.
        KeyedSubtree(
          key: _editor,
          child: CollapsibleSection(
            key: const ValueKey('Profilo del modello'),
            collapsible: false,
            icon: AppIcons.edit,
            title: context.l10n.pgProfile(profileLabel(profile, context.l10n)),
            subtitle: context.l10n.pgProfileSub,
            child: const ProfileEditor(),
          ),
        ),
        _gap,
        // I campionatori e le opzioni che solo un motore capisce, una scheda
        // per motore. Chiusa: la maggior parte delle persone non li tocca
        // mai, e il profilo qui sopra ha già tutto ciò che cambia da un uso
        // all'altro.
        CollapsibleSection(
          key: const ValueKey('Avanzato per motore'),
          icon: AppIcons.cpu,
          title: context.l10n.pgAdvanced,
          subtitle: context.l10n.pgAdvancedSub,
          child: const EngineAdvanced(),
        ),
        _gap,
        // La richiesta esatta che parte verso ogni motore per il profilo
        // scelto, e quello che non porta. Gratis: non chiede niente a un
        // server. Chiusa, come «Avanzato».
        CollapsibleSection(
          key: const ValueKey('Anteprima della richiesta'),
          icon: AppIcons.fileCode,
          title: context.l10n.pgPreview,
          subtitle: context.l10n.pgPreviewSub,
          child: const RequestPreview(),
        ),
        _gap,
        // Una chiamata vera, mai da sola: cosa ha fatto il motore con i
        // parametri del profilo scelto. Prende la GPU, quindi chiusa e a
        // richiesta.
        CollapsibleSection(
          key: const ValueKey('Prova sul motore'),
          icon: AppIcons.flaskConical,
          title: context.l10n.pgProbe,
          subtitle: context.l10n.pgProbeSub,
          child: const ParamProbePanel(),
        ),
      ],
    );
  }
}
