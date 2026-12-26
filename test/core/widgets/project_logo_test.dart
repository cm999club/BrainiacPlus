import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/widgets/project_logo.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// A valid 1×1 PNG (red) and another (blue): two different logos.
final _red = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
);
final _blue = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYPj/HwADAgH/5ncLrgAAAABJRU5ErkJggg==',
);

/// The PNG bytes an [Image] was given (`Image.memory` wraps them in a
/// [ResizeImage] when it decodes smaller than the file).
Uint8List _bytesOf(Image image) {
  var provider = image.image;
  if (provider is ResizeImage) provider = provider.imageProvider;
  return (provider as MemoryImage).bytes;
}

ProjectIdentity _identity({
  String name = 'Palestra Pro',
  String primary = '#6366F1',
  IdentityLogo? logo,
  DateTime? updatedAt,
}) => ProjectIdentity.defaults(
  name: name,
  primary: BrandColor(primary),
).copyWith(logo: logo, updatedAt: updatedAt);

void main() {
  late Directory root;
  late String project;

  setUp(() {
    ProjectLogo.clearCache();
    root = Directory.systemTemp.createTempSync('project_logo');
    project = (Directory('${root.path}/gym')..createSync()).path;
  });
  tearDown(() => root.deleteSync(recursive: true));

  void writePng(List<int> bytes) {
    File('$project/.brainiac/identity/logo.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }

  Future<void> pump(
    WidgetTester tester, {
    ProjectIdentity? identity,
    double size = 22,
    String? path,
    String? title,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: ProjectLogo(
            projectPath: path ?? project,
            title: title,
            size: size,
            identity: identity,
          ),
        ),
      ),
    ),
  );

  /// The decorated square behind the monogram.
  Color? fillOf(WidgetTester tester) {
    final box = tester.widget<DecoratedBox>(
      find.descendant(
        of: find.byType(ProjectLogo),
        matching: find.byType(DecoratedBox),
      ),
    );
    return (box.decoration as BoxDecoration).color;
  }

  testWidgets('without an identity: the folder\'s first letter on the HUD '
      'accent', (tester) async {
    await pump(tester);
    expect(find.text('G'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(fillOf(tester), HudTheme.accent);
    // The letter reads on the fill.
    final letter = tester.widget<Text>(find.text('G'));
    expect(letter.style!.color, onColor(HudTheme.accent));
    // It is a square of the asked size.
    expect(tester.getSize(find.byType(ProjectLogo)), const Size(22, 22));
  });

  testWidgets('the letter is of the name the project goes by', (tester) async {
    await pump(tester, title: 'Colazione da Marta');
    expect(find.text('C'), findsOneWidget);
    await pump(
      tester,
      title: 'Colazione da Marta',
      identity: _identity(name: 'zeta', primary: '#FFEE00'),
    );
    expect(find.text('Z'), findsOneWidget);
  });

  testWidgets('with an identity and no logo: the name\'s letter on the '
      'primary colour', (tester) async {
    await pump(
      tester,
      identity: _identity(name: 'zeta', primary: '#FFEE00'),
    );
    expect(find.text('Z'), findsOneWidget);
    expect(find.text('G'), findsNothing);
    expect(fillOf(tester), const Color(0xFFFFEE00));
    // Black on a yellow, not white.
    expect(
      tester.widget<Text>(find.text('Z')).style!.color,
      const Color(0xFF000000),
    );
  });

  testWidgets('the size is the asked one', (tester) async {
    await pump(tester, size: 40);
    expect(tester.getSize(find.byType(ProjectLogo)), const Size(40, 40));
  });

  testWidgets('a PNG logo is shown as an image', (tester) async {
    writePng(_red);
    await pump(
      tester,
      identity: _identity(logo: const IdentityLogo(png: 'identity/logo.png')),
    );
    final image = tester.widget<Image>(find.byType(Image));
    expect(_bytesOf(image), _red);
    expect(image.gaplessPlayback, isTrue);
    // The image replaces the letter.
    expect(find.text('P'), findsNothing);
  });

  testWidgets('a PNG behind a symbolic link is not read: the monogram', (
    tester,
  ) async {
    final outside = File('${root.path}/elsewhere.png')..writeAsBytesSync(_red);
    Directory('$project/.brainiac/identity').createSync(recursive: true);
    Link('$project/.brainiac/identity/logo.png').createSync(outside.path);
    await pump(
      tester,
      identity: _identity(logo: const IdentityLogo(png: 'identity/logo.png')),
    );
    expect(find.byType(Image), findsNothing);
    expect(find.text('P'), findsOneWidget);
  });

  testWidgets('a PNG over 4 MB is not read: the monogram', (tester) async {
    writePng([..._red, ...List.filled(4 * 1024 * 1024, 0)]);
    await pump(
      tester,
      identity: _identity(logo: const IdentityLogo(png: 'identity/logo.png')),
    );
    expect(find.byType(Image), findsNothing);
    expect(find.text('P'), findsOneWidget);
  });

  testWidgets('a logo whose file is gone falls back to the monogram', (
    tester,
  ) async {
    await pump(
      tester,
      identity: _identity(logo: const IdentityLogo(png: 'identity/logo.png')),
    );
    expect(find.byType(Image), findsNothing);
    expect(find.text('P'), findsOneWidget);
  });

  testWidgets('an SVG-only logo is not drawn (never decoded): monogram', (
    tester,
  ) async {
    File('$project/.brainiac/identity/logo.svg')
      ..createSync(recursive: true)
      ..writeAsStringSync('<svg xmlns="http://www.w3.org/2000/svg"/>');
    await pump(
      tester,
      identity: _identity(logo: const IdentityLogo(svg: 'identity/logo.svg')),
    );
    expect(find.byType(Image), findsNothing);
    expect(find.text('P'), findsOneWidget);
  });

  testWidgets('a rebuild never reads the disk: only a changed logo does', (
    tester,
  ) async {
    writePng(_red);
    const logo = IdentityLogo(png: 'identity/logo.png', pngDigest: 'aaaaaaaa');
    await pump(tester, identity: _identity(logo: logo));
    expect(_bytesOf(tester.widget<Image>(find.byType(Image))), _red);

    // The file changes behind the widget's back; the same identity again
    // (a parent rebuilding) does not touch it.
    writePng(_blue);
    await pump(tester, identity: _identity(logo: logo));
    expect(_bytesOf(tester.widget<Image>(find.byType(Image))), _red);

    // A new digest is a new logo: read once.
    await pump(
      tester,
      identity: _identity(
        logo: const IdentityLogo(
          png: 'identity/logo.png',
          pngDigest: 'bbbbbbbb',
        ),
      ),
    );
    expect(_bytesOf(tester.widget<Image>(find.byType(Image))), _blue);
  });

  testWidgets('a logo without a digest is re-read when the identity is '
      'saved again (updatedAt moves)', (tester) async {
    writePng(_red);
    const logo = IdentityLogo(png: 'identity/logo.png');
    await pump(
      tester,
      identity: _identity(logo: logo, updatedAt: DateTime.utc(2026, 10, 18)),
    );
    writePng(_blue);
    await pump(
      tester,
      identity: _identity(logo: logo, updatedAt: DateTime.utc(2026, 10, 19)),
    );
    expect(_bytesOf(tester.widget<Image>(find.byType(Image))), _blue);
  });

  testWidgets('removing the logo goes back to the monogram', (tester) async {
    writePng(_red);
    await pump(
      tester,
      identity: _identity(logo: const IdentityLogo(png: 'identity/logo.png')),
    );
    expect(find.byType(Image), findsOneWidget);
    await pump(tester, identity: _identity());
    expect(find.byType(Image), findsNothing);
    expect(find.text('P'), findsOneWidget);
  });

  testWidgets('two logos of the same project share their bytes (one read, '
      'one decoded image)', (tester) async {
    writePng(_red);
    const logo = IdentityLogo(png: 'identity/logo.png', pngDigest: 'cccccccc');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ProjectLogo(
                projectPath: project,
                identity: _identity(logo: logo),
              ),
              ProjectLogo(
                projectPath: project,
                size: 40,
                identity: _identity(logo: logo),
              ),
            ],
          ),
        ),
      ),
    );
    final bytes = [
      for (final i in tester.widgetList<Image>(find.byType(Image))) _bytesOf(i),
    ];
    expect(bytes, hasLength(2));
    expect(identical(bytes[0], bytes[1]), isTrue);
  });

  testWidgets('a folder with an odd name still gets a letter', (tester) async {
    final odd = (Directory('${root.path}/ñandú')..createSync()).path;
    await pump(tester, path: odd);
    expect(find.text('Ñ'), findsOneWidget);
  });
}
