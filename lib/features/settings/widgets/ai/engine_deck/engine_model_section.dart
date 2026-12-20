import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/providers/ai_settings_providers.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/services/local_server_control.dart';
import '../../../../../core/services/ollama_admin.dart';
import '../../../../../core/services/ollama_service.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/ds4_providers.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/local_server_providers.dart';
import '../../../providers/ollama_inventory_provider.dart';
import '../../../services/endpoint_validator.dart';
import '../../../services/model_catalog.dart';
import '../../settings_action.dart';
import '../../settings_input.dart';
import '../../settings_text.dart';
import '../ds4_model_dropdown.dart';
import '../qwen_model_dropdown.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Modello» in the big card: the model of the engine looked at, chosen the
/// way that engine takes it (spec 2026-11-21-engine-deck, §6).
///
/// - DS4 and Qwen keep their GGUF menus, also when not in use: a pick is
///   loaded at the next start, or restarts the engine through the
///   controller when it holds another model. Without their script, nothing.
/// - Ollama: a menu of its installed chat models, saved in
///   `ollamaModelName`; its state from the engines' probe, the list from
///   Ollama's inventory. Finding and downloading a new one is in «Modelli di
///   Ollama» («Tutti i modelli», [onShowOllamaModels]).
/// - Personalizzato: its address ([customAddress], saved by the page with
///   [onSaveAddress]), then the models its server lists at the SAVED
///   address — or a field for the name when it lists none — saved in its
///   own `customModelName`.
class EngineModelSection extends ConsumerWidget {
  const EngineModelSection({
    super.key,
    required this.engine,
    this.customAddress,
    this.addressError,
    this.onSaveAddress,
    this.onAddressEdited,
    this.onShowOllamaModels,
  });

  final LocalAiBackend engine;

  /// The address being typed for Personalizzato; the page owns it.
  final TextEditingController? customAddress;

  /// Why the address typed was not saved, under the field.
  final String? addressError;
  final VoidCallback? onSaveAddress;

  /// The address was edited: an error said before no longer holds.
  final VoidCallback? onAddressEdited;

  /// Brings «Modelli di Ollama» into view.
  final VoidCallback? onShowOllamaModels;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Widget? body = switch (engine) {
      LocalAiBackend.ds4 =>
        ref.watch(ds4ControlAvailableProvider)
            ? const Ds4ModelDropdown()
            : null,
      LocalAiBackend.llamacpp =>
        ref.watch(localServerControlProvider).isAvailable(LocalServer.qwen)
            ? const QwenModelDropdown()
            : null,
      LocalAiBackend.ollama => _OllamaModelMenu(
        onShowOllamaModels: onShowOllamaModels,
      ),
      LocalAiBackend.custom => _CustomModel(
        address: customAddress,
        addressError: addressError,
        onSaveAddress: onSaveAddress,
        onAddressEdited: onAddressEdited,
      ),
    };
    // Nothing to choose, and no label over nothing: DS4 or Qwen without
    // their script are started from a terminal, with its model.
    if (body == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.l10n.emModel, style: SettingsText.fieldLabel),
        const SizedBox(height: 6),
        body,
      ],
    );
  }
}

/// A grey note under or in place of a menu.
class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(text, style: SettingsText.helper),
  );
}

