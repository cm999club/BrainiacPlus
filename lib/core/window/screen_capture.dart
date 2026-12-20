import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Una fotografia dello schermo dell'app: PNG e misura in pixel.
typedef AppScreenShot = ({Uint8List png, int width, int height});

/// Il confine di disegno di tutta l'app, da cui [captureAppScreen] prende la
/// fotografia. Lo mette [WindowCorners] attorno a ogni pagina, così dentro
/// c'è anche quello che sta sopra la faccia (pagine aperte, fogli, dialoghi).
///
/// Solo i pixel che l'app disegna: niente di Android fuori dalla finestra,
/// nessun permesso nuovo. Il più recente montato vince (nei test se ne
/// montano più d'uno).
class AppScreenCapture extends StatefulWidget {
  final Widget child;

  const AppScreenCapture({super.key, required this.child});

  @override
  State<AppScreenCapture> createState() => _AppScreenCaptureState();
}

class _AppScreenCaptureState extends State<AppScreenCapture> {
  static _AppScreenCaptureState? _current;
  final _boundary = GlobalKey();

  @override
  void initState() {
    super.initState();
    _current = this;
  }

  @override
  void dispose() {
    if (identical(_current, this)) _current = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(key: _boundary, child: widget.child);
}

/// I byte di una fotografia al più grandi così: con la base64 restano sotto
/// il MiB di una trama del collegamento col computer.
const kAppScreenMaxPngBytes = 640 * 1024;

/// Fotografa l'app larga [targetWidth] pixel (le proporzioni restano). Se il
/// PNG supera [maxBytes] riprova più piccola, fino a un quarto. Null se non
/// c'è niente da fotografare (nessun confine montato, finestra vuota).
Future<AppScreenShot?> captureAppScreen({
  int targetWidth = 360,
  int maxBytes = kAppScreenMaxPngBytes,
}) async {
  final state = _AppScreenCaptureState._current;
  final object = state?._boundary.currentContext?.findRenderObject();
  if (object is! RenderRepaintBoundary || !object.attached) return null;
  final logical = object.size.width;
  if (logical <= 0 || object.size.height <= 0) return null;
  var width = targetWidth.toDouble();
  for (var round = 0; round < 3; round++) {
    final image = await object.toImage(pixelRatio: width / logical);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      final png = data.buffer.asUint8List();
      if (png.length <= maxBytes || round == 2) {
        if (png.length > maxBytes) return null;
        return (png: png, width: image.width, height: image.height);
      }
    } finally {
      image.dispose();
    }
    width /= 1.6;
  }
  return null;
}
