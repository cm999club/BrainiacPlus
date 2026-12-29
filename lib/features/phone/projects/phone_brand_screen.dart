import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/brand_hub/brand_font_catalogue.dart';
import '../../../core/brand_hub/brand_font_roles.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/services/logo_raster.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/palette_suggest.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../../core/window/page_title.dart';
import '../../ai_assistant/services/project_identity_service.dart';
import '../../ai_assistant/widgets/project/identity_palette_section.dart';
import '../../ai_assistant/widgets/project/identity_section.dart';
import '../../dashboard/widgets/brand/brand_overview.dart';
import '../../dashboard/widgets/brand/brand_preview.dart';
import '../../dashboard/widgets/brand/brand_use_section.dart'
    show brandAppliedLabel;
import '../phone_messages.dart';
import '../phone_session_client.dart';
import 'phone_brand_models.dart';
import 'phone_chat_view.dart';
import 'phone_retry_state.dart';
import 'phone_session_models.dart' show phoneLogoBytes;
import 'phone_session_providers.dart';

/// Le parti del brand sul telefono: una pagina ciascuna.
enum _Part { overview, colors, fonts, logo, graphics }

/// Il brand del progetto dal telefono: si vede com'è e se ne cambiano nome,
/// frase, colori, temi e caratteri. Si salva da sé sul computer, con
/// «Annulla». Loghi e grafiche si guardano; aggiungerli e «Applica» restano
/// sul computer.
class PhoneBrandScreen extends ConsumerStatefulWidget {
  final String project;
  final String projectName;

  const PhoneBrandScreen({
    super.key,
    required this.project,
    required this.projectName,
  });

  /// Quanto si aspetta dopo l'ultima modifica prima di mandarla.
  static const saveDelay = Duration(milliseconds: 900);

  @override
  ConsumerState<PhoneBrandScreen> createState() => _PhoneBrandScreenState();
}

