import 'package:brainiac_plus/core/git_history/ai_context.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/history_style.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final now = DateTime(2026, 12, 3, 15);
  final en = lookupAppLocalizations(const Locale('en'));
  final zh = lookupAppLocalizations(const Locale('zh'));

  test('without a language the history speaks Italian, as before', () {
    expect(ago(now.subtract(const Duration(minutes: 5)), now), '5 min fa');
    expect(ago(now.subtract(const Duration(days: 2)), now), '2 g fa');
    expect(rowTime(DateTime(2026, 12, 1, 9), now), 'mar');
    expect(riskLabel(Risk.high), 'rischio alto');
  });

  test('in another language: the same buckets, other words', () {
    expect(ago(now, now, en), 'now');
    expect(ago(now.subtract(const Duration(hours: 3)), now, en), '3 h ago');
    expect(rowTime(DateTime(2026, 12, 1, 9), now, en), 'Tue');
    expect(rowTime(DateTime(2026, 12, 1, 9), now, zh), '周二');
    expect(riskLabel(Risk.low, en), 'low risk');
  });

  test('every language has seven weekdays', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      expect(l10n.historyWeekdays.split(','), hasLength(7), reason: '$locale');
    }
  });
}
