import '../../../../core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Why «Crea progetto» is off, in one sentence — or null when nothing is in
/// the way. The first failing condition wins, in the order the user can fix
/// them: the plan itself, the stack's tools, the name, the port. A folder of
/// projects that is missing is not in the way: «Crea progetto» makes it.
///
/// The button is enabled exactly when this is null, so the wizard never
/// shows a dead button without saying what it waits for.
///
/// Plain values only (no providers, no disk): [folder] is the project's
/// folder name.
String? createBlockedReason({
  /// There is a name to make a folder of. Without one there is no plan to
  /// wait for, and «sto preparando» would never end.
  bool hasName = true,
  required bool planBuilt,

  /// The stack's tools are still being looked up, or the look-up failed.
  bool toolsPending = false,
  bool toolsFailed = false,

  /// Every tool of the stack that is not usable: missing or too old.
  required List<ToolCheck> unusableTools,
  required bool nameCheckPending,
  required bool folderExists,
  required String folder,
  required bool needsPort,
  required int? port,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (!hasName) return t.npbName;
  if (!planBuilt) return t.npbPlan;
  if (toolsPending) return t.npbTools;
  if (toolsFailed) return t.npbToolsFailed;
  final tools = _toolsReason(unusableTools, t);
  if (tools != null) return tools;
  if (nameCheckPending) return t.npbNameCheck;
  if (folderExists) return t.npbExists(folder);
  if (needsPort && port == null) return t.npbPort;
  return null;
}

/// What to say about the tools that are not usable: the missing ones first
/// (installing is the bigger step), else the first that is too old.
String? _toolsReason(List<ToolCheck> unusable, AppLocalizations l) {
  final missing = [
    for (final t in unusable)
      if (t.state == ToolState.missing) t.tool,
  ];
  if (missing.length == 1) {
    return l.npbMissing1(missing.first);
  }
  if (missing.length > 1) {
    final last = missing.last;
    final head = missing.sublist(0, missing.length - 1).join(', ');
    return l.npbMissingN(head, last);
  }
  for (final t in unusable) {
    if (t.state == ToolState.tooOld) {
      final found = t.found == null ? '' : ' ${t.found}';
      final need = t.need == null ? '' : l.npbNeed(t.need!);
      return l.npbTooOld(t.tool, found, need);
    }
  }
  return null;
}
