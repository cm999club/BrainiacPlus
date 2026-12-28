import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The first row of every page is the window's title bar (`AppTitleBar`),
/// and the page writes its own title. A screen reader jumps from heading to
/// heading: a title that is only a `Text` is skipped. `PageTitle` owns the
/// semantics (the header flag for Linux, the level for Android), so a file
/// that builds an `AppTitleBar` builds a `PageTitle` too — or says here
/// where its title is, or that it has none.
///
/// This reads the text of the files, so it counts titles and cannot hear
/// them: a file that writes more than one says how many (`manyTitles`), and
/// a widget test of its own checks each.
void main() {
  /// Where the bar is defined, not a page.
  const notPages = {'lib/core/window/app_title_bar.dart'};

  /// Pages whose title is written in another file, which is the one that
  /// must build the `PageTitle`.
  const titleElsewhere = {
    // The bar of the wizard is the progress; the title is each step's.
    'lib/features/onboarding/screens/setup_wizard_screen.dart':
        'lib/features/onboarding/widgets/wizard_step_scaffold.dart',
  };

  /// Bars with no written title, and why. A bar that gains one leaves this
  /// list.
  const noTitle = {
    // Plancia and chat: the row is the brand (a button that goes home), the
    // vitals and the chips.
    'lib/features/dashboard/widgets/hud/dashboard_top_bar.dart',
  };

  String code(String path) =>
      File(path).readAsStringSync().replaceAll(RegExp(r'//[^\n]*'), '');

  /// How many titles [path] writes.
  int titles(String path) =>
      RegExp(r'\bPageTitle(\.inAppBar)?\(').allMatches(code(path)).length;

  bool buildsTitle(String path) => titles(path) > 0;

  /// Where `PageTitle` is defined: its constructors are not titles.
  const definition = 'lib/core/window/page_title.dart';

  /// Files that write more than one title (one for each shape of the page,
  /// or two pages in one file), and how many. There «the file builds a
  /// PageTitle» proves nothing: a title that loses its own would hide
  /// behind the others. Each of these has a widget test that hears it.
  const manyTitles = {
    // The narrow header, the wide one with nothing beside the title, the
    // wide one with runs, badge and counts
    // (test/features/dashboard/code_graph_screen_test.dart).
    'lib/features/dashboard/screens/code_graph_screen.dart': 3,
    // «Pagina non trovata» and the bar of a back-wrapped page
    // (test/routes/route_generator_test.dart).
    'lib/routes/route_generator.dart': 2,
    // Three phone pages in one file: the hub, a folder and a file preview
    // (test/features/phone/projects/phone_project_hub_test.dart).
    'lib/features/phone/projects/phone_project_hub.dart': 3,
    // The Brand page and one of its pictures, opened large
    // (test/features/phone/projects/phone_brand_screen_test.dart).
    'lib/features/phone/projects/phone_brand_screen.dart': 2,
  };

  List<String> pages() => [
    for (final entity in Directory('lib').listSync(recursive: true))
      if (entity is File && entity.path.endsWith('.dart'))
        if (!notPages.contains(entity.path.replaceAll('\\', '/')))
          if (code(entity.path).contains('AppTitleBar('))
            entity.path.replaceAll('\\', '/'),
  ]..sort();

  test('every page with the title bar has its title as a heading', () {
    final found = pages();
    // The scan sees the pages: an empty list would pass in vain.
    expect(found.length, greaterThanOrEqualTo(14));

    final missing = <String>[];
    for (final path in found) {
      if (noTitle.contains(path)) continue;
      final owner = titleElsewhere[path] ?? path;
      if (!buildsTitle(owner)) missing.add(path);
    }
    expect(
      missing,
      isEmpty,
      reason:
          'titles a screen reader cannot jump to (wrap the title in '
          'PageTitle): $missing',
    );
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

  test('the exceptions are still true', () {
    for (final path in [...titleElsewhere.keys, ...noTitle]) {
      expect(File(path).existsSync(), isTrue, reason: path);
      expect(code(path).contains('AppTitleBar('), isTrue, reason: path);
      expect(
        buildsTitle(path),
        isFalse,
        reason: '$path builds a PageTitle now: take it off the list',
      );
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
