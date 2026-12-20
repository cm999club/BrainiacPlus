import 'dart:convert';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/graph/source_changes.dart';
import '../../../../core/graph/source_changes_provider.dart';
import '../../../../core/project_recipes/app_type.dart';
import '../../../../core/project_recipes/catalogue.dart';
import '../../../../core/project_recipes/plan_recipe.dart'
    show isValidRecipeSlug;
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/services/manifest_form.dart';
import '../../../../core/services/port_allocator.dart';
import '../../../../core/services/project_kind.dart';
import '../../../../core/services/project_manifest.dart';
import '../../../../core/services/stack_detector.dart';
import '../../../../core/services/toolchain_probe.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/adopt_stack_card.dart';
import 'identity_section.dart';
import 'panel_chrome.dart';
import 'settings_fields.dart';
import 'settings_form.dart';
import 'settings_form_body.dart';
import 'settings_stack_card.dart';
import 'settings_without_manifest.dart';
import 'unsaved_edits.dart';

/// Editor for `.brainiac/project.json` — how the project runs: the commands
/// «Avvia», «Compila», «Test», «Verifica» and «Pulisci», its port, the
/// address «Apri nel browser» opens, the devices it targets, and whether
/// «Primi passi» is done. Above the form a read-only card says what the
/// project is and whether this machine has the tools it needs.
/// Frame-less: lives inside a docked or floating panel that supplies the
/// title bar.
///
/// Commands are shown with the project's port as `{port}` and written back
/// with the number, so changing «Porta» changes every place a command used
/// it. What the form edits is a draft; the file only changes on «Salva».
/// The draft is never replaced under the user's hands: when the file
/// changes while the form has unsaved edits, the form keeps them and says
/// the file moved on.
///
/// A project without a `project.json` gets «Usa questi comandi», the same
/// adoption the dashboard offers.
class ProjectSettingsPanel extends ConsumerStatefulWidget {
  final String projectPath;

  /// Called after a write that reached the disk (a save, an adoption), so
  /// whoever shows the commands elsewhere can read them again.
  final VoidCallback? onSaved;

  /// Looks for the tools a project needs; the app's own by default.
  final ToolchainProbe? probe;

  /// Recognises the stack of a folder; [detectStack] by default.
  final DetectedStack? Function(String projectPath)? detect;

  /// Whether 127.0.0.1:port can be taken right now; [canBindLoopback] by
  /// default. Asked only for a port the project does not already have.
  final Future<bool> Function(int port)? portFree;

  /// The ports other projects' manifests claim (`portsInManifests`): taken
  /// whether or not a server is up on them right now.
  final Set<int> claimedPorts;

  /// Told whether the panel holds edits the file does not have (see
  /// [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  const ProjectSettingsPanel({
    super.key,
    required this.projectPath,
    this.onSaved,
    this.probe,
    this.detect,
    this.portFree,
    this.claimedPorts = const {},
    this.dirty,
  });

  @override
  ConsumerState<ProjectSettingsPanel> createState() =>
      _ProjectSettingsPanelState();
}

