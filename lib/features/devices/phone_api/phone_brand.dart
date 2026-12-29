import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../../../core/brand_hub/brand_assets.dart';
import '../../../core/brand_hub/brand_assets_scanner.dart';
import '../../../core/brand_hub/brand_image_size.dart';
import '../../../core/services/brand_apply/generators.dart'
    show brandGeneratorsFor;
import '../../../core/services/brand_apply/project_probe.dart'
    show readProjectBytes;
import '../../../core/services/logo_raster.dart';
import '../../../core/services/svg_to_png.dart';
import '../../../core/theme/palette_suggest.dart';
import '../../ai_assistant/services/project_identity_service.dart';
import '../../dashboard/providers/project_kit_provider.dart'
    show staleGeneratorsOf;
import '../../dashboard/widgets/brand/brand_overview.dart';
import 'phone_session_api.dart';

/// Il brand di un progetto per la pagina «Brand» del telefono: leggerlo,
/// vederne loghi e grafiche in miniatura, cambiarne nome, frase, colori, temi
/// e caratteri. I file (il logo, le grafiche, «Applica») restano del PC.
///
/// Quello che arriva dal telefono è non fidato: un campo sconosciuto o un
/// valore che `identity.json` non accetterebbe rifiuta tutta la richiesta, e
/// un'immagine si legge solo se è fra i file del brand, mai attraverso un
/// link.
class PhoneBrand {
  final ProjectIdentityStore store;

  /// Dopo una scrittura: chi mostra l'identità sul PC la rilegge.
  final void Function(String project)? onSaved;

  const PhoneBrand({this.store = const ProjectIdentityStore(), this.onSaved});

  /// Quanti file per tipo arrivano al telefono; il conto è sempre intero.
  static const maxFiles = 60;

  /// Il lato più lungo di un'immagine: nella griglia, e aperta.
  static const smallSide = 256;
  static const largeSide = 900;

  /// Un messaggio della sessione sta sotto 1 MiB, base64 compreso.
  static const maxImageBytes = 700 * 1024;

  static const _editable = {
    'name',
    'tagline',
    'primary',
    'secondary',
    'accent',
    'schemes',
    'colors',
    'fonts',
    'suggest',
  };

  /// Com'è adesso `identity.json`, in poche lettere: il telefono la rimanda
  /// quando salva, e se nel frattempo il file è cambiato non lo copre.
  static String revOf(ProjectIdentity? id) => id == null
      ? ''
      : sha256
            .convert(utf8.encode(jsonEncode(id.toJson())))
            .toString()
            .substring(0, 16);

  Map<String, Object?> read(String project) {
    final id = store.load(project);
    final assets = BrandAssetsScanner.scanNow(project);
    final generators = {for (final g in brandGeneratorsFor(project)) g.id};
    final overview = BrandOverview(
      identity: id,
      assets: assets,
      applied: BrandOverview.appliedOf(
        id,
        generators: generators,
        stale: id == null
            ? const []
            : staleGeneratorsOf(id, applicable: generators),
      ),
    );
    final primary = switch (id?.logo) {
      final logo? => '${logo.png ?? logo.svg}',
      null => null,
    };
    return {
      'identity': id == null ? null : identityJson(id),
      'rev': revOf(id),
      'unreadable': store.isCorrupt(project),
      'contrast': ?overview.contrast?.name,
      'applied': overview.applied.name,
      'logos': _files(assets.logos, primary: primary),
      'graphics': _files(assets.graphics),
      'fonts': _files(assets.fonts),
    };
  }

  static Map<String, Object?> _files(List<String> all, {String? primary}) => {
    'count': all.length,
    'files': [
      for (final path in all.take(maxFiles))
        {
          'path': path,
          'name': path.split('/').last,
          if (path == primary) 'main': true,
        },
    ],
  };

  /// `project.brand.image`: un logo o una grafica in PNG. `image: null` se non
  /// si legge, `tooLarge` se è troppo grande anche rimpicciolita.
  Future<Map<String, Object?>> image(
    String project,
    Map<String, Object?> params,
  ) async {
    final path = params['path'];
    final assets = BrandAssetsScanner.scanNow(project);
    if (path is! String ||
        !(assets.logos.contains(path) || assets.graphics.contains(path))) {
      throw const PhoneApiError('gone', 'Questa immagine non c\'è più.');
    }
    var bytes = readProjectBytes(
      project,
      '.brainiac/$path',
      maxBytes: LogoRaster.maxInputBytes,
    );
    if (bytes == null) return {'image': null, 'tooLarge': true};
    if (path.toLowerCase().endsWith('.svg')) {
      if (bytes.length > SvgToPngAnywhere.maxBuiltInBytes) {
        return {'image': null, 'tooLarge': true};
      }
      bytes = await _drawn(bytes);
      if (bytes == null) return {'image': null};
    } else {
      // La misura dichiarata, prima di decodificare.
      final size = brandImageSize(bytes);
      if (size != null &&
          size.width * size.height > LogoRaster.defaultMaxPixels) {
        return {'image': null, 'tooLarge': true};
      }
    }
    final large = params['large'] == true;
    for (final side in large ? [largeSide, 512, smallSide] : [smallSide]) {
      final mini = await LogoRaster.decode(bytes, maxSide: side);
      if (mini == null) return {'image': null};
      if (mini.png.length > maxImageBytes) continue;
      return {
        'image': {
          'contentType': 'image/png',
          'width': mini.width,
          'height': mini.height,
          'base64': base64Encode(mini.png),
        },
      };
    }
    return {'image': null, 'tooLarge': true};
  }

