import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;

import 'logo_raster.dart';
import 'process_runner.dart';
import 'toolchain_probe.dart';

/// «Converti in PNG» (Kit spec §2): the Kit cannot render an SVG on its own
/// (`dart:ui` has no SVG), but `rsvg-convert` (librsvg) can, when it is
/// installed. Offered only then: [find] looks for it on the PATH the app's
/// own commands run with.
///
/// The tool runs through [ProcessRunner] with an argument list — never a
/// shell string — and writes into a folder of its own under the system temp
/// dir, which goes away afterwards; the caller then stores the PNG with
/// `saveLogo`, which checks it like any other picked file. In the app the
/// runner is a [KillOnTimeoutProcessRunner]: an SVG that keeps the tool busy
/// past [timeout] has its process killed, not left on the CPU.
class SvgToPng {
  /// The binary looked up on the PATH.
  static const String tool = 'rsvg-convert';

  /// The side the SVG is rendered at: well over the 512 px icons need.
  static const int side = 1024;

  /// How long the tool may take before it is given up on.
  static const Duration timeout = Duration(seconds: 30);

  final ProcessRunner runner;

  /// Where a binary is on the PATH (the toolchain probe's `which`), or null.
  final String? Function(String binary) which;

  const SvgToPng({required this.runner, required this.which});

  /// Where `rsvg-convert` is; null when it is not installed.
  String? find() => which(tool);

  /// The SVG at [svgPath] rendered by [executable] (what [find] gave) at
  /// [side] px on its longer side, the aspect kept: the PNG's bytes. Null
  /// when the tool fails, times out, writes nothing, or writes more than
  /// the Kit imports ([LogoRaster.maxInputBytes]).
  Future<Uint8List?> convert(String executable, String svgPath) async {
    Directory? temp;
    try {
      temp = Directory.systemTemp.createTempSync('brainiac-logo-');
      final out = p.join(temp.path, 'logo.png');
      final result = await runner.run(executable, [
        '-w',
        '$side',
        '-h',
        '$side',
        // Fit the box: a wide or tall SVG is not stretched to a square.
        '-a',
        svgPath,
        '-o',
        out,
      ], timeout: timeout);
      if (!result.ok) return null;
      final file = File(out);
      if (!file.existsSync()) return null;
      final length = file.lengthSync();
      if (length == 0 || length > LogoRaster.maxInputBytes) return null;
      return file.readAsBytesSync();
    } catch (_) {
      return null;
    } finally {
      try {
        temp?.deleteSync(recursive: true);
      } catch (_) {
        // The system cleans its temp dir; nothing of the project's is there.
      }
    }
  }
}

/// `rsvg-convert` when it is there, else the drawing the app does itself
/// (`flutter_svg`): macOS and Windows come without librsvg. The app's own
/// knows fewer SVG features (no filters), so the tool stays first.
class SvgToPngAnywhere extends SvgToPng {
  const SvgToPngAnywhere({required super.runner, required super.which});

  /// What [find] says without the tool; not a path, so never run.
  static const String builtIn = 'flutter_svg';

  /// Over this an SVG is not drawn here: it would hold up the window.
  static const int maxBuiltInBytes = 1024 * 1024;

  @override
  String find() => super.find() ?? builtIn;

  @override
  Future<Uint8List?> convert(String executable, String svgPath) async {
    if (executable != builtIn) return super.convert(executable, svgPath);
    try {
      final file = File(svgPath);
      if (file.lengthSync() > maxBuiltInBytes) return null;
      return await draw(utf8.decode(file.readAsBytesSync()));
    } catch (_) {
      return null;
    }
  }

  /// [svg] at [SvgToPng.side] px on its longer side, the aspect kept.
  static Future<Uint8List?> draw(String svg) async {
    final info = await vg.loadPicture(SvgStringLoader(svg), null);
    ui.Picture? scaled;
    ui.Image? image;
    try {
      final size = info.size;
      if (size.isEmpty || !size.isFinite) return null;
      final scale = SvgToPng.side / size.longestSide;
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..scale(scale)
        ..drawPicture(info.picture);
      scaled = recorder.endRecording();
      image = await scaled.toImage(
        (size.width * scale).round().clamp(1, SvgToPng.side),
        (size.height * scale).round().clamp(1, SvgToPng.side),
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      info.picture.dispose();
      scaled?.dispose();
      image?.dispose();
    }
  }
}

/// The converter the Identità panel uses: `rsvg-convert` on the PATH the
/// toolchain probe reads, or the app's own. Tests swap it for a fake runner.
final svgToPngProvider = Provider<SvgToPng>(
  (ref) => SvgToPngAnywhere(
    runner: const KillOnTimeoutProcessRunner(),
    which: ref.watch(toolchainProbeProvider).which,
  ),
);
