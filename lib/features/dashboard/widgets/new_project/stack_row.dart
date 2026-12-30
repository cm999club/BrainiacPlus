import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/host_os.dart';
import '../../../../core/platform/package_service.dart';
import '../../../../core/platform/system_install.dart';
import '../../../../core/project_recipes/catalogue.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/services/toolchain_probe.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/widgets/install/system_install_flow.dart';
import '../../services/buildable_recipes.dart';
import '../hud/hud_theme.dart';
import 'recipe_l10n.dart';
import '../../../../core/services/stack_logo.dart';
import '../../../../core/widgets/stack_mark.dart';

/// The tools a recipe needs, probed (with the version when it asks a
/// minimum). Invalidated by «Ricontrolla».
final recipeToolsProvider = FutureProvider.family<List<ToolCheck>, String>((
  ref,
  recipeId,
) async {
  final recipe = recipeById(recipeId);
  if (recipe == null) return const [];
  final probe = ref.watch(toolchainProbeProvider);
  return [
    for (final r in recipe.requires) await probe.check(r.tool, min: r.min),
  ];
});

/// Whether Docker is here, for the PostgreSQL option.
final dockerCheckProvider = FutureProvider<ToolCheck>(
  (ref) => ref.watch(toolchainProbeProvider).check('docker'),
);

/// How the wizard installs a missing toolchain: one `apt install` for the
/// whole list, through polkit's own dialog. A seam so tests never reach apt.
final packageInstallerProvider =
    Provider<Future<PackageActionResult> Function(List<String>)>(
      (ref) => PackageService().installPackages,
    );

/// An apt install is running from some stack row. Rows that share a missing
/// tool must not start a second one beside it: apt takes one lock, and the
/// second polkit dialog would only confuse.
final aptInstallRunningProvider = StateProvider<bool>((ref) => false);

/// A small fact about a stack or a plan: «Consigliato», «flutter 3.50 ✓».
class PlanTag extends StatelessWidget {
  final String text;

  /// For a warning; null = the quiet grey.
  final Color? color;
  const PlanTag(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: (color ?? Colors.white).withValues(
        alpha: color == null ? 0.06 : 0.14,
      ),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: TextStyle(color: color ?? Colors.white70, fontSize: 11),
    ),
  );
}

/// One stack: radio, label, blurb, badges, and its tools as probed. A
/// stack whose tools are missing is greyed out and says how to get them: a
/// command to copy and, when apt has every missing tool, «Installa (apt)».
class StackRow extends ConsumerStatefulWidget {
  final Recipe recipe;
  final bool selected;
  final VoidCallback onTap;

  const StackRow({
    super.key,
    required this.recipe,
    required this.selected,
    required this.onTap,
  });

  @override
  ConsumerState<StackRow> createState() => _StackRowState();
}

