import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../machine/cache_cleaner.dart';
import '../../machine/machine_format.dart';
import 'machine_page.dart';
import '../../../../core/l10n/l10n.dart';

/// Le cartelle della cache della persona, dalla più pesante. «Svuota» ne cancella una
/// sola, dopo una domanda che dice quanto spazio torna.
class DiskCacheCard extends StatefulWidget {
  final CacheCleaner cleaner;

  const DiskCacheCard({super.key, required this.cleaner});

  @override
  State<DiskCacheCard> createState() => _DiskCacheCardState();
}

class _DiskCacheCardState extends State<DiskCacheCard> {
  List<CacheEntry>? _entries;
  String? _error;
  String? _busy;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await widget.cleaner.list();
      if (mounted) setState(() => _entries = list);
    } catch (e) {
      if (mounted) {
        setState(() => _error = context.l10n.machineCacheReadFailed('$e'));
      }
    }
  }

  Future<void> _confirmClear(CacheEntry entry) async {
    // Il guscio condiviso dei dialoghi (core/widgets/dialogs): la guardia
    // `shared_dialog_guard_test` non ammette un AlertDialog nudo qui.
    final confirmed = await roomConfirm(
      context,
      title: context.l10n.machineCacheClearTitle(entry.name),
      body: context.l10n.machineCacheClearBody(_size(entry.bytes)),
      go: RoomAction(
        key: const ValueKey('disk.cache.confirm'),
        label: context.l10n.machineCacheClear,
        icon: AppIcons.clear,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = entry.name);
    final result = await widget.cleaner.clear(entry);
    if (!mounted) return;
    setState(() => _busy = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.ok
              ? context.l10n.machineCacheCleared(
                  entry.name,
                  _size(result.freedBytes),
                )
              : context.l10n.machineCacheClearFailed(
                  entry.name,
                  '${result.error}',
                ),
        ),
      ),
    );
    await _load();
  }

  static String _size(int bytes) => itBytesFromMB(bytes / (1024 * 1024));

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return MachineSection(
      title: context.l10n.machineCacheTitle,
      child: MachinePanel(
        child: _error != null
            ? Text(_error!, style: TextStyle(color: MachineText.primary))
            : entries == null
            ? const Center(child: CircularProgressIndicator())
            : entries.isEmpty
            ? Text(
                context.l10n.machineCacheEmpty,
                style: TextStyle(color: MachineText.muted),
              )
            : Column(
                children: [
                  for (final e in entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              e.name,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: MachineText.primary),
                            ),
                          ),
                          Text(
                            _size(e.bytes),
                            style: TextStyle(
                              color: MachineText.muted,
                              fontFeatures: MachineText.tabular,
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton.icon(
                            key: ValueKey('disk.cache.clear.${e.name}'),
                            onPressed: _busy != null
                                ? null
                                : () => _confirmClear(e),
                            icon: _busy == e.name
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(AppIcons.clear, size: 15),
                            label: Text(context.l10n.machineCacheClear),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
