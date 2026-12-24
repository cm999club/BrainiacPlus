// Le parole delle pagine della macchina nella lingua dell'interfaccia.
// `machine/` è Dart puro e tiene i nomi italiani (li legge anche
// l'esperto, che parla italiano): qui li si traduce per lo schermo.

import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/services/macos_metrics.dart' show kMacDataVolume;
import '../../machine/machine_format.dart';
import '../../machine/machine_part.dart';

extension MachinePartL10n on MachinePart {
  /// Il titolo della pagina («Processore»).
  String titleIn(BuildContext context) =>
      context.l10n.machinePartTitle(name, title);
}

/// [loadWord] nella lingua dell'interfaccia: le stesse fasce.
String loadWordIn(AppLocalizations l10n, double percent) {
  if (percent >= 85) return l10n.machineLoadLimit;
  if (percent >= 50) return l10n.machineLoadBusy;
  return l10n.machineLoadCalm;
}

/// [fillWord] nella lingua dell'interfaccia: le stesse fasce.
String fillWordIn(AppLocalizations l10n, double percent) {
  if (percent >= fillAlarm) return l10n.machineFillFull;
  if (percent >= fillAttention) return l10n.machineFillFilling;
  return l10n.machineFillRoomy;
}

/// [threadsFromPercent] nella lingua dell'interfaccia.
String threadsIn(AppLocalizations l10n, double percent) {
  final threads = percent / 100;
  return l10n.machineThreads(
    threads >= 10 ? '${threads.round()}' : itDecimal(threads),
  );
}

/// The name of a mounted disk for the person: the path, except for the
/// Mac's own disk, whose path (`/System/Volumes/Data`) says nothing.
String mountName(AppLocalizations t, String mountPoint) =>
    mountPoint == kMacDataVolume ? t.machineMacDisk : mountPoint;
