import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../settings/providers/extended_settings_provider.dart';
import '../../controllers/projects_provider.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Le cartelle in cui si cercano i progetti.
///
/// Erano due, fisse nel codice: «vedo solo i progetti di alcune cartelle».
/// Le due di default restano (sono la sandbox dell'assistente e ~/sviluppo);
/// le altre si aggiungono e tolgono da qui, e la scansione le segue subito.
class ProjectRootsSheet extends ConsumerStatefulWidget {
  const ProjectRootsSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1A1A24),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const ProjectRootsSheet(),
  );

  @override
  ConsumerState<ProjectRootsSheet> createState() => _ProjectRootsSheetState();
}

class _ProjectRootsSheetState extends ConsumerState<ProjectRootsSheet> {
  final _path = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final home = userHomeDir() ?? '';
    // Assoluta prima di tutto: «progetti» è $HOME/progetti, e si salva
    // così. Salvata relativa, la run su un suo progetto non si univa più
    // ai file che aveva scritto.
    final raw = absoluteProjectRoot(_path.text, home: home);
    if (raw.isEmpty) return;

    if (!Directory(raw).existsSync()) {
      // Una radice inesistente verrebbe saltata in silenzio dalla scansione:
      // meglio dirlo adesso, davanti al campo.
      setState(() => _problem = context.l10n.rtMissing(raw));
      return;
    }

    final settings = ref.read(extendedSettingsProvider);
    if (settings.projectRoots
        .map((r) => absoluteProjectRoot(r, home: home))
        .contains(raw)) {
      setState(() => _problem = context.l10n.rtAlready);
      return;
    }
    await ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(projectRoots: [...settings.projectRoots, raw]),
        );
    ref.invalidate(workspaceProjectsProvider);
    setState(() {
      _problem = null;
      _path.clear();
    });
  }

  Future<void> _remove(String root) async {
    final settings = ref.read(extendedSettingsProvider);
    await ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(
            projectRoots: settings.projectRoots
                .where((r) => r != root)
                .toList(),
          ),
        );
    ref.invalidate(workspaceProjectsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final home = userHomeDir() ?? '';
    final extra = ref.watch(
      extendedSettingsProvider.select((s) => s.projectRoots),
    );
    final defaults = effectiveProjectRoots(home: home).toSet();

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.rtTitle,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              // Un foglio senza uscita visibile obbliga a indovinare il
              // gesto giusto (tocco fuori, trascinamento, Esc).
              IconButton(
                tooltip: 'Chiudi',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, color: Colors.white54),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.rtHint,
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 16),
          for (final root in defaults)
            _RootRow(path: root, removable: false, onRemove: null),
          for (final root in extra)
            _RootRow(
              path: root,
              removable: true,
              onRemove: () => _remove(root),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _path,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: context.l10n.rtExample,
                    hintStyle: const TextStyle(color: Colors.white60),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.1),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    prefixIcon: const Icon(
                      Icons.folder_outlined,
                      color: Colors.white70,
                    ),
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _add, child: Text(context.l10n.rtAdd)),
            ],
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 4),
              child: Text(
                _problem!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

class _RootRow extends StatelessWidget {
  final String path;
  final bool removable;
  final VoidCallback? onRemove;

  const _RootRow({
    required this.path,
    required this.removable,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            removable ? Icons.folder_outlined : Icons.folder_special_outlined,
            size: 16,
            color: Colors.white54,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              path,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (removable)
            IconButton(
              onPressed: onRemove,
              icon: const Icon(Icons.close, size: 15),
              color: Colors.white38,
              tooltip: context.l10n.rtRemove,
              visualDensity: VisualDensity.compact,
            )
          else
            const Text(
              'default',
              style: TextStyle(color: Colors.white60, fontSize: 10),
            ),
        ],
      ),
    );
  }
}
