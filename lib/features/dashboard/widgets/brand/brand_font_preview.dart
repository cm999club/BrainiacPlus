import 'dart:io';

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import '../../../../core/brand_hub/brand_assets.dart';
import '../../../../core/l10n/l10n.dart';
import '../hud/hud_theme.dart';

/// L'anteprima di un font del brand: un campione scritto nella famiglia
/// scelta. Un font caricato si legge dal suo file, una volta sola per
/// percorso; un Google o di sistema usa il nome, e se non è installato la
/// riga lo dice (Flutter ripiega sul font di default, in silenzio).
class BrandFontPreview extends StatefulWidget {
  /// Il campione: lettere, cifre e una frase, per giudicare un font a colpo
  /// d'occhio.
  static const letters = 'Aa Ee Gg 0123456789';

  /// La chiave sotto cui si carica un font caricato: il percorso e la taglia
  /// del file, così un file riscritto sotto lo stesso nome si carica di nuovo
  /// invece di restare il vecchio font per tutta la vita dell'app.
  static String keyFor(String path) {
    final file = File(path);
    final size = file.existsSync() ? file.lengthSync() : -1;
    return 'brandfont.${'$path|$size'.hashCode.abs()}';
  }

  static final _loaded = <String, Future<bool>>{};

  final String? family;
  final FontSource source;
  final String? file;
  final bool unset;

  /// The sample is a line of code.
  final bool mono;

  const BrandFontPreview({
    super.key,
    required String this.family,
    required this.source,
    this.file,
    this.mono = false,
  }) : unset = false;

  const BrandFontPreview.unset({super.key})
    : family = null,
      source = FontSource.system,
      file = null,
      mono = false,
      unset = true;

  @override
  State<BrandFontPreview> createState() => _BrandFontPreviewState();
}

class _BrandFontPreviewState extends State<BrandFontPreview> {
  Future<bool>? _load;

  @override
  void initState() {
    super.initState();
    _startLoad();
  }

  @override
  void didUpdateWidget(covariant BrandFontPreview old) {
    super.didUpdateWidget(old);
    if (old.file != widget.file || old.source != widget.source) _startLoad();
  }

  void _startLoad() {
    final file = widget.file;
    if (widget.source != FontSource.uploaded || file == null) {
      _load = null;
      return;
    }
    if (!File(file).existsSync()) {
      _load = Future.value(false);
      return;
    }
    _load = BrandFontPreview._loaded.putIfAbsent(
      BrandFontPreview.keyFor(file),
      () async {
        try {
          final bytes = File(file).readAsBytesSync();
          final loader = FontLoader(BrandFontPreview.keyFor(file))
            ..addFont(
              Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
            );
          await loader.load();
          return true;
        } catch (_) {
          return false;
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.unset) {
      return _frame(
        Text(
          context.l10n.bpNoFont,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
        ),
      );
    }
    final family = widget.family!;
    final file = widget.file;
    if (widget.source == FontSource.uploaded && file != null) {
      // A missing file is known at once, without waiting for the load.
      if (!File(file).existsSync()) {
        return _frame(
          _caption(
            context.l10n.bpFontMissing(file.split('/').last),
            danger: true,
          ),
          family: family,
        );
      }
      return FutureBuilder<bool>(
        future: _load,
        builder: (context, snap) {
          if (snap.data == false) {
            return _frame(
              _caption(
                context.l10n.bpFontMissing(file.split('/').last),
                danger: true,
              ),
              family: family,
            );
          }
          // Still reading: the sample is drawn in the fallback face, then
          // switches to the uploaded one without moving.
          final loaded = snap.data == true;
          return _frame(
            _sample(loaded ? BrandFontPreview.keyFor(widget.file!) : null),
            family: family,
          );
        },
      );
    }
    final notInstalledNote = widget.source == FontSource.google
        ? context.l10n.bpFontFallback(family)
        : null;
    return _frame(_sample(family), family: family, note: notInstalledNote);
  }

  /// Big, as a title or a price is; then small, as a text is read.
  Widget _sample(String? fontFamily) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (text, size) in [
        (BrandFontPreview.letters, 26.0),
        (
          widget.mono
              ? "final brand = Brand('0O 1lI {} => ;');"
              : context.l10n.bpFontSample,
          14.0,
        ),
      ])
        Text(
          text,
          style: TextStyle(
            color: Colors.white,
            fontSize: size,
            height: 1.4,
            fontFamily: fontFamily,
          ),
        ),
    ],
  );

  Widget _caption(String text, {bool danger = false}) => Text(
    text,
    style: TextStyle(
      color: danger ? HudTheme.danger : Colors.white.withValues(alpha: 0.7),
      fontSize: 12,
    ),
  );

  /// La cornice dell'anteprima: una scheda scura, la famiglia in alto come
  /// etichetta, il campione e, se serve, una nota in fondo.
  Widget _frame(Widget body, {String? family, String? note}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.22),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (family != null) ...[
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                  color: HudTheme.accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  family,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: HudTheme.accent,
                    fontSize: 11,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        body,
        if (note != null) ...[const SizedBox(height: 8), _caption(note)],
      ],
    ),
  );
}