class _StackRowState extends ConsumerState<StackRow> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  bool _installing = false;

  /// What the last install attempt ended with, until the tools or a new
  /// «Ricontrolla» say otherwise.
  String? _note;

  Recipe get _recipe => widget.recipe;

  void _recheck() {
    ref.read(toolchainProbeProvider).clear();
    ref.invalidate(recipeToolsProvider);
    ref.invalidate(missingKindsProvider);
    ref.invalidate(buildableRecipesProvider);
  }

  /// What one click runs to bring everything that is missing, one recipe
  /// per package manager, or null when the app can't bring all of it here
  /// (a half install helps nobody, and a tool that is only too old isn't
  /// fixed by installing it again).
  List<InstallRecipe>? _recipesFor(List<ToolCheck> missing) {
    if (missing.isEmpty || missing.any((t) => t.state != ToolState.missing)) {
      return null;
    }
    final ids = [for (final t in missing) t.tool];
    final installer = ref.read(systemInstallerProvider);
    final recipes = switch (installer.recipeFor(ids)) {
      final InstallRecipe one => [one],
      null => installRecipesFor(ids, _os),
    };
    if (recipes == null) return null;
    return recipes.every((r) => installer.unavailableReason(r) == null)
        ? recipes
        : null;
  }

  HostOs get _os => ref.read(hostOsProvider);

  /// How to get a missing tool here: on Linux the hint of its spec, on a
  /// Mac or on Windows the command of this system, never an apt line.
  String _hint(ToolCheck t) {
    if (_os == HostOs.linux) return t.installHint;
    final r = installRecipeFor(t.tool, _os);
    return r?.command ?? r?.url ?? t.installHint;
  }

  /// apt alone keeps the words the wizard always had for it.
  static bool _aptOnly(List<InstallRecipe> recipes) =>
      recipes.every((r) => r.via == InstallVia.apt);

  String _installLabel(List<InstallRecipe> recipes) {
    if (_aptOnly(recipes)) return _t.nppInstallApt;
    final manager = installManagerName(recipes.first.via);
    return recipes.length > 1 || manager.isEmpty
        ? _t.commonInstall
        : _t.sysInstallVia(manager);
  }

  Future<bool> _confirm(List<InstallRecipe> recipes, List<String> toolIds) =>
      roomConfirm(
        context,
        dialogKey: const ValueKey('np.install-dialog'),
        icon: AppIcons.download,
        title: _aptOnly(recipes)
            ? _t.nppAptTitle
            : _t.sysInstallTitle(toolIds.join(', ')),
        body: _aptOnly(recipes) ? _t.nppAptBody : _t.sysInstallBody,
        detail: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final r in recipes)
                if (r.via == InstallVia.download)
                  Text(r.command ?? '')
                else
                  for (final p in r.packages) Text('• $p'),
            ],
          ),
        ),
        keepKey: const ValueKey('np.install-cancel'),
        keepLabel: _t.commonCancel,
        go: RoomAction(
          key: const ValueKey('np.install-confirm'),
          label: _t.commonInstall,
          tone: RoomActionTone.primary,
          onPressed: () {},
        ),
      );

  /// Asks, installs through polkit, then looks again: the stack becomes
  /// selectable only if the probe finds the tools, never on the install's
  /// word alone.
  Future<void> _install(
    List<InstallRecipe> recipes,
    List<String> toolIds,
  ) async {
    if (!await _confirm(recipes, toolIds) || !mounted) return;
    final running = ref.read(aptInstallRunningProvider.notifier);
    if (running.state) return;
    running.state = true;
    setState(() {
      _installing = true;
      _note = null;
    });
    var result = const PackageActionResult(ok: true, message: '');
    try {
      for (final r in recipes) {
        result = r.via == InstallVia.apt
            ? await ref.read(packageInstallerProvider)(r.packages)
            : await ref.read(systemInstallerProvider).run(r);
        if (!result.ok) break;
      }
    } catch (e) {
      result = PackageActionResult(
        ok: false,
        message: _t.nppInstallFailed('$e'),
      );
    } finally {
      running.state = false;
    }
    if (!mounted) return;
    if (!result.ok) {
      setState(() {
        _installing = false;
        _note = result.cancelled ? _t.nppInstallCancelled : result.message;
      });
      return;
    }
    _recheck();
    List<ToolCheck> after;
    try {
      after = await ref.read(recipeToolsProvider(_recipe.id).future);
    } catch (_) {
      after = const [];
    }
    if (!mounted) return;
    setState(() {
      _installing = false;
      _note = _afterInstall(after);
    });
  }

  /// What to tell when the install went through: null if the tools are
  /// there now.
  String? _afterInstall(List<ToolCheck> after) {
    final gone = [
      for (final t in after)
        if (t.state == ToolState.missing) t.tool,
    ];
    if (gone.isNotEmpty) {
      return gone.length == 1
          ? _t.nppInstalledMissing1(gone.first)
          : _t.nppInstalledMissingN(gone.join(', '));
    }
    for (final t in after) {
      if (t.state == ToolState.tooOld) {
        return _t.nppInstalledTooOld(
          '${t.tool}${t.found == null ? '' : ' ${t.found}'}',
          '${t.need}',
        );
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final recipe = _recipe;
    final selected = widget.selected;
    final probe = ref.watch(recipeToolsProvider(recipe.id));
    // Looking (again, after «Ricontrolla», too): not a row to pick yet.
    final probing = probe.isLoading;
    final failed = probe.hasError && !probing;
    final tools = failed ? null : probe.valueOrNull;
    final missing = [
      for (final t in tools ?? const <ToolCheck>[])
        if (!t.ok) t,
    ];
    final usable = tools != null && missing.isEmpty && !probing;
    final network = recipe.steps.any((s) => s.network);
    final recipes = _recipesFor(missing);
    final busy = ref.watch(aptInstallRunningProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected
            ? HudTheme.accent.withValues(alpha: 0.12)
            : Colors.white.withValues(alpha: 0.03),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(7),
          side: BorderSide(
            color: selected
                ? HudTheme.accent
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: InkWell(
          key: ValueKey('np.stack.${recipe.id}'),
          borderRadius: BorderRadius.circular(7),
          onTap: usable ? widget.onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected ? AppIcons.check : AppIcons.toggleOff,
                  size: 16,
                  color: selected ? HudTheme.accent : Colors.white70,
                ),
                const SizedBox(width: 10),
                StackMark(recipeLogo(recipe), size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recipe.labelIn(_t),
                        style: TextStyle(
                          color: usable ? Colors.white : Colors.white70,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        recipe.blurbIn(_t),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (recipe.recommended) PlanTag(_t.nppRecommended),
                          if (recipe.alpha)
                            PlanTag(_t.nppAlpha, color: HudTheme.amber)
                          else if (recipe.experimental || !recipe.verified)
                            PlanTag(_t.nppExperimental),
                          if (network) PlanTag(_t.nppDownloads),
                          for (final t in tools ?? const <ToolCheck>[])
                            PlanTag(
                              '${t.tool}${t.found == null ? '' : ' ${t.found}'} '
                              '${t.ok ? '✓' : '✕'}',
                            ),
                          if (probing)
                            const SizedBox(
                              key: ValueKey('np.stack-probing'),
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                        ],
                      ),
                      if (recipe.alpha) ...[
                        const SizedBox(height: 6),
                        Text(
                          _t.nppAlphaNote,
                          key: ValueKey('np.alpha.${recipe.id}'),
                          style: const TextStyle(
                            color: HudTheme.amber,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      if (failed) ...[
                        const SizedBox(height: 6),
                        Text(
                          _t.npbToolsFailed,
                          key: ValueKey('np.probe-error.${recipe.id}'),
                          style: const TextStyle(
                            color: HudTheme.amber,
                            fontSize: 12,
                          ),
                        ),
                        TextButton(
                          key: ValueKey('np.recheck.${recipe.id}'),
                          onPressed: _recheck,
                          child: Text(_t.wzRecheck),
                        ),
                      ],
                      if (missing.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        for (final t in missing)
                          Text(
                            t.state == ToolState.tooOld
                                ? _t.nppTooOld(
                                    t.tool,
                                    '${t.found}',
                                    '${t.need}',
                                    _hint(t),
                                  )
                                : _t.nppMissing(t.tool, _hint(t)),
                            key: ValueKey('np.missing.${recipe.id}.${t.tool}'),
                            style: const TextStyle(
                              color: HudTheme.amber,
                              fontSize: 12,
                            ),
                          ),
                        if (_note != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              _note!,
                              key: ValueKey('np.install-note.${recipe.id}'),
                              maxLines: 6,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: HudTheme.amber,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (recipes != null)
                              TextButton.icon(
                                key: const ValueKey('np.install-apt'),
                                onPressed: busy
                                    ? null
                                    : () => _install(recipes, [
                                        for (final t in missing) t.tool,
                                      ]),
                                icon: _installing
                                    ? const SizedBox(
                                        key: ValueKey('np.installing'),
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(AppIcons.download, size: 14),
                                label: Text(_installLabel(recipes)),
                              ),
                            TextButton(
                              onPressed: () => Clipboard.setData(
                                ClipboardData(
                                  text: missing.map(_hint).join('\n'),
                                ),
                              ),
                              child: Text(_t.nppCopyCommand),
                            ),
                            TextButton(
                              key: ValueKey('np.recheck.${recipe.id}'),
                              onPressed: () {
                                setState(() => _note = null);
                                _recheck();
                              },
                              child: Text(_t.wzRecheck),
                            ),
                          ],
                        ),
                      ],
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
}
