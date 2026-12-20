import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../phone_session_client.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import 'phone_session_providers.dart';
import 'phone_uploads_screen.dart';
import 'phone_welcome_screen.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Un modello d'esempio di un tipo di progetto: diventa il brief.
class PhoneTemplate {
  final String id;
  final String label;
  final String blurb;
  final String format;

  const PhoneTemplate(this.id, this.label, this.blurb, this.format);

  static PhoneTemplate? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final label = raw['label'];
    if (id is! String || label is! String) return null;
    final blurb = raw['blurb'];
    final format = raw['format'];
    return PhoneTemplate(
      id,
      label,
      blurb is String ? blurb : '',
      format is String ? format : '',
    );
  }
}

/// Un'app creativa che il progetto può usare; [on] se è fra quelle del tipo.
class PhoneCraftApp {
  final String id;
  final String name;
  final String label;
  final bool on;

  const PhoneCraftApp(this.id, this.name, this.label, this.on);

  static PhoneCraftApp? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || name is! String) return null;
    final label = raw['label'];
    return PhoneCraftApp(
      id,
      name,
      label is String ? label : '',
      raw['on'] == true,
    );
  }
}

/// Un tipo di progetto che il computer crea dal telefono.
class PhoneRecipe {
  final String id;
  final String label;
  final String blurb;
  final List<PhoneTemplate> templates;
  final List<PhoneCraftApp> apps;

  /// Il computer dice modelli e app: uno più vecchio dice solo il tipo, e
  /// allora il passo dei modelli non c'è.
  final bool detailed;

  const PhoneRecipe(
    this.id,
    this.label,
    this.blurb, {
    this.templates = const [],
    this.apps = const [],
    this.detailed = false,
  });

  static PhoneRecipe? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final label = raw['label'];
    if (id is! String || label is! String) return null;
    final blurb = raw['blurb'];
    final templates = raw['templates'];
    final apps = raw['apps'];
    return PhoneRecipe(
      id,
      label,
      blurb is String ? blurb : '',
      templates: [
        if (templates is List)
          for (final t in templates) ?PhoneTemplate.fromJson(t),
      ],
      apps: [
        if (apps is List)
          for (final a in apps) ?PhoneCraftApp.fromJson(a),
      ],
      detailed: templates is List || apps is List,
    );
  }
}

/// Il progetto appena creato sul computer.
typedef PhoneCreatedProject = ({String path, String name});

/// Quanto può lavorare il computer su `project.create`: cartella, file, git
/// e il primo controllo.
const phoneProjectCreateTimeout = Duration(minutes: 2);

/// L'icona e il colore di ogni tipo creativo; uno nuovo prende la scintilla.
(IconData, Color) phoneRecipeLook(String id) => switch (id) {
  'creative.video' => (AppIcons.fileVideo, Neon.orange),
  'creative.brand' => (AppIcons.palette, Neon.magenta),
  'creative.photo' => (AppIcons.fileImage, Neon.blue),
  'creative.docs' => (AppIcons.fileText, Neon.coral),
  'creative.cad' => (AppIcons.layoutGrid, Neon.violet),
  _ => (AppIcons.sparkles, Neon.orange),
};

/// I tipi che si creano solo dal computer, mostrati perché si sappia che
/// ci sono: dal telefono si vedono, non si scelgono.
const _desktopFamilyIds = {
  'app': [
    ('mobile', AppIcons.typeMobile, Neon.blue),
    ('web', AppIcons.typeWeb, Neon.violet),
    ('site', AppIcons.typeSite, Neon.magenta),
    ('game', AppIcons.typeGame, Neon.orange),
  ],
  'data': [
    ('bot', AppIcons.typeBot, Neon.coral),
    ('data', AppIcons.typeData, Neon.blue),
    ('api', AppIcons.typeApi, Neon.violet),
    ('cli', AppIcons.terminal, Neon.orange),
  ],
};

/// [_desktopFamilyIds] with their words in [t].
List<(String, String, IconData, Color)> _desktopFamily(
  String family,
  AppLocalizations t,
) => [
  for (final (id, icon, color) in _desktopFamilyIds[family]!)
    (t.pnpDesktopType(id), t.pnpDesktopTypeNote(id), icon, color),
];

enum _Step { kind, template, done }

/// «Nuovo progetto» dal telefono, nello spazio: che progetto è (nome e
/// tipo), da quale modello parte e con quali app, poi i file. Il computer
/// lo crea nella prima cartella dei progetti; dal telefono solo i creativi.
class PhoneNewProjectScreen extends ConsumerStatefulWidget {
  const PhoneNewProjectScreen({super.key});

