import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_language.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/brand.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'language_flag.dart';
import 'settings_card.dart';
import 'settings_group_header.dart';
import 'settings_radio.dart';
import 'settings_text.dart';

/// «LINGUA» in Impostazioni → Sistema: la lingua dell'interfaccia.
///
/// Ogni lingua si scrive nella sua lingua («English», «中文»), così chi non
/// legge quella di adesso trova la sua. La scelta vale subito, senza
/// riavviare, e resta nelle preferenze (`appLanguageProvider`).
///
/// Ogni lingua ha la sua bandiera ([LanguageFlag]) e, sotto, il suo nome
/// nella lingua di adesso («Inglese»): chi legge l'italiano capisce anche
/// «中文（简体）». In cima il marchio: è BrainiacPlus che parla.
class LanguageSection extends ConsumerWidget {
  const LanguageSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(appLanguageProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupHeader(
          l10n.languageGroupTitle,
          key: const ValueKey('settings.system.group.language'),
          description: l10n.languageGroupDescription,
        ),
        SettingsCard(
          child: Material(
            type: MaterialType.transparency,
            child: RadioGroup<AppLanguage>(
              groupValue: current,
              onChanged: (value) {
                if (value == null) return;
                ref.read(appLanguageProvider.notifier).select(value);
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Brand(),
                  const SizedBox(height: 12),
                  for (final language in AppLanguage.values)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: RadioListTile<AppLanguage>(
                        key: ValueKey('settings.language.${language.name}'),
                        contentPadding: const EdgeInsets.only(
                          left: 4,
                          right: 10,
                        ),
                        dense: true,
                        value: language,
                        selected: language == current,
                        selectedTileColor: HudTheme.violet.withValues(
                          alpha: 0.18,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        fillColor: SettingsRadio.fillOf(context),
                        controlAffinity: ListTileControlAffinity.trailing,
                        secondary: LanguageFlag(language: language),
                        title: Text(
                          language.nativeName ?? l10n.languageSystem,
                          style: SettingsRadio.title,
                        ),
                        subtitle: switch (_localName(language, l10n)) {
                          final name? => Text(name, style: SettingsText.helper),
                          null => null,
                        },
                      ),
                    ),
                  if (kTranslationInProgress) ...[
                    const SizedBox(height: 8),
                    Text(l10n.languagePartialNote, style: SettingsText.helper),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Il nome di [language] nella lingua di adesso, se dice qualcosa in più del
/// nome nativo («Inglese» sotto «English»; niente sotto «Italiano» letto in
/// italiano). Per «Lingua del sistema», cosa vuol dire.
String? _localName(AppLanguage language, AppLocalizations l10n) {
  final local = switch (language) {
    AppLanguage.system => l10n.languageSystemSubtitle,
    AppLanguage.it => l10n.languageNameIt,
    AppLanguage.en => l10n.languageNameEn,
    AppLanguage.es => l10n.languageNameEs,
    AppLanguage.pt => l10n.languageNamePt,
    AppLanguage.zh => l10n.languageNameZh,
  };
  return local == language.nativeName ? null : local;
}

/// Il marchio in cima: BrainiacPlus, quante lingue parla, e che cambiano
/// subito.
class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          colors: [
            Brand.violet.withValues(alpha: 0.30),
            Brand.coral.withValues(alpha: 0.14),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          const BrandMark(size: 34),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.languageBrandTitle,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.languageBrandSubtitle(
                    '${AppLanguage.supportedLocales.length}',
                  ),
                  style: SettingsText.helper,
                ),
              ],
            ),
          ),
          for (final language in AppLanguage.values)
            if (language != AppLanguage.system)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: LanguageFlag(language: language, width: 18),
              ),
        ],
      ),
    );
  }
}
