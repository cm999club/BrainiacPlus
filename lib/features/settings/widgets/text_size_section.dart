import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/text_size.dart';
import 'settings_card.dart';
import 'settings_text.dart';

/// «Dimensione del testo» in Impostazioni → Sistema → ASPETTO.
///
/// Quattro grandezze in una riga di chip, «Grande» la predefinita; la
/// scelta vale subito, in tutta l'app, e resta nelle preferenze
/// (`appTextSizeProvider`). Una riga sola: la card non spinge giù il resto
/// della colonna.
class TextSizeSection extends ConsumerWidget {
  const TextSizeSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(appTextSizeProvider);
    String label(AppTextSize size) => switch (size) {
      AppTextSize.normal => l10n.systemTextSizeNormal,
      AppTextSize.large => l10n.systemTextSizeLarge,
      AppTextSize.larger => l10n.systemTextSizeLarger,
      AppTextSize.largest => l10n.systemTextSizeLargest,
    };
    return SettingsCard(
      key: const ValueKey('settings.system.textSize'),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(AppIcons.textSize, size: 18, color: Colors.white70),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.systemTextSizeTitle,
                    style: SettingsText.cardTitle,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(l10n.systemTextSizeSubtitle, style: SettingsText.cardSubtitle),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final size in AppTextSize.values)
                  ChoiceChip(
                    key: ValueKey('settings.textSize.${size.name}'),
                    label: Text(
                      size == kDefaultAppTextSize
                          ? '${label(size)} · ${l10n.systemTextSizeRecommended}'
                          : label(size),
                    ),
                    selected: size == current,
                    onSelected: (_) =>
                        ref.read(appTextSizeProvider.notifier).select(size),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
