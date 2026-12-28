import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../platform/system_install.dart';
import '../../theme/app_icons.dart';
import 'system_install_flow.dart';

/// «X manca» with the way to get it on this system: «Installa con
/// Homebrew», «Installa con winget», «Installa con apt», or the page when
/// nothing can be run. After the click, how it ended.
class SystemInstallBanner extends ConsumerStatefulWidget {
  const SystemInstallBanner({
    super.key,
    required this.id,
    required this.name,
    required this.message,
    this.onInstalled,
  });

  /// The id in `kInstallables`.
  final String id;
  final String name;

  /// What is missing and what it stops, in the person's words.
  final String message;

  /// Called after an install that went through, to look again.
  final VoidCallback? onInstalled;

  @override
  ConsumerState<SystemInstallBanner> createState() =>
      _SystemInstallBannerState();
}

class _SystemInstallBannerState extends ConsumerState<SystemInstallBanner> {
  bool _busy = false;
  String? _note;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    final result = await runSystemInstall(
      context,
      ref,
      ids: [widget.id],
      name: widget.name,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = result?.message;
    });
    if (result?.ok == true) widget.onInstalled?.call();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final offer = installOfferFor(ref.watch(systemInstallerProvider), [
      widget.id,
    ]);
    final recipe = offer.recipe;
    final anyRunning = ref.watch(systemInstallRunningProvider);
    const amber = Color(0xFFFBBF24);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: amber.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.message,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (recipe == null)
                Text(
                  t.sysInstallNotHere,
                  style: const TextStyle(color: amber, fontSize: 11.5),
                )
              else
                // A narrow panel wraps the label instead of cutting it.
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      key: ValueKey('sys-install.banner.${widget.id}'),
                      onPressed: _busy || anyRunning ? null : _go,
                      icon: _busy
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              recipe.via == InstallVia.page
                                  ? AppIcons.externalLink
                                  : AppIcons.download,
                              size: 14,
                            ),
                      label: Text(
                        recipe.via == InstallVia.page
                            ? t.sysInstallOpenPage
                            : recipe.via == InstallVia.download
                            ? t.commonInstall
                            : t.sysInstallVia(installManagerName(recipe.via)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (_note != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _note!,
                key: ValueKey('sys-install.note.${widget.id}'),
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: amber, fontSize: 11.5),
              ),
            ),
        ],
      ),
    );
  }
}