  static Future<Uint8List?> _drawn(Uint8List svg) async {
    try {
      return await SvgToPngAnywhere.draw(utf8.decode(svg));
    } catch (_) {
      return null;
    }
  }

  /// `project.brand.set`: i campi di `set` al posto di quelli del file. Quelli
  /// assenti restano; `null` toglie un colore facoltativo o un carattere.
  /// `rev` è quella letta: se il file è cambiato intanto, `changed`.
  Map<String, Object?> write(String project, Map<String, Object?> params) {
    final set = params['set'];
    if (set is! Map ||
        set.isEmpty ||
        set.keys.any((k) => !_editable.contains(k))) {
      throw _bad('Non ho capito che cosa cambiare.');
    }
    if (store.isCorrupt(project)) {
      throw const PhoneApiError(
        'unreadable',
        'Il file del brand non si legge: sistemalo sul computer.',
      );
    }
    final current = store.load(project);
    if (params['rev'] != revOf(current)) {
      throw const PhoneApiError(
        'changed',
        'Intanto il brand è cambiato sul computer: lo rileggo.',
      );
    }
    final next = _edited(current, set);
    if (ProjectIdentity.tryFromJson(next.toJson()) == null) {
      throw _bad('Un nome o un carattere non va bene.');
    }
    if (next != current) {
      if (!store.save(project, next)) {
        throw const PhoneApiError(
          'failed',
          'Il computer non è riuscito a salvare.',
        );
      }
      onSaved?.call(project);
    }
    return read(project);
  }

  static ProjectIdentity _edited(ProjectIdentity? current, Map set) {
    final name = _text(set, 'name', ProjectIdentity.maxNameChars);
    final primary = _color(set, 'primary');
    if (current == null && (name == null || primary == null)) {
      throw _bad('Per creare il brand servono un nome e un colore.');
    }
    if (name != null && name.isEmpty) throw _bad('Il nome non può mancare.');
    var id =
        current ?? ProjectIdentity.defaults(name: name!, primary: primary!);
    id = id.copyWith(
      name: name,
      tagline: _text(set, 'tagline', ProjectIdentity.maxTaglineChars),
      primary: primary,
    );
    // Prima gli altri dal primario, poi quelli scritti a mano.
    if (set['suggest'] == true) id = suggestFromPrimary(id);
    if (set.containsKey('secondary')) {
      id = id.copyWith(secondary: _color(set, 'secondary', clears: true));
    }
    if (set.containsKey('accent')) {
      id = id.copyWith(accent: _color(set, 'accent', clears: true));
    }
    if (set.containsKey('schemes')) {
      final schemes = ColorSchemes.values.asNameMap()['${set['schemes']}'];
      if (schemes == null) throw _bad('Questo tema non esiste.');
      id = id.copyWith(schemes: schemes);
    }
    if (set.containsKey('colors')) {
      final colors = _part(set['colors'], const {
        'background',
        'surface',
        'text',
      });
      id = id.copyWith(
        background: _pair(colors, 'background', id.background),
        surface: _pair(colors, 'surface', id.surface),
        text: _pair(colors, 'text', id.text),
      );
    }
    if (set.containsKey('fonts')) {
      final fonts = _part(set['fonts'], const {'display', 'body', 'mono'});
      String? font(String role, String? old) {
        if (!fonts.containsKey(role)) return old;
        final family = _text(fonts, role, BrandFont.maxFamilyChars);
        return family == null || family.isEmpty ? null : family;
      }

      id = id.copyWith(
        fonts: IdentityFonts(
          display: font('display', id.fonts.display),
          body: font('body', id.fonts.body),
          mono: font('mono', id.fonts.mono),
        ),
      );
    }
    return id;
  }

  static PhoneApiError _bad(String reason) => PhoneApiError('badValue', reason);

  static Map _part(Object? raw, Set<String> keys) {
    if (raw is! Map || raw.keys.any((k) => !keys.contains(k))) {
      throw _bad('Non ho capito che cosa cambiare.');
    }
    return raw;
  }

  static String? _text(Map set, String key, int max) {
    final value = set[key];
    if (value == null) return null;
    if (value is! String || value.runes.length > max * 4) {
      throw _bad('Questo testo è troppo lungo.');
    }
    final text = value.trim();
    if (text.runes.length > max) throw _bad('Questo testo è troppo lungo.');
    return text;
  }

  static BrandColor? _color(Map set, String key, {bool clears = false}) {
    final value = set[key];
    if (value == null && (clears || !set.containsKey(key))) return null;
    return (value is String ? BrandColor.tryParse(value) : null) ??
        (throw _bad('Questo non è un colore.'));
  }

  static SchemePair _pair(Map colors, String key, SchemePair old) {
    if (!colors.containsKey(key)) return old;
    final pair = _part(colors[key], const {'light', 'dark'});
    return SchemePair(
      light: _color(pair, 'light') ?? old.light,
      dark: _color(pair, 'dark') ?? old.dark,
    );
  }
}
