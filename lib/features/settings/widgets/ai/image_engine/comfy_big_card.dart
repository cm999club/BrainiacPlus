import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_state.dart';
import '../../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../../core/model_catalog/recipe_state.dart';
import '../../../../../core/services/comfyui_client.dart';
import '../../../../../core/services/service_logo.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../../../core/widgets/service_mark.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../models/extended_settings.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/image_engine_controller.dart';
import '../../../providers/image_engine_providers.dart';
import '../../../providers/image_models_providers.dart';
import '../../settings_action.dart';
import '../../settings_card.dart';
import '../../settings_input.dart';
import '../../settings_text.dart';
import '../engine_deck/engine_state.dart' show EngineInUseTag;
import '../model_params/param_controls.dart' show ParamExpansion;
import 'comfy_card_actions.dart';
import 'comfy_info.dart';
import 'comfy_state_pill.dart';
import 'gguf_repair_note.dart';
import 'trial_panel.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The big card of ComfyUI, the image engine (spec
/// 2026-11-23-image-engine-deck, §7), made like the engine deck's
/// (`EngineBigCard`). From the top:
///
/// - who it is: ComfyUI's logo, its name (a heading for Orca), the recipe
///   for the app, its state ([comfyStatePill], one rule: [comfyStateOf])
///   and «In uso»;
/// - what it says of itself ([ComfyInfo]);
/// - the recipe for the app (a menu of the recipes ready here), the name by
///   hand, closed, and ComfyUI's address with «Salva indirizzo»;
/// - its actions and what they said ([ComfyCardActions]).
///
/// With «Nessuno» as the image engine only a compact card: a line and «Usa
/// ComfyUI», asking ComfyUI nothing and reading nothing of its folder; and
/// the last trial, when there is one (it goes on after «Non usare»).
///
/// The full card keeps alive the re-reads of ComfyUI when the probe flips
/// ([comfyReadAgainOnFlipProvider]).
///
/// [headingFocus] is the focus a page may move to the name: Tab then goes
/// on to the card's controls.
class ComfyBigCard extends ConsumerStatefulWidget {
  const ComfyBigCard({super.key, this.headingFocus, this.wide = false});

  final FocusNode? headingFocus;

  /// A desktop deck: what ComfyUI says of itself on the left, the recipe
  /// and the address on the right, so the card is not a tall column.
  final bool wide;

  @override
  ConsumerState<ComfyBigCard> createState() => _ComfyBigCardState();
}

