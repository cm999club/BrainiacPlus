import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/logo_raster.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/svg_to_png.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// A runner that records each call and does what [onRun] says: it plays
/// `rsvg-convert`, writing (or not) the file after `-o`.
class _FakeRunner implements ProcessRunner {
  final ProcessRunResult Function(String exe, List<String> args) onRun;
  final calls = <(String, List<String>, Duration?)>[];

  _FakeRunner(this.onRun);

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add((executable, args, timeout));
    return onRun(executable, args);
  }
}

/// The path after `-o`.
String _outOf(List<String> args) => args[args.indexOf('-o') + 1];

void main() {
  group('without rsvg-convert the app draws it', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('svg_any'));
    tearDown(() => dir.deleteSync(recursive: true));

    final runner = _FakeRunner((_, _) => throw StateError('no tool to run'));
    final any = SvgToPngAnywhere(runner: runner, which: (_) => null);
    String svg(String text) {
      final f = File(p.join(dir.path, 'a.svg'))..writeAsStringSync(text);
      return f.path;
    }

    test('a wide SVG keeps its shape', () async {
      final png = await any.convert(
        any.find(),
        svg(
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100">'
          '<rect width="200" height="100" fill="#F97316"/></svg>',
        ),
      );
      expect(await LogoRaster.declaredSize(png!), (width: 1024, height: 512));
      expect(runner.calls, isEmpty);
    });

    test('a broken or huge file gives nothing', () async {
      expect(await any.convert(any.find(), svg('not an svg')), isNull);
      expect(
        await any.convert(
          any.find(),
          svg('<svg>${' ' * SvgToPngAnywhere.maxBuiltInBytes}</svg>'),
        ),
        isNull,
      );
    });

    test('with the tool there, the tool draws', () {
      final tool = SvgToPngAnywhere(runner: runner, which: (_) => '/bin/r');
      expect(tool.find(), '/bin/r');
    });
  });

  const svg = '/project/.brainiac/identity/logo.svg';
  final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);

  group('SvgToPng', () {
    test('finds rsvg-convert through the probe, and says null without it', () {
      final asked = <String>[];
      final found = SvgToPng(
        runner: _FakeRunner((_, _) => const ProcessRunResult.ok('')),
        which: (binary) {
          asked.add(binary);
          return '/usr/bin/rsvg-convert';
        },
      );
      expect(found.find(), '/usr/bin/rsvg-convert');
      expect(asked, ['rsvg-convert']);
      final none = SvgToPng(
        runner: _FakeRunner((_, _) => const ProcessRunResult.ok('')),
        which: (_) => null,
      );
      expect(none.find(), isNull);
    });

    test('runs the tool with an argument list (no shell), 1024 px, the SVG '
        'and a PNG in the system temp dir; gives the PNG and leaves no temp '
        'file', () async {
      late String out;
      final runner = _FakeRunner((exe, args) {
        out = _outOf(args);
        File(out).writeAsBytesSync(png);
        return const ProcessRunResult.ok('');
      });
      final converter = SvgToPng(runner: runner, which: (_) => null);

      final bytes = await converter.convert('/usr/bin/rsvg-convert', svg);

      expect(bytes, png);
      final (exe, args, timeout) = runner.calls.single;
      expect(exe, '/usr/bin/rsvg-convert');
      expect(args, ['-w', '1024', '-h', '1024', '-a', svg, '-o', out]);
      expect(p.isWithin(Directory.systemTemp.path, out), isTrue);
      expect(timeout, isNotNull);
      expect(File(out).existsSync(), isFalse, reason: 'the temp file goes');
      expect(Directory(p.dirname(out)).existsSync(), isFalse);
    });

    test('null when the tool fails, writes nothing, or writes more than the '
        'Kit imports', () async {
      final failing = SvgToPng(
        runner: _FakeRunner((_, _) => const ProcessRunResult.failed('bad svg')),
        which: (_) => null,
      );
      expect(await failing.convert('/usr/bin/rsvg-convert', svg), isNull);

      final silent = SvgToPng(
        runner: _FakeRunner((_, _) => const ProcessRunResult.ok('')),
        which: (_) => null,
      );
      expect(await silent.convert('/usr/bin/rsvg-convert', svg), isNull);

      late String out;
      final huge = SvgToPng(
        runner: _FakeRunner((_, args) {
          out = _outOf(args);
          File(out).writeAsBytesSync(Uint8List(LogoRaster.maxInputBytes + 1));
          return const ProcessRunResult.ok('');
        }),
        which: (_) => null,
      );
      expect(await huge.convert('/usr/bin/rsvg-convert', svg), isNull);
      expect(Directory(p.dirname(out)).existsSync(), isFalse);
    });

    test('a runner that throws is null too', () async {
      final throwing = SvgToPng(
        runner: _FakeRunner((_, _) => throw const ProcessException('x', [])),
        which: (_) => null,
      );
      expect(await throwing.convert('/usr/bin/rsvg-convert', svg), isNull);
    });
  });

  // «Converti in PNG» with the real tool, where it is installed: the fakes
  // above pin the arguments, this pins that rsvg-convert reads them as
  // meant (a wide logo fits 1024 px on its longer side, the aspect kept).
  final rsvg = _which(SvgToPng.tool);
  test(
    'the real rsvg-convert renders a wide SVG to a 1024 px PNG, aspect kept',
    () async {
      final dir = Directory.systemTemp.createTempSync('svg_to_png_real_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final svg = p.join(dir.path, 'logo.svg');
      File(svg).writeAsStringSync(
        '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" '
        'viewBox="0 0 200 100"><rect width="200" height="100" '
        'fill="#3B82F6"/><circle cx="100" cy="50" r="40" fill="#F97316"/>'
        '</svg>',
      );
      final png = await const SvgToPng(
        runner: KillOnTimeoutProcessRunner(),
        which: _which,
      ).convert(rsvg!, svg);
      expect(png, isNotNull);
      // The PNG signature, then IHDR's width and height (big-endian).
      expect(png!.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final header = ByteData.sublistView(png, 16, 24);
      expect(header.getUint32(0), SvgToPng.side);
      expect(header.getUint32(4), SvgToPng.side ~/ 2);
      expect(png.length, lessThanOrEqualTo(LogoRaster.maxInputBytes));
    },
    skip: rsvg == null ? '${SvgToPng.tool} is not installed here' : false,
  );
}

/// [binary] on the PATH, or null: the test's own `which`, so it does not
/// depend on the toolchain probe.
String? _which(String binary) {
  for (final dir in (Platform.environment['PATH'] ?? '').split(':')) {
    if (dir.isEmpty) continue;
    final f = File(p.join(dir, binary));
    if (f.existsSync()) return f.path;
  }
  return null;
}
