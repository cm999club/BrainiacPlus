import 'package:brainiac_plus/features/ai_assistant/widgets/chat/run_card_text.dart';
import 'package:brainiac_plus/l10n/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final zh = lookupAppLocalizations(const Locale('zh'));

  test('without a language the run card speaks Italian, as before', () {
    expect(filesWrittenLabel(1), '1 scritto');
    expect(filesWrittenLabel(3), '3 scritti');
    expect(commandsLabel(2), '2 comandi');
    expect(thoughtLabel(live: true, thinking: null), 'sta ragionando');
    expect(
      contextTooltip(
        used: 1000,
        window: 4000,
        fromServer: true,
        lastCall: true,
      ),
      "1 000 di 4 000 token (25 %) · finestra dichiarata dal server "
      "· dell'ultima chiamata",
    );
  });

  test('with a language the counts and the context follow it', () {
    expect(filesWrittenLabel(1, en), '1 written');
    expect(filesReadLabel(4, en), '4 read');
    expect(commandsLabel(1, en), '1 command');
    expect(mapLookupsLabel(3, zh), '地图 ×3');
    expect(thoughtLabel(live: false, thinking: null, l10n: en), 'reasoned');
    expect(
      contextTooltip(
        used: 1000,
        window: 4000,
        fromServer: false,
        lastCall: false,
        l10n: en,
      ),
      '1 000 of 4 000 tokens (25 %) · window from the start script',
    );
  });
}
