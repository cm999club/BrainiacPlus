import 'dart:io';

import 'package:brainiac_plus/core/brand_hub/brand_assets.dart';
import 'package:brainiac_plus/core/brand_hub/brand_assets_replacer.dart';
import 'package:brainiac_plus/core/brand_hub/brand_font_roles.dart';
import 'package:flutter_test/flutter_test.dart';

// «Sostituisci» in the core, without the hub: the new file takes the old
// one's role, and a failure in the middle leaves the project as it was.

void main() {
  late Directory project;
  late Directory elsewhere;

  setUp(() {
    project = Directory.systemTemp.createTempSync('replacer');
    elsewhere = Directory.systemTemp.createTempSync('replacer_src');
  });
  tearDown(() {
    // A read-only roles file would not delete with its folder otherwise.
    final roles = File('${project.path}/.brainiac/identity/fonts.json');
    if (roles.existsSync()) Process.runSync('chmod', ['u+w', roles.path]);
    project.deleteSync(recursive: true);
    elsewhere.deleteSync(recursive: true);
  });

  void write(String path, List<int> bytes) => File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  String source(String name, [List<int> bytes = const [7, 7]]) =>
      (File('${elsewhere.path}/$name')..writeAsBytesSync(bytes)).path;

  String at(String rel) => '${project.path}/.brainiac/$rel';

  BrandFont uploaded(String file) =>
      BrandFont(family: 'Inter', source: FontSource.uploaded, file: file);

  test(
    'a variant is swapped: the new file is in, the old one is out',
    () async {
      write(at('identity/logos/vecchio.png'), const [1]);
      final newRel = await BrandAssetsReplacer.replace(
        project.path,
        'identity/logos/vecchio.png',
        source('nuovo.png'),
        BrandAssetKind.logo,
      );
      expect(newRel, 'identity/logos/nuovo.png');
      expect(File(at(newRel)).existsSync(), isTrue);
      expect(File(at('identity/logos/vecchio.png')).existsSync(), isFalse);
    },
  );

  test('a font keeps its role: the role points at the new file, the family '
      'stays, and the old file leaves', () async {
    write(at('identity/fonts/vecchio.woff2'), const [1]);
    BrandFontRolesStore.save(
      project.path,
      const BrandFontRoles().withRole(
        FontRole.body,
        uploaded('identity/fonts/vecchio.woff2'),
      ),
    );

    final newRel = await BrandAssetsReplacer.replace(
      project.path,
      'identity/fonts/vecchio.woff2',
      source('nuovo.woff2'),
      BrandAssetKind.font,
    );

    final roles = BrandFontRolesStore.load(project.path);
    expect(roles.of(FontRole.body)?.file, newRel);
    expect(roles.of(FontRole.body)?.family, 'Inter');
    expect(roles.of(FontRole.body)?.source, FontSource.uploaded);
    expect(File(at('identity/fonts/vecchio.woff2')).existsSync(), isFalse);
  });

  test('a font in two roles moves both', () async {
    write(at('identity/fonts/vecchio.woff2'), const [1]);
    BrandFontRolesStore.save(
      project.path,
      const BrandFontRoles()
          .withRole(FontRole.body, uploaded('identity/fonts/vecchio.woff2'))
          .withRole(FontRole.display, uploaded('identity/fonts/vecchio.woff2')),
    );
    final newRel = await BrandAssetsReplacer.replace(
      project.path,
      'identity/fonts/vecchio.woff2',
      source('nuovo.woff2'),
      BrandAssetKind.font,
    );
    final roles = BrandFontRolesStore.load(project.path);
    expect(roles.of(FontRole.body)?.file, newRel);
    expect(roles.of(FontRole.display)?.file, newRel);
    expect(roles.of(FontRole.mono), isNull);
  });

  test('a source that cannot be read changes nothing', () async {
    write(at('identity/fonts/vecchio.woff2'), const [1]);
    BrandFontRolesStore.save(
      project.path,
      const BrandFontRoles().withRole(
        FontRole.body,
        uploaded('identity/fonts/vecchio.woff2'),
      ),
    );
    await expectLater(
      BrandAssetsReplacer.replace(
        project.path,
        'identity/fonts/vecchio.woff2',
        '${elsewhere.path}/manca.woff2',
        BrandAssetKind.font,
      ),
      throwsA(anything),
    );
    expect(
      BrandFontRolesStore.load(project.path).of(FontRole.body)?.file,
      'identity/fonts/vecchio.woff2',
    );
    expect(File(at('identity/fonts/vecchio.woff2')).existsSync(), isTrue);
    expect(
      Directory(at('identity/fonts')).listSync().length,
      1,
      reason: 'no new file left behind',
    );
  });

  test('when the roles cannot be saved, the new file goes and the old one '
      'stays with its role', () async {
    write(at('identity/fonts/vecchio.woff2'), const [1]);
    BrandFontRolesStore.save(
      project.path,
      const BrandFontRoles().withRole(
        FontRole.body,
        uploaded('identity/fonts/vecchio.woff2'),
      ),
    );
    // A read-only roles file: the save fails, as a full disk would.
    final roles = File(at('identity/fonts.json'));
    Process.runSync('chmod', ['0444', roles.path]);

    await expectLater(
      BrandAssetsReplacer.replace(
        project.path,
        'identity/fonts/vecchio.woff2',
        source('nuovo.woff2'),
        BrandAssetKind.font,
      ),
      throwsA(anything),
    );
    expect(File(at('identity/fonts/vecchio.woff2')).existsSync(), isTrue);
    expect(File(at('identity/fonts/nuovo.woff2')).existsSync(), isFalse);
    expect(
      BrandFontRolesStore.load(project.path).of(FontRole.body)?.file,
      'identity/fonts/vecchio.woff2',
    );
  });

  test(
    'the primary logo is not replaced here: the identity editor owns it',
    () async {
      write(at('identity/logo.png'), const [1]);
      await expectLater(
        BrandAssetsReplacer.replace(
          project.path,
          'identity/logo.png',
          source('nuovo.png'),
          BrandAssetKind.logo,
        ),
        throwsArgumentError,
      );
      expect(File(at('identity/logo.png')).readAsBytesSync(), const [1]);
    },
  );

  test(
    'a variant can change format: a logo variant svg replaced by a png',
    () async {
      write(at('identity/logos/vecchio.svg'), const [1]);
      final newRel = await BrandAssetsReplacer.replace(
        project.path,
        'identity/logos/vecchio.svg',
        source('nuovo.png'),
        BrandAssetKind.logo,
      );
      expect(newRel, 'identity/logos/nuovo.png');
      expect(File(at('identity/logos/vecchio.svg')).existsSync(), isFalse);
    },
  );

  test(
    'a font keeps the family the kit gives its role, not the old file name',
    () async {
      write(at('identity/fonts/vecchio.woff2'), const [1]);
      BrandFontRolesStore.save(
        project.path,
        const BrandFontRoles().withRole(
          FontRole.display,
          const BrandFont(
            family: 'vecchio',
            source: FontSource.uploaded,
            file: 'identity/fonts/vecchio.woff2',
          ),
        ),
      );
      await BrandAssetsReplacer.replace(
        project.path,
        'identity/fonts/vecchio.woff2',
        source('nuovo.woff2'),
        BrandAssetKind.font,
        familyOf: (role) => role == FontRole.display ? 'Kit Sans' : null,
      );
      expect(
        BrandFontRolesStore.load(project.path).of(FontRole.display)?.family,
        'Kit Sans',
      );
    },
  );
}
