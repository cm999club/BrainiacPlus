import 'package:brainiac_plus/core/services/brand_apply/next_stylesheet.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_probe.dart';
import 'package:flutter_test/flutter_test.dart';

const _tw = '@import "tailwindcss";\n';

/// A probe where some paths are links.
class _Links extends InMemoryProbe {
  final Set<String> links;

  _Links(super.files, this.links);

  @override
  bool isLink(String rel) => links.contains(rel);

  @override
  String? read(String rel) => isLink(rel) ? null : super.read(rel);
}

void main() {
  group('nextStylesheets', () {
    test('the sheet that imports Tailwind is the primary one', () {
      final result = nextStylesheets(
        InMemoryProbe({
          'src/app/layout.tsx':
              'import "./a.css";\nimport "../styles/b.css";\n',
          'src/app/a.css': 'a { b: c }',
          'src/styles/b.css': _tw,
        }),
        'src/app',
      );
      expect(result.sheets, ['src/app/a.css', 'src/styles/b.css']);
      expect(result.primary, 'src/styles/b.css');
      expect(result.importsTailwindV4, isTrue);
      expect(result.unreadable, isEmpty);
    });

    test('no Tailwind: the first sheet of the layout is the primary one', () {
      final result = nextStylesheets(
        InMemoryProbe({
          'app/layout.tsx': 'import "./x.css";\nimport "./y.css";\n',
          'app/x.css': '',
          'app/y.css': '',
        }),
        'app',
      );
      expect(result.primary, 'app/x.css');
      expect(result.importsTailwindV4, isFalse);
    });

    test('no layout, or no css in it: <dir>/globals.css', () {
      for (final files in [
        <String, String>{},
        {'src/app/layout.tsx': 'export default 1;\n'},
        {'src/app/layout.tsx': 'import "tailwindcss/theme.css";\n'},
      ]) {
        final result = nextStylesheets(InMemoryProbe(files), 'src/app');
        expect(result.primary, 'src/app/globals.css');
        expect(result.sheets, ['src/app/globals.css']);
        expect(result.importsTailwindV4, isFalse);
        expect(result.unreadable, isEmpty);
      }
    });

    test('the same sheet imported twice counts once', () {
      final result = nextStylesheets(
        InMemoryProbe({
          'src/app/layout.tsx': 'import "./a.css";\nimport "./a.css";\n',
          'src/app/a.css': '',
        }),
        'src/app',
      );
      expect(result.sheets, ['src/app/a.css']);
    });

    test('an imported file that is not there is left out', () {
      final result = nextStylesheets(
        InMemoryProbe({'src/app/layout.tsx': 'import "./nope.css";\n'}),
        'src/app',
      );
      expect(result.primary, 'src/app/globals.css');
    });

    test('a link is never read, and is said not to be readable', () {
      final result = nextStylesheets(
        _Links(
          {
            'src/app/layout.tsx': 'import "../styles/g.css";\n',
            'src/styles/g.css': _tw,
          },
          {'src/styles/g.css'},
        ),
        'src/app',
      );
      expect(result.importsTailwindV4, isFalse);
      expect(result.unreadable, ['src/styles/g.css']);
      expect(result.primary, 'src/styles/g.css');
    });

    test('a layout that is a link is not read: the fallback', () {
      final result = nextStylesheets(
        _Links(
          {
            'src/app/layout.tsx': 'import "../styles/g.css";\n',
            'src/styles/g.css': _tw,
          },
          {'src/app/layout.tsx'},
        ),
        'src/app',
      );
      expect(result.primary, 'src/app/globals.css');
    });

    test('a path that climbs out of the project is dropped', () {
      final result = nextStylesheets(
        InMemoryProbe({'app/layout.tsx': 'import "../../x.css";\n'}),
        'app',
      );
      expect(result.primary, 'app/globals.css');
    });

    test('the hostile layout: 190 000 lines, fast', () {
      final watch = Stopwatch()..start();
      final result = nextStylesheets(
        InMemoryProbe({
          'app/layout.tsx': '${'\n' * 190000}import "./a.css";\n',
          'app/a.css': _tw,
        }),
        'app',
      );
      expect(result.importsTailwindV4, isTrue);
      expect(watch.elapsedMilliseconds, lessThan(2000));
    });
  });

  group('relativeCssImport', () {
    test('from the sheet to brand.css', () {
      expect(
        relativeCssImport('src/app/globals.css', 'src/app/brand.css'),
        './brand.css',
      );
      expect(
        relativeCssImport('src/styles/globals.css', 'src/app/brand.css'),
        '../app/brand.css',
      );
      expect(
        relativeCssImport('styles/g.css', 'app/brand.css'),
        '../app/brand.css',
      );
      expect(
        relativeCssImport('app/deep/er/g.css', 'app/brand.css'),
        '../../brand.css',
      );
      expect(
        relativeCssImport('global.css', 'src/app/brand.css'),
        './src/app/brand.css',
      );
    });
  });
}