/// A model in a menu: its maker's logo, then its name.
Widget _modelItem(String name, {String? shown}) => Row(
  children: [
    ModelMark(model: name, size: 16, gap: 8),
    Flexible(
      child: Text(
        shown ?? name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
    ),
  ],
);

/// A model menu that keeps its field across the person's own pick, and
/// rebuilds it when the model saved changes elsewhere (another page, the
/// shop) or the menu gets its items: [DropdownButtonFormField] reads its
/// value only when it is built.
///
/// Rebuilt on the pick too, the field went with the focus the pick left on
/// it: Orca read another control, and the next Tab started from there.
class _ModelMenu extends StatefulWidget {
  const _ModelMenu({
    required this.fieldKey,
    required this.value,
    required this.items,
    required this.hint,
    required this.onPicked,
  });

  final Key fieldKey;

  /// The model saved; null for none. Ignored while [items] is empty.
  final String? value;
  final List<DropdownMenuItem<String>> items;
  final String hint;

  /// Null: the menu waits (no items yet).
  final ValueChanged<String>? onPicked;

  @override
  State<_ModelMenu> createState() => _ModelMenuState();
}

class _ModelMenuState extends State<_ModelMenu> {
  /// What the field shows: the value it was built with, or the pick since.
  late String? _shown = widget.value;
  late bool _ready = widget.items.isNotEmpty;

  /// A new field when this changes.
  var _generation = 0;

  @override
  void didUpdateWidget(_ModelMenu old) {
    super.didUpdateWidget(old);
    final ready = widget.items.isNotEmpty;
    if (widget.value != _shown || ready != _ready) {
      _shown = widget.value;
      _ready = ready;
      _generation++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final picked = widget.onPicked;
    return KeyedSubtree(
      key: ValueKey(_generation),
      child: _menu(
        key: widget.fieldKey,
        value: _ready ? _shown : null,
        items: widget.items,
        hint: widget.hint,
        onChanged: picked == null
            ? null
            : (name) {
                if (name == null) return;
                // Shown already: the saved value coming back is no change.
                _shown = name;
                picked(name);
              },
      ),
    );
  }
}

/// The menus' dress: the settings fields', with the white chevron the dark
/// theme gives (grey 700 in the light one read at 1,2:1 on the field).
DropdownButtonFormField<String> _menu({
  required Key key,
  required String? value,
  required List<DropdownMenuItem<String>> items,
  required ValueChanged<String?>? onChanged,
  required String hint,
}) => DropdownButtonFormField<String>(
  key: key,
  initialValue: value,
  isExpanded: true,
  style: settingsInputText,
  dropdownColor: HudTheme.panel,
  iconEnabledColor: Colors.white70,
  decoration: settingsInputDecoration(hint: hint),
  disabledHint: Text(
    value ?? hint,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
  ),
  items: items,
  onChanged: onChanged,
);

/// Ollama's chat model: a menu of what it has installed that may chat.
class _OllamaModelMenu extends ConsumerWidget {
  const _OllamaModelMenu({required this.onShowOllamaModels});

  final VoidCallback? onShowOllamaModels;

  /// Every installed model but an embedding one: a model whose
  /// capabilities Ollama gave and that lacks «completion». An empty list
  /// means Ollama said nothing (an older Ollama, a failed `/api/show`), and
  /// such a model stays.
  static bool _mayChat(OllamaInstalledModel m) =>
      m.capabilities.isEmpty || m.capabilities.contains('completion');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final up = ref.watch(
      enginesLiveProvider.select(
        (l) => l.valueOrNull?.isUp(LocalAiBackend.ollama),
      ),
    );
    final installed = ref.watch(ollamaInventoryProvider).valueOrNull;
    final saved = ref.watch(
      extendedSettingsProvider.select((s) => s.ollamaModelName?.trim() ?? ''),
    );

    final String? note;
    var items = <DropdownMenuItem<String>>[];
    String? value;
    if (up == false) {
      note = context.l10n.emOllamaDown;
    } else if (up == null || installed == null) {
      note = context.l10n.emReadingOllama;
    } else {
      final chat = [
        for (final m in installed)
          if (_mayChat(m)) m.name,
      ];
      // The saved one as Ollama lists it: «qwen3» is «qwen3:latest».
      final all = {for (final m in installed) m.name};
      final match = saved.isEmpty
          ? null
          : [
              ...chat,
              ...all,
            ].where((n) => ModelCatalog.isInstalled(saved, {n})).firstOrNull;
      items = [
        if (saved.isNotEmpty && match == null)
          DropdownMenuItem<String>(
            key: ValueKey('ollama-model.item.$saved'),
            value: saved,
            child: _modelItem(saved, shown: context.l10n.emNotInstalled(saved)),
          ),
        for (final name in {...chat, ?match})
          DropdownMenuItem<String>(
            key: ValueKey('ollama-model.item.$name'),
            value: name,
            child: _modelItem(name),
          ),
      ];
      value = saved.isEmpty ? null : (match ?? saved);
      note = chat.isEmpty ? context.l10n.emNoChatModel : null;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ModelMenu(
          fieldKey: const ValueKey('ollama-model.menu'),
          value: value,
          items: items,
          hint: saved.isEmpty ? context.l10n.emChooseModel : saved,
          onPicked: items.isEmpty
              ? null
              : (name) {
                  if (name == saved) return;
                  final s = ref.read(extendedSettingsProvider);
                  ref
                      .read(extendedSettingsProvider.notifier)
                      .setSettings(s.copyWith(ollamaModelName: name));
                },
        ),
        if (note != null) _Note(note),
        // Dove stanno i modelli lo decide il servizio di Ollama. Prima c'era
        // un campo «Cartella dei modelli»: finiva solo in OLLAMA_MODELS di
        // `ollama pull`, un client del servizio, e la cartella restava
        // vuota. Si dice com'è, invece (era in «Modelli», sparita col
        // mazzo dei motori).
        _Note(context.l10n.emOllamaFolder),
        if (onShowOllamaModels != null) ...[
          const SizedBox(height: 6),
          SettingsAction(
            key: const ValueKey('engine.allModels'),
            label: context.l10n.emAllModels,
            icon: AppIcons.library,
            weight: ActionWeight.quiet,
            onPressed: onShowOllamaModels,
          ),
        ],
      ],
    );
  }
}