class _PhoneBrandScreenState extends ConsumerState<PhoneBrandScreen> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  PhoneBrandData? _data;
  String? _error;
  var _part = _Part.overview;

  /// Quello che si vede e si modifica; null finché non c'è un brand.
  ProjectIdentity? _draft;
  final Set<String> _invalid = {};

  final _name = TextEditingController();
  final _tagline = TextEditingController();
  final _fonts = {
    for (final role in FontRole.values) role: TextEditingController(),
  };
  final _scroll = ScrollController();

  /// I campi dei colori ripartono da [_draft] quando cresce.
  var _gen = 0;

  Timer? _timer;
  var _saving = false;
  String? _saveError;

  /// Il computer aveva cambiato altro: le modifiche di qui sono rimaste.
  var _merged = false;
  final List<ProjectIdentity> _undo = [];

  String? _paletteMessage;
  ProjectIdentity? _beforeSuggest;
  late PhoneSessionClient _client;
  late _Pictures _pictures;
  Uint8List? _logo;
  var _allGraphics = false;

  @override
  void initState() {
    super.initState();
    _client = ref.read(phoneSessionClientProvider);
    _pictures = _Pictures(_client, widget.project);
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    // Chiusa prima del salvataggio: la modifica parte lo stesso.
    final data = _data, draft = _draft;
    if (data != null && draft != null && _ready && !_saving) {
      unawaited(
        _client
            .call('project.brand.set', {
              'project': widget.project,
              'rev': data.rev,
              'set': phoneBrandChanges(data.identity, draft),
            })
            .then((_) {}, onError: (_) {}),
      );
    }
    _name.dispose();
    _tagline.dispose();
    _scroll.dispose();
    for (final c in _fonts.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ── Leggere ───────────────────────────────────────────────────────────

  Future<PhoneBrandData> _fetch() async {
    try {
      return PhoneBrandData.fromJson(
        await _client.call('project.brand', {'project': widget.project}),
      );
    } on PhoneApiException catch (e) {
      if (e.code != 'unknownMethod') rethrow;
      // Un computer più vecchio: quello che sa dire.
      return PhoneBrandData.older(
        await _client.call('project.identity', {'project': widget.project}),
      );
    }
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final data = await _fetch();
      if (!mounted) return;
      // Una modifica non ancora partita resta.
      final pending = _ready
          ? phoneBrandChanges(_data!.identity, _draft!)
          : null;
      setState(() => _take(data, pending: pending));
      _pictures = _Pictures(_client, widget.project);
      unawaited(_loadLogo());
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      final words = phoneFailureText(e, _t);
      if (_data == null) {
        setState(() => _error = words);
      } else {
        _say(words);
      }
    }
  }

  void _take(PhoneBrandData data, {Map<String, Object?>? pending}) {
    _data = data;
    final id = data.identity;
    final draft = id != null && pending != null
        ? phoneBrandMerged(id, pending)
        : id;
    _seed(draft);
    if (pending != null) _plan();
  }

  void _seed(ProjectIdentity? id) {
    _draft = id;
    _put(_name, id?.name ?? '');
    _put(_tagline, id?.tagline ?? '');
    _put(_fonts[FontRole.display]!, id?.fonts.display ?? '');
    _put(_fonts[FontRole.body]!, id?.fonts.body ?? '');
    _put(_fonts[FontRole.mono]!, id?.fonts.mono ?? '');
    _invalid.clear();
    _beforeSuggest = null;
    _gen++;
  }

  /// Un campo che dice già [text] non si tocca: il cursore resta dov'è.
  static void _put(TextEditingController c, String text) {
    if (c.text.trim() != text) c.text = text;
  }

  Future<void> _loadLogo() async {
    final data = _data;
    if (data?.identity?.logo == null) return;
    Uint8List? bytes;
    final main = data!.logos.files.where((f) => f.main).firstOrNull;
    if (main != null) {
      bytes = await _pictures.of(main.path);
    } else {
      try {
        bytes = phoneLogoBytes(
          await _client.call('project.logo', {'project': widget.project}),
        );
      } on PhoneApiException {
        bytes = null;
      }
    }
    if (mounted) setState(() => _logo = bytes);
  }

  // ── Modificare e salvare ──────────────────────────────────────────────

  bool get _canEdit => _data?.canEdit ?? false;

  bool get _formOk {
    final d = _draft;
    return d != null &&
        d.name.trim().isNotEmpty &&
        _invalid.isEmpty &&
        d.name.trim().runes.length <= ProjectIdentity.maxNameChars &&
        d.tagline.trim().runes.length <= ProjectIdentity.maxTaglineChars &&
        identityFontOk(d.fonts.display) &&
        identityFontOk(d.fonts.body) &&
        identityFontOk(d.fonts.mono);
  }

  bool get _dirty =>
      _draft != null && phoneBrandChanges(_data?.identity, _draft!).isNotEmpty;

  /// C'è qualcosa da mandare, e il computer lo accetterebbe.
  bool get _ready => _canEdit && _formOk && _dirty;

  void _edit(ProjectIdentity next) {
    setState(() {
      _draft = next;
      _saveError = null;
      _merged = false;
      _paletteMessage = null;
      _beforeSuggest = null;
    });
    _plan();
  }

  void _plan([Duration delay = PhoneBrandScreen.saveDelay]) {
    _timer?.cancel();
    if (_ready) _timer = Timer(delay, () => unawaited(_save()));
  }

  Future<void> _save({bool remember = true, bool again = true}) async {
    _timer?.cancel();
    if (!mounted || _saving || !_ready) return;
    final before = _data!.identity, sent = _draft!;
    final changes = phoneBrandChanges(before, sent);
    setState(() {
      _saving = true;
      _saveError = null;
    });
    var retry = false;
    try {
      final data = PhoneBrandData.fromJson(
        await _client.call('project.brand.set', {
          'project': widget.project,
          'rev': _data!.rev,
          'set': changes,
        }),
      );
      if (!mounted) return;
      setState(() {
        if (remember && before != null) {
          _undo.add(before);
          if (_undo.length > 20) _undo.removeAt(0);
        }
        _data = data;
        // Scritto altro intanto: parte dopo, sopra quello salvato.
        final now = _draft;
        if (now != null && now != sent) _plan();
      });
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'changed' && again) {
        retry = await _mergeWithComputer();
      } else {
        setState(() => _saveError = phoneActionFailureText(e, _t));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (retry) await _save(remember: remember, again: false);
  }

  /// Il file è cambiato sul computer: si rilegge, e le modifiche di qui
  /// tornano sopra, campo per campo.
  Future<bool> _mergeWithComputer() async {
    try {
      final data = await _fetch();
      if (!mounted) return false;
      final pending = phoneBrandChanges(_data!.identity, _draft!);
      setState(() {
        _undo.clear();
        _take(data, pending: pending);
        _merged = true;
      });
      return true;
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _saveError = phoneActionFailureText(e, _t));
      return false;
    }
  }

  Future<void> _undoLast() async {
    if (_undo.isEmpty || _saving) return;
    setState(() => _seed(_undo.removeLast()));
    await _save(remember: false);
  }

  void _create() {
    setState(
      () => _seed(
        ProjectIdentity.defaults(
          name: widget.projectName,
          primary: BrandColor('#6366F1'),
        ),
      ),
    );
    _plan(Duration.zero);
  }

  void _suggest() {
    final before = _beforeSuggest ?? _draft!;
    _edit(suggestFromPrimary(_draft!));
    setState(() {
      _beforeSuggest = before;
      _gen++;
    });
  }

  void _undoSuggest() {
    final b = _beforeSuggest!;
    _edit(
      _draft!.copyWith(
        primary: b.primary,
        secondary: b.secondary,
        accent: b.accent,
        background: b.background,
        surface: b.surface,
        text: b.text,
      ),
    );
    setState(() => _gen++);
  }

  Future<void> _extract() async {
    final raster = await LogoRaster.decode(_logo!);
    final colors = raster == null
        ? const <BrandColor>[]
        : await LogoRaster.dominant(raster);
    if (!mounted) return;
    if (colors.isEmpty) {
      setState(() => _paletteMessage = context.l10n.idNoColors);
      return;
    }
    _edit(
      _draft!.copyWith(
        primary: colors[0],
        secondary: colors.length > 1 ? colors[1] : _draft!.secondary,
        accent: colors.length > 2 ? colors[2] : _draft!.accent,
      ),
    );
    setState(() => _gen++);
  }

  void _say(String words) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(words)));

  var _asking = false;

  /// Una chat nuova del progetto con la richiesta già scritta: la manda la
  /// persona.
  Future<void> _ask(String prompt) async {
    if (_asking) return;
    _asking = true;
    try {
      final created = await _client.call('chat.new', {
        'project': widget.project,
      });
      final id = created['sessionId']?.toString() ?? '';
      if (!mounted || id.isEmpty) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PhoneChatView(
            project: widget.project,
            projectName: widget.projectName,
            sessionId: id,
            title: created['title']?.toString() ?? _t.pclNew,
            draft: prompt,
          ),
        ),
      );
    } on PhoneApiException catch (e) {
      if (mounted) _say(phoneActionFailureText(e, _t));
    } finally {
      _asking = false;
    }
  }

  // ── La pagina ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Tornato il collegamento, si rilegge; quello che non era partito parte.
    ref.listen(phoneLinkProvider.select((s) => s.connected), (was, up) {
      if (up && was != true) unawaited(_load());
    });
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(
          child: Text(context.l10n.pbTitle(widget.projectName)),
        ),
      ),
      // Il tema dei pezzi di vetro, sul cielo delle altre pagine del telefono.
      body: GlassPane(
        child: CosmicBackdrop(
          focus: const Alignment(-0.6, -0.9),
          child: SafeArea(top: false, child: _body(context)),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final data = _data;
    if (_error != null) {
      return PhoneRetryState(message: _error!, onRetry: _load);
    }
    if (data == null) return const Center(child: CircularProgressIndicator());
    final t = context.l10n;
    final id = _draft;
    return Column(
      children: [
        if (id != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: GlassTabs<_Part>(
              tabs: [
                for (final (part, section, icon) in [
                  (_Part.overview, 'overview', AppIcons.glow),
                  (_Part.colors, 'colors', AppIcons.palette),
                  (_Part.fonts, 'fonts', AppIcons.textSize),
                  (_Part.logo, 'logo', AppIcons.identity),
                  (_Part.graphics, 'graphics', AppIcons.fileImage),
                ])
                  GlassTab(
                    part,
                    part == _Part.overview ? t.bpBrand : t.bpSection(section),
                    icon,
                    key: ValueKey('phone.brand.${part.name}'),
                  ),
              ],
              selected: _part,
              onSelect: (part) {
                FocusScope.of(context).unfocus();
                setState(() => _part = part);
                if (_scroll.hasClients) _scroll.jumpTo(0);
              },
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
              children: [
                if (data.unreadable)
                  _notice(t.pbUnreadable)
                else if (!_canEdit)
                  _notice(t.pbReadOnly),
                if (_merged) _notice(t.pbMerged, color: GlassInk.done),
                if (id == null)
                  if (!data.unreadable) _empty(t) else const SizedBox.shrink()
                else
                  ...switch (_part) {
                    _Part.overview => _overview(id, data),
                    _Part.colors => _colors(id),
                    _Part.fonts => _fontsPart(id),
                    _Part.logo => _logoPart(id, data),
                    _Part.graphics => [_graphics(data)],
                  },
              ],
            ),
          ),
        ),
        if (id != null && _canEdit) _bar(t),
      ],
    );
  }

  Widget _notice(String words, {Color color = GlassInk.warn}) => GlassNotice(
    text: words,
    color: color,
    icon: AppIcons.info,
    margin: const EdgeInsets.only(bottom: 12),
  );

  Widget _empty(AppLocalizations t) => GlassEmpty(
    icon: AppIcons.glow,
    title: t.bpEmptyTitle,
    text: t.bpEmptyText,
    actions: [
      if (_canEdit)
        GlassButton(
          key: const ValueKey('phone.brand.create'),
          label: t.bpCreate,
          icon: AppIcons.add,
          primary: true,
          onPressed: _create,
        ),
    ],
  );

  Widget _bar(AppLocalizations t) {
    final failed = _saveError;
    final (icon, color, words) = failed != null
        ? (AppIcons.error, GlassInk.danger, failed)
        : !_formOk
        ? (AppIcons.edit, GlassInk.warn, t.bpNotSaved)
        : _saving || _dirty
        ? (AppIcons.save, GlassInk.soft, t.bpSaving)
        : (AppIcons.checkCircle, GlassInk.done, t.bpAllSaved);
    return GlassBar(
      status: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                words,
                key: const ValueKey('phone.brand.state'),
                style: TextStyle(color: color, fontSize: 14),
              ),
            ),
          ),
          if (failed != null)
            GlassButton(
              key: const ValueKey('phone.brand.retry'),
              label: t.commonRetry,
              icon: AppIcons.refresh,
              onPressed: () => unawaited(_save()),
            )
          else if (_undo.isNotEmpty)
            GlassButton(
              key: const ValueKey('phone.brand.undo'),
              label: t.boardUndo,
              icon: AppIcons.undo,
              onPressed: _saving ? null : () => unawaited(_undoLast()),
            ),
        ],
      ),
      actions: const [],
    );
  }

  List<Widget> _overview(ProjectIdentity id, PhoneBrandData data) {
    final t = context.l10n;
    final applied =
        BrandApplied.values.asNameMap()[data.applied] ?? BrandApplied.nothing;
    return [
      BrandHero(
        projectPath: widget.project,
        identity: id,
        logo: _LogoPicture(bytes: _logo, name: id.name, size: 76),
      ),
      const SizedBox(height: 14),
      if (_canEdit)
        GlassSection(
          title: t.idName,
          icon: AppIcons.edit,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              _field(
                const Key('phone-brand-name'),
                _name,
                t.idName,
                ProjectIdentity.maxNameChars,
                (v) => _edit(_draft!.copyWith(name: v)),
                error: id.name.trim().isEmpty ? t.idNameRequired : null,
              ),
              const SizedBox(height: 14),
              _field(
                const Key('phone-brand-tagline'),
                _tagline,
                t.idTagline,
                ProjectIdentity.maxTaglineChars,
                (v) => _edit(_draft!.copyWith(tagline: v)),
                hint: t.idTaglineField,
              ),
              const SizedBox(height: 12),
              GlassButton(
                key: const ValueKey('phone.brand.ask.tagline'),
                label: t.bpAskTagline,
                icon: AppIcons.agents,
                expand: true,
                onPressed: () =>
                    unawaited(_ask(t.bpAskTaglinePrompt(id.name.trim()))),
              ),
            ],
          ),
        ),
      GlassSection(
        title: t.bpSamples,
        icon: AppIcons.visibilityOn,
        hint: t.bpSamplesHint,
        child: BrandSamples(identity: id, stacked: true),
      ),
      if (data.complete) ...[
        GlassSection(
          title: t.bpAsk,
          icon: AppIcons.agents,
          hint: t.bpAskHint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (key, label, prompt, icon) in [
                ('post', t.bpAskPost, t.bpAskPostPrompt, AppIcons.fileImage),
                ('page', t.bpAskPage, t.bpAskPagePrompt, AppIcons.typeWeb),
                ('review', t.bpAskReview, t.bpAskReviewPrompt, AppIcons.search),
              ])
                GlassTile(
                  key: ValueKey('phone.brand.ask.$key'),
                  icon: icon,
                  title: label,
                  trailing: const Icon(AppIcons.chevronRight, size: 18),
                  onTap: () => unawaited(_ask(prompt)),
                ),
            ],
          ),
        ),
        GlassSection(
          title: t.bpSection('use'),
          icon: AppIcons.sparkles,
          child: Text(
            '${brandAppliedLabel(t, applied)}. ${t.pbOnComputer}',
            style: TextStyle(color: GlassInk.soft, fontSize: 14, height: 1.4),
          ),
        ),
      ],
    ];
  }

  Widget _field(
    Key key,
    TextEditingController controller,
    String label,
    int max,
    ValueChanged<String> onChanged, {
    String? hint,
    String? error,
  }) => TextField(
    key: key,
    controller: controller,
    onChanged: onChanged,
    inputFormatters: [LengthLimitingTextInputFormatter(max)],
    textCapitalization: TextCapitalization.sentences,
    style: const TextStyle(color: Colors.white, fontSize: 16),
    decoration: identityInputDecoration(label: label, hint: hint, error: error),
  );

  /// Da guardare soltanto: i campi ci sono, ma non si toccano.
  Widget _locked(Widget child) =>
      _canEdit ? child : AbsorbPointer(child: child);

  List<Widget> _colors(ProjectIdentity id) {
    final t = context.l10n;
    return [
      _locked(
        IdentityPaletteSection(
          key: ValueKey('phone.palette.$_gen'),
          draft: id,
          onChanged: _edit,
          onValidChanged: (field, valid) => setState(
            () => valid ? _invalid.remove(field) : _invalid.add(field),
          ),
          onSuggest: _suggest,
          onUndoSuggest: _beforeSuggest == null ? null : _undoSuggest,
          onExtract: _logo == null ? null : () => unawaited(_extract()),
          message: _paletteMessage,
        ),
      ),
      GlassSection(
        title: t.idSchemes,
        icon: AppIcons.sunrise,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final s in ColorSchemes.values)
              GlassTile(
                key: ValueKey('phone.brand.scheme.${s.name}'),
                title: t.pidSchemes(s.name),
                icon: switch (s) {
                  ColorSchemes.both => AppIcons.palette,
                  ColorSchemes.light => AppIcons.sunrise,
                  ColorSchemes.dark => AppIcons.sunset,
                },
                selected: id.schemes == s,
                onTap: _canEdit
                    ? () {
                        _edit(id.copyWith(schemes: s));
                        // I campi del tema tolto non bloccano il salvataggio.
                        setState(() {
                          _invalid.clear();
                          _gen++;
                        });
                      }
                    : null,
              ),
          ],
        ),
      ),
      BrandSamples(identity: id, stacked: true),
    ];
  }

  void _setFonts(IdentityFonts fonts) => _edit(_draft!.copyWith(fonts: fonts));

  void _fontTyped() => _setFonts(
    IdentityFonts(
      display: identityFamilyOf(_fonts[FontRole.display]!.text),
      body: identityFamilyOf(_fonts[FontRole.body]!.text),
      mono: identityFamilyOf(_fonts[FontRole.mono]!.text),
    ),
  );

  List<Widget> _fontsPart(ProjectIdentity id) {
    final t = context.l10n;
    return [
      if (_canEdit)
        GlassSection(
          title: t.bpPairings,
          icon: AppIcons.sparkles,
          hint: t.bpPairingsHint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final pair in BrandFontCatalogue.pairings)
                GlassTile(
                  key: ValueKey('phone.brand.pairing.${pair.id}'),
                  title: t.bpPairing(pair.id),
                  subtitle: '${pair.display} · ${pair.body} · ${pair.mono}',
                  selected:
                      id.fonts.display == pair.display &&
                      id.fonts.body == pair.body &&
                      id.fonts.mono == pair.mono,
                  onTap: () {
                    _put(_fonts[FontRole.display]!, pair.display);
                    _put(_fonts[FontRole.body]!, pair.body);
                    _put(_fonts[FontRole.mono]!, pair.mono);
                    _fontTyped();
                  },
                ),
            ],
          ),
        ),
      for (final role in FontRole.values)
        GlassSection(
          title: t.bhFontRole(role.name),
          icon: role == FontRole.mono ? AppIcons.code : AppIcons.textSize,
          hint: t.bpRoleHint(role.name),
          child: _locked(
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: IdentityFontField(
                role: role,
                controller: _fonts[role]!,
                onChanged: _fontTyped,
              ),
            ),
          ),
        ),
      if (_data!.fonts.files.isNotEmpty)
        GlassSection(
          title: t.bhUploadedFiles,
          icon: AppIcons.fileText,
          count: '${_data!.fonts.count}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final f in _data!.fonts.files)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(f.name, style: const TextStyle(fontSize: 14)),
                ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _logoPart(ProjectIdentity id, PhoneBrandData data) {
    final t = context.l10n;
    if (id.logo == null && data.logos.files.isEmpty) {
      return [
        GlassEmpty(
          icon: AppIcons.identity,
          title: t.bpStateNoLogo,
          text: t.pbAddOnComputer,
        ),
      ];
    }
    return [
      if (id.logo != null)
        GlassSection(
          title: t.bpGrounds,
          icon: AppIcons.visibilityOn,
          hint: t.bpGroundsHint,
          child: BrandLogoGrounds(
            projectPath: widget.project,
            identity: id,
            logo: _LogoPicture(bytes: _logo, name: id.name, size: 64),
          ),
        ),
      if (data.logos.files.isNotEmpty)
        GlassSection(
          title: t.bhLogos,
          icon: AppIcons.identity,
          count: '${data.logos.count}',
          child: _grid(data.logos.files),
        ),
      _more(data.logos),
      if (data.complete) _hint(t.pbAddOnComputer),
    ];
  }

  Widget _graphics(PhoneBrandData data) {
    final t = context.l10n;
    final files = data.graphics.files;
    if (files.isEmpty) {
      return GlassEmpty(
        icon: AppIcons.fileImage,
        title: t.pbNoGraphics,
        text: t.pbAddOnComputer,
      );
    }
    final shown = _allGraphics ? files : files.take(12).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassSection(
          title: t.bhGraphics,
          icon: AppIcons.fileImage,
          count: '${data.graphics.count}',
          child: _grid(shown, cover: true),
        ),
        if (shown.length < files.length)
          GlassButton(
            key: const ValueKey('phone.brand.graphics.all'),
            label: t.bpShowAll(files.length),
            expand: true,
            onPressed: () => setState(() => _allGraphics = true),
          )
        else
          _more(data.graphics),
        const SizedBox(height: 10),
        _hint(t.pbAddOnComputer),
      ],
    );
  }

  Widget _more(PhoneBrandFiles files) => files.count > files.files.length
      ? _hint(context.l10n.pbMore(files.count - files.files.length))
      : const SizedBox.shrink();

  Widget _hint(String words) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Text(
      words,
      style: TextStyle(color: GlassInk.soft, fontSize: 13.5, height: 1.4),
    ),
  );

  Widget _grid(List<PhoneBrandFile> files, {bool cover = false}) =>
      LayoutBuilder(
        builder: (context, box) {
          const gap = 12.0;
          final columns = (box.maxWidth / 170).floor().clamp(2, 5);
          final side = (box.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: 14,
            children: [
              for (final f in files)
                SizedBox(
                  width: side,
                  child: _BrandCard(
                    key: ValueKey('phone.brand.file.${f.path}'),
                    file: f,
                    picture: _pictures.of(f.path),
                    cover: cover,
                    side: side,
                    onOpen: () => unawaited(_open(f)),
                  ),
                ),
            ],
          );
        },
      );

  Future<void> _open(PhoneBrandFile file) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _BrandPicturePage(
        file: file,
        picture: _pictures.of(file.path, large: true),
      ),
    ),
  );
}