class _ComfyBigCardState extends ConsumerState<ComfyBigCard> {
  // Created in initState: dispose() must not read `ref` for the first time,
  // and the compact card shows no field.
  late final TextEditingController _endpoint;
  late final TextEditingController _model;
  String? _endpointError;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(extendedSettingsProvider);
    _endpoint = TextEditingController(text: settings.imageEndpoint);
    _model = TextEditingController(text: _manualOf(settings.imageModel));
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _model.dispose();
    super.dispose();
  }

  /// The name the field by hand shows: a recipe chosen from a menu is not a
  /// name written by hand.
  static String _manualOf(String imageModel) =>
      imageModel.startsWith('recipe:') ? '' : imageModel;

  void _save(ExtendedAppSettings Function(ExtendedAppSettings) change) {
    final settings = ref.read(extendedSettingsProvider);
    ref.read(extendedSettingsProvider.notifier).setSettings(change(settings));
  }

  /// Saves the address only when the loopback rule takes it
  /// ([ComfyUiClient.refusalFor]): a refused one stays in the field, with
  /// the reason under it, and leaves the settings alone.
  void _saveEndpoint() {
    final text = _endpoint.text.trim();
    final refusal = ComfyUiClient.refusalFor(text);
    if (refusal != null) {
      setState(() => _endpointError = refusal);
      return;
    }
    setState(() => _endpointError = null);
    _save((s) => s.copyWith(imageEndpoint: text));
  }

  void _chooseModel(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return;
    _model.text = clean;
    _save((s) => s.copyWith(imageModel: clean));
  }

  @override
  Widget build(BuildContext context) {
    // The saved settings come after the first build (they are read from the
    // disk): when the saved address or model changes, the field takes it,
    // so «Salva indirizzo» never writes the default over an address saved
    // already. A change that does not touch a field leaves it as typed.
    ref.listen<ExtendedAppSettings>(extendedSettingsProvider, (previous, next) {
      if (previous == null) return;
      if (previous.imageEndpoint != next.imageEndpoint &&
          _endpoint.text.trim() != next.imageEndpoint) {
        _endpoint.text = next.imageEndpoint;
        setState(() => _endpointError = null);
      }
      final manual = _manualOf(next.imageModel);
      if (previous.imageModel != next.imageModel &&
          _model.text.trim() != manual) {
        _model.text = manual;
      }
    });
    final comfy = ref.watch(
      extendedSettingsProvider.select(
        (s) => s.imageBackend == ExtendedAppSettings.imageBackendComfyui,
      ),
    );
    // ComfyUI started or stopped from outside: what it said of itself is
    // read again when the probe flips. The card watches the probe anyway.
    if (comfy) ref.watch(comfyReadAgainOnFlipProvider);
    return SettingsCard(
      key: const ValueKey('image.engine.card'),
      emphasis: true,
      child: comfy ? _full() : _compact(),
    );
  }

  /// With «Nessuno»: who it would be, why nothing is asked, and «Usa
  /// ComfyUI». A trial goes on after «Non usare»: the last one shows here
  /// too, and is said to Orca (one [TrialPanel] at a time, this one or the
  /// full card's); nothing before the first.
  Widget _compact() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const ServiceMark(logos: imageEngineLogos, size: 40, gap: 12),
          Expanded(child: _title()),
        ],
      ),
      const SizedBox(height: 12),
      Text(context.l10n.cbNone, style: SettingsText.helper),
      const SizedBox(height: 12),
      SettingsAction(
        key: const ValueKey('image.engine.use'),
        label: context.l10n.cbUse,
        icon: AppIcons.radioOn,
        weight: ActionWeight.primary,
        onPressed: () => _save(
          (s) =>
              s.copyWith(imageBackend: ExtendedAppSettings.imageBackendComfyui),
        ),
      ),
      const TrialPanel(),
    ],
  );

  Widget _full() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ComfyUI's logo, the largest of its place: it is the card of
          // the program. The recipe has its maker's in the line under it.
          const ServiceMark(logos: imageEngineLogos, size: 40, gap: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _title(),
                const SizedBox(height: 3),
                const _RecipeLine(),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // The full card shows only for the image engine in use.
          const Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [_StatePill(), EngineInUseTag()],
          ),
        ],
      ),
      const SizedBox(height: 14),
      if (widget.wide)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Expanded(flex: 6, child: ComfyInfo()),
            const SizedBox(width: 24),
            Expanded(flex: 4, child: _recipeAndAddress()),
          ],
        )
      else ...[
        const ComfyInfo(),
        const SizedBox(height: 16),
        _recipeAndAddress(),
      ],
      const SizedBox(height: 16),
      const ComfyCardActions(),
      const GgufRepairNote(),
    ],
  );

  /// ComfyUI's name, a heading for Orca, and where a page puts the focus to
  /// bring the card up: out of Tab's way.
  Widget _title() {
    Widget title = Semantics(
      header: true,
      child: const Text(
        'ComfyUI',
        style: TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final focus = widget.headingFocus;
    if (focus != null) {
      title = Focus(focusNode: focus, skipTraversal: true, child: title);
    }
    return title;
  }

  /// The recipe for the app, from a menu; the old field for a name by hand,
  /// closed; ComfyUI's address with «Salva indirizzo».
  Widget _recipeAndAddress() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const _RecipeMenu(),
      ParamExpansion(
        id: 'image.engine.manual',
        title: context.l10n.cbManual,
        children: [
          MergeSemantics(
            child: TextField(
              key: const ValueKey('image.model.free'),
              controller: _model,
              style: settingsInputText,
              decoration: settingsInputDecoration(
                hint: context.l10n.cbManualHint,
              ),
              onSubmitted: _chooseModel,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      // The label above, in a Text of its own: MergeSemantics puts it back
      // in the field's node, which is read «Indirizzo di ComfyUI».
      MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.l10n.cbAddress, style: SettingsText.fieldLabel),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('image.endpoint'),
              controller: _endpoint,
              style: settingsInputText,
              decoration: settingsInputDecoration(
                hint: ComfyUiClient.defaultBaseUrl,
                errorText: _endpointError,
              ),
              onChanged: (_) {
                if (_endpointError != null) {
                  setState(() => _endpointError = null);
                }
              },
              onSubmitted: (_) => _saveEndpoint(),
            ),
          ],
        ),
      ),
      const SizedBox(height: 4),
      SettingsAction(
        key: const ValueKey('image.endpoint.save'),
        label: context.l10n.cbSaveAddress,
        weight: ActionWeight.quiet,
        onPressed: _saveEndpoint,
      ),
    ],
  );
}

/// ComfyUI's state on its pill: the controller's activity first, then the
/// probe, then what Docker said while the port was silent. None for an
/// address the loopback rule refuses: nobody is asked.
class _StatePill extends ConsumerWidget {
  const _StatePill();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refused = ref.watch(
      extendedSettingsProvider.select(
        (s) => ComfyUiClient.refusalFor(s.imageEndpoint) != null,
      ),
    );
    if (refused) return const SizedBox.shrink();
    final live = ref.watch(comfyLiveProvider).valueOrNull;
    final activity = ref.watch(
      imageEngineControllerProvider.select((s) => s.activity),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: comfyStatePill(
        comfyStateOf(
          answers: live?.answers,
          container: live?.container,
          activity: activity,
        ),
      ),
    );
  }
}