/// Personalizzato: its address, then the models its server lists.
class _CustomModel extends ConsumerWidget {
  const _CustomModel({
    required this.address,
    required this.addressError,
    required this.onSaveAddress,
    required this.onAddressEdited,
  });

  final TextEditingController? address;
  final String? addressError;
  final VoidCallback? onSaveAddress;
  final VoidCallback? onAddressEdited;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(
      extendedSettingsProvider.select((s) => s.ollamaEndpoint?.trim() ?? ''),
    );
    final typed = address;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // L'etichetta sopra, in un Text suo: MergeSemantics la rimette nel
        // nodo del campo, che si annuncia «Indirizzo» e non col suggerimento.
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.l10n.emAddress, style: SettingsText.fieldLabel),
              const SizedBox(height: 6),
              TextField(
                key: const ValueKey('custom.address'),
                controller: typed,
                onChanged: (_) => onAddressEdited?.call(),
                style: settingsInputText,
                decoration: settingsInputDecoration(
                  hint: 'http://127.0.0.1:8000',
                  errorText: addressError,
                ),
              ),
            ],
          ),
        ),
        if (typed != null)
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: typed,
            builder: (context, value, _) {
              final text = value.text.trim();
              final normalized =
                  EndpointValidator().validate(text).normalized ?? text;
              // «Salva» only for a new address: then it is the action of
              // the card, a change that is lost without it.
              if (normalized == saved) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SettingsAction(
                  key: const ValueKey('custom.save'),
                  label: context.l10n.commonSave,
                  icon: AppIcons.check,
                  weight: ActionWeight.primary,
                  onPressed: onSaveAddress,
                ),
              );
            },
          ),
        // Only the saved address is asked: an address typed halfway is
        // nobody's server yet.
        if (saved.isNotEmpty) ...[
          const SizedBox(height: 14),
          _ServerModels(url: saved),
        ],
      ],
    );
  }
}

