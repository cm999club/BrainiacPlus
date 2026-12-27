import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../board/tile_registry.dart';
import '../layout/custom_panels.dart';
import '../widgets/hud/hud_theme.dart';

/// What «Crea un pannello» answers: the panel, what to ask the agent when
/// the agent builds it, and what to write in its file first (a note's
/// text, a list's things to do) when the person typed it in the sheet.
class CreatedPanel {
  final CustomPanel panel;
  final String? agentRequest;
  final String? firstContent;

  /// The folder its files are in: the project, or the source picked for a
  /// panel of the board.
  final String root;
  const CreatedPanel(
    this.panel, {
    required this.root,
    this.agentRequest,
    this.firstContent,
  });
}

/// A folder a panel of the board can take its files from: the board's own
/// ([project] false) or one of the projects.
class PanelSource {
  final String path;
  final String name;
  final bool project;
  const PanelSource({
    required this.path,
    required this.name,
    this.project = true,
  });
}

/// The choices of the sheet: the five kinds, plus «Fatto dall'agente»,
/// which is an HTML panel whose page the agent writes.
enum CreateChoice {
  agent,
  html,
  note,
  list,
  buttons,
  widget,
  document,
  folder,
  web,
}

const kPanelColors = <int>[
  0xFF7D44F1, // viola
  0xFFFF7A1A, // arancio
  0xFF3B5BFF, // blu
  0xFFE040FB, // magenta
  0xFFF2604F, // corallo
  0xFF4ADE80, // verde
];

/// The rail of the sheet: the kinds by where their content comes from.
enum _Group { agent, write, project, live }

const _groups = <(_Group, List<CreateChoice>)>[
  (_Group.agent, [CreateChoice.agent]),
  (_Group.write, [CreateChoice.note, CreateChoice.list, CreateChoice.buttons]),
  (
    _Group.project,
    [CreateChoice.document, CreateChoice.folder, CreateChoice.html],
  ),
  (_Group.live, [CreateChoice.web, CreateChoice.widget]),
];

/// The board already is made of its widgets: no panel of one there.
bool _offered(CreateChoice c, {required bool onBoard}) =>
    !onBoard || c != CreateChoice.widget;

IconData _iconOf(CreateChoice c) => switch (c) {
  CreateChoice.agent => Icons.auto_awesome,
  CreateChoice.html => Icons.dashboard_customize_outlined,
  CreateChoice.note => Icons.sticky_note_2_outlined,
  CreateChoice.list => Icons.checklist,
  CreateChoice.buttons => Icons.smart_button_outlined,
  CreateChoice.widget => Icons.widgets_outlined,
  CreateChoice.document => Icons.description_outlined,
  CreateChoice.folder => Icons.folder_outlined,
  CreateChoice.web => Icons.public,
};

/// Each kind its own hue, from the panels' palette: the rail and the panel
/// agree, and the first color of a new panel is the one of its kind.
Color _hueOf(CreateChoice c) => Color(switch (c) {
  CreateChoice.agent => kPanelColors[1],
  CreateChoice.html || CreateChoice.web => kPanelColors[2],
  CreateChoice.note || CreateChoice.document => kPanelColors[0],
  CreateChoice.list => kPanelColors[5],
  CreateChoice.buttons => kPanelColors[4],
  CreateChoice.widget || CreateChoice.folder => kPanelColors[3],
});

IconData _layoutIcon(PanelLayout l) => switch (l) {
  PanelLayout.free => Icons.auto_awesome_mosaic_outlined,
  PanelLayout.dashboard => Icons.space_dashboard_outlined,
  PanelLayout.chart => Icons.bar_chart_rounded,
  PanelLayout.table => Icons.table_chart_outlined,
  PanelLayout.kanban => Icons.view_kanban_outlined,
  PanelLayout.timeline => Icons.timeline,
};

/// The look's three colors, for its swatch: background, surface, accent
/// (null = the panel's color).
(Color, Color, Color?) _lookSwatch(PanelLook l) => switch (l) {
  PanelLook.app => (const Color(0xFF0B0717), const Color(0x33FFFFFF), null),
  PanelLook.minimal => (const Color(0xFF0B0717), const Color(0x14FFFFFF), null),
  PanelLook.dense => (const Color(0xFF0B0717), const Color(0x26FFFFFF), null),
  PanelLook.terminal => (
    const Color(0xFF05030B),
    const Color(0xFF1B3A24),
    const Color(0xFFD7FFE0),
  ),
};

/// Common local dev servers, offered as one click for «Pagina web».
const _localAddresses = [
  'http://localhost:3000',
  'http://localhost:5173',
  'http://localhost:4321',
];

/// Folders the project browser never shows.
const _skipDirs = {
  'build',
  'node_modules',
  'target',
  'dist',
  'vendor',
  '__pycache__',
};

Future<CreatedPanel?> showCreatePanelDialog(
  BuildContext context, {
  required String projectPath,
  required bool agentCanWrite,
  List<TileType> tileTypes = const [],
  List<PanelSource> sources = const [],
}) => showRoomDialog<CreatedPanel>(
  context,
  builder: (_) => CreatePanelDialog(
    projectPath: projectPath,
    agentCanWrite: agentCanWrite,
    tileTypes: tileTypes,
    sources: sources,
  ),
);

/// «Crea un pannello»: the kinds on the left, and in the middle the panel
/// itself, drawn as it will be on the page and filled in place — the title
/// in its header, the color on its edge, the content where the content
/// goes (a note's text, a list's ticks, the buttons, the address, the file
/// picked from the project). For a page the agent builds, the person also
/// picks its shape, its look and the interface skills the agent follows
/// ([panelUiSkill]).
class CreatePanelDialog extends StatefulWidget {
  final String projectPath;

  /// False when the chat is not in Agente mode: the agent would answer but
  /// not write the page. The sheet says so.
  final bool agentCanWrite;

  /// The board's widgets a panel can show.
  final List<TileType> tileTypes;

  /// For a panel of the board, where its files can be, [projectPath] first.
  /// Empty on a project's page: the files are the project's.
  final List<PanelSource> sources;