/// «Ricetta per la app: SD 1.5», with the recipe's maker's logo: a recipe
/// chosen from the menu, or the old name of its file; «Nome a mano: …» for
/// a name written by hand; «nessuna ricetta scelta» without one.
class _RecipeLine extends ConsumerWidget {
  const _RecipeLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(
      extendedSettingsProvider.select((s) => s.imageModel.trim()),
    );
    final recipe = recipeForImageModel(model);
    final text = recipe != null
        ? context.l10n.cbRecipeFor(recipe.title)
        : model.isNotEmpty
        ? context.l10n.cbManualName(model)
        : context.l10n.cbNoRecipe;
    final line = Text(
      text,
      key: const ValueKey('image.engine.recipe'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white70, fontSize: 12),
    );
    return Row(
      children: [
        ModelMark(
          model: recipe?.title ?? (model.isEmpty ? null : model),
          size: 14,
          gap: 6,
          fallback: Icon(
            AppIcons.fileImage,
            size: 14,
            color: Colors.white.withValues(alpha: 0.6),
          ),
        ),
        Flexible(
          child: model.isEmpty ? line : Tooltip(message: text, child: line),
        ),
      ],
    );
  }
}

/// The recipe for the app: a menu of the curated recipes ready here (every
/// file on the disk, and seen by ComfyUI's loaders), saved as
/// `recipe:<id>`, under its label «Ricetta per la app», read by Orca with
/// it. The recipe saved stays in the menu, said not ready, when
/// it no longer is. It is the recipe the chat will use when it makes
/// images: a video recipe is never offered (ruling R41), it keeps «Prova»
/// on its row.
///
/// The field keeps itself across the person's own pick, and is built again
/// when the recipe saved changes elsewhere (the Functions page): built again
/// on the pick too, it went with the focus the pick left on it.
class _RecipeMenu extends ConsumerStatefulWidget {
  const _RecipeMenu();

  @override
  ConsumerState<_RecipeMenu> createState() => _RecipeMenuState();
}

class _RecipeMenuState extends ConsumerState<_RecipeMenu> {
  /// The recipe the field shows: the one it was built with, or the pick.
  String? _shown;

  /// Whether the field was built with items: [DropdownButtonFormField]
  /// reads its value only when it is built, so it is built again when they
  /// come.
  var _hadItems = false;

  /// A new field when this changes.
  var _generation = 0;

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(
      extendedSettingsProvider.select((s) => s.imageModel.trim()),
    );
    final current = recipeForImageModel(saved);
    final states = ref.watch(recipeStatesProvider).valueOrNull;
    final readyIds = {
      for (final s in states ?? const <RecipeState>[])
        if (s.ready) s.recipe.id,
    };
    final ready = [
      for (final s in states ?? const <RecipeState>[])
        if (s.ready && s.recipe.purpose != ModelPurpose.textToVideo) s.recipe,
    ];
    final items = [
      // The saved recipe, said not ready only once the disk is read and it
      // is not.
      if (current != null && !ready.any((r) => r.id == current.id))
        _item(current, ready: states == null || readyIds.contains(current.id)),
      for (final r in ready) _item(r, ready: true),
    ];
    if (current?.id != _shown || items.isNotEmpty != _hadItems) {
      _shown = current?.id;
      _hadItems = items.isNotEmpty;
      _generation++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The label above, in a Text of its own: MergeSemantics puts it back
        // in the menu's node, which is read «Ricetta per la app» with the
        // recipe (review ORD-6), as the address field and the routing menus
        // are.
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.l10n.cbRecipe, style: SettingsText.fieldLabel),
              const SizedBox(height: 6),
              _field(items),
            ],
          ),
        ),
        if (states != null && ready.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(context.l10n.cbNoReady, style: SettingsText.helper),
          ),
      ],
    );
  }

  /// The menu itself, built again when [_generation] changes.
  Widget _field(List<DropdownMenuItem<String>> items) => KeyedSubtree(
    key: ValueKey(_generation),
    child: DropdownButtonFormField<String>(
      key: const ValueKey('image.engine.recipe.menu'),
      initialValue: items.isEmpty ? null : _shown,
      isExpanded: true,
      style: settingsInputText,
      dropdownColor: HudTheme.panel,
      iconEnabledColor: Colors.white70,
      decoration: settingsInputDecoration(hint: context.l10n.cbChooseRecipe),
      items: items,
      onChanged: items.isEmpty
          ? null
          : (id) {
              if (id == null || id == _shown) return;
              // Shown already: the saved value coming back is no
              // change of field.
              _shown = id;
              final s = ref.read(extendedSettingsProvider);
              ref
                  .read(extendedSettingsProvider.notifier)
                  .setSettings(s.copyWith(imageModel: 'recipe:$id'));
            },
    ),
  );

  /// A recipe in the menu: its maker's logo, then its name.
  DropdownMenuItem<String> _item(
    ModelCatalogEntry recipe, {
    required bool ready,
  }) => DropdownMenuItem<String>(
    key: ValueKey('image.engine.recipe.item.${recipe.id}'),
    value: recipe.id,
    child: Row(
      children: [
        ModelMark(model: recipe.title, size: 16, gap: 8),
        Flexible(
          child: Text(
            ready ? recipe.title : context.l10n.cbNotReady(recipe.title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ],
    ),
  );
}