/// The models the server at [url] lists, as a menu; a field for the name
/// when it lists none.
class _ServerModels extends ConsumerWidget {
  const _ServerModels({required this.url});

  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listed = ref.watch(ollamaAvailableModelsProvider(url));
    // Whether the server answers: what customEngineLiveProvider says. In
    // use, that is the engines' probe, read here at its source: one round
    // sooner than through it.
    final inUse = ref.watch(
      extendedSettingsProvider.select(
        (s) => LocalAiPresets.parse(s.aiBackendPreset) == LocalAiBackend.custom,
      ),
    );
    final ProviderListenable<bool?> answering = inUse
        ? enginesLiveProvider.select(
            (l) => l.valueOrNull?.up[LocalAiBackend.custom],
          )
        : customEngineLiveProvider.select((v) => v.valueOrNull);
    final answers = ref.watch(answering);
    // A server that comes up is asked again, once per coming up: the list
    // is kept for the app's life and never asks again by itself, and one
    // read while it was down stayed empty. The listener is outside the
    // build: «up» comes when the probe's future completes.
    ref.listen<bool?>(answering, (previous, next) {
      if (next != true || previous == true) return;
      final models = ollamaAvailableModelsProvider(url);
      if (ref.read(models).valueOrNull?.isEmpty ?? false) {
        // Asked now, not at the next read: the menu is there a frame
        // sooner.
        ref.invalidate(models);
        ref.read(models);
      }
    });
    final chosen = ref.watch(
      extendedSettingsProvider.select((s) => s.customModelName?.trim() ?? ''),
    );
    final names = [
      for (final m in listed.valueOrNull ?? const <OllamaModel>[]) m.name,
    ];
    final label = Text(
      context.l10n.emServerModels,
      style: SettingsText.fieldLabel,
    );
    if (listed.hasValue && names.isEmpty) {
      // The label and the note over the field, in its node: Orca hears the
      // field as «Modelli del server», and why a name is asked, as the
      // address field above it.
      return MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label,
            const SizedBox(height: 6),
            _Note(
              answers == false
                  ? context.l10n.emServerDown
                  : context.l10n.emServerNoList,
            ),
            const SizedBox(height: 8),
            _FreeModelName(initial: chosen),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label,
        const SizedBox(height: 6),
        if (!listed.hasValue)
          _Note(context.l10n.emReadingServer)
        else
          _serverMenu(context, ref, names, chosen),
      ],
    );
  }

  Widget _serverMenu(
    BuildContext context,
    WidgetRef ref,
    List<String> names,
    String chosen,
  ) {
    final listed = chosen.isEmpty || names.contains(chosen);
    return _ModelMenu(
      fieldKey: const ValueKey('custom-model.menu'),
      value: chosen.isEmpty ? null : chosen,
      hint: context.l10n.emChooseModel,
      items: [
        if (!listed)
          DropdownMenuItem<String>(
            key: ValueKey('custom-model.item.$chosen'),
            value: chosen,
            child: _modelItem(chosen, shown: context.l10n.emNotListed(chosen)),
          ),
        for (final name in names)
          DropdownMenuItem<String>(
            key: ValueKey('custom-model.item.$name'),
            value: name,
            child: _modelItem(name),
          ),
      ],
      onPicked: (name) {
        if (name == chosen) return;
        final s = ref.read(extendedSettingsProvider);
        ref
            .read(extendedSettingsProvider.notifier)
            .setSettings(s.copyWith(customModelName: name));
      },
    );
  }
}

/// The model's name typed by hand, for a server that lists none, saved as
/// Personalizzato's model by Enter and also when the field is left: by Tab,
/// or by a click anywhere else, before what it presses runs.
///
/// Before, only Enter wrote it: a name typed then «Prova la connessione»
/// (which tested the old one), «Usa questo motore» (which, on a first
/// setup, left Personalizzato «non configurato»), a small card (which took
/// this card away) or another page lost it in silence. An empty field
/// saves nothing: no server takes «».
class _FreeModelName extends ConsumerStatefulWidget {
  const _FreeModelName({required this.initial});

  final String initial;

  @override
  ConsumerState<_FreeModelName> createState() => _FreeModelNameState();
}

class _FreeModelNameState extends ConsumerState<_FreeModelName> {
  late final _controller = TextEditingController(text: widget.initial);
  final _focus = FocusNode(debugLabel: 'custom-model.free');

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  /// Left by Tab, or by a click the platform unfocuses on. Not once the
  /// field is gone: its focus changes after it.
  void _onFocus() {
    if (!_focus.hasFocus && mounted) _save();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    final s = ref.read(extendedSettingsProvider);
    if (s.customModelName?.trim() == name) return;
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(s.copyWith(customModelName: name));
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_onFocus)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A click elsewhere saves at its press, before its release runs the
    // button: the field keeps its platform's own focus behaviour (on
    // Linux the click unfocuses it, on a phone it does not).
    return TapRegion(
      onTapOutside: (_) {
        if (_focus.hasFocus) _save();
      },
      child: TextField(
        key: const ValueKey('custom-model.free'),
        controller: _controller,
        focusNode: _focus,
        style: settingsInputText,
        decoration: settingsInputDecoration(hint: 'es. gpt-oss:20b, poi Invio'),
        onSubmitted: (_) => _save(),
      ),
    );
  }
}