  const CreatePanelDialog({
    super.key,
    required this.projectPath,
    required this.agentCanWrite,
    this.tileTypes = const [],
    this.sources = const [],
  });

  @override
  State<CreatePanelDialog> createState() => _CreatePanelDialogState();
}

class _CreatePanelDialogState extends State<CreatePanelDialog> {
  CreateChoice _choice = CreateChoice.agent;
  int _color = kPanelColors[1];

  /// True once the person picked a color: changing kind no longer changes it.
  bool _colorPicked = false;

  /// «Salvato in …» opened into a field (note, list, agent).
  bool _whereOpen = false;
  final _name = TextEditingController();
  final _where = TextEditingController();
  final _brief = TextEditingController();
  final _note = TextEditingController();
  final _listAdd = TextEditingController();
  final _phraseAdd = TextEditingController();
  final _listAddFocus = FocusNode(debugLabel: 'cp.list.add');
  final _phraseAddFocus = FocusNode(debugLabel: 'cp.phrase.add');
  final List<String> _items = [];
  final List<String> _phrases = [];
  final Set<PanelButtonAction> _commands = {};
  String? _tile;
  PanelLayout _layout = PanelLayout.free;
  PanelLook _look = PanelLook.app;

  /// Where the panel's files are: the project, or the picked source.
  late String _root = widget.projectPath;

  /// Every project offered as a source, not only the first ones.
  bool _allSources = false;
  static const _fewSources = 6;

  bool get _onBoard => widget.sources.isNotEmpty;

  /// False only for the board's own folder, which has no commands to run
  /// and, at first, no files to pick.
  bool get _rootIsProject =>
      !_onBoard || widget.sources.any((s) => s.path == _root && s.project);

  void _pickRoot(String path) => setState(() {
    if (path == _root) return;
    _root = path;
    _browse = '';
    _where.clear();
    _whereOpen = false;
    if (!_rootIsProject) _commands.clear();
    _installedSkills = _skillsOf(path);
    _skillsOn
      ..clear()
      ..addAll(_installedSkills);
  });

  /// The interface skills of the project's «Libreria skill» that are
  /// installed, and which of them the agent loads (all, at first).
  late List<String> _installedSkills = _skillsOf(_root);
  late final Set<String> _skillsOn = {..._installedSkills};

  static List<String> _skillsOf(String root) => [
    for (final id in kInterfaceSkillIds)
      if (File(p.join(root, '.brainiac', 'skills', '$id.md')).existsSync()) id,
  ];