class _ProjectSettingsPanelState extends ConsumerState<ProjectSettingsPanel>
    with ReportsUnsavedEdits<ProjectSettingsPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  final _fields = SettingsControllers();

  /// The manifest as last read from or written to the disk, and its
  /// canonical text; null when the project has none (or none readable).
  ProjectManifest? _manifest;
  String? _diskKey;

  /// `project.json` exists and is not a manifest this version understands.
  bool _unreadable = false;

  /// The stack the folder says it is: of an adopted project, or the one to
  /// offer when there is no manifest.
  DetectedStack? _detected;

  /// Without a manifest: the stack «Usa questi comandi» would adopt.
  DetectedStack? _offer;

  Set<String> _targets = {};
  bool _onboarded = false;

  /// The answer to «can this port be taken», for [_checkedPort]; null while
  /// the question is open.
  int? _checkedPort;
  bool? _checkedFree;

  Map<String, ToolCheck> _tools = {};
  int _toolsGeneration = 0;

  bool _redetectRan = false;
  DetectedStack? _redetected;

  bool _justSaved = false;
  bool _saveFailed = false;
  bool _busy = false;

  /// The file changed on disk while the form held unsaved edits. It holds
  /// while they do: once the form says what the file says (or is saved, or
  /// reloaded), the notice goes.
  bool _fileMoved = false;

  /// «Ripristina» left the commands with `{slug}` as they were: the folder's
  /// name is not one a command may carry.
  bool _slugInvalid = false;

  void Function()? _stopListening;
  AppLifecycleListener? _lifecycle;

  DetectedStack? Function(String) get _detect => widget.detect ?? detectStack;

  @override
  void initState() {
    super.initState();
    _load();
    _stopListening = ref.read(sourceChangesProvider).listen(_onSourceChange);
    _lifecycle = AppLifecycleListener(onResume: _checkDisk);
  }

  @override
  void didUpdateWidget(ProjectSettingsPanel old) {
    super.didUpdateWidget(old);
    if (old.projectPath != widget.projectPath) {
      _justSaved = _saveFailed = _fileMoved = false;
      _load();
    } else if (!setEquals(old.claimedPorts, widget.claimedPorts)) {
      // Another project may have let go of the port in the field: it was
      // refused without asking, so it has to be asked about now.
      _askAboutPort();
    }
  }

  @override
  void dispose() {
    _stopListening?.call();
    _lifecycle?.dispose();
    _fields.dispose();
    super.dispose();
  }

  // ── Reading the disk ──────────────────────────────────────────────────

  static String _keyOf(ProjectManifest m) => jsonEncode(m.toJson());

  /// Reads the project's files again and starts the form over from them.
  /// The first time, and again when the file moved under a form with no
  /// edits or «Ricarica dal file» threw the draft away. What «Rileva di
  /// nuovo» put in the form goes with it, and so does its card.
  void _load() {
    final path = widget.projectPath;
    final m = ProjectManifest.load(path);
    _manifest = m;
    _diskKey = m == null ? null : _keyOf(m);
    _unreadable = m == null && ProjectManifest.fileFor(path).existsSync();
    _checkedPort = null;
    _checkedFree = null;
    _slugInvalid = false;
    _redetectRan = false;
    _redetected = null;
    _detected = _detect(path);
    _offer = m == null ? adoptableStack(path, detect: (_) => _detected) : null;
    if (m != null) _seed(m);
    _loadTools(_requirementsOf(m));
  }

  /// Puts [m] in the form.
  void _seed(ProjectManifest m) {
    _fields.seed(m);
    _targets = {...m.targets};
    _onboarded = m.onboarded;
  }

  void _onSourceChange(SourceChange change) {
    final file = ProjectManifest.fileFor(widget.projectPath).path;
    final concerned = change.folder
        ? change.concerns(widget.projectPath)
        : p.equals(p.normalize(change.path), p.normalize(file));
    if (concerned) _checkDisk();
  }

  /// Someone else may have written `project.json`: a form with no edits
  /// follows it, one with edits keeps them and says so.
  void _checkDisk() {
    if (!mounted) return;
    final m = ProjectManifest.load(widget.projectPath);
    final key = m == null ? null : _keyOf(m);
    final unreadable =
        m == null && ProjectManifest.fileFor(widget.projectPath).existsSync();
    if (key == _diskKey && unreadable == _unreadable) return;
    if (_manifest == null || !hasUnsavedEdits) {
      setState(() {
        _justSaved = _saveFailed = _fileMoved = false;
        _load();
      });
      return;
    }
    setState(() {
      // The edits are measured against the file as it is now — none at all
      // when it went away or cannot be read, so they stay to save.
      _diskKey = key;
      // The fields the form does not edit follow the file.
      if (m != null) {
        _manifest = m;
        // The project's port may have moved under the one in the field.
        _askAboutPort();
      }
      _fileMoved = true;
    });
  }

  // ── The tools ─────────────────────────────────────────────────────────

  List<ToolReq> _requirementsOf(ProjectManifest? m) {
    final kind = m?.kind ?? _detected?.kind;
    final recipe = m == null ? null : recipeById(m.recipe);
    if (recipe != null) return recipe.requires;
    final tool = kind == null ? null : requiredToolFor(kind);
    return tool == null ? const [] : [ToolReq(tool)];
  }

  Future<void> _loadTools(List<ToolReq> requires) async {
    final generation = ++_toolsGeneration;
    _tools = {};
    // Past this, setState is allowed even when the caller is initState or
    // a setState itself.
    await Future<void>.value();
    if (!mounted || generation != _toolsGeneration) return;
    final ToolchainProbe probe =
        widget.probe ?? ref.read(toolchainProbeProvider);
    final found = <String, ToolCheck>{};
    for (final r in requires) {
      try {
        found[r.tool] = await probe.check(r.tool, min: r.min);
      } catch (_) {
        // Left out: the row keeps waiting rather than claiming a state.
      }
    }
    if (!mounted || generation != _toolsGeneration) return;
    setState(() => _tools = found);
  }

  // ── The form ──────────────────────────────────────────────────────────

  SettingsEval _evaluate() => evaluateSettings(
    base: _manifest!,
    fields: _fields,
    targets: _targets,
    onboarded: _onboarded,
    claimedPorts: widget.claimedPorts,
    checkedPort: _checkedPort,
    checkedFree: _checkedFree,
    l10n: context.l10n,
  );

  /// The form differs from the file, or cannot even be turned into a
  /// manifest (it was edited into something wrong). That is the dirty notion
  /// — what the guard that asks before the panel closes reads; whether
  /// «Salva» is on is [_evaluate]'s `writable` besides.
  @override
  bool get hasUnsavedEdits {
    if (_manifest == null) return false;
    final m = _evaluate().manifest;
    return m == null || _keyOf(m) != _diskKey;
  }

  void _edited() => setState(() => _justSaved = false);

  void _portEdited() {
    final port = parsePortField(_fields.port.text).port;
    // An answer is for the port it was asked about, not for the next one.
    if (port != _checkedPort) {
      _checkedPort = null;
      _checkedFree = null;
    }
    _askAboutPort();
    _edited();
  }

  /// Asks whether the port in the field can be taken — unless it is the
  /// project's own (its server may be running on it right now), one other
  /// services count on, or already answered.
  void _askAboutPort() {
    final port = parsePortField(_fields.port.text).port;
    if (port == null ||
        port == _manifest?.port ||
        reservedPorts.contains(port) ||
        widget.claimedPorts.contains(port) ||
        _checkedPort == port) {
      return;
    }
    _checkedPort = port;
    _checkedFree = null;
    final ask = widget.portFree ?? canBindLoopback;
    ask(port).then<bool>((free) => free, onError: (_) => true).then((free) {
      // An answer to a port the field no longer says is stale.
      if (!mounted || _checkedPort != port) return;
      setState(() => _checkedFree = free);
    });
  }

  void _toggleTarget(String id, bool on) => setState(() {
    on ? _targets.add(id) : _targets.remove(id);
    _justSaved = false;
  });

  // ── Saving ────────────────────────────────────────────────────────────

  void _save() {
    final m = _evaluate().manifest;
    if (m == null) return;
    try {
      m.save(widget.projectPath);
    } catch (_) {
      // Unsaved edits stay «to save» when the write failed.
      setState(() {
        _saveFailed = true;
        _justSaved = false;
      });
      return;
    }
    setState(() {
      _manifest = m;
      _diskKey = _keyOf(m);
      _unreadable = false;
      _checkedPort = null;
      _checkedFree = null;
      _seed(m);
      _justSaved = true;
      _saveFailed = false;
      _fileMoved = false;
      _slugInvalid = false;
      // What «Rileva di nuovo» found is in the file now: its card, which
      // says «Salva» would write it, has nothing left to say.
      _redetectRan = false;
      _redetected = null;
    });
    widget.onSaved?.call();
  }

  /// Puts the recipe's commands, address and devices in the form — as a
  /// draft, like any edit. The port stays: the one in the field, else the
  /// project's.
  ///
  /// `{slug}` is the folder's name, and a command runs in a shell: it is
  /// filled only when the name is one the wizard could have made
  /// ([isValidRecipeSlug]). Otherwise the commands with `{slug}` stay as
  /// they are, and the panel says so; the others are restored.
  void _restore() {
    final base = _manifest;
    final recipe = base == null ? null : recipeById(base.recipe);
    if (base == null || recipe == null) return;
    final slug = p.basename(widget.projectPath);
    final slugOk = isValidRecipeSlug(slug);
    var kept = false;
    final templates = {
      'run': recipe.run,
      'build': recipe.build,
      'test': recipe.test,
      'verify': recipe.verify,
      'clean': recipe.clean,
    };
    setState(() {
      for (final MapEntry(key: name, value: template) in templates.entries) {
        if (template != null && template.contains('{slug}') && !slugOk) {
          kept = true;
          continue;
        }
        _fields.commands[name]!.text =
            template?.replaceAll('{slug}', slug) ?? '';
      }
      _fields.open.text = recipe.openPath == null
          ? ''
          : 'http://127.0.0.1:{port}${recipe.openPath}';
      if (base.kind == ProjectKind.flutter) _targets = {...recipe.targets};
      _slugInvalid = kept;
      _justSaved = false;
      _saveFailed = false;
    });
  }

  /// «Ricarica dal file»: the draft goes, the form shows the file.
  void _reload() => setState(() {
    _justSaved = _saveFailed = _fileMoved = false;
    _load();
  });

  // ── Without a manifest ────────────────────────────────────────────────

  Future<void> _adopt() async {
    final stack = _offer;
    if (stack == null || _busy) return;
    setState(() => _busy = true);
    try {
      final port = stack.needsPort
          ? await ref.read(adoptPortProvider)(widget.projectPath)
          : null;
      if (!mounted) return;
      adoptStack(widget.projectPath, stack, port: port);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _saveFailed = true;
        });
      }
      return;
    }
    setState(() {
      _busy = false;
      _saveFailed = false;
      _justSaved = true;
      _fileMoved = false;
      _load();
    });
    widget.onSaved?.call();
  }

  /// «Rileva di nuovo»: looks at the folder again and puts what it finds in
  /// the form — as a draft, like «Ripristina»: the commands it found and,
  /// for a server, the address, with the port the form already has. What
  /// the folder does not say (a command the stack has none of) stays as the
  /// form had it, and nothing is written until «Salva».
  void _redetect() {
    final found = _detect(widget.projectPath);
    setState(() {
      _redetectRan = true;
      _redetected = found;
      if (found == null) return;
      final commands = {
        'run': found.run,
        'build': found.build,
        'test': found.test,
        'verify': found.verify,
        'clean': found.clean,
      };
      for (final MapEntry(key: name, value: command) in commands.entries) {
        if (command != null) _fields.commands[name]!.text = command;
      }
      if (found.shape == RunShape.server && found.needsPort) {
        _fields.open.text = 'http://127.0.0.1:{port}${found.openPath ?? '/'}';
      }
      _justSaved = false;
      _saveFailed = false;
    });
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final unsaved = hasUnsavedEdits;
    reportUnsavedEdits(unsaved);
    // The notice is about edits the file moved under: gone with them.
    if (!unsaved) _fileMoved = false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProjectPanelHeader(
          icon: AppIcons.settings,
          title: context.l10n.setTitle,
          hint: context.l10n.setSubtitle,
          trailing: _manifest == null
              ? null
              : IdentitySaveChip(unsaved: unsaved),
        ),
        if (_unreadable)
          IdentityNotice(
            key: Key('settings-unreadable'),
            text: context.l10n.setUnreadable,
          ),
        if (_fileMoved)
          SettingsFileMovedNotice(
            key: const Key('settings-file-moved'),
            onReload: _reload,
          ),
        if (_slugInvalid)
          IdentityNotice(
            key: Key('settings-slug-invalid'),
            text: context.l10n.setBadSlug('{slug}'),
          ),
        Expanded(
          child: _manifest == null ? _withoutManifest() : _withManifest(),
        ),
      ],
    );
  }

  Widget _withoutManifest() {
    final stack = _detected;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: SettingsWithoutManifest(
        detected: stack,
        stackCard: stack == null
            ? null
            : SettingsStackCard(
                type: stack.type.label,
                stack: stack.title,
                kind: stack.kind.label,
                shape: stack.shape.label,
                requires: _requirementsOf(null),
                checks: _tools,
              ),
        offer: _offer,
        busy: _busy,
        failed: _saveFailed,
        onAdopt: _adopt,
      ),
    );
  }

  Widget _withManifest() {
    final m = _manifest!;
    final e = _evaluate();
    final recipe = recipeById(m.recipe);
    final adopted = recipe == null;
    // The same two answers [hasUnsavedEdits] gives, from the evaluation this
    // build already made.
    final unsaved = e.manifest == null || _keyOf(e.manifest!) != _diskKey;
    final canSave = e.writable && unsaved;

    return ProjectPanelSaveShortcut(
      enabled: canSave,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: SettingsFormBody(
                stackCard: SettingsStackCard(
                  type:
                      AppType.values
                          .where((t) => t.name == m.type)
                          .firstOrNull
                          ?.label ??
                      m.type,
                  stack:
                      recipe?.label ??
                      _detected?.title ??
                      m.recipe.replaceFirst('adopted.', ''),
                  kind: m.kind.label,
                  shape: m.shape.label,
                  requires: _requirementsOf(m),
                  checks: _tools,
                  onRedetect: adopted ? _redetect : null,
                  redetected: _redetectRan,
                  found: _redetected,
                ),
                manifest: m,
                fields: _fields,
                eval: e,
                targets: _targets,
                onboarded: _onboarded,
                onEdited: _edited,
                onPortEdited: _portEdited,
                onTarget: _toggleTarget,
                onOnboarded: (on) => setState(() {
                  _onboarded = on;
                  _justSaved = false;
                }),
              ),
            ),
          ),
          IdentityFooter(
            child: ProjectPanelSaveBar(
              dirty: unsaved,
              canSave: canSave,
              justSaved: _justSaved,
              failedFile: _saveFailed ? 'project.json' : null,
              onSave: _save,
              leading: Tooltip(
                message: context.l10n.setResetTooltip,
                child: OutlinedButton.icon(
                  key: const Key('settings-restore'),
                  onPressed: adopted ? null : _restore,
                  icon: Icon(AppIcons.replay, size: 15),
                  label: Text(context.l10n.setReset),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