  @override
  ConsumerState<PhoneNewProjectScreen> createState() =>
      _PhoneNewProjectScreenState();
}

class _PhoneNewProjectScreenState extends ConsumerState<PhoneNewProjectScreen> {
  final _name = TextEditingController();
  List<PhoneRecipe>? _recipes;
  String _recipe = 'creative.video';
  String _family = 'creative';

  /// Il modello scelto; null = da zero.
  String? _template;
  Set<String> _apps = {};
  String? _error;
  var _creating = false;
  var _step = _Step.kind;
  PhoneCreatedProject? _created;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadRecipes);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  PhoneRecipe? get _current =>
      _recipes?.where((r) => r.id == _recipe).firstOrNull;

  Future<void> _loadRecipes() async {
    try {
      final result = await ref
          .read(phoneSessionClientProvider)
          .call('project.recipes');
      final list = result['recipes'];
      if (!mounted) return;
      setState(() {
        _recipes = [
          if (list is List)
            for (final r in list) ?PhoneRecipe.fromJson(r),
        ];
        if (_recipes!.isNotEmpty && !_recipes!.any((r) => r.id == _recipe)) {
          _recipe = _recipes!.first.id;
        }
        _pickRecipe(_recipe);
      });
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _recipes = const [];
        _error = e.code == 'unknownMethod'
            ? context.l10n.pnpOldDesktop
            : e.reason;
      });
    }
  }

  /// Sceglie un tipo: il primo modello e le app del tipo partono scelti.
  void _pickRecipe(String id) {
    _recipe = id;
    final r = _current;
    _template = r?.templates.firstOrNull?.id;
    _apps = {
      for (final a in r?.apps ?? const <PhoneCraftApp>[])
        if (a.on) a.id,
    };
  }

  bool get _named => _name.text.trim().isNotEmpty;

  void _next() {
    if (!_named || _creating) return;
    if (!(_current?.detailed ?? false)) {
      _create();
      return;
    }
    setState(() {
      _error = null;
      _step = _Step.template;
    });
  }

  void _back() {
    if (_step == _Step.template && !_creating) {
      setState(() => _step = _Step.kind);
    } else {
      Navigator.of(context).pop(_created);
    }
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty || _creating) return;
    final recipe = _current;
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final result = await ref.read(phoneSessionClientProvider).call(
        'project.create',
        {
          'name': name,
          'recipe': _recipe,
          if (recipe?.detailed ?? false) ...{
            'template': ?_template,
            'apps': [
              for (final a in recipe!.apps)
                if (_apps.contains(a.id)) a.id,
            ],
          },
        },
        phoneProjectCreateTimeout,
      );
      final path = result['path'];
      if (!mounted) return;
      if (path is! String) {
        setState(() => _error = context.l10n.pnpNoPath);
        return;
      }
      final folder = result['name'];
      setState(() {
        _created = (path: path, name: folder is String ? folder : name);
        _step = _Step.done;
      });
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _error = e.reason);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _showPowers() {
    Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => const PhoneWelcomeScreen(powersOnly: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = ref.watch(phoneLinkProvider.select((s) => s.connected));
    final created = _created;
    final body = switch (_step) {
      _Step.kind => _kindStep(connected),
      _Step.template => _templateStep(connected),
      _Step.done => _doneStep(created!),
    };
    return PopScope(
      canPop: _step != _Step.template || _creating,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: Neon.night,
        body: CosmicBackdrop(
          focus: Alignment(_step == _Step.kind ? 0.6 : -0.6, -1),
          seed: 5,
          child: SafeArea(
            child: Column(
              children: [
                _topBar(),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    switchInCurve: Curves.easeOutCubic,
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(
                          begin: const Offset(0.06, 0),
                          end: Offset.zero,
                        ).animate(a),
                        child: child,
                      ),
                    ),
                    child: KeyedSubtree(key: ValueKey(_step), child: body),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    final label = switch (_step) {
      _Step.kind => context.l10n.pnpTopBar('kind', ''),
      _Step.template => context.l10n.pnpTopBar(
        'template',
        _current?.label ?? context.l10n.pnpProject,
      ),
      _Step.done => context.l10n.pnpTopBar('done', ''),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: _step == _Step.template
                ? context.l10n.pnpBack
                : context.l10n.commonClose,
            icon: Icon(
              _step == _Step.template ? AppIcons.arrowBack : AppIcons.close,
              color: Colors.white,
            ),
            onPressed: _back,
          ),
          Expanded(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75),
                fontSize: 13,
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('phone.newProject.powers'),
            tooltip: context.l10n.pnpWhatYouCanDo,
            icon: const Icon(AppIcons.sparkles, color: Neon.lilac),
            onPressed: _showPowers,
          ),
        ],
      ),
    );
  }

  Widget _title(String text) => Text(
    text,
    style: const TextStyle(
      color: Colors.white,
      fontSize: 28,
      height: 1.12,
      fontWeight: FontWeight.w700,
    ),
  );

  Widget _errorLine() => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(
      _error!,
      key: const ValueKey('phone.newProject.error'),
      style: const TextStyle(color: Neon.peach, fontSize: 14),
    ),
  );

  // · 1 · Che progetto è ·

  Widget _kindStep(bool connected) {
    final recipes = _recipes;
    return ListView(
      // Scorrere chiude la tastiera.
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        _title(context.l10n.pnpWhatProject),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('phone.newProject.name'),
          controller: _name,
          autofocus: true,
          maxLength: 80,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _next(),
          style: const TextStyle(color: Colors.white, fontSize: 16),
          cursorColor: Neon.orange,
          decoration: InputDecoration(
            labelText: context.l10n.pnpName,
            labelStyle: const TextStyle(color: Neon.lilac),
            hintText: context.l10n.pnpNameHint,
            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
            counterStyle: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.08),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: Neon.lilac.withValues(alpha: 0.4)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Neon.orange, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (id, label) in [
              for (final id in const ['creative', 'app', 'data'])
                (id, context.l10n.pnpFamily(id)),
            ])
              _FamilyChip(
                key: ValueKey('phone.newProject.family.$id'),
                label: label,
                selected: _family == id,
                onTap: () => setState(() => _family = id),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (_family == 'creative')
          if (recipes == null)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: CircularProgressIndicator(color: Neon.orange),
              ),
            )
          else
            _grid([
              for (final r in recipes)
                NeonChoiceTile(
                  key: ValueKey('phone.newProject.recipe.${r.id}'),
                  icon: phoneRecipeLook(r.id).$1,
                  color: phoneRecipeLook(r.id).$2,
                  title: r.label,
                  blurb: r.blurb,
                  selected: r.id == _recipe,
                  onTap: () {
                    if (!_creating) setState(() => _pickRecipe(r.id));
                  },
                ),
            ])
        else ...[
          _grid([
            for (final (label, blurb, icon, color) in _desktopFamily(
              _family,
              context.l10n,
            ))
              NeonChoiceTile(
                icon: icon,
                color: color,
                title: label,
                blurb: blurb,
                selected: false,
                dimmed: true,
                onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.l10n.pnpDesktopOnlyOne(label)),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 10),
          Text(
            context.l10n.pnpDesktopOnly,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
        if (_error != null) _errorLine(),
        const SizedBox(height: 20),
        NeonButton(
          key: const ValueKey('phone.newProject.next'),
          label: _creating
              ? context.l10n.pnpCreating
              : (_current?.detailed ?? false)
              ? context.l10n.pnpChooseTemplate
              : context.l10n.pnpCreate,
          icon: AppIcons.arrowRight,
          busy: _creating,
          onPressed:
              _family == 'creative' &&
                  connected &&
                  _named &&
                  (recipes?.isNotEmpty ?? false)
              ? _next
              : null,
        ),
      ],
    );
  }

  Widget _grid(List<Widget> tiles) => GridView(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      mainAxisExtent: 136,
    ),
    children: tiles,
  );

  // · 2 · Modello e app ·

  Widget _templateStep(bool connected) {
    final recipe = _current!;
    final chosenApps = [
      for (final a in recipe.apps)
        if (_apps.contains(a.id)) a,
    ];
    return ListView(
      // Scorrere chiude la tastiera.
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        _title(
          recipe.templates.isEmpty
              ? context.l10n.pnpWhichApps
              : context.l10n.pnpStartFromTemplate,
        ),
        const SizedBox(height: 6),
        Text(
          recipe.templates.isEmpty
              ? context.l10n.pnpComputerPrepares
              : context.l10n.pnpTemplateBrief,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.75),
            fontSize: 14,
            height: 1.4,
          ),
        ),
        if (recipe.templates.isNotEmpty) ...[
          const SizedBox(height: 14),
          SizedBox(
            height: 232,
            child: ListView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              children: [
                for (final (i, t) in recipe.templates.indexed) ...[
                  _TemplateCard(
                    key: ValueKey('phone.newProject.template.${t.id}'),
                    label: t.label,
                    blurb: t.blurb,
                    format: t.format,
                    index: i,
                    selected: _template == t.id,
                    onTap: () => setState(() => _template = t.id),
                  ),
                  const SizedBox(width: 12),
                ],
                _TemplateCard(
                  key: const ValueKey('phone.newProject.template.none'),
                  label: 'Da zero',
                  blurb: context.l10n.pnpYouWriteBrief,
                  format: context.l10n.pnpEmpty,
                  index: -1,
                  selected: _template == null,
                  onTap: () => setState(() => _template = null),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        NeonGlass(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NeonEyebrow(context.l10n.pnpInside),
              const SizedBox(height: 10),
              _folderRow('inbox/', context.l10n.pnpFromPhone, Neon.orange),
              _folderRow(
                'brief.md',
                _template == null
                    ? context.l10n.pnpToWrite
                    : context.l10n.pnpFromTemplate,
                Neon.lilac,
                file: true,
              ),
              for (final a in chosenApps)
                _folderRow('assets/${a.id}/', a.name, Neon.magenta),
              _folderRow('exports/', context.l10n.pnpFinished, Neon.periwinkle),
            ],
          ),
        ),
        if (recipe.apps.isNotEmpty) ...[
          const SizedBox(height: 18),
          NeonEyebrow(context.l10n.pnpAiApps),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, a) in recipe.apps.indexed)
                _AppChip(
                  key: ValueKey('phone.newProject.app.${a.id}'),
                  app: a,
                  color: Neon.accents[i % Neon.accents.length],
                  on: _apps.contains(a.id),
                  onTap: () => setState(() {
                    _apps = {..._apps};
                    if (!_apps.remove(a.id)) _apps.add(a.id);
                  }),
                ),
            ],
          ),
        ],
        if (_error != null) _errorLine(),
        const SizedBox(height: 22),
        NeonButton(
          key: const ValueKey('phone.newProject.create'),
          label: _creating
              ? context.l10n.pnpCreating
              : context.l10n.pnpCreateNamed(_name.text.trim()),
          icon: AppIcons.createFolder,
          gradient: Neon.warmGradient,
          busy: _creating,
          onPressed: connected ? _create : null,
        ),
      ],
    );
  }

  Widget _folderRow(
    String name,
    String note,
    Color color, {
    bool file = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Icon(
          file ? AppIcons.fileText : AppIcons.folder,
          size: 18,
          color: color,
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            name,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontFamily: 'monospace',
            ),
          ),
        ),
        const SizedBox(width: 8),
        const Spacer(),
        Text(
          note,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.65),
            fontSize: 12,
          ),
        ),
      ],
    ),
  );

  // · Pronto ·

  Widget _doneStep(PhoneCreatedProject created) {
    final kinds = [
      for (final (id, icon, color) in const [
        ('video', AppIcons.fileVideo, Neon.orange),
        ('photo', AppIcons.fileImage, Neon.magenta),
        ('pdf', AppIcons.filePdf, Neon.coral),
        ('md', AppIcons.fileText, Neon.periwinkle),
        ('audio', AppIcons.fileAudio, Neon.lilac),
        ('other', AppIcons.file, Neon.peach),
      ])
        (context.l10n.pnpFileKind(id), icon, color),
    ];
    void send() => pickAndSendToProject(
      context,
      ref,
      project: created.path,
      projectName: created.name,
    );
    return ListView(
      // Scorrere chiude la tastiera.
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        const Center(child: _DoneBurst()),
        const SizedBox(height: 16),
        Text(
          context.l10n.pnpOnComputer(created.name),
          key: const ValueKey('phone.newProject.done'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            height: 1.15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.pnpSendFiles,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.75),
            fontSize: 15,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 18),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.15,
          children: [
            for (final (label, icon, color) in kinds)
              Semantics(
                button: true,
                label: context.l10n.pnpSendKind(label),
                excludeSemantics: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: send,
                    child: Ink(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: Colors.white.withValues(alpha: 0.06),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(icon, color: color, size: 22),
                          const SizedBox(height: 6),
                          Text(
                            label,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 22),
        NeonButton(
          key: const ValueKey('phone.newProject.sendFiles'),
          label: context.l10n.pnpPickFiles,
          icon: AppIcons.upload,
          onPressed: send,
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.of(context).pop(created),
          style: TextButton.styleFrom(
            foregroundColor: Neon.lilac,
            minimumSize: const Size.fromHeight(48),
          ),
          child: Text(context.l10n.gwDone),
        ),
      ],
    );
  }
}

class _FamilyChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FamilyChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    excludeSemantics: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: selected
                ? Neon.orange.withValues(alpha: 0.2)
                : Colors.white.withValues(alpha: 0.06),
            border: Border.all(
              color: selected
                  ? Neon.orange
                  : Colors.white.withValues(alpha: 0.18),
            ),
          ),
          child: Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
        ),
      ),
    ),
  );
}

