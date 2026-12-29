import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A screen reader jumps from heading to heading: a title that is only a
/// `Text` is skipped. `PageTitle` owns the semantics (the header flag for
/// Linux, the level for Android). On the computer the title of every page is
/// written by the Isola (`IslandBar`), which builds the `PageTitle` for all
/// of them; that every page has an Isola is `page_bar_guard_test.dart`'s.
///
/// This reads the text of the files, so it counts titles and cannot hear
/// them: a file that writes more than one says how many (`manyTitles`), and
/// a widget test of its own checks each.
void main() {
  String code(String path) =>
      File(path).readAsStringSync().replaceAll(RegExp(r'//[^\n]*'), '');

  /// How many titles [path] writes.
  int titles(String path) =>
      RegExp(r'\bPageTitle(\.inAppBar)?\(').allMatches(code(path)).length;

  /// Where `PageTitle` is defined: its constructors are not titles.
  const definition = 'lib/core/window/page_title.dart';

  /// Files that write more than one title (one for each shape of the page,
  /// or two pages in one file), and how many. There «the file builds a
  /// PageTitle» proves nothing: a title that loses its own would hide
  /// behind the others. Each of these has a widget test that hears it.
  const manyTitles = {
    // Three phone pages in one file: the hub, a folder and a file preview
    // (test/features/phone/projects/phone_project_hub_test.dart).
    'lib/features/phone/projects/phone_project_hub.dart': 3,
    // The Brand page and one of its pictures, opened large
    // (test/features/phone/projects/phone_brand_screen_test.dart).
    'lib/features/phone/projects/phone_brand_screen.dart': 2,
  };

  test('the Isola writes the page\'s title as a heading, and so does each '
      'step of the first-run wizard', () {
    for (final path in [
      'lib/core/widgets/bar/island_bar.dart',
      'lib/features/onboarding/widgets/wizard_step_scaffold.dart',
    ]) {
      expect(titles(path), 1, reason: path);
    }
  });

  test('a file with more than one title keeps every one of them', () {
    // One title a file unless it says how many: a second one that arrives
    // is declared (and gets its widget test), one that goes is missed.
    final wrong = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (path == definition) continue;
      final found = titles(path);
      final expected = manyTitles[path] ?? (found == 0 ? 0 : 1);
      if (found != expected) wrong.add('$path: $found, not $expected');
    }
    expect(
      wrong,
      isEmpty,
      reason:
          'the titles of these files are not the ones counted in '
          'manyTitles (a title lost its PageTitle, or a new one is not '
          'declared): $wrong',
    );
    for (final entry in manyTitles.entries) {
      expect(entry.value, greaterThan(1), reason: entry.key);
    }
  });

  test('a heading is written in one place', () {
    // `headingLevel` alone is silent on Linux, `header: true` alone on
    // Android: whoever sets a level by hand forgets one of the two.
    const owner = 'lib/core/widgets/heading_semantics.dart';
    final byHand = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (path == owner) continue;
      if (code(path).contains(RegExp(r'\bheadingLevel\s*:'))) byHand.add(path);
    }
    expect(
      byHand,
      isEmpty,
      reason: 'use HeadingSemantics (or PageTitle): $byHand',
    );
    expect(code(owner).contains(RegExp(r'\bheadingLevel\s*:')), isTrue);
  });
}
