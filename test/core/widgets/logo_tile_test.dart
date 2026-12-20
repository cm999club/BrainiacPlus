import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/widgets/logo_tile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The asset an [Image.asset] draws, under the [ResizeImage] that its
/// `cacheWidth` wraps it in.
String _assetOf(Image image) {
  final provider = image.image;
  final inner = provider is ResizeImage ? provider.imageProvider : provider;
  return (inner as AssetImage).assetName;
}

/// A bundle whose engine logos do not load (the asset manifest still does,
/// as in the app): the tile must still draw something.
class _BrokenBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) =>
      key.startsWith('assets/images/engine_logos/')
      ? Future<ByteData>.error(FlutterError('nessun logo in questo test'))
      : rootBundle.load(key);
}

Widget _host(Widget child, {AssetBundle? bundle}) {
  final app = Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: child),
  );
  return bundle == null ? app : DefaultAssetBundle(bundle: bundle, child: app);
}

/// The opaque white tile above [finder].
Finder _whiteTileAbove(Finder finder) => find.ancestor(
  of: finder,
  matching: find.byWidgetPredicate(
    (w) => w is ColoredBox && w.color == Colors.white,
  ),
);

void main() {
  testWidgets('a vector logo is drawn by flutter_svg on the white tile, and '
      'decodes in a test', (t) async {
    await t.pumpWidget(
      _host(
        LogoTile(
          asset: ServiceLogo.dwarfStar.asset,
          label: 'DwarfStar',
          size: 40,
        ),
      ),
    );
    await t.pumpAndSettle();
    final svg = find.byType(SvgPicture);
    expect(svg, findsOneWidget);
    expect(t.getSize(svg), const Size(40, 40));
    // VectorGraphic builds its FittedBox only once the picture has loaded.
    expect(
      find.descendant(of: svg, matching: find.byType(FittedBox)),
      findsOneWidget,
    );
    expect(_whiteTileAbove(svg), findsOneWidget);
    expect(t.widget<SvgPicture>(svg).excludeFromSemantics, isTrue);
    // Never tinted: a trademark is not recoloured.
    expect(t.widget<SvgPicture>(svg).colorFilter, isNull);
    expect(find.text('D'), findsNothing);
  });

  testWidgets('a vector logo that does not load shows the initial', (t) async {
    await t.pumpWidget(
      _host(
        LogoTile(
          asset: ServiceLogo.dwarfStar.asset,
          label: 'DwarfStar',
          size: 40,
        ),
        bundle: _BrokenBundle(),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('D'), findsOneWidget);
  });

  testWidgets('a raster logo is one Image of its asset, at the size asked, on '
      'the white tile', (t) async {
    await t.pumpWidget(
      _host(
        LogoTile(asset: ServiceLogo.ollama.asset, label: 'Ollama', size: 24),
      ),
    );
    final images = t.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(1));
    expect(_assetOf(images.single), ServiceLogo.ollama.asset);
    expect(t.getSize(find.byWidget(images.single)), const Size(24, 24));
    expect(_whiteTileAbove(find.byWidget(images.single)), findsOneWidget);
  });

  testWidgets('decorative: nothing a screen reader reads, and no image node', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    for (final logo in [ServiceLogo.dwarfStar, ServiceLogo.ollama]) {
      await t.pumpWidget(
        _host(LogoTile(asset: logo.asset, label: logo.label, size: 40)),
      );
      await t.pumpAndSettle();
      expect(
        find.bySemanticsLabel(RegExp(r'\S')),
        findsNothing,
        reason: logo.name,
      );
      expect(
        find.semantics.byPredicate(
          (n) => n.getSemanticsData().flagsCollection.isImage,
        ),
        findsNothing,
        reason: logo.name,
      );
    }
    semantics.dispose();
  });
}