/// Un modello: un'anteprima che scorre come un video, il formato e due
/// righe.
class _TemplateCard extends StatefulWidget {
  final String label;
  final String blurb;
  final String format;

  /// La posizione fra i modelli, per il colore; -1 = «Da zero».
  final int index;
  final bool selected;
  final VoidCallback onTap;

  const _TemplateCard({
    super.key,
    required this.label,
    required this.blurb,
    required this.format,
    required this.index,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_TemplateCard> createState() => _TemplateCardState();
}

class _TemplateCardState extends State<_TemplateCard>
    with SingleTickerProviderStateMixin {
  late final _scan = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  );

  static const _gradients = [
    [Neon.magenta, Neon.violet],
    [Neon.orange, Neon.coral],
    [Neon.blue, Neon.violet],
    [Neon.coral, Neon.magenta],
  ];

  @override
  void dispose() {
    _scan.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = cosmicMotion(context) && widget.selected;
    if (motion && !_scan.isAnimating) _scan.repeat();
    if (!motion && _scan.isAnimating) _scan.stop();
    final blank = widget.index < 0;
    final colors = blank
        ? [Colors.white24, Colors.white10]
        : _gradients[widget.index % _gradients.length];
    return Semantics(
      button: true,
      selected: widget.selected,
      label: '${widget.label}, ${widget.format}. ${widget.blurb}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: 150,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: Colors.white.withValues(
              alpha: widget.selected ? 0.14 : 0.06,
            ),
            border: Border.all(
              color: widget.selected
                  ? Neon.orange
                  : Colors.white.withValues(alpha: 0.14),
            ),
            boxShadow: [
              if (widget.selected)
                BoxShadow(
                  color: Neon.orange.withValues(alpha: 0.5),
                  blurRadius: 22,
                ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  height: 150,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [...colors, Neon.night],
                          ),
                        ),
                      ),
                      AnimatedBuilder(
                        animation: _scan,
                        builder: (context, _) => FractionalTranslation(
                          translation: Offset(-1 + 2 * _scan.value, 0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Colors.transparent,
                                  Colors.white.withValues(
                                    alpha: _scan.isAnimating ? 0.18 : 0,
                                  ),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Center(
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Neon.night.withValues(alpha: 0.55),
                            border: Border.all(color: Colors.white54),
                          ),
                          child: Icon(
                            blank ? AppIcons.add : AppIcons.play,
                            color: Colors.white,
                            size: 18,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Neon.night.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            widget.format,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.blurb,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 12,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppChip extends StatelessWidget {
  final PhoneCraftApp app;
  final Color color;
  final bool on;
  final VoidCallback onTap;

  const _AppChip({
    super.key,
    required this.app,
    required this.color,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    toggled: on,
    button: true,
    label: '${app.name}${app.label.isEmpty ? '' : ', ${app.label}'}',
    excludeSemantics: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: on ? Colors.white.withValues(alpha: 0.12) : null,
            border: Border.all(
              color: on ? color : Colors.white.withValues(alpha: 0.18),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: on ? color : Colors.white.withValues(alpha: 0.15),
                ),
                child: Icon(
                  on ? AppIcons.check : AppIcons.add,
                  size: 16,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    app.name,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: on ? 1 : 0.75),
                      fontSize: 14,
                    ),
                  ),
                  if (app.label.isNotEmpty)
                    Text(
                      app.label,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Il segno di spunta che si accende, con un anello che si allarga.
class _DoneBurst extends StatefulWidget {
  const _DoneBurst();

  @override
  State<_DoneBurst> createState() => _DoneBurstState();
}

class _DoneBurstState extends State<_DoneBurst>
    with SingleTickerProviderStateMixin {
  late final _ring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = cosmicMotion(context);
    if (motion && !_ring.isAnimating) _ring.repeat();
    if (!motion && _ring.isAnimating) _ring.stop();
    return SizedBox(
      width: 110,
      height: 110,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _ring,
            builder: (context, _) => Opacity(
              opacity: _ring.isAnimating ? (1 - _ring.value) : 0,
              child: Transform.scale(
                scale: 0.7 + 0.8 * _ring.value,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Neon.orange, width: 2),
                  ),
                ),
              ),
            ),
          ),
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Neon.orange, Neon.coral],
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Neon.orange.withValues(alpha: 0.7),
                  blurRadius: 40,
                ),
              ],
            ),
            child: Icon(
              AppIcons.check,
              size: 38,
              color: Neon.night,
              semanticLabel: context.l10n.gwDone,
            ),
          ),
        ],
      ),
    );
  }
}
