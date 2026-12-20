import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets.dart';
import 'package:brainiac_plus/core/brand_hub/brand_font_roles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BrandFontRoles.fromJson', () {
    test('each role gets its font; the source says where it comes from', () {
      final roles = BrandFontRoles.fromJson({
        'display': {'family': 'Inter', 'source': 'google'},
        'body': {
          'family': 'Brand Sans',
          'source': 'uploaded',
          'file': 'identity/fonts/BrandSans.woff2',
        },
        'mono': {'family': 'DejaVu Sans Mono', 'source': 'system'},
      });
      expect(roles.of(FontRole.display)!.source, FontSource.google);
      expect(roles.of(FontRole.body)!.file, 'identity/fonts/BrandSans.woff2');
      expect(roles.of(FontRole.mono)!.source, FontSource.system);
    });

    test('a role with no entry, or a broken one, is simply unset', () {
      final roles = BrandFontRoles.fromJson({
        'display': 'Inter',
        'body': {'family': 'X', 'source': 'cdn'},
      });
      expect(roles.of(FontRole.display), isNull);
      expect(roles.of(FontRole.body), isNull);
      expect(roles.of(FontRole.mono), isNull);
    });

    test('an unreadable file gives no roles at all, not a guess', () {
      expect(BrandFontRoles.fromJson('not a map').of(FontRole.body), isNull);
      expect(BrandFontRoles.fromJson(null).of(FontRole.body), isNull);
    });
  });

  test('toJson round-trips, and only set roles are written', () {
    const roles = BrandFontRoles({
      FontRole.display: BrandFont(family: 'Inter', source: FontSource.google),
    });
    final json = roles.toJson();
    expect(json.keys, ['display']);
    expect(
      BrandFontRoles.fromJson(json).of(FontRole.display),
      roles.of(FontRole.display),
    );
  });

  test('withRole sets or clears one role and keeps the others', () {
    const start = BrandFontRoles({
      FontRole.display: BrandFont(family: 'Inter', source: FontSource.google),
    });
    final body = start.withRole(
      FontRole.body,
      const BrandFont(family: 'DejaVu Sans', source: FontSource.system),
    );
    expect(body.of(FontRole.display)?.family, 'Inter');
    expect(body.of(FontRole.body)?.source, FontSource.system);

    final cleared = body.withRole(FontRole.display, null);
    expect(cleared.of(FontRole.display), isNull);
    expect(cleared.of(FontRole.body)?.family, 'DejaVu Sans');
    expect(
      start.of(FontRole.body),
      isNull,
      reason: 'the original is untouched',
    );
  });

  test('the role labels are the ones the hub shows', () {
    expect(FontRole.display.label, 'Titoli');
    expect(FontRole.body.label, 'Testo');
    expect(FontRole.mono.label, 'Codice');
  });

  group('store', () {
    late Directory project;
    setUp(() => project = Directory.systemTemp.createTempSync('font_roles'));
    tearDown(() => project.deleteSync(recursive: true));

    test('a missing file reads as no roles', () {
      expect(
        BrandFontRolesStore.load(project.path).of(FontRole.display),
        isNull,
      );
    });

    test('save then load keeps the roles, in identity/fonts.json', () {
      BrandFontRolesStore.save(
        project.path,
        const BrandFontRoles({
          FontRole.body: BrandFont(family: 'Inter', source: FontSource.google),
        }),
      );
      expect(
        File('${project.path}/.brainiac/identity/fonts.json').existsSync(),
        isTrue,
      );
      expect(
        BrandFontRolesStore.load(project.path).of(FontRole.body)?.family,
        'Inter',
      );
    });

    test('a broken file is not overwritten silently: it is kept as .bad', () {
      Directory(
        '${project.path}/.brainiac/identity',
      ).createSync(recursive: true);
      File(
        '${project.path}/.brainiac/identity/fonts.json',
      ).writeAsStringSync('{x');
      final roles = BrandFontRolesStore.load(project.path);
      expect(roles.of(FontRole.display), isNull);
      expect(
        File('${project.path}/.brainiac/identity/fonts.json').existsSync(),
        isFalse,
      );
      expect(
        Directory('${project.path}/.brainiac/identity')
            .listSync()
            .whereType<File>()
            .any((f) => f.path.contains('fonts.json.bad-')),
        isTrue,
      );
    });

    test(
      'a .brainiac that is a link is not read or written through: the roles '
      'read as none, and saving refuses, nothing outside the project touched',
      () {
        final outside = Directory.systemTemp.createTempSync('font_roles_out');
        addTearDown(() => outside.deleteSync(recursive: true));
        final target = File('${outside.path}/identity/fonts.json')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            '{"body": {"family": "Evil", "source": "google"}}',
          );
        Link('${project.path}/.brainiac').createSync(outside.path);

        expect(
          BrandFontRolesStore.load(project.path).of(FontRole.body),
          isNull,
        );
        expect(
          () => BrandFontRolesStore.save(
            project.path,
            const BrandFontRoles({
              FontRole.display: BrandFont(
                family: 'Inter',
                source: FontSource.google,
              ),
            }),
          ),
          throwsStateError,
        );
        expect(target.readAsStringSync(), contains('Evil'));
      },
    );
  });
}