/// Le immagini del brand chieste al computer, una alla volta e una volta
/// sola: ognuna la deve decodificare lui.
class _Pictures {
  _Pictures(this._client, this._project);

  final PhoneSessionClient _client;
  final String _project;
  final Map<String, Future<Uint8List?>> _asked = {};
  Future<void> _last = Future.value();

  Future<Uint8List?> of(String path, {bool large = false}) =>
      _asked.putIfAbsent('$large $path', () {
        final answer = _last.then((_) => _read(path, large));
        _last = answer;
        return answer;
      });

  Future<Uint8List?> _read(String path, bool large) async {
    try {
      return phoneBrandImage(
        await _client.call('project.brand.image', {
          'project': _project,
          'path': path,
          if (large) 'large': true,
        }),
      );
    } on PhoneApiException {
      return null;
    }
  }
}

class _LogoPicture extends StatelessWidget {
  const _LogoPicture({
    required this.bytes,
    required this.name,
    required this.size,
  });

  final Uint8List? bytes;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final b = bytes;
    return SizedBox.square(
      dimension: size,
      child: b == null
          ? null
          : Image.memory(
              b,
              semanticLabel: context.l10n.pidLogoOf(name),
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
    );
  }
}

class _BrandCard extends StatelessWidget {
  const _BrandCard({
    super.key,
    required this.file,
    required this.picture,
    required this.cover,
    required this.side,
    required this.onOpen,
  });

