import 'package:material_ui/material_ui.dart';

import '../../../core/services/qr_code.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The pairing QR, drawn — the promise the old `qr_code_2` icon made and
/// never kept.
///
/// Always dark modules on a solid white card, whatever the app theme: a QR
/// on glassmorphism looks nice and scans badly, and this one exists only to
/// be scanned. Quiet zone of 4 modules per spec.
class PairingQr extends StatelessWidget {
  final String data;
  final double size;

  /// Cosa dice il codice a chi non lo vede; senza, «Codice QR di
  /// appaiamento».
  final String? semanticsLabel;

  const PairingQr({
    super.key,
    required this.data,
    this.size = 200,
    this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    final qr = encodeQr(data);
    return Semantics(
      label: semanticsLabel ?? context.l10n.pqLabel,
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 4 / (qr.size + 8)),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: CustomPaint(painter: _QrPainter(qr)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrCode qr;

  const _QrPainter(this.qr);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF0A0A0A);
    final module = size.width / qr.size;
    for (var row = 0; row < qr.size; row++) {
      for (var col = 0; col < qr.size; col++) {
        if (!qr.moduleAt(row, col)) continue;
        // Mezzo pixel di sovrapposizione: senza, l'antialiasing apre fessure
        // chiare tra moduli adiacenti alle scale non intere.
        canvas.drawRect(
          Rect.fromLTWH(col * module, row * module, module + 0.5, module + 0.5),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.qr != qr;
}