  /// The folder the project browser shows, relative ('' = the project).
  String _browse = '';

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _where, _brief, _note, _listAdd, _phraseAdd]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _where, _brief, _note, _listAdd, _phraseAdd]) {
      c.dispose();
    }
    _listAddFocus.dispose();
    _phraseAddFocus.dispose();
    super.dispose();
  }

  String _label(CreateChoice c) {
    final t = context.l10n;
    return switch (c) {
      CreateChoice.agent => t.cpKindAgent,
      CreateChoice.html => t.cpKindHtml,
      CreateChoice.note => t.cpKindNote,
      CreateChoice.list => t.cpKindList,
      CreateChoice.buttons => t.cpKindButtons,
      CreateChoice.widget => t.cpKindWidget,
      CreateChoice.document => t.cpKindDocument,
      CreateChoice.folder => t.cpKindFolder,
      CreateChoice.web => t.cpKindWeb,
    };
  }

  String _hint(CreateChoice c) {
    final t = context.l10n;
    return switch (c) {
      CreateChoice.agent => t.cpKindAgentHint,
      CreateChoice.html => t.cpKindHtmlHint,
      CreateChoice.note => t.cpKindNoteHint,
      CreateChoice.list => t.cpKindListHint,
      CreateChoice.buttons => t.cpKindButtonsHint,
      CreateChoice.widget => t.cpKindWidgetHint,
      CreateChoice.document => t.cpKindDocumentHint,
      CreateChoice.folder => t.cpKindFolderHint,
      CreateChoice.web => t.cpKindWebHint,
    };
  }

  String _groupLabel(_Group g) {
    final t = context.l10n;
    return switch (g) {
      _Group.agent => t.cpGroupAgent,
      _Group.write => t.cpGroupWrite,
      _Group.project => t.cpGroupProject,
      _Group.live => t.cpGroupLive,
    };
  }

  String _layoutLabel(PanelLayout l) {
    final t = context.l10n;
    return switch (l) {
      PanelLayout.free => t.cpLayoutFree,
      PanelLayout.dashboard => t.cpLayoutDashboard,
      PanelLayout.chart => t.cpLayoutChart,
      PanelLayout.table => t.cpLayoutTable,
      PanelLayout.kanban => t.cpLayoutKanban,
      PanelLayout.timeline => t.cpLayoutTimeline,
    };
  }

  String _lookLabel(PanelLook l) {
    final t = context.l10n;
    return switch (l) {
      PanelLook.app => t.cpLookApp,
      PanelLook.minimal => t.cpLookMinimal,
      PanelLook.dense => t.cpLookDense,
      PanelLook.terminal => t.cpLookTerminal,
    };
  }

  String get _title {
    final n = _name.text.trim();
    if (n.isNotEmpty) return n;
    if (_choice == CreateChoice.widget) {
      final type = _tileType;
      if (type != null) return type.labelIn(context);
    }
    final w = _where.text.trim();
    if (w.isNotEmpty &&
        (_choice == CreateChoice.document ||
            _choice == CreateChoice.folder ||
            _choice == CreateChoice.html)) {
      return p.basename(p.normalize(w));
    }
    return _label(_choice);
  }

  TileType? get _tileType {
    for (final type in widget.tileTypes) {
      if (type.id == _tile) return type;
    }
    return null;
  }

  /// The path or address typed, or the default one for the agent.
  String get _target {
    final w = _where.text.trim();
    if (w.isNotEmpty) return w;
    if (_choice == CreateChoice.agent) {
      return p.join(kAgentPanelsFolder, agentPanelFileName(_title));
    }
    if (_choice == CreateChoice.note || _choice == CreateChoice.list) {
      return p.join(
        kAgentPanelsFolder,
        '${p.withoutExtension(agentPanelFileName(_title))}.md',
      );
    }
    return '';
  }

  /// The buttons picked: the commands in their order, then the phrases.
  List<PanelButton> get _buttons => [
    for (final a in PanelButtonAction.values)
      if (a != PanelButtonAction.ask && _commands.contains(a)) PanelButton(a),
    for (final phrase in [..._phrases, _phraseAdd.text])
      if (phrase.trim().isNotEmpty)
        PanelButton(PanelButtonAction.ask, phrase.trim()),
  ];

  bool get _hasTarget =>
      _choice != CreateChoice.buttons && _choice != CreateChoice.widget;

  /// Why «Crea» is off, or null.
  String? get _why {
    final t = context.l10n;
    if (_choice == CreateChoice.buttons) {
      return _buttons.isEmpty ? t.cpNeedButtons : null;
    }
    if (_choice == CreateChoice.widget) {
      return _tile == null ? t.cpNeedWidget : null;
    }
    if (_choice == CreateChoice.agent && _brief.text.trim().isEmpty) {
      return t.cpNeedBrief;
    }
    final target = _target;
    if (_choice == CreateChoice.web) {
      return webUrlOf(target) == null ? t.cpNeedUrl : null;
    }
    if (target.isEmpty) {
      return _choice == CreateChoice.folder ? t.cpNeedFolder : t.cpNeedFile;
    }
    if (relativePathRefusal(target) != null) return t.cpRefused;
    final mustExist =
        _choice == CreateChoice.document || _choice == CreateChoice.folder;
    if (resolvePanelPath(_root, target, mustExist: mustExist) == null) {
      return mustExist ? t.cpMissing(target) : t.cpRefused;
    }
    return null;
  }

  void _pickKind(CreateChoice c) => setState(() {
    if (c != _choice) {
      _choice = c;
      _where.clear();
      _whereOpen = false;
      _browse = '';
    }
    if (!_colorPicked) _color = _hueOf(c).toARGB32();
    // A file to pick: the board's own folder starts empty, a project has it.
    if (!_rootIsProject &&
        (c == CreateChoice.document ||
            c == CreateChoice.folder ||
            c == CreateChoice.html)) {
      for (final s in widget.sources) {
        if (!s.project) continue;
        _pickRoot(s.path);
        break;
      }
    }
  });

  /// What a note or a list starts with, or null.
  String? get _firstContent {
    if (_choice == CreateChoice.note) {
      final text = _note.text.trimRight();
      return text.trim().isEmpty ? null : '$text\n';
    }
    if (_choice == CreateChoice.list) {
      var md = '';
      for (final item in [..._items, _listAdd.text]) {
        md = withChecklistItem(md, item);
      }
      return md.isEmpty ? null : md;
    }
    return null;
  }

  String get _accentHex =>
      '#${(_color & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  void _create() {
    final kind = switch (_choice) {
      CreateChoice.agent || CreateChoice.html => CustomPanelKind.html,
      CreateChoice.note => CustomPanelKind.note,
      CreateChoice.list => CustomPanelKind.list,
      CreateChoice.buttons => CustomPanelKind.buttons,
      CreateChoice.widget => CustomPanelKind.widget,
      CreateChoice.document => CustomPanelKind.document,
      CreateChoice.folder => CustomPanelKind.folder,
      CreateChoice.web => CustomPanelKind.web,
    };
    final target = _target;
    final brief = _choice == CreateChoice.agent ? _brief.text.trim() : null;
    final panel = CustomPanel(
      id: CustomPanel.newId(),
      kind: kind,
      title: _title,
      color: _color,
      path: _hasTarget && kind != CustomPanelKind.web
          ? p.normalize(target)
          : null,
      url: kind == CustomPanelKind.web ? webUrlOf(target).toString() : null,
      brief: brief,
      buttons: kind == CustomPanelKind.buttons ? _buttons : const [],
      tile: kind == CustomPanelKind.widget ? _tile : null,
    );
    Navigator.of(context).pop(
      CreatedPanel(
        panel,
        root: _root,
        agentRequest: brief == null
            ? null
            : agentPanelRequest(
                title: panel.title,
                brief: brief,
                rel: panel.path!,
                layout: _layout,
                look: _look,
                accent: _accentHex,
                onBoard: _onBoard,
                skills: [
                  for (final id in _installedSkills)
                    if (_skillsOn.contains(id)) id,
                ],
              ),
        firstContent: _firstContent,
      ),
    );
  }

  void _addItem() {
    final s = _listAdd.text.trim();
    if (s.isEmpty) return;
    setState(() => _items.add(s));
    _listAdd.clear();
    _listAddFocus.requestFocus();
  }

  void _addPhrase() {
    final s = _phraseAdd.text.trim();
    if (s.isEmpty) return;
    setState(() => _phrases.add(s));
    _phraseAdd.clear();
    _phraseAddFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final why = _why;
    final agent = _choice == CreateChoice.agent;
    // The shell is as wide as the window allows (RoomDialogSize.gallery).
    final width = MediaQuery.sizeOf(context).width - 32;
    final withRail = width >= 640;

    return RoomDialog(
      title: t.cpCreateTitle,
      subtitle: t.cpCreateSubtitle2,
      icon: Icons.add_circle_outline,
      iconColor: HudTheme.accentGlow,
      size: RoomDialogSize.gallery,
      maxHeight: 760,
      tight: true,
      cancel: RoomAction(
        key: const ValueKey('cp.cancel'),
        label: t.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('cp.create'),
        label: agent ? t.cpCreateAgent : t.cpCreate,
        icon: agent ? Icons.auto_awesome : Icons.add,
        tone: RoomActionTone.primary,
        why: why,
        onPressed: why == null ? _create : null,
      ),
      body: const [],
      panel: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (withRail) SizedBox(width: 244, child: _rail()),
          Expanded(
            child: ListView(
              key: const ValueKey('cp.form'),
              padding: EdgeInsets.fromLTRB(withRail ? 4 : 20, 4, 20, 20),
              children: [
                if (!withRail) ...[_compactKinds(), const SizedBox(height: 14)],
                _stage(why),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── The rail ──────────────────────────────────────────────────────────

  Widget _rail() => ListView(
    key: const ValueKey('cp.kinds'),
    padding: const EdgeInsets.fromLTRB(16, 4, 12, 20),
    children: [
      for (final (group, kinds) in _groups) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
          child: _sectionLabel(_groupLabel(group)),
        ),
        for (final c in kinds)
          if (_offered(c, onBoard: _onBoard)) _railRow(c),
      ],
    ],
  );

  Widget _railRow(CreateChoice c) {
    final on = c == _choice;
    final hue = _hueOf(c);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        button: true,
        selected: on,
        child: InkWell(
          key: ValueKey('cp.kind.${c.name}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _pickKind(c),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: on ? hue.withValues(alpha: 0.16) : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: on ? hue.withValues(alpha: 0.85) : Colors.transparent,
              ),
              boxShadow: on
                  ? [
                      BoxShadow(
                        color: hue.withValues(alpha: 0.25),
                        blurRadius: 14,
                      ),
                    ]
                  : null,
            ),
            child: Row(
              children: [
                _glyph(c, size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _label(c),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        _hint(c),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.62),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Under 640 px: the kinds as a row of pills on top of the panel.
  Widget _compactKinds() => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final (_, kinds) in _groups)
        for (final c in kinds)
          if (_offered(c, onBoard: _onBoard))
            _pill(
              key: 'cp.kind.${c.name}',
              icon: _iconOf(c),
              label: _label(c),
              hue: _hueOf(c),
              on: c == _choice,
              onTap: () => _pickKind(c),
            ),
    ],
  );

  Widget _glyph(CreateChoice c, {double size = 32}) {
    final hue = _hueOf(c);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [hue.withValues(alpha: 0.34), hue.withValues(alpha: 0.12)],
        ),
        border: Border.all(color: hue.withValues(alpha: 0.45)),
      ),
      child: Icon(_iconOf(c), size: size * 0.5, color: hue),
    );
  }

  // ── The stage: the panel itself, filled in place ──────────────────────

  Widget _stage(String? why) {
    final t = context.l10n;
    final color = Color(_color);
    return Container(
      key: const ValueKey('cp.stage'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: HudTheme.background.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _hint(_choice),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 12.5,
                  ),
                ),
              ),
              _colors(),
            ],
          ),
          if (_onBoard && _choice != CreateChoice.web) ...[
            const SizedBox(height: 10),
            _sourcePicker(color),
          ],
          const SizedBox(height: 12),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            constraints: const BoxConstraints(minHeight: 380),
            decoration: BoxDecoration(
              color: HudTheme.panel,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: color.withValues(alpha: 0.8),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(color: color.withValues(alpha: 0.25), blurRadius: 28),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [_panelHeader(color), _panelBody(color)],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_choice == CreateChoice.agent ||
              _choice == CreateChoice.note ||
              _choice == CreateChoice.list) ...[
            _savedIn(),
            const SizedBox(height: 6),
          ],
          Row(
            children: [
              Icon(
                Icons.grid_view_rounded,
                size: 14,
                color: Colors.white.withValues(alpha: 0.45),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _onBoard ? t.cpPreviewWhereBoard : t.cpPreviewWhere,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 11.5,
                  ),
                ),
              ),
              Flexible(child: _status(why)),
            ],
          ),
        ],
      ),
    );
  }

  /// «Da dove»: the board's own folder, or one of the projects.
  Widget _sourcePicker(Color color) {
    final t = context.l10n;
    return Wrap(
      key: const ValueKey('cp.sources'),
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: _sectionLabel(t.cpSource),
        ),
        for (final (i, s) in widget.sources.indexed)
          if (_allSources || i < _fewSources || s.path == _root)
            _pill(
              key: 'cp.source.$i',
              icon: s.project ? Icons.folder_outlined : Icons.grid_view_rounded,
              label: s.name,
              hue: color,
              on: s.path == _root,
              onTap: () => _pickRoot(s.path),
            ),
        if (!_allSources && widget.sources.length > _fewSources)
          _pill(
            key: 'cp.source.more',
            icon: Icons.expand_more,
            label: t.cpSourceMore(widget.sources.length - _fewSources),
            hue: color,
            on: false,
            onTap: () => setState(() => _allSources = true),
          ),
      ],
    );
  }

  /// The panel's title bar: its icon and the title, typed right there.
  Widget _panelHeader(Color color) => Container(
    padding: const EdgeInsets.fromLTRB(14, 6, 12, 6),
    color: color.withValues(alpha: 0.16),
    child: Row(
      children: [
        Icon(_iconOf(_choice), size: 17, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            key: const ValueKey('cp.name'),
            controller: _name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
            cursorColor: color,
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              hintText: _title,
              hintStyle: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
          ),
        ),
        Tooltip(
          message: context.l10n.cpRename,
          child: Icon(
            Icons.edit_outlined,
            size: 14,
            color: Colors.white.withValues(alpha: 0.4),
          ),
        ),
        const SizedBox(width: 10),
        Icon(
          Icons.drag_indicator,
          size: 15,
          color: Colors.white.withValues(alpha: 0.3),
        ),
      ],
    ),
  );

  Widget _panelBody(Color color) {
    switch (_choice) {
      case CreateChoice.agent:
        return _agentEditor(color);
      case CreateChoice.note:
        return _noteEditor(color);
      case CreateChoice.list:
        return _listEditor(color);
      case CreateChoice.buttons:
        return _buttonsEditor(color);
      case CreateChoice.widget:
        return _widgetPicker(color);
      case CreateChoice.web:
        return _webEditor(color);
      case CreateChoice.document:
      case CreateChoice.folder:
      case CreateChoice.html:
        return _browser(color);
    }
  }

  // ── Agent: what to show, its shape, its look, the skills ──────────────

  Widget _agentEditor(Color color) {
    final t = context.l10n;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.agentCanWrite) ...[
            _callout(t.cpAgentModeHint),
            const SizedBox(height: 12),
          ],
          _bigField(
            key: 'cp.brief',
            controller: _brief,
            hint: t.cpBriefAsk,
            lines: 3,
            color: color,
            autofocus: true,
          ),
          const SizedBox(height: 10),
          _suggestions(
            t.cpIdeas,
            _rootIsProject
                ? [t.cpIdea1, t.cpIdea2, t.cpIdea3, t.cpIdea4]
                : [t.cpBoardIdea1, t.cpBoardIdea2, t.cpBoardIdea3],
            (s) => _fill(_brief, s),
            key: 'cp.idea',
            icon: Icons.lightbulb_outline,
          ),
          const SizedBox(height: 18),
          _sectionLabel(t.cpShape),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final l in PanelLayout.values)
                _choiceTile(
                  key: 'cp.layout.${l.name}',
                  on: _layout == l,
                  color: color,
                  onTap: () => setState(() => _layout = l),
                  child: _layoutSketch(l, color, _layout == l),
                  label: _layoutLabel(l),
                ),
            ],
          ),
          const SizedBox(height: 18),
          _sectionLabel(t.cpStyle),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final l in PanelLook.values)
                _choiceTile(
                  key: 'cp.look.${l.name}',
                  on: _look == l,
                  color: color,
                  onTap: () => setState(() => _look = l),
                  child: _lookSketch(l, color),
                  label: _lookLabel(l),
                ),
            ],
          ),
          const SizedBox(height: 18),
          _sectionLabel(t.cpUiSkills),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _skillChip(
                key: 'cp.skill.builtin',
                label: t.cpUiSkillBuiltIn,
                on: true,
                locked: true,
                color: color,
                onTap: null,
              ),
              for (final id in _installedSkills)
                _skillChip(
                  key: 'cp.skill.$id',
                  label: id,
                  on: _skillsOn.contains(id),
                  locked: false,
                  color: color,
                  onTap: () => setState(
                    () => _skillsOn.contains(id)
                        ? _skillsOn.remove(id)
                        : _skillsOn.add(id),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _infoLine(
            _installedSkills.isEmpty ? t.cpUiSkillMore : t.cpUiSkillHow,
            color,
          ),
        ],
      ),
    );
  }

  /// A small card with a drawing and a label: one shape or one look.
  Widget _choiceTile({
    required String key,
    required bool on,
    required Color color,
    required VoidCallback onTap,
    required Widget child,
    required String label,
  }) => Semantics(
    button: true,
    selected: on,
    child: InkWell(
      key: ValueKey(key),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: 112,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: on
              ? color.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: on
                ? color.withValues(alpha: 0.9)
                : Colors.white.withValues(alpha: 0.1),
          ),
        ),
        child: Column(
          children: [
            SizedBox(height: 46, width: double.infinity, child: child),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: on ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// A drawing of the shape, in the panel's color.
  Widget _layoutSketch(PanelLayout l, Color color, bool on) {
    final ink = color.withValues(alpha: on ? 0.85 : 0.5);
    final faint = Colors.white.withValues(alpha: 0.12);
    // A childless box takes the smallest size it is allowed: fill instead.
    Widget box(Color c, {double r = 3}) => SizedBox.expand(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(r),
        ),
      ),
    );
    const gap = SizedBox(width: 3, height: 3);
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: switch (l) {
        PanelLayout.free => Center(
          child: Icon(_layoutIcon(l), size: 22, color: ink),
        ),
        PanelLayout.dashboard => Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(child: box(ink)),
                  gap,
                  Expanded(child: box(faint)),
                  gap,
                  Expanded(child: box(faint)),
                ],
              ),
            ),
            gap,
            Expanded(flex: 2, child: box(faint)),
          ],
        ),
        PanelLayout.chart => Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final h in const [0.4, 0.7, 0.5, 0.9, 0.6])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: FractionallySizedBox(heightFactor: h, child: box(ink)),
                ),
              ),
          ],
        ),
        PanelLayout.table => Column(
          children: [
            Expanded(child: box(ink, r: 2)),
            for (var i = 0; i < 3; i++) ...[
              gap,
              Expanded(child: box(faint, r: 2)),
            ],
          ],
        ),
        PanelLayout.kanban => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final n in const [3, 2, 1]) ...[
              Expanded(
                child: Column(
                  children: [
                    for (var i = 0; i < n; i++) ...[
                      SizedBox(height: 9, child: box(i == 0 ? ink : faint)),
                      gap,
                    ],
                  ],
                ),
              ),
              if (n != 1) gap,
            ],
          ],
        ),
        PanelLayout.timeline => Column(
          children: [
            for (var i = 0; i < 3; i++) ...[
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: i == 0 ? ink : faint,
                        shape: BoxShape.circle,
                      ),
                    ),
                    gap,
                    Expanded(child: box(faint, r: 2)),
                  ],
                ),
              ),
              if (i < 2) gap,
            ],
          ],
        ),
      },
    );
  }

  /// A drawing of the look: its background, a surface, its accent.
  Widget _lookSketch(PanelLook l, Color color) {
    final (bg, surface, accent) = _lookSwatch(l);
    final a = accent ?? color;
    final round = l == PanelLook.terminal ? 0.0 : 5.0;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(round),
                boxShadow: l == PanelLook.app
                    ? [
                        BoxShadow(
                          color: a.withValues(alpha: 0.5),
                          blurRadius: 8,
                        ),
                      ]
                    : null,
              ),
              alignment: Alignment.center,
              child: Text(
                l == PanelLook.terminal ? '>_' : '42',
                style: TextStyle(
                  color: a,
                  fontSize: l == PanelLook.dense ? 11 : 14,
                  fontWeight: FontWeight.w700,
                  fontFamily: l == PanelLook.terminal ? 'monospace' : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              children: [
                for (var i = 0; i < (l == PanelLook.dense ? 4 : 2); i++) ...[
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(round / 2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _skillChip({
    required String key,
    required String label,
    required bool on,
    required bool locked,
    required Color color,
    required VoidCallback? onTap,
  }) => Semantics(
    button: onTap != null,
    selected: on,
    child: InkWell(
      key: ValueKey(key),
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: on
              ? color.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: on
                ? color.withValues(alpha: 0.75)
                : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              locked
                  ? Icons.verified_outlined
                  : (on ? Icons.check_circle : Icons.circle_outlined),
              size: 15,
              color: on ? color : Colors.white54,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  ),
                  if (locked)
                    Text(
                      context.l10n.cpUiSkillAlways,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  // ── Note: the text written in the panel ───────────────────────────────

  Widget _noteEditor(Color color) {
    final t = context.l10n;
    final templates = [
      ('meeting', t.cpNoteTplMeeting, t.cpNoteTplMeetingBody),
      ('ideas', t.cpNoteTplIdeas, t.cpNoteTplIdeasBody),
      ('diary', t.cpNoteTplDiary, t.cpNoteTplDiaryBody),
    ];
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _templateRow([
            for (final (id, label, body) in templates)
              (id, label, () => _fill(_note, body)),
          ]),
          const SizedBox(height: 10),
          _bigField(
            key: 'cp.note',
            controller: _note,
            hint: t.cpNoteStart,
            lines: 11,
            color: color,
            autofocus: true,
            mono: true,
          ),
        ],
      ),
    );
  }

  /// «Parti da:» and a few ready starts.
  Widget _templateRow(List<(String, String, VoidCallback)> templates) => Wrap(
    spacing: 6,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        context.l10n.cpStartFrom,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.55),
          fontSize: 11.5,
        ),
      ),
      for (final (id, label, onTap) in templates)
        _pill(
          key: 'cp.tpl.$id',
          icon: Icons.bolt,
          label: label,
          hue: Color(_color),
          on: false,
          onTap: onTap,
        ),
    ],
  );

  // ── List: the ticks typed in the panel ────────────────────────────────

  Widget _listEditor(Color color) {
    final t = context.l10n;
    final templates = [
      ('launch', t.cpListTplLaunch, t.cpListTplLaunchItems),
      ('bugs', t.cpListTplBugs, t.cpListTplBugsItems),
      ('week', t.cpListTplWeek, t.cpListTplWeekItems),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _templateRow([
            for (final (id, label, items) in templates)
              (
                id,
                label,
                () => setState(() {
                  for (final s in items.split('\n')) {
                    if (s.trim().isNotEmpty && !_items.contains(s.trim())) {
                      _items.add(s.trim());
                    }
                  }
                }),
              ),
          ]),
          const SizedBox(height: 12),
          for (final (i, item) in _items.indexed)
            Container(
              key: ValueKey('cp.list.item.$i'),
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.03),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_box_outline_blank, size: 18, color: color),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('cp.list.remove.$i'),
                    tooltip: t.cpRemove,
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _items.removeAt(i)),
                    icon: Icon(
                      Icons.close,
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          _addRow(
            key: 'cp.list.add',
            controller: _listAdd,
            focus: _listAddFocus,
            hint: _items.isEmpty ? t.cpListFirst : t.cpListNext,
            icon: Icons.add_box_outlined,
            color: color,
            onAdd: _addItem,
          ),
          const SizedBox(height: 14),
          _infoLine(t.cpListLater, color),
        ],
      ),
    );
  }

  // ── Buttons: the panel's buttons, added in place ──────────────────────

  Widget _buttonsEditor(Color color) {
    final t = context.l10n;
    final commands = [
      (PanelButtonAction.run, t.pdRun, Icons.play_arrow_rounded),
      (PanelButtonAction.build, t.pdBuild, Icons.construction),
      (PanelButtonAction.test, t.pdTest, Icons.fact_check_outlined),
    ];
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The board's own folder has nothing to start.
          if (_rootIsProject) ...[
            _sectionLabel(t.cpCommands),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (a, label, icon) in commands)
                  _panelButton(
                    key: 'cp.btn.${a.name}',
                    icon: icon,
                    label: label,
                    color: color,
                    on: _commands.contains(a),
                    onTap: () => setState(
                      () => _commands.contains(a)
                          ? _commands.remove(a)
                          : _commands.add(a),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
          ],
          _sectionLabel(t.cpPhrasesTitle),
          const SizedBox(height: 10),
          if (_phrases.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, phrase) in _phrases.indexed)
                  _phraseChip(i, phrase, color),
              ],
            ),
            const SizedBox(height: 10),
          ],
          _addRow(
            key: 'cp.phrase.add',
            controller: _phraseAdd,
            focus: _phraseAddFocus,
            hint: t.cpPhraseHint,
            icon: Icons.chat_bubble_outline,
            color: color,
            onAdd: _addPhrase,
          ),
          const SizedBox(height: 10),
          _suggestions(
            t.cpIdeas,
            [
              t.cpPhraseIdea1,
              t.cpPhraseIdea2,
              t.cpPhraseIdea3,
            ].where((s) => !_phrases.contains(s)).toList(),
            (s) => setState(() => _phrases.add(s)),
            key: 'cp.phraseIdea',
            icon: Icons.add,
          ),
        ],
      ),
    );
  }

  /// A command as the panel will show it: filled when on, outlined when off.
  Widget _panelButton({
    required String key,
    required IconData icon,
    required String label,
    required Color color,
    required bool on,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    selected: on,
    child: InkWell(
      key: ValueKey(key),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          color: on ? color : Colors.white.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: on ? color : Colors.white.withValues(alpha: 0.22),
          ),
          boxShadow: on
              ? [BoxShadow(color: color.withValues(alpha: 0.4), blurRadius: 12)]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              on ? icon : Icons.add,
              size: 17,
              color: on ? Colors.white : Colors.white.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: on ? Colors.white : Colors.white.withValues(alpha: 0.75),
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _phraseChip(int i, String phrase, Color color) => Container(
    key: ValueKey('cp.phrase.$i'),
    padding: const EdgeInsets.fromLTRB(12, 4, 2, 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: 0.6)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.chat_bubble_outline, size: 14, color: color),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Text(
            phrase,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
        IconButton(
          key: ValueKey('cp.phrase.remove.$i'),
          tooltip: context.l10n.cpRemove,
          iconSize: 14,
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _phrases.removeAt(i)),
          icon: Icon(Icons.close, color: Colors.white.withValues(alpha: 0.6)),
        ),
      ],
    ),
  );

  // ── Widget: the board's widgets, picked in the panel ──────────────────

  Widget _widgetPicker(Color color) => Padding(
    padding: const EdgeInsets.all(16),
    child: LayoutBuilder(
      builder: (context, box) {
        final cols = (box.maxWidth / 170).floor().clamp(2, 5);
        final w = (box.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final type in widget.tileTypes)
              SizedBox(
                width: w,
                child: _toggleCard(
                  key: 'cp.tile.${type.id}',
                  icon: type.icon,
                  label: type.labelIn(context),
                  hue: color,
                  on: _tile == type.id,
                  onTap: () => setState(() => _tile = type.id),
                ),
              ),
          ],
        );
      },
    ),
  );

  // ── Web: the address bar of the panel ─────────────────────────────────

  Widget _webEditor(Color color) {
    final t = context.l10n;
    final url = webUrlOf(_where.text);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _bigField(
            key: 'cp.where',
            controller: _where,
            hint: t.cpUrlAsk,
            color: color,
            icon: url == null ? Icons.link : Icons.lock_open_rounded,
            autofocus: true,
          ),
          const SizedBox(height: 10),
          _suggestions(
            t.cpLocalAddresses,
            _localAddresses,
            (s) => _fill(_where, s),
            key: 'cp.addr',
            icon: Icons.dns_outlined,
          ),
          const SizedBox(height: 28),
          Icon(Icons.public, size: 54, color: color.withValues(alpha: 0.55)),
          const SizedBox(height: 8),
          Text(
            url == null ? t.cpKindWebHint : url.toString(),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }

  // ── Document, folder, HTML: the project, browsed in the panel ─────────

  /// The entries of [_browse]: folders first, hidden and build output out,
  /// only `.html` files for an HTML page and no files for a folder.
  List<({String name, String rel, bool dir})> _entries() {
    final dir = Directory(p.join(_root, _browse));
    final out = <({String name, String rel, bool dir})>[];
    List<FileSystemEntity> items;
    try {
      items = dir.listSync(followLinks: false);
    } on FileSystemException {
      return out;
    }
    for (final e in items.take(400)) {
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      final rel = _browse.isEmpty ? name : p.join(_browse, name);
      if (e is Directory) {
        if (_skipDirs.contains(name)) continue;
        out.add((name: name, rel: rel, dir: true));
      } else if (e is File && _choice != CreateChoice.folder) {
        if (_choice == CreateChoice.html &&
            !(name.endsWith('.html') || name.endsWith('.htm'))) {
          continue;
        }
        out.add((name: name, rel: rel, dir: false));
      }
    }
    out.sort((a, b) {
      if (a.dir != b.dir) return a.dir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  Widget _browser(Color color) {
    final t = context.l10n;
    final entries = _entries();
    final picked = _where.text.trim();
    final crumbs = _browse.isEmpty ? <String>[] : p.split(_browse);
    final folderKind = _choice == CreateChoice.folder;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Where we are in the project, every step clickable.
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _crumb(
                'cp.crumb.root',
                _rootIsProject ? t.cpProjectRoot : t.cpSourceBoard,
                '',
                Icons.home_outlined,
              ),
              for (var i = 0; i < crumbs.length; i++) ...[
                Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: Colors.white.withValues(alpha: 0.4),
                ),
                _crumb(
                  'cp.crumb.$i',
                  crumbs[i],
                  p.joinAll(crumbs.take(i + 1)),
                  null,
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Container(
            height: 250,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: entries.isEmpty
                ? Center(
                    child: Text(
                      t.cpNothingHere,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 12.5,
                      ),
                    ),
                  )
                : ListView(
                    key: const ValueKey('cp.browser'),
                    padding: const EdgeInsets.all(6),
                    children: [
                      for (final e in entries)
                        _browseRow(e, picked == e.rel, color, folderKind),
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          _bigField(
            key: 'cp.where',
            controller: _where,
            hint: folderKind ? t.cpPathFolderAsk : t.cpPathFileAsk,
            color: color,
            icon: folderKind
                ? Icons.folder_open_outlined
                : Icons.insert_drive_file_outlined,
            dense: true,
          ),
        ],
      ),
    );
  }

  Widget _crumb(String key, String label, String rel, IconData? icon) =>
      InkWell(
        key: ValueKey(key),
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _browse = rel),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: Colors.white70),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  color: rel == _browse ? Colors.white : Colors.white70,
                  fontSize: 12.5,
                  fontWeight: rel == _browse
                      ? FontWeight.w700
                      : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );

  Widget _browseRow(
    ({String name, String rel, bool dir}) e,
    bool on,
    Color color,
    bool folderKind,
  ) {
    // A folder opens; for the folder kind a click also picks it. A file
    // is picked.
    void tap() => setState(() {
      if (e.dir) {
        _browse = e.rel;
        if (folderKind) _fill(_where, e.rel);
      } else {
        _fill(_where, e.rel);
      }
    });
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        key: ValueKey('cp.browse.${e.rel}'),
        borderRadius: BorderRadius.circular(8),
        onTap: tap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: on ? color.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                e.dir ? Icons.folder : _fileIcon(e.name),
                size: 18,
                color: e.dir ? color : Colors.white.withValues(alpha: 0.7),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  e.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
              ),
              if (on) Icon(Icons.check_circle, size: 16, color: color),
              if (e.dir && !on)
                Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: Colors.white.withValues(alpha: 0.4),
                ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _fileIcon(String name) => switch (p.extension(name).toLowerCase()) {
    '.png' ||
    '.jpg' ||
    '.jpeg' ||
    '.gif' ||
    '.webp' ||
    '.svg' => Icons.image_outlined,
    '.html' || '.htm' => Icons.web_outlined,
    '.md' || '.txt' => Icons.article_outlined,
    _ => Icons.insert_drive_file_outlined,
  };

  // ── Under the panel ───────────────────────────────────────────────────

  void _fill(TextEditingController c, String s) {
    c.text = s;
    c.selection = TextSelection.collapsed(offset: s.length);
  }

  /// «Salvato in pannelli/x.md · Cambia», or the field once opened.
  Widget _savedIn() {
    final t = context.l10n;
    if (_whereOpen) {
      return _bigField(
        key: 'cp.where',
        controller: _where,
        hint: _target,
        color: Color(_color),
        icon: Icons.insert_drive_file_outlined,
        dense: true,
      );
    }
    return Row(
      children: [
        Icon(
          Icons.insert_drive_file_outlined,
          size: 14,
          color: Colors.white.withValues(alpha: 0.45),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            t.cpSavedIn(_target),
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 11.5,
            ),
          ),
        ),
        TextButton(
          key: const ValueKey('cp.where.change'),
          onPressed: () => setState(() => _whereOpen = true),
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          child: Text(t.cpChange, style: const TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  /// The six colors, small, above the panel's corner.
  Widget _colors() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final c in kPanelColors)
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Semantics(
            button: true,
            selected: c == _color,
            label:
                '${context.l10n.cpColor} '
                '#${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
            child: InkWell(
              key: ValueKey('cp.color.$c'),
              customBorder: const CircleBorder(),
              onTap: () => setState(() {
                _color = c;
                _colorPicked = true;
              }),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 24,
                height: 24,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: c == _color ? Colors.white : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );

  /// Ready, or what is missing.
  Widget _status(String? why) {
    final t = context.l10n;
    final ok = why == null;
    final c = ok ? HudTheme.ok : HudTheme.amber;
    return Row(
      key: const ValueKey('cp.status'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          ok ? Icons.check_circle_outline : Icons.info_outline,
          size: 15,
          color: c,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            ok ? t.cpReady : why,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  // ── Small parts ───────────────────────────────────────────────────────

  Widget _sectionLabel(String text) => Text(
    text.toUpperCase(),
    style: TextStyle(
      fontSize: 10.5,
      letterSpacing: 1.8,
      fontWeight: FontWeight.w700,
      color: Colors.white.withValues(alpha: 0.55),
    ),
  );

  Widget _infoLine(String text, Color hue) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(Icons.lightbulb_outline, size: 15, color: hue),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12,
            height: 1.35,
          ),
        ),
      ),
    ],
  );

  Widget _callout(String text) => Container(
    key: const ValueKey('cp.agentMode'),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: HudTheme.amber.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: HudTheme.amber.withValues(alpha: 0.45)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.warning_amber_rounded,
          size: 18,
          color: HudTheme.amber,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: HudTheme.amber,
              fontSize: 12.5,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _suggestions(
    String label,
    List<String> items,
    void Function(String) onPick, {
    required String key,
    IconData? icon,
  }) => items.isEmpty
      ? const SizedBox.shrink()
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 11.5,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, s) in items.indexed)
                  _pill(
                    key: '$key.$i',
                    icon: icon ?? Icons.add_link,
                    label: s,
                    hue: Color(_color),
                    on: false,
                    onTap: () => onPick(s),
                  ),
              ],
            ),
          ],
        );

  Widget _pill({
    required String key,
    required IconData icon,
    required String label,
    required Color hue,
    required bool on,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    selected: on,
    child: InkWell(
      key: ValueKey(key),
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: on
              ? hue.withValues(alpha: 0.2)
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: on
                ? hue.withValues(alpha: 0.85)
                : Colors.white.withValues(alpha: 0.1),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: hue),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _toggleCard({
    required String key,
    required IconData icon,
    required String label,
    required Color hue,
    required bool on,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    selected: on,
    child: InkWell(
      key: ValueKey(key),
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 84,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: on
              ? hue.withValues(alpha: 0.18)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: on
                ? hue.withValues(alpha: 0.9)
                : Colors.white.withValues(alpha: 0.1),
          ),
        ),
        child: Stack(
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Center(
                  child: Icon(
                    icon,
                    size: 24,
                    color: on ? hue : Colors.white.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
            if (on)
              Positioned(
                top: 0,
                right: 0,
                child: Icon(Icons.check_circle, size: 16, color: hue),
              ),
          ],
        ),
      ),
    ),
  );

  /// A field of the panel, in the panel's color when focused.
  Widget _bigField({
    required String key,
    required TextEditingController controller,
    required String hint,
    required Color color,
    IconData? icon,
    int lines = 1,
    bool autofocus = false,
    bool mono = false,
    bool dense = false,
  }) => TextField(
    key: ValueKey(key),
    controller: controller,
    autofocus: autofocus,
    minLines: lines,
    maxLines: lines,
    cursorColor: color,
    style: TextStyle(
      color: Colors.white,
      fontSize: dense ? 13 : 14.5,
      height: 1.4,
      fontFamily: mono ? 'monospace' : null,
    ),
    decoration: InputDecoration(
      hintText: hint,
      hintMaxLines: lines,
      hintStyle: TextStyle(
        color: Colors.white.withValues(alpha: 0.55),
        fontFamily: mono ? 'monospace' : null,
      ),
      prefixIcon: icon == null ? null : Icon(icon, size: 18, color: color),
      isDense: true,
      filled: true,
      fillColor: Colors.black.withValues(alpha: 0.15),
      contentPadding: EdgeInsets.symmetric(
        horizontal: 14,
        vertical: dense ? 10 : 14,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: 1.5),
      ),
    ),
  );

  /// A field with its «Aggiungi» button: Enter adds and stays in the field.
  Widget _addRow({
    required String key,
    required TextEditingController controller,
    required FocusNode focus,
    required String hint,
    required IconData icon,
    required Color color,
    required VoidCallback onAdd,
  }) => Row(
    children: [
      Expanded(
        child: TextField(
          key: ValueKey(key),
          controller: controller,
          focusNode: focus,
          autofocus: true,
          cursorColor: color,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => onAdd(),
          style: const TextStyle(color: Colors.white, fontSize: 13.5),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
            prefixIcon: Icon(icon, size: 18, color: color),
            isDense: true,
            filled: true,
            fillColor: Colors.black.withValues(alpha: 0.15),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 11,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: color, width: 1.5),
            ),
          ),
        ),
      ),
      const SizedBox(width: 8),
      // Lit as soon as there is something to add, without waiting for a
      // rebuild of the whole sheet.
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) => FilledButton(
          key: ValueKey('$key.go'),
          onPressed: controller.text.trim().isEmpty ? null : onAdd,
          style: FilledButton.styleFrom(
            backgroundColor: color,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(context.l10n.cpListAdd),
        ),
      ),
    ],
  );
}
