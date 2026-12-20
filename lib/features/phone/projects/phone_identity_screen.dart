import '../../../core/widgets/heading_semantics.dart';
import '../phone_messages.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import 'phone_retry_state.dart';
import 'phone_session_models.dart';
import 'phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// L'identità del progetto, in sola lettura: il nome, la frase, i colori, i
/// font. Si modifica sul computer, nel pannello Identità: la sessione brand
/// sul PC è la sola che la scrive.
class PhoneIdentityScreen extends ConsumerStatefulWidget {
  final String project;
  final String projectName;

  const PhoneIdentityScreen({
    super.key,
    required this.project,
    required this.projectName,
  });

  @override
  ConsumerState<PhoneIdentityScreen> createState() =>
      _PhoneIdentityScreenState();
}

class _PhoneIdentityScreenState extends ConsumerState<PhoneIdentityScreen> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  PhoneIdentity? _identity;
  var _loaded = false;
  String? _error;

  /// Il logo PNG, se il PC lo manda (vedi `project.logo`).
  Uint8List? _logo;
  double? _logoRatio;
  String? _logoNote;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loaded = false;
      _error = null;
    });
    try {
      final result = await ref.read(phoneSessionClientProvider).call(
        'project.identity',
        {'project': widget.project},
      );
      if (!mounted) return;
      final identity = PhoneIdentity.fromJson(result['identity']);
      setState(() {
        _identity = identity;
        _loaded = true;
      });
      if (identity != null && identity.hasPngLogo) {
        unawaited(_loadLogo());
      } else if (identity != null && identity.hasSvgLogo) {
        setState(() => _logoNote = _t.pidLogoSvg);
      }
    } on PhoneApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = phoneFailureText(e, _t);
          _loaded = true;
        });
      }
    }
  }

  /// Il logo PNG del progetto. Troppo grande per il telefono, o non letto: la
  /// nota lo dice, la scheda resta com'è.
  Future<void> _loadLogo() async {
    try {
      final result = await ref.read(phoneSessionClientProvider).call(
        'project.logo',
        {'project': widget.project},
      );
      if (!mounted) return;
      final logo = result['logo'];
      if (logo is! Map || logo['base64'] is! String) {
        setState(() {
          _logoNote = result['tooLarge'] == true
              ? _t.pidLogoTooBig
              : _t.pidLogoUnreadable;
        });
        return;
      }
      final width = (logo['width'] as num?)?.toDouble() ?? 0;
      final height = (logo['height'] as num?)?.toDouble() ?? 0;
      // Una proporzione che non si può disegnare: niente logo, non una scheda rotta.
      if (width <= 0 || height <= 0) {
        setState(() => _logoNote = _t.pidLogoUnreadable);
        return;
      }
      final bytes = base64Decode(logo['base64'] as String);
      setState(() {
        _logo = bytes;
        _logoRatio = width / height;
        _logoNote = null;
      });
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _logoNote = phoneActionFailureText(e, _t));
    } on FormatException {
      if (mounted) {
        setState(() => _logoNote = _t.pidLogoUnreadable);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(
          child: Text(context.l10n.pidTitle(widget.projectName)),
        ),
      ),
      body: CosmicBackdrop(
        focus: const Alignment(-0.6, -0.9),
        child: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return PhoneRetryState(message: _error!, onRetry: _load);
    }
    final id = _identity;
    if (id == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            context.l10n.pidNone,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              height: 1.45,
              color: hudMuted(context, 0.75),
            ),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      children: [
        Text(
          id.name,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        if (id.tagline.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            id.tagline,
            style: TextStyle(fontSize: 15, color: hudMuted(context, 0.8)),
          ),
        ],
        const SizedBox(height: 18),
        _panel(
          context,
          AppIcons.palette,
          Neon.magenta,
          context.l10n.pidColors,
          [
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _swatch(context.l10n.idPrimary, id.primary),
                if (id.secondary != null)
                  _swatch(context.l10n.idSecondary, id.secondary!),
                if (id.accent != null)
                  _swatch(context.l10n.idAccent, id.accent!),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              context.l10n.pidSchemes(id.schemes),
              style: TextStyle(fontSize: 14.5, color: hudMuted(context, 0.8)),
            ),
            const SizedBox(height: 10),
            _pairRow(context, context.l10n.pidBackground, id.background),
            _pairRow(context, context.l10n.pidSurface, id.surface),
            _pairRow(context, context.l10n.pidText, id.text),
          ],
        ),
        _panel(context, AppIcons.fileText, Neon.blue, context.l10n.idFont, [
          _fontRow(context, context.l10n.idFontHeadings, id.fontDisplay),
          _fontRow(context, context.l10n.pidText, id.fontBody),
          _fontRow(context, context.l10n.pidMono, id.fontMono),
        ]),
        _panel(context, AppIcons.glow, Neon.orange, context.l10n.idLogo, [
          if (_logo != null && _logoRatio != null)
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: 140,
                  maxWidth: 320,
                ),
                child: AspectRatio(
                  aspectRatio: _logoRatio!,
                  child: Image.memory(
                    _logo!,
                    fit: BoxFit.contain,
                    // La miniatura è piccola: si decodifica alla sua altezza, non
                    // a quella intera; un'immagine che non si apre non rompe la scheda.
                    cacheHeight: 280,
                    semanticLabel: context.l10n.pidLogoOf(id.name),
                    errorBuilder: (context, error, stack) => Text(
                      _t.pidLogoUnreadable,
                      style: TextStyle(color: hudMuted(context, 0.8)),
                    ),
                  ),
                ),
              ),
            ),
          if (_logoNote != null)
            Text(
              _logoNote!,
              style: TextStyle(
                fontSize: 15,
                height: 1.4,
                color: hudMuted(context, 0.8),
              ),
            )
          else if (!id.hasLogo)
            Text(
              context.l10n.pidNoLogo,
              style: TextStyle(
                fontSize: 15,
                height: 1.4,
                color: hudMuted(context, 0.8),
              ),
            ),
        ]),
      ],
    );
  }

  /// Una lastra di vetro con il suo titolo: colori, caratteri, logo.
  Widget _panel(
    BuildContext context,
    IconData icon,
    Color color,
    String title,
    List<Widget> children,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: NeonGlass(
      radius: 20,
      fill: 0.08,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NeonIconBadge(icon: icon, color: color, size: 28),
              const SizedBox(width: 10),
              Expanded(child: _section(context, title)),
            ],
          ),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    ),
  );

  Widget _section(BuildContext context, String title) => Padding(
    padding: EdgeInsets.zero,
    child: HeadingSemantics(
      level: 2,
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    ),
  );

  Widget _swatch(String label, String hex) {
    final color = _colorOf(hex);
    return Semantics(
      label: '$label $hex',
      child: ExcludeSemantics(
        child: Column(
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white24),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
            Text(
              hex,
              style: TextStyle(color: HudTheme.violetSoft, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pairRow(BuildContext context, String label, PhoneIdentityPair? p) {
    if (p == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        label: context.l10n.piPair(label, p.light, p.dark),
        child: ExcludeSemantics(
          child: Row(
            children: [
              _dot(p.light),
              const SizedBox(width: 6),
              _dot(p.dark),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '$label · ${p.light} / ${p.dark}',
                  style: const TextStyle(color: Colors.white, fontSize: 14.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(String hex) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      color: _colorOf(hex),
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white24),
    ),
  );

  Widget _fontRow(BuildContext context, String role, String? family) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      family == null ? context.l10n.pidNotChosen(role) : '$role · $family',
      style: TextStyle(
        fontSize: 15,
        color: family == null ? hudMuted(context, 0.6) : Colors.white,
      ),
    ),
  );
}

/// Un hex `#RRGGBB` come colore. Un valore malformato resta grigio: il
/// telefono non inventa un colore.
Color _colorOf(String hex) {
  final clean = hex.replaceFirst('#', '');
  final value = int.tryParse(clean, radix: 16);
  if (clean.length != 6 || value == null) return Colors.grey;
  return Color(0xFF000000 | value);
}