  final PhoneBrandFile file;
  final Future<Uint8List?> picture;
  final bool cover;
  final double side;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: file.name,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: side,
            height: side,
            clipBehavior: Clip.antiAlias,
            padding: cover ? EdgeInsets.zero : const EdgeInsets.all(18),
            decoration: BoxDecoration(
              // Un grigio di mezzo: un logo bianco e uno nero si vedono.
              color: const Color(0xFF8E8AA6),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: file.main
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.3),
                width: file.main ? 2.5 : 1,
              ),
            ),
            child: _Picture(picture: picture, cover: cover),
          ),
          const SizedBox(height: 6),
          ExcludeSemantics(
            child: Text(
              file.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (file.main)
            Text(
              context.l10n.bhPrimaryCaps,
              style: const TextStyle(color: GlassInk.done, fontSize: 12.5),
            ),
        ],
      ),
    ),
  );
}

class _Picture extends StatelessWidget {
  const _Picture({required this.picture, this.cover = false});

  final Future<Uint8List?> picture;
  final bool cover;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: picture,
    builder: (context, shot) {
      final bytes = shot.data;
      const broken = Center(
        child: Icon(AppIcons.fileImage, color: Colors.white70, size: 28),
      );
      if (bytes == null) {
        return shot.connectionState == ConnectionState.done
            ? broken
            : const SizedBox.expand();
      }
      return Image.memory(
        bytes,
        fit: cover ? BoxFit.cover : BoxFit.contain,
        errorBuilder: (_, _, _) => broken,
      );
    },
  );
}

/// Un'immagine grande, da ingrandire con due dita.
class _BrandPicturePage extends StatelessWidget {
  const _BrandPicturePage({required this.file, required this.picture});

  final PhoneBrandFile file;
  final Future<Uint8List?> picture;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Neon.night,
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      title: PageTitle.inAppBar(child: Text(file.name)),
    ),
    body: FutureBuilder<Uint8List?>(
      future: picture,
      builder: (context, shot) {
        if (shot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final bytes = shot.data;
        if (bytes == null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Text(
                context.l10n.pbImageFailed,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 15),
              ),
            ),
          );
        }
        return ColoredBox(
          color: const Color(0xFF8E8AA6),
          child: InteractiveViewer(
            maxScale: 6,
            child: SizedBox.expand(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Image.memory(bytes, semanticLabel: file.name),
              ),
            ),
          ),
        );
      },
    ),
  );
}
