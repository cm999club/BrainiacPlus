import '../../dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../ai_assistant/controllers/project_agents_provider.dart';
import '../../ai_assistant/models/agent_ref.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../dashboard/services/workspace_scanner.dart' show WorkspaceProject;
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../assets/asset_info.dart';
import '../data/personal_catalog.dart';
import '../data/workspace_store.dart' show ReadOnlyReason;
import '../guide/room_guide.dart'
    show
        chosenWords,
        clearRoomBody,
        furniturePartsWords,
        listPickWords,
        noticesOpenWords,
        projectsUnreadableWords,
        readOnlyWords,
        renameInCatalogTitle,
        subagentsUnreadableWords,
        wholeTeamWords;
import '../live/live_readings.dart';
import '../math/vec3.dart';
import '../office/body_spec.dart';
import '../office/body_words.dart';
import '../office/roster.dart';
import '../office/station_offers.dart';
import '../providers/live_bindings_provider.dart';
import '../providers/office_roster_provider.dart';
import '../providers/personal_catalog_provider.dart';
import '../render/scene_painter.dart' show hudTokenColor;
import '../scene/components.dart';
import '../scene/editing.dart';
import '../scene/entity.dart';
import '../scene/validator.dart';
import 'room_dialog.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Cosa si sceglie dal Catalogo.
sealed class CatalogChoice {
  const CatalogChoice();
}

class PickShape extends CatalogChoice {
  final CatalogShape shape;

  const PickShape(this.shape);
}

/// Un pannello alla parete col widget della plancia [tileType]; [label] è
/// il nome che prende nella stanza.
class PickPanel extends CatalogChoice {
  final String tileType;
  final String label;

  const PickPanel(this.tileType, this.label);
}

class PickImport extends CatalogChoice {
  const PickImport();
}

class PickAsset extends CatalogChoice {
  final AssetInfo asset;

  const PickAsset(this.asset);
}

/// Una postazione per [ref]; [name] è il nome che prende nella stanza.
class PickStation extends CatalogChoice {
  final AgentRef ref;
  final String name;

  const PickStation(this.ref, this.name);
}

/// «Disponi l'ufficio…»: tutta la squadra di un progetto in un colpo. Con
/// [project] (da «Tutta la squadra» del Catalogo) la stanza non chiede quale.
class PickArrange extends CatalogChoice {
  final ProjectPick? project;

  const PickArrange({this.project});
}

/// Una creazione di «Il mio catalogo», da rimettere nella stanza.
class PickSaved extends CatalogChoice {
  final CatalogItem item;

  const PickSaved(this.item);
}

/// «Esporta…» di una creazione di «Il mio catalogo» in un file.
class PickExport extends CatalogChoice {
  final CatalogItem item;

  const PickExport(this.item);
}

/// «Importa una creazione…» da un file `.brainiac3d.json`.
class PickShare extends CatalogChoice {
  const PickShare();
}

/// Le forme del Catalogo: nome, id di partenza, forma, misure e la sua
/// icona (una per forma: nel Catalogo si riconoscono prima di leggerle).
enum CatalogShape {
  cube('Cubo', 'cubo', ShapeKind.box, Vec3(0.5, 0.5, 0.5), AppIcons.shapeBox),
  column(
    'Colonna',
    'colonna',
    ShapeKind.cylinder,
    Vec3(0.4, 1.2, 0.4),
    AppIcons.shapeCylinder,
  ),
  sphere(
    'Sfera',
    'sfera',
    ShapeKind.sphere,
    Vec3(0.5, 0.5, 0.5),
    AppIcons.shapeSphere,
  ),
  ring(
    'Anello',
    'anello',
    ShapeKind.torus,
    Vec3(0.8, 0.2, 0.8),
    AppIcons.shapeTorus,
  ),
  rug(
    'Tappeto',
    'tappeto',
    ShapeKind.plane,
    Vec3(2, 0, 1.4),
    AppIcons.shapeRug,
  );

  final String label;
  final String id;
  final ShapeKind kind;
  final Vec3 size;
  final IconData icon;

  const CatalogShape(this.label, this.id, this.kind, this.size, this.icon);

  /// [label] nella lingua di [t]; `label` resta l'italiano dei nomi nella
  /// stanza («Cubo 2»).
  String labelIn(AppLocalizations t) => t.w3Shape(name);

  SceneEntity entity() => SceneEntity(
    id: id,
    name: label,
    components: [
      Shape(shape: kind, size: size),
      Finish(token: this == rug ? HudToken.violet : HudToken.indigo),
    ],
  );
}

Widget roomSection(String text) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
  child: Semantics(
    header: true,
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.6),
        fontSize: 11,
        letterSpacing: 1.2,
        fontWeight: FontWeight.w600,
      ),
    ),
  ),
);

/// Una riga di un pannello. Spenta ([onTap] null): in grigio, e il
/// sottotitolo dice perché.
Widget roomRow({
  required Key key,
  required IconData icon,
  required String title,
  String? subtitle,
  required VoidCallback? onTap,
  Widget? trailing,
  FocusNode? focusNode,
}) {
  final on = onTap != null;
  return ListTile(
    key: key,
    focusNode: focusNode,
    dense: true,
    enabled: on,
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    leading: Icon(
      icon,
      size: 18,
      color: on ? HudTheme.violetSoft : Colors.white.withValues(alpha: 0.35),
    ),
    title: Text(
      title,
      style: TextStyle(
        color: on ? Colors.white : Colors.white.withValues(alpha: 0.55),
      ),
    ),
    subtitle: subtitle == null
        ? null
        : Text(
            subtitle,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
          ),
    trailing: trailing,
    onTap: onTap,
  );
}

/// Un problema dentro un pannello: la frase ([words], col rimedio) e il
/// segno, in ambra; il testo tecnico di [error] solo nella `Semantics`,
/// per chi lo cerca.
Widget roomProblem(String words, Object error, {Key? key}) => Semantics(
  key: key,
  container: true,
  hint: error.toString(),
  child: Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 1),
          child: Icon(AppIcons.warning, size: 16, color: HudTheme.amber),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            words,
            style: const TextStyle(
              color: HudTheme.amber,
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  ),
);

/// «Riprova» sotto un [roomProblem]: rilegge quello che non si è letto.
Widget roomRetry({required Key key, required VoidCallback onTap}) => Builder(
  builder: (context) => roomRow(
    key: key,
    icon: AppIcons.refresh,
    title: context.l10n.w3Retry,
    onTap: onTap,
  ),
);

/// Chiede il focus per [node] una volta, dopo il primo frame in cui
/// [child] c'è: la prima scelta utile di un selettore che arriva quando i
/// dati sono letti.
class _FocusWhenShown extends StatefulWidget {
  final FocusNode node;
  final Widget child;

  const _FocusWhenShown({required this.node, required this.child});

  @override
  State<_FocusWhenShown> createState() => _FocusWhenShownState();
}

class _FocusWhenShownState extends State<_FocusWhenShown> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.node.canRequestFocus) widget.node.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Il nome che «Salva come arredo…» propone per [parts]: quello della
/// prima forma se la persona l'ha chiamata (non «Cubo», «Cubo 2»…), se no
/// «Arredo di N forme».
String furnitureNameProposal(
  List<SceneEntity> parts, {
  AppLocalizations? l10n,
}) {
  final first = parts.firstOrNull;
  if (first != null && _namedByPerson(first)) return first.name.trim();
  final t = l10n ?? italianL10n;
  return t.w3FurnitureOf(furniturePartsWords(parts.length, l10n: t));
}

/// Vero se il nome di [e] non è quello che il Catalogo dà alla sua forma.
bool _namedByPerson(SceneEntity e) {
  final name = e.name.trim();
  final kind = e.get<Shape>()?.shape;
  if (name.isEmpty || kind == null) return false;
  final shape = CatalogShape.values.where((s) => s.kind == kind).firstOrNull;
  if (shape == null) return true;
  return !RegExp('^${RegExp.escape(shape.label)}( [0-9]+)?\$').hasMatch(name);
}

/// Le schede del Catalogo, nell'ordine in cui si vedono (Scelta di Claude
/// su delega, 2026-11-13: a schede come Sims, Animal Crossing e il Toolbox
/// di Roblox, così ogni cosa sta a un clic e niente è sotto la piega).
enum CatalogTab {
  stations('Postazioni', AppIcons.officeSeat),
  shapes('Forme', AppIcons.roomCatalog),
  mine('Il mio catalogo', AppIcons.myCatalog),
  models('Modelli', AppIcons.typeLibrary);

  final String label;
  final IconData icon;

  const CatalogTab(this.label, this.icon);

  /// [label] nella lingua di [t].
  String labelIn(AppLocalizations t) => t.w3Tab(name);
}

/// Vero se un tetto della stanza ([u] su [b]) è oltre l'80 %: allora la
/// riga dell'uso si vede in ogni scheda del Catalogo, non solo in Modelli.
bool usageNearCap(RoomUsage u, [SceneBudgets b = const SceneBudgets()]) =>
    u.stations > b.workstations * 0.8 ||
    u.objects > b.entities * 0.8 ||
    u.triangles > b.meshTriangles * 0.8;

/// Il Catalogo, a schede: «Postazioni» (un progetto per gruppo, la sua
/// prima riga è «Tutta la squadra»; [placed]: gli agenti che hanno già una
/// scrivania), «Forme» (cinque tessere), «Il mio catalogo» (le creazioni
/// della persona, da [personalCatalogProvider], e «Importa una
/// creazione…») e «Modelli» (importarne uno e quelli della [library]).
/// Le schede non scorrono; la lista sì. Si apre su [tab], e [onTab] sente
/// ogni cambio: la stanza ricorda l'ultima finché resta aperta.
///
/// La riga dell'uso ([usage] su [budgets]) sta in Modelli, o in ogni scheda
/// quando un tetto è oltre l'80 %; un modello che non ci sta più è spento e
/// dice perché.
Future<CatalogChoice?> showCatalog(
  BuildContext context, {
  required List<AssetInfo> library,
  Set<AgentRef> placed = const {},
  RoomUsage usage = (objects: 0, stations: 0, triangles: 0),
  SceneBudgets budgets = const SceneBudgets(),
  CatalogTab tab = CatalogTab.stations,
  ValueChanged<CatalogTab>? onTab,
}) => showRoomDialog<CatalogChoice>(
  context,
  builder: (_) => _Catalog(
    library: library,
    placed: placed,
    usage: usage,
    budgets: budgets,
    tab: tab,
    onTab: onTab,
  ),
);

class _Catalog extends ConsumerStatefulWidget {
  final List<AssetInfo> library;
  final Set<AgentRef> placed;
  final RoomUsage usage;
  final SceneBudgets budgets;
  final CatalogTab tab;
  final ValueChanged<CatalogTab>? onTab;

  const _Catalog({
    required this.library,
    required this.placed,
    required this.usage,
    required this.budgets,
    required this.tab,
    required this.onTab,
  });

  @override
  ConsumerState<_Catalog> createState() => _CatalogState();
}

class _CatalogState extends ConsumerState<_Catalog> {
  late CatalogTab _tab = widget.tab;
  final _scroll = ScrollController();
  final _tabNodes = {
    for (final t in CatalogTab.values)
      t: FocusNode(debugLabel: 'catalog.tab.${t.name}'),
  };

  /// Il contenuto della scheda: il focus d'apertura va alla sua prima
  /// cosa, anche quando arriva dopo (i progetti si leggono).
  final _content = FocusNode(
    debugLabel: 'catalog.content',
    skipTraversal: true,
  );
  bool _focusedFirst = false;

  /// «Tutta la squadra» del progetto aperto da sé: il focus ci va appena
  /// la squadra è letta.
  final _team = FocusNode(debugLabel: 'catalog.team');

  /// «Rileggi i sottoagenti»: si raggiunge col Tab, ma non è la prima cosa.
  final _reload = FocusNode(debugLabel: 'catalog.reload');

  @override
  void dispose() {
    _team.dispose();
    _reload.dispose();
    _scroll.dispose();
    for (final n in _tabNodes.values) {
      n.dispose();
    }
    _content.dispose();
    super.dispose();
  }

  void _pick(CatalogChoice c) => Navigator.of(context).pop(c);

  void _show(CatalogTab t, {bool focus = false}) {
    if (focus) _tabNodes[t]!.requestFocus();
    if (t == _tab) return;
    setState(() => _tab = t);
    widget.onTab?.call(t);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    roomSay(context, chosenWords(t.labelIn(context.l10n), l10n: context.l10n));
  }

  /// Le frecce sinistra e destra passano alla scheda accanto, quando una
  /// scheda ha il focus; oltre la prima e l'ultima non fanno niente.
  KeyEventResult _arrows(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final step = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowRight => 1,
      LogicalKeyboardKey.arrowLeft => -1,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    final at = CatalogTab.values.indexWhere(
      (t) => _tabNodes[t]!.hasPrimaryFocus,
    );
    if (at < 0) return KeyEventResult.ignored;
    final next = at + step;
    if (next >= 0 && next < CatalogTab.values.length) {
      _show(CatalogTab.values[next], focus: true);
    }
    return KeyEventResult.handled;
  }

  /// All'apertura il focus va alla prima cosa della scheda, appena c'è;
  /// mai se la persona ha già preso una scheda o una riga.
  void _focusFirstWhenReady() {
    if (_focusedFirst || !mounted) return;
    final now = FocusManager.instance.primaryFocus;
    if (_tabNodes.values.any((n) => n.hasFocus) ||
        (now != null && now.ancestors.contains(_content))) {
      _focusedFirst = true;
      return;
    }
    final first = roomFirstFocus(_content, skip: _reload);
    if (first == null) {
      // Non ancora: ci riprova dopo il prossimo fotogramma (i progetti e i
      // sottoagenti arrivano dopo).
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _focusFirstWhenReady(),
      );
      return;
    }
    _focusedFirst = true;
    first.requestFocus();
  }

  Widget _tabs() => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _arrows,
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final t in CatalogTab.values)
          roomChoiceChip(
            key: ValueKey('workspace3d.catalog.tab.${t.name}'),
            label: t.labelIn(context.l10n),
            selected: t == _tab,
            focusNode: _tabNodes[t],
            avatar: Icon(t.icon, size: 16, color: HudTheme.violetSoft),
            // Toccata, la scheda prende il focus: le frecce continuano da
            // lì.
            onSelected: (_) => _show(t, focus: true),
          ),
      ],
    ),
  );

  Widget _usage() => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
    child: Text(
      usageLine(widget.usage, widget.budgets),
      key: const ValueKey('workspace3d.usage'),
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.7),
        fontSize: 12,
      ),
    ),
  );

  List<Widget> _models(int left) => [
    Tooltip(
      message: context.l10n.rgGlbLimits,
      child: roomRow(
        key: const ValueKey('workspace3d.catalog.import'),
        icon: AppIcons.roomImport,
        title: context.l10n.w3ImportGlb,
        onTap: () => _pick(const PickImport()),
      ),
    ),
    if (widget.library.isEmpty) roomNote(context.l10n.w3NoModels),
    for (final a in widget.library)
      if (a.triangles > left)
        roomRow(
          key: ValueKey('workspace3d.catalog.asset.${a.id}'),
          icon: AppIcons.typeLibrary,
          title: a.name,
          subtitle:
              'Ha ${groupedNumber(a.triangles)} triangoli, ne restano '
              '${groupedNumber(math.max(0, left))}',
          onTap: null,
        )
      else
        roomRow(
          key: ValueKey('workspace3d.catalog.asset.${a.id}'),
          icon: AppIcons.typeLibrary,
          title: a.name,
          subtitle: a.triangles > 0
              ? '${groupedNumber(a.triangles)} triangoli'
              : null,
          onTap: () => _pick(PickAsset(a)),
        ),
  ];

  List<Widget> _tabBody(int left) => switch (_tab) {
    CatalogTab.stations => [
      // «Rileggi i sottoagenti» sulla riga della scheda, non fra le schede:
      // le schede non cambiano riga da una scheda all'altra.
      Row(
        children: [
          Expanded(child: roomNote(context.l10n.rgStationsTabNote)),
          IconButton(
            key: const ValueKey('workspace3d.stations.reload'),
            focusNode: _reload,
            tooltip: context.l10n.w3ReloadSubagents,
            icon: const Icon(AppIcons.refresh, size: 16),
            color: Colors.white.withValues(alpha: 0.75),
            visualDensity: VisualDensity.compact,
            onPressed: () => ref.invalidate(projectAgentsProvider),
          ),
        ],
      ),
      StationChooser(
        placed: widget.placed,
        onPick: _pick,
        reloadRow: false,
        firstFree: _team,
        onArrange: (p) => _pick(PickArrange(project: p)),
      ),
    ],
    CatalogTab.shapes => [
      _ShapeTiles(onPick: (s) => _pick(PickShape(s))),
      // I pannelli alle pareti: i widget della plancia, vivi (il Core no:
      // è già al centro della stanza).
      roomNote(context.l10n.w3PanelsNote),
      // Dentro un LayoutBuilder come le tessere qui sopra: i nodi del focus
      // nascono nell'ordine in cui si vedono, e il primo resta il cubo.
      LayoutBuilder(
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final type in widgetTypesOf(
              ref.watch(tileRegistryProvider).types,
            ))
              if (type.id != 'core')
                roomRow(
                  key: ValueKey('workspace3d.catalog.panel.${type.id}'),
                  icon: type.icon,
                  title: type.labelIn(context),
                  subtitle: context.l10n.w3PanelRowHint,
                  onTap: () => _pick(PickPanel(type.id, type.labelIn(context))),
                ),
          ],
        ),
      ),
    ],
    CatalogTab.mine => [
      MyCatalogSection(
        library: widget.library,
        trianglesLeft: left,
        onPick: (item) => _pick(PickSaved(item)),
        onExport: (item) => _pick(PickExport(item)),
      ),
      Tooltip(
        message: context.l10n.rgShareLimits,
        child: roomRow(
          key: const ValueKey('workspace3d.catalog.share'),
          icon: AppIcons.shareImport,
          title: context.l10n.w3ImportCreation,
          subtitle: context.l10n.w3FromShareFile,
          onTap: () => _pick(const PickShare()),
        ),
      ),
    ],
    CatalogTab.models => _models(left),
  };

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusFirstWhenReady());
    final left = widget.budgets.meshTriangles - widget.usage.triangles;
    final usage =
        _tab == CatalogTab.models || usageNearCap(widget.usage, widget.budgets);
    return RoomDialog(
      title: context.l10n.w3Catalog,
      size: RoomDialogSize.wide,
      // Alto fisso: cambiando scheda le schede non si spostano sotto il
      // puntatore (Scelta di Claude su delega, 2026-11-13).
      tight: true,
      maxHeight: 520,
      // Il focus d'apertura lo dà [_focusFirstWhenReady], quando la prima
      // cosa della scheda c'è (i progetti si leggono).
      autoFocus: false,
      scrollController: _scroll,
      top: _tabs(),
      body: [
        Focus(
          focusNode: _content,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 4),
              if (usage) _usage(),
              ..._tabBody(left),
            ],
          ),
        ),
      ],
    );
  }
}

/// Le forme del Catalogo in tessere: l'icona sopra il nome, cinque in una
/// riga. Toccarne una la mette nella stanza.
class _ShapeTiles extends StatelessWidget {
  final ValueChanged<CatalogShape> onPick;

  const _ShapeTiles({required this.onPick});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 8.0;
      const n = 5;
      final width = ((box.maxWidth - 8 - gap * (n - 1)) / n).clamp(72.0, 120.0);
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
        child: Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final s in CatalogShape.values)
              SizedBox(
                width: width,
                height: 88,
                child: OutlinedButton(
                  key: ValueKey('workspace3d.catalog.${s.id}'),
                  onPressed: () => onPick(s),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.25),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 10,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(s.icon, size: 28, color: HudTheme.violetSoft),
                      const SizedBox(height: 8),
                      Text(
                        s.labelIn(context.l10n),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// La riga di una creazione di «Il mio catalogo» sotto il suo nome: cos'è,
/// il colore, la scritta e il valore vivo, se li ha («cubo · viola · «Libri»
/// — CPU · si illumina»).
String savedSubtitle(SceneEntity e, {AppLocalizations? l10n}) {
  final label = e.get<Label3d>()?.text;
  final furniture = e.get<Furniture>();
  final what = [
    describeEntity(e, l10n: l10n),
    if (furniture != null)
      furniturePartsWords(furniture.parts.length, l10n: l10n),
    // I colori di un arredo sono delle sue forme.
    if (e.get<Finish>() case final f? when furniture == null)
      finishWords(f, l10n: l10n),
    if (label != null) '«$label»',
  ].join(' · ');
  final binding = e.get<DataBinding>();
  return binding == null ? what : '$what — ${bindingShort(binding)}';
}

/// Perché la creazione [e] adesso non si rimette; null se si può. Un
/// modello che non è più nella libreria, o che non ci sta più.
String? savedBlocked(
  SceneEntity e,
  List<AssetInfo> library,
  int trianglesLeft, {
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final mesh = e.get<MeshRef>();
  if (mesh == null) return null;
  final asset = library.where((a) => a.id == mesh.assetId).firstOrNull;
  if (asset == null) return t.w3ModelGone;
  if (e.get<Shape>() == null &&
      e.get<Furniture>() == null &&
      asset.triangles > trianglesLeft) {
    return t.w3TooManyTriangles(
      groupedNumber(asset.triangles),
      groupedNumber(math.max(0, trianglesLeft)),
    );
  }
  return null;
}

/// «Il mio catalogo» dentro il Catalogo: le creazioni salvate, ognuna col
/// suo menu («Rinomina…», «Esporta…», «Togli da «Il mio catalogo»»). Toccarne una la rimette
/// nella stanza ([onPick]). Sotto, l'esito dell'ultima cosa fatta qui, col
/// suo segno e detto a Orca; dopo «Togli», «Rimetti».
class MyCatalogSection extends ConsumerStatefulWidget {
  final List<AssetInfo> library;
  final int trianglesLeft;
  final ValueChanged<CatalogItem> onPick;

  /// «Esporta…» dal menu di una voce: la scrive in un file da condividere.
  /// Null: la voce non c'è.
  final ValueChanged<CatalogItem>? onExport;

  const MyCatalogSection({
    super.key,
    required this.library,
    required this.trianglesLeft,
    required this.onPick,
    this.onExport,
  });

  @override
  ConsumerState<MyCatalogSection> createState() => _MyCatalogSectionState();
}

class _MyCatalogSectionState extends ConsumerState<MyCatalogSection> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  /// L'esito dell'ultima azione; [undo] e [at] dopo «Togli».
  ({String text, bool problem, CatalogItem? undo, int at})? _said;

  void _say(
    String text, {
    bool problem = false,
    CatalogItem? undo,
    int at = 0,
  }) {
    if (!mounted) return;
    setState(() => _said = (text: text, problem: problem, undo: undo, at: at));
    final view = View.maybeOf(context);
    if (view != null) {
      unawaited(
        SemanticsService.sendAnnouncement(view, text, TextDirection.ltr),
      );
    }
  }

  PersonalCatalog get _catalog => ref.read(personalCatalogProvider.notifier);

  Future<void> _rename(CatalogItem item) async {
    // Il nome si scrive dentro il dialogo: se non va, il perché resta lì
    // col nome scritto, e si corregge senza riaprire niente.
    final name = await showRenameDialog(
      context,
      current: item.name,
      title: renameInCatalogTitle(roomName(item.name), l10n: context.l10n),
      helper: context.l10n.w3CatalogNameHelper,
      check: (name) => _catalog.rename(item.id, name),
    );
    if (name == null || !mounted) return;
    // Il catalogo non ha il Ctrl+Z della stanza: niente frase del Ctrl+Z.
    _say(context.l10n.w3NowCalled(name));
  }

  Future<void> _remove(CatalogItem item) async {
    final at = ref.read(personalCatalogProvider).items.indexOf(item);
    final why = await _catalog.remove(item.id);
    if (why != null) {
      _say(why, problem: true);
    } else {
      _say(_t.w3RemovedFrom(item.name, _t.rgMyCatalog), undo: item, at: at);
    }
  }

  Future<void> _putBack(CatalogItem item, int at) async {
    final why = await _catalog.putBack(item, at);
    if (why != null) {
      _say(why, problem: true);
    } else {
      _say(_t.w3PutBackIn(item.name, _t.rgMyCatalog));
    }
  }

  /// Il menu «…» di una creazione: «Togli» in fondo, rossa, dopo un filo.
  Widget _menu(CatalogItem item) => RoomMenuButton<VoidCallback>(
    key: ValueKey('workspace3d.catalog.mine.menu.${item.id}'),
    tooltip: widget.onExport == null
        ? context.l10n.w3RenameOrRemove(item.name)
        : context.l10n.w3RenameExportOrRemove(item.name),
    onSelected: (act) => act(),
    entries: [
      RoomMenuEntry(
        key: ValueKey('workspace3d.catalog.mine.rename.${item.id}'),
        value: () => unawaited(_rename(item)),
        icon: AppIcons.edit,
        label: context.l10n.w3RenameDots,
      ),
      if (widget.onExport case final export?)
        RoomMenuEntry(
          key: ValueKey('workspace3d.catalog.mine.${item.id}.export'),
          value: () => export(item),
          icon: AppIcons.shareExport,
          label: context.l10n.w3ExportDots,
        ),
      RoomMenuEntry(
        key: ValueKey('workspace3d.catalog.mine.remove.${item.id}'),
        value: () => unawaited(_remove(item)),
        icon: AppIcons.delete,
        label: context.l10n.w3RemoveFrom(context.l10n.rgMyCatalog),
        danger: true,
        dividerBefore: true,
      ),
    ],
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Icon(
        AppIcons.moreHorizontal,
        size: 18,
        color: Colors.white.withValues(alpha: 0.85),
      ),
    ),
  );

  Widget _status(({String text, bool problem, CatalogItem? undo, int at}) s) =>
      Padding(
        key: const ValueKey('workspace3d.catalog.mine.said'),
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
        child: Row(
          children: [
            Icon(
              s.problem ? AppIcons.warning : AppIcons.check,
              size: 16,
              color: s.problem ? HudTheme.amber : HudTheme.ok,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.text,
                style: TextStyle(
                  color: s.problem
                      ? HudTheme.amber
                      : Colors.white.withValues(alpha: 0.85),
                  fontSize: 13,
                ),
              ),
            ),
            if (s.undo case final item?)
              TextButton.icon(
                key: const ValueKey('workspace3d.catalog.mine.undo'),
                onPressed: () => unawaited(_putBack(item, s.at)),
                icon: const Icon(AppIcons.myCatalogPutBack, size: 16),
                label: Text(context.l10n.w3PutBack),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(personalCatalogProvider);
    final said = _said;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!view.loaded)
          roomNote(context.l10n.w3Reading(context.l10n.rgMyCatalog))
        else if (view.readOnly)
          roomNote(context.l10n.w3CatalogReadOnly(context.l10n.rgMyCatalog))
        else if (view.items.isEmpty)
          roomNote(context.l10n.rgMyCatalogEmpty),
        for (final item in view.items)
          if (savedBlocked(
                item.entity,
                widget.library,
                widget.trianglesLeft,
                l10n: context.l10n,
              )
              case final why)
            roomRow(
              key: ValueKey('workspace3d.catalog.mine.${item.id}'),
              icon: AppIcons.myCatalog,
              title: item.name,
              subtitle: why ?? savedSubtitle(item.entity, l10n: context.l10n),
              onTap: why == null ? () => widget.onPick(item) : null,
              trailing: view.readOnly ? null : _menu(item),
            ),
        ?(said == null ? null : _status(said)),
      ],
    );
  }
}

/// Un progetto scelto per «Disponi l'ufficio…».
typedef ProjectPick = ({String name, String path});

/// Dove sta il progetto [path] (di nome [name]), sotto il suo nome: la
/// cartella madre, con [home] accorciata in `~`. Null quando direbbe solo
/// il nome di nuovo (una cartella dentro una cartella con lo stesso nome).
String? projectFolderWords(String path, String name, {String? home}) {
  final parts = path.split('/').where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return null;
  final parent = parts.sublist(0, parts.length - 1);
  if (parent.isNotEmpty && parent.last == name) return null;
  final full = '/${parent.join('/')}';
  final h = home == null || home.isEmpty
      ? null
      : (home.endsWith('/') ? home.substring(0, home.length - 1) : home);
  if (h != null && full == h) return '~';
  if (h != null && full.startsWith('$h/')) {
    return '~${full.substring(h.length)}';
  }
  return full;
}

/// Sceglie il progetto di cui disporre la squadra: la stessa lista dei
/// progetti di «Postazioni». Un progetto che non si legge è spento col
/// perché prima della scelta, non dopo; il focus parte dal primo che si
/// può scegliere.
Future<ProjectPick?> showProjectPicker(BuildContext context) =>
    showRoomDialog<ProjectPick>(
      context,
      builder: (_) => const _ProjectPicker(),
    );

class _ProjectPicker extends ConsumerStatefulWidget {
  const _ProjectPicker();

  @override
  ConsumerState<_ProjectPicker> createState() => _ProjectPickerState();
}

class _ProjectPickerState extends ConsumerState<_ProjectPicker> {
  final _first = FocusNode(debugLabel: 'projectPicker.first');
  final _home = userHomeDir();

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  /// La riga del progetto [p]: spenta col perché se i suoi sottoagenti non
  /// si leggono o la cartella non c'è più. Null il perché mentre si legge:
  /// si può scegliere, la stanza rilegge comunque.
  ({Widget row, bool ready, bool on}) _row(WorkspaceProject p, bool first) {
    final listing = ref.watch(projectAgentsProvider(p.path));
    final key = ValueKey('workspace3d.arrange.project.${p.path}');
    void pick() => Navigator.of(context).pop((name: p.name, path: p.path));
    final folder = projectFolderWords(p.path, p.name, home: _home);
    switch (listing) {
      case AsyncData(:final value) when !value.projectExists:
        return (
          row: roomRow(
            key: key,
            icon: AppIcons.warning,
            title: p.name,
            subtitle: context.l10n.w3ProjectFolderGone,
            onTap: null,
          ),
          ready: true,
          on: false,
        );
      case AsyncError(:final error):
        return (
          row: Semantics(
            hint: error.toString(),
            child: roomRow(
              key: key,
              icon: AppIcons.warning,
              title: p.name,
              subtitle: subagentsUnreadableWords(
                p.name,
                error,
                l10n: context.l10n,
              ),
              onTap: null,
              trailing: IconButton(
                key: ValueKey('workspace3d.arrange.retry.${p.path}'),
                tooltip: context.l10n.w3Retry,
                icon: const Icon(AppIcons.refresh, size: 18),
                color: Colors.white.withValues(alpha: 0.75),
                onPressed: () => ref.invalidate(projectAgentsProvider(p.path)),
              ),
            ),
          ),
          ready: true,
          on: false,
        );
      default:
        return (
          row: roomRow(
            key: key,
            focusNode: first ? _first : null,
            icon: AppIcons.folder,
            title: p.name,
            subtitle: folder,
            onTap: pick,
          ),
          ready: listing.hasValue,
          on: true,
        );
    }
  }

  List<Widget> _projects(List<WorkspaceProject> list) {
    if (list.isEmpty) {
      return [roomNote(context.l10n.w3NoProjectsOffice)];
    }
    final rows = <Widget>[];
    var focusTaken = false;
    for (final p in list) {
      // Il focus va alla prima riga che si può scegliere, appena letta.
      final r = _row(p, !focusTaken);
      if (r.on && !focusTaken) {
        focusTaken = true;
        rows.add(r.ready ? _FocusWhenShown(node: _first, child: r.row) : r.row);
      } else {
        rows.add(r.row);
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(workspaceProjectsProvider);
    return RoomDialog(
      title: context.l10n.w3ArrangeOffice,
      body: [
        roomNote(context.l10n.rgArrangePickNote),
        ...projects.when(
          loading: () => [roomNote(context.l10n.w3LookingProjects)],
          error: (e, _) => [
            roomProblem(projectsUnreadableWords(e, l10n: context.l10n), e),
            roomRetry(
              key: const ValueKey('workspace3d.projects.retry'),
              onTap: () => ref.invalidate(workspaceProjectsProvider),
            ),
          ],
          data: _projects,
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('workspace3d.arrange.pick.cancel'),
        label: context.l10n.rgCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
    );
  }
}

/// Sceglie un agente per una postazione: «Nuova postazione» o «Ricollega
/// la postazione di…». [note] dice cosa si sceglie. «Rileggi i
/// sottoagenti» sta in basso a sinistra, fuori dalle righe.
Future<PickStation?> showStationPicker(
  BuildContext context, {
  required String title,
  String? note,
  required Set<AgentRef> placed,
}) => showRoomDialog<PickStation>(
  context,
  builder: (_) => _StationPicker(title: title, note: note, placed: placed),
);

class _StationPicker extends ConsumerStatefulWidget {
  final String title;
  final String? note;
  final Set<AgentRef> placed;

  const _StationPicker({
    required this.title,
    required this.note,
    required this.placed,
  });

  @override
  ConsumerState<_StationPicker> createState() => _StationPickerState();
}

class _StationPickerState extends ConsumerState<_StationPicker> {
  final _firstFree = FocusNode(debugLabel: 'stationPicker.firstFree');

  @override
  void dispose() {
    _firstFree.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RoomDialog(
    title: widget.title,
    body: [
      if (widget.note case final note?) roomNote(note),
      StationChooser(
        placed: widget.placed,
        onPick: (p) => Navigator.of(context).pop(p),
        reloadRow: false,
        firstFree: _firstFree,
      ),
    ],
    leading: [
      RoomAction(
        key: const ValueKey('workspace3d.stations.reload'),
        label: context.l10n.w3ReloadSubagents,
        icon: AppIcons.refresh,
        onPressed: () => ref.invalidate(projectAgentsProvider),
      ),
    ],
    cancel: RoomAction(
      key: const ValueKey('workspace3d.stations.cancel'),
      label: context.l10n.rgCancel,
      onPressed: () => Navigator.of(context).pop(),
    ),
  );
}

/// Gli oggetti che «Svuota la stanza…» toglie: tutti tranne le postazioni
/// (legano un agente) e ciò che è bloccato (il Core).
List<SceneEntity> clearableIn(Iterable<SceneEntity> entities) => [
  for (final e in entities)
    if (!isLockedId(e.id) && !e.components.containsKey(Workstation.kindName)) e,
];

/// La conferma di «Svuota la stanza…»: vero solo con «Svuota». Chiede
/// ancora (Scelta di Claude su delega, 2026-11-13): il Ctrl+Z la rimette
/// in un colpo, ma toglie fino a 64 oggetti e la storia vale solo finché
/// la stanza resta aperta.
Future<bool> confirmClearRoom(BuildContext context, int count) => roomConfirm(
  context,
  dialogKey: const ValueKey('workspace3d.clear'),
  title: context.l10n.rgClearQuestion,
  body: clearRoomBody(count, l10n: context.l10n),
  keepKey: const ValueKey('workspace3d.clear.cancel'),
  go: RoomAction(
    key: const ValueKey('workspace3d.clear.confirm'),
    label: context.l10n.w3Clear,
    icon: AppIcons.roomClear,
    tone: RoomActionTone.danger,
    onPressed: () {},
  ),
);

/// Che cos'è [e], a parole. Con la precedenza del disegno: postazione,
/// arredo, forma, modello.
String describeEntity(SceneEntity e, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).w3What(switch (e) {
      _ when e.get<Workstation>() != null => 'station',
      _ when e.get<Furniture>() != null => 'furniture',
      _ when e.get<Shape>() != null => e.get<Shape>()!.shape.name,
      _ when e.get<MeshRef>() != null => 'model',
      _ when e.get<WallPanel>() != null => 'panel',
      _ => 'object',
    });

/// La riga dell'Elenco sotto il nome di [e]: cos'è, la sua scritta se ne
/// ha una («cubo · «Libri»») e, se è collegato a un valore vivo ([look]),
/// le sue parole («cubo — CPU 40 %»); un mobile che il collegamento
/// nasconde lo dice («nascosto ora, sotto la soglia»), perché nella stanza
/// non si vede.
String listSubtitle(
  SceneEntity e,
  BindingLook? look, {
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final label = e.get<Label3d>()?.text;
  final what = label == null
      ? describeEntity(e, l10n: t)
      : '${describeEntity(e, l10n: t)} · «$label»';
  if (look == null) return what;
  final hidden = look.target == BindingTarget.visible && look.level == 0;
  return '$what — ${look.words}'
      '${hidden ? ' · ${t.w3HiddenNow}' : ''}';
}

/// Cosa si sceglie da «Valore vivo…».
sealed class BindingChoice {
  const BindingChoice();
}

/// Collegare il mobile a [binding] (al posto di quello che aveva).
class BindTo extends BindingChoice {
  final DataBinding binding;

  const BindTo(this.binding);
}

/// «Scollega»: il mobile torna com'è salvato.
class Unbind extends BindingChoice {
  const Unbind();
}

/// Che cosa misura ogni sorgente, sotto il suo nome.
String _sourceHint(BindingSource s, AppLocalizations t) =>
    t.w3SourceHint(s.name);

/// Che cosa fa ogni effetto, sotto il suo gruppo. «Appare e sparisce»
/// dice la soglia vera: il livello 0, sotto un ventesimo dell'intervallo
/// di [binding] (gli estremi del valore scelto, come la frase in fondo);
/// senza un valore scelto, solo la regola.
String bindingTargetHint(
  BindingTarget target, {
  DataBinding? binding,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  return switch (target) {
    BindingTarget.visible when binding != null => t.w3TargetHintVisibleRange(
      bindingRangeWords(binding.source, binding.min, binding.max),
      bindingThresholdWords(binding),
    ),
    _ => t.w3TargetHint(target.name),
  };
}

/// «Valore vivo…»: a quale lettura dell'app collegare il mobile [name] e
/// cosa gli fa, con due gruppi di scelte chiuse (sette valori, quattro
/// effetti) e gli estremi di partenza di [kBindingDefaults]; se la
/// sorgente resta quella di [current], restano anche i suoi estremi. Con
/// un collegamento c'è «Scollega», a sinistra. Null: non cambia niente.
///
/// *Scelta di Claude su delega (2026-11-13):* un collegamento nuovo parte
/// con «Si illumina» già scelto (l'effetto che sorprende meno): valore →
/// «Collega», due clic. Sotto ogni gruppo la spiegazione della scelta, in
/// fondo la frase intera.
Future<BindingChoice?> showBindingChooser(
  BuildContext context, {
  required String name,
  DataBinding? current,
}) => showRoomDialog<BindingChoice>(
  context,
  builder: (context) => _BindingChooser(name: name, current: current),
);

/// L'effetto di partenza di un collegamento nuovo.
const kNewBindingTarget = BindingTarget.emissive;

/// Perché «Collega» è spento su un mobile già collegato così.
const kSameBindingWhy = 'È già collegato così: cambia il valore o l\'effetto';

class _BindingChooser extends StatefulWidget {
  final String name;
  final DataBinding? current;

  const _BindingChooser({required this.name, this.current});

  @override
  State<_BindingChooser> createState() => _BindingChooserState();
}

class _BindingChooserState extends State<_BindingChooser> {
  late final BindingTarget _startTarget =
      widget.current?.target ?? kNewBindingTarget;
  late BindingSource? _source = widget.current?.source;
  late BindingTarget _target = _startTarget;
  final _dirty = ValueNotifier(false);

  /// Il chip della fonte scelta all'apertura (o della prima): il focus
  /// parte da lì, e il nodo non si sposta con le scelte.
  final _first = FocusNode(debugLabel: 'bind.first');
  late final _focusOn = widget.current?.source ?? BindingSource.values.first;

  @override
  void dispose() {
    _dirty.dispose();
    _first.dispose();
    super.dispose();
  }

  /// Il collegamento scelto, o null finché manca il valore.
  DataBinding? get _binding {
    final source = _source;
    if (source == null) return null;
    final now = widget.current;
    final range = now != null && now.source == source
        ? (min: now.min, max: now.max)
        : kBindingDefaults[source]!;
    return DataBinding(
      source: source,
      target: _target,
      min: range.min,
      max: range.max,
    );
  }

  void _pick({BindingSource? source, BindingTarget? target}) {
    setState(() {
      _source = source ?? _source;
      _target = target ?? _target;
    });
    _dirty.value = _source != widget.current?.source || _target != _startTarget;
    roomSay(
      context,
      chosenWords(
        source != null ? bindingSourceName(source) : bindingTargetName(_target),
        l10n: context.l10n,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final binding = _binding;
    final current = widget.current;
    final source = _source;
    return RoomDialog(
      title: context.l10n.w3LiveValueOf(roomName(widget.name)),
      // Due gruppi di scelte, le loro spiegazioni e la frase: a 700 px di
      // finestra gli effetti stanno sopra la riga delle azioni.
      maxHeight: 640,
      initialFocus: _first,
      dirty: _dirty,
      discardMessage: context.l10n.w3BindingDiscard,
      body: [
        // Una colonna sola: tutte le scelte costruite (e lette da Orca),
        // non solo quelle in vista.
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            roomSection(context.l10n.w3Value),
            roomChips([
              for (final s in BindingSource.values)
                roomChoiceChip(
                  key: ValueKey('workspace3d.bind.source.${s.name}'),
                  focusNode: s == _focusOn ? _first : null,
                  label: bindingSourceName(s),
                  selected: source == s,
                  onSelected: (_) => _pick(source: s),
                ),
            ]),
            roomNote(
              source == null
                  ? context.l10n.w3ValueHelp
                  : _sourceHint(source, context.l10n),
              key: const ValueKey('workspace3d.bind.source.hint'),
            ),
            roomSection(context.l10n.w3Effect),
            roomChips([
              for (final t in BindingTarget.values)
                roomChoiceChip(
                  key: ValueKey('workspace3d.bind.target.${t.name}'),
                  label: bindingTargetName(t),
                  selected: _target == t,
                  onSelected: (_) => _pick(target: t),
                ),
            ]),
            roomNote(
              bindingTargetHint(_target, binding: binding, l10n: context.l10n),
              key: const ValueKey('workspace3d.bind.target.hint'),
            ),
            const SizedBox(height: 6),
            roomNote(
              binding == null
                  ? context.l10n.w3PickValueThenLink
                  : bindingSentence(binding),
              key: const ValueKey('workspace3d.bind.summary'),
              color: Colors.white.withValues(alpha: 0.9),
            ),
          ],
        ),
      ],
      leading: [
        if (current != null)
          RoomAction(
            key: const ValueKey('workspace3d.bind.unlink'),
            label: context.l10n.w3Unlink,
            icon: AppIcons.unlink,
            tone: RoomActionTone.dangerText,
            onPressed: () => Navigator.of(context).pop(const Unbind()),
          ),
      ],
      cancel: RoomAction(
        key: const ValueKey('workspace3d.bind.cancel'),
        label: context.l10n.rgCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('workspace3d.bind.apply'),
        label: context.l10n.w3Link,
        icon: AppIcons.check,
        tone: RoomActionTone.primary,
        // Ricollegare a quello che c'è già non cambierebbe niente: spento,
        // e dice perché (come «Rinomina» a nome invariato).
        why: binding == null
            ? context.l10n.w3PickValueFirst
            : context.l10n.w3SameBinding,
        onPressed: binding == null || binding == current
            ? null
            : () => Navigator.of(context).pop(BindTo(binding)),
      ),
    );
  }
}

/// Il pannello «Avvisi»: una riga per avviso, col segno e il testo intero,
/// che si seleziona; «Copia gli avvisi» li mette tutti negli appunti, uno
/// per riga (da incollare in una segnalazione). All'apertura Orca sente
/// quanti sono e il primo.
Future<void> showRoomNotices(
  BuildContext context, {
  required List<String> notices,
}) => showRoomDialog<void>(context, builder: (_) => _Notices(notices));

class _Notices extends StatefulWidget {
  final List<String> notices;

  const _Notices(this.notices);

  @override
  State<_Notices> createState() => _NoticesState();
}

class _NoticesState extends State<_Notices> {
  final _copy = FocusNode(debugLabel: 'notices.copy');
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        roomSay(context, noticesOpenWords(widget.notices, l10n: context.l10n));
      }
    });
  }

  @override
  void dispose() {
    _copy.dispose();
    super.dispose();
  }

  Future<void> _copyAll() async {
    await Clipboard.setData(ClipboardData(text: widget.notices.join('\n')));
    if (!mounted) return;
    setState(() => _copied = true);
    roomSay(context, context.l10n.rgNoticesCopied);
  }

  @override
  Widget build(BuildContext context) {
    final notices = widget.notices;
    return RoomDialog(
      title: context.l10n.w3Notices,
      announce: false,
      initialFocus: notices.isEmpty ? null : _copy,
      body: [
        if (notices.isEmpty) roomNote(context.l10n.w3NoNotices),
        for (final (i, n) in notices.indexed)
          Padding(
            key: ValueKey('workspace3d.notices.$i'),
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(
                    AppIcons.warning,
                    size: 16,
                    color: HudTheme.amber,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SelectableText(
                    n,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      leading: [
        if (notices.isNotEmpty)
          RoomAction(
            key: const ValueKey('workspace3d.notices.copy'),
            label: _copied ? context.l10n.w3Copied : context.l10n.w3CopyNotices,
            semanticsLabel: _copied
                ? context.l10n.w3NoticesCopied
                : context.l10n.w3CopyNotices,
            icon: _copied ? AppIcons.check : AppIcons.copy,
            focusNode: _copy,
            onPressed: () => unawaited(_copyAll()),
          ),
      ],
    );
  }
}

/// Cosa si fa dalla riga scelta dell'Elenco: scegliere l'oggetto per la
/// barra di modifica, aprire la Scheda del suo agente, (dall'Elenco vuoto)
/// aprire il Catalogo, o «Svuota la stanza…». La scelta di più oggetti non
/// passa di qui: cambia in diretta ([showEntityList], `onPicked`).
enum ListAction { select, card, catalog, clear }

/// Cosa si sceglie dall'Elenco: l'oggetto [id] e cosa farne; `''` per
/// [ListAction.catalog] e [ListAction.clear].
typedef ListPick = ({String id, ListAction action});

/// Oltre quante righe l'Elenco ha il campo «Filtra».
const kListFilterFrom = 8;

/// L'Elenco: prima gli agenti dell'ufficio col loro stato (toccarne uno, o
/// «Scheda», apre la sua Scheda; «Sposta» lo sceglie per spostarlo), poi
/// ogni oggetto della stanza, per nome, coi valori vivi dei mobili
/// collegati ([listSubtitle]). Da tastiera e per Orca è la strada per
/// scegliere un oggetto senza puntarlo col mouse. Vuoto, invita al
/// Catalogo. Con più di [kListFilterFrom] righe, in cima «Filtra» (nei
/// nomi e nelle scritte), col focus.
///
/// In sola lettura ([readOnly], la causa) l'Elenco dice perché con le
/// stesse parole del banner, e non invita al Catalogo (che è spento).
///
/// Ogni oggetto (non le postazioni, che si spostano una per volta) ha una
/// casella: la scelta di più oggetti, che parte da [picked] e cambia **in
/// diretta** ([onPicked] a ogni casella) con l'Elenco aperto (Scelta di
/// Claude su delega, 2026-11-13: la selezione non è un documento, niente
/// guardia delle bozze). «Fatto (N)» chiude. In basso a sinistra «Svuota la
/// stanza…».
Future<ListPick?> showEntityList(
  BuildContext context, {
  required List<SceneEntity> entities,
  ReadOnlyReason? readOnly,
  Set<String> picked = const {},
  required ValueChanged<Set<String>> onPicked,
}) => showRoomDialog<ListPick>(
  context,
  builder: (_) => _EntityList(
    entities: entities,
    readOnly: readOnly,
    picked: picked,
    onPicked: onPicked,
  ),
);

class _EntityList extends ConsumerStatefulWidget {
  final List<SceneEntity> entities;
  final ReadOnlyReason? readOnly;
  final Set<String> picked;
  final ValueChanged<Set<String>> onPicked;

  const _EntityList({
    required this.entities,
    required this.readOnly,
    required this.picked,
    required this.onPicked,
  });

  @override
  ConsumerState<_EntityList> createState() => _EntityListState();
}

class _EntityListState extends ConsumerState<_EntityList> {
  late Set<String> _picked = {...widget.picked};
  final _filter = TextEditingController();
  final _filterNode = FocusNode(debugLabel: 'list.filter');
  String _query = '';

  bool get _filtering => widget.entities.length > kListFilterFrom;

  @override
  void initState() {
    super.initState();
    _filter.addListener(() {
      final q = _filter.text.trim().toLowerCase();
      if (q != _query) setState(() => _query = q);
    });
  }

  @override
  void dispose() {
    _filter.dispose();
    _filterNode.dispose();
    super.dispose();
  }

  void _pop(String id, ListAction action) =>
      Navigator.of(context).pop((id: id, action: action));

  static String _nameOf(SceneEntity e) => e.name.isEmpty ? e.id : e.name;

  /// Vero se [e] passa il filtro: nel nome, nell'id, nella scritta o nel
  /// nome che la stanza gli dà ([shown], il nome dell'agente).
  bool _matches(SceneEntity e, [String? shown]) {
    if (_query.isEmpty) return true;
    return [
      e.name,
      e.id,
      e.get<Label3d>()?.text ?? '',
      shown ?? '',
    ].any((w) => w.toLowerCase().contains(_query));
  }

  void _toggle(SceneEntity e, bool on) {
    final next = {..._picked};
    if (on) {
      next.add(e.id);
    } else {
      next.remove(e.id);
    }
    setState(() => _picked = next);
    widget.onPicked(Set.unmodifiable(next));
    roomSay(
      context,
      listPickWords(
        _nameOf(e),
        added: on,
        count: next.length,
        l10n: context.l10n,
      ),
    );
  }

  Widget _box(SceneEntity e) {
    final name = _nameOf(e);
    return Checkbox(
      key: ValueKey('workspace3d.list.add.${e.id}'),
      value: _picked.contains(e.id),
      semanticLabel: context.l10n.w3PickWithOthers(name),
      activeColor: HudTheme.violet,
      checkColor: Colors.white,
      side: BorderSide(color: Colors.white.withValues(alpha: 0.6), width: 1.5),
      onChanged: (v) => _toggle(e, v ?? false),
    );
  }

  Widget _filterField() => TextField(
    key: const ValueKey('workspace3d.list.filter'),
    controller: _filter,
    focusNode: _filterNode,
    style: const TextStyle(color: Colors.white),
    decoration: InputDecoration(
      isDense: true,
      prefixIcon: Icon(
        AppIcons.search,
        size: 16,
        color: Colors.white.withValues(alpha: 0.7),
      ),
      labelText: context.l10n.w3Filter,
      labelStyle: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
      hintText: context.l10n.w3FilterHint,
      hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
    ),
  );

  Widget _agentsHeader() => Row(
    children: [
      Expanded(child: roomSection(context.l10n.w3Agents)),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: IconButton(
          key: const ValueKey('workspace3d.list.reload'),
          tooltip: context.l10n.w3ReloadSubagents,
          icon: const Icon(AppIcons.refresh, size: 16),
          color: Colors.white.withValues(alpha: 0.75),
          visualDensity: VisualDensity.compact,
          onPressed: () => ref.invalidate(projectAgentsProvider),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final readOnly = widget.readOnly;
    final entities = widget.entities;
    final seats = {
      for (final s in ref.watch(officeRosterProvider)) s.entityId: s,
    };
    final stations = [
      for (final e in entities)
        if (e.get<Workstation>() != null &&
            _matches(e, switch (seats[e.id]) {
              final seat? => seatName(seat),
              null => null,
            }))
          e,
    ];
    final things = [
      for (final e in entities)
        if (e.get<Workstation>() == null && _matches(e)) e,
    ];
    final clearable = clearableIn(entities).length;
    final n = _picked.length;
    return RoomDialog(
      title: context.l10n.w3ListTitle,
      // Col filtro l'altezza non salta mentre si scrive.
      tight: _filtering,
      initialFocus: _filtering ? _filterNode : null,
      top: _filtering ? _filterField() : null,
      body: [
        if (readOnly != null)
          Padding(
            key: const ValueKey('workspace3d.list.readonly'),
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Text(
              context.l10n.w3NothingDeleted(
                readOnlyWords(readOnly, l10n: context.l10n),
              ),
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
            ),
          )
        else if (entities.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.w3ListEmpty,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const ValueKey('workspace3d.list.catalog'),
                  onPressed: () => _pop('', ListAction.catalog),
                  icon: const Icon(AppIcons.roomCatalog, size: 16),
                  label: Text(context.l10n.w3OpenCatalog),
                ),
              ],
            ),
          ),
        if (entities.isNotEmpty && stations.isEmpty && things.isEmpty)
          roomNote(
            context.l10n.w3NoRowsWith(_filter.text.trim()),
            key: const ValueKey('workspace3d.list.none'),
          ),
        if (stations.isNotEmpty) ...[
          _agentsHeader(),
          _AgentRows(stations: stations, seats: seats, onPick: _pop),
        ],
        if (stations.isNotEmpty && things.isNotEmpty)
          roomSection(context.l10n.w3Objects),
        // Le parole vive dal secchio, non dalla misura: la riga cambia solo
        // quando cambia quello che dice.
        for (final e in things)
          Consumer(
            builder: (context, ref, _) => roomRow(
              key: ValueKey('workspace3d.list.${e.id}'),
              icon: AppIcons.workspace3d,
              title: _nameOf(e),
              subtitle: listSubtitle(
                e,
                ref.watch(bindingLooksProvider.select((l) => l.byEntity[e.id])),
                l10n: context.l10n,
              ),
              onTap: () => _pop(e.id, ListAction.select),
              trailing: readOnly != null ? null : _box(e),
            ),
          ),
      ],
      leading: [
        if (readOnly == null && entities.isNotEmpty)
          RoomAction(
            key: const ValueKey('workspace3d.list.clear'),
            label: context.l10n.w3ClearRoom,
            icon: AppIcons.roomClear,
            tone: RoomActionTone.dangerText,
            why: context.l10n.w3NothingToClear,
            onPressed: clearable == 0 ? null : () => _pop('', ListAction.clear),
          ),
      ],
      primary: n == 0
          ? null
          : RoomAction(
              key: const ValueKey('workspace3d.list.done'),
              label: context.l10n.w3DoneN(n),
              icon: AppIcons.check,
              tone: RoomActionTone.primary,
              semanticsLabel: context.l10n.w3DoneChosen(n),
              onPressed: () => Navigator.of(context).pop(),
            ),
    );
  }
}

/// Le postazioni dell'Elenco, ognuna col nome del suo agente e come sta,
/// lette dal roster dal vivo ([seats]): mentre i sottoagenti si leggono le
/// righe si aggiornano. Un agente seduto si tocca (o «Scheda») per la sua
/// Scheda, e «Sposta» in coda lo sceglie per la barra; una postazione
/// orfana o illeggibile si sceglie per la barra, dove c'è «Ricollega a…».
class _AgentRows extends StatelessWidget {
  final List<SceneEntity> stations;
  final Map<String, OfficeSeat> seats;
  final void Function(String id, ListAction action) onPick;

  const _AgentRows({
    required this.stations,
    required this.seats,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final e in stations)
        if (seats[e.id] case final seat?)
          if (seat.state == SeatState.seated)
            roomRow(
              key: ValueKey('workspace3d.list.${e.id}'),
              icon: AppIcons.officeSeated,
              title: seatName(seat),
              subtitle:
                  '${projectLabel(seat.ref.projectPath)} · '
                  '${seatWords(seat)}',
              onTap: () => onPick(e.id, ListAction.card),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    key: ValueKey('workspace3d.list.card.${e.id}'),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white.withValues(alpha: 0.85),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => onPick(e.id, ListAction.card),
                    child: Text(
                      context.l10n.w3Card,
                      semanticsLabel: context.l10n.w3CardOf(seatName(seat)),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('workspace3d.list.move.${e.id}'),
                    tooltip: context.l10n.w3MoveStationOf(seatName(seat)),
                    icon: const Icon(AppIcons.officeMove, size: 18),
                    color: Colors.white70,
                    onPressed: () => onPick(e.id, ListAction.select),
                  ),
                ],
              ),
            )
          else
            roomRow(
              key: ValueKey('workspace3d.list.${e.id}'),
              icon: AppIcons.warning,
              title: seatName(seat),
              subtitle:
                  '${projectLabel(seat.ref.projectPath)} · '
                  '${seatWords(seat)}',
              onTap: () => onPick(e.id, ListAction.select),
            )
        else
          roomRow(
            key: ValueKey('workspace3d.list.${e.id}'),
            icon: AppIcons.officeSeat,
            title: e.name.isEmpty ? e.id : e.name,
            subtitle: describeEntity(e, l10n: context.l10n),
            onTap: () => onPick(e.id, ListAction.select),
          ),
    ],
  );
}

/// Le postazioni che si possono mettere: un gruppo per progetto, chiuso
/// finché non lo si apre (i sottoagenti di un progetto si leggono solo
/// allora; un progetto solo è aperto da sé); dentro, il generalista e i
/// sottoagenti, quelli che non si leggono in grigio col perché, quelli già
/// seduti segnati.
///
/// [reloadRow]: «Rileggi i sottoagenti» come ultima riga (il Catalogo);
/// falso, chi ospita lo mette fra le sue azioni. [firstFree]: il focus va
/// alla prima riga che si può scegliere del progetto aperto da sé, appena
/// letto: «Tutta la squadra» se c'è ([onArrange]), se no il primo agente
/// libero.
class StationChooser extends ConsumerWidget {
  final Set<AgentRef> placed;
  final ValueChanged<PickStation> onPick;
  final bool reloadRow;
  final FocusNode? firstFree;

  /// «Tutta la squadra» di un progetto, come sua prima riga (il Catalogo).
  /// Null: la riga non c'è (i selettori di una postazione sola).
  final ValueChanged<ProjectPick>? onArrange;

  const StationChooser({
    super.key,
    required this.placed,
    required this.onPick,
    this.reloadRow = true,
    this.firstFree,
    this.onArrange,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(workspaceProjectsProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...projects.when(
          loading: () => [roomNote(context.l10n.w3LookingProjects)],
          error: (e, _) => [
            roomProblem(projectsUnreadableWords(e, l10n: context.l10n), e),
            roomRetry(
              key: const ValueKey('workspace3d.stations.projects.retry'),
              onTap: () => ref.invalidate(workspaceProjectsProvider),
            ),
          ],
          data: (list) => [
            if (list.isEmpty) roomNote(context.l10n.w3NoProjectsStations),
            for (final p in list)
              _ProjectStations(
                name: p.name,
                path: p.path,
                placed: placed,
                onPick: onPick,
                open: list.length == 1,
                firstFree: list.length == 1 ? firstFree : null,
                onArrange: onArrange,
              ),
          ],
        ),
        if (reloadRow)
          roomRow(
            key: const ValueKey('workspace3d.stations.reload'),
            icon: AppIcons.refresh,
            title: context.l10n.w3ReloadSubagents,
            onTap: () => ref.invalidate(projectAgentsProvider),
          ),
      ],
    );
  }
}

class _ProjectStations extends StatelessWidget {
  final String name;
  final String path;
  final Set<AgentRef> placed;
  final ValueChanged<PickStation> onPick;
  final bool open;
  final FocusNode? firstFree;
  final ValueChanged<ProjectPick>? onArrange;

  const _ProjectStations({
    required this.name,
    required this.path,
    required this.placed,
    required this.onPick,
    this.open = false,
    this.firstFree,
    this.onArrange,
  });

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      key: ValueKey('workspace3d.stations.project.$path'),
      dense: true,
      initiallyExpanded: open,
      // Lo stesso rientro delle righe del pannello; gli agenti dentro, un
      // passo più in là.
      tilePadding: const EdgeInsets.symmetric(horizontal: 4),
      childrenPadding: const EdgeInsets.only(left: 16),
      leading: const Icon(
        AppIcons.folder,
        size: 18,
        color: HudTheme.violetSoft,
      ),
      title: Text(name, style: const TextStyle(color: Colors.white)),
      iconColor: Colors.white70,
      collapsedIconColor: Colors.white70,
      // Niente fili bianchi sopra e sotto quando è aperto: il pannello ha
      // già i suoi.
      shape: const Border(),
      collapsedShape: const Border(),
      // Chiuso, niente figli: il progetto non si legge.
      children: [
        Consumer(
          builder: (context, ref, _) {
            final listing = ref.watch(projectAgentsProvider(path));
            return listing.when(
              loading: () => roomNote(context.l10n.w3ReadingSubagents),
              error: (e, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  roomProblem(
                    subagentsUnreadableWords(name, e, l10n: context.l10n),
                    e,
                  ),
                  roomRetry(
                    key: ValueKey('workspace3d.stations.retry.$path'),
                    onTap: () => ref.invalidate(projectAgentsProvider(path)),
                  ),
                ],
              ),
              data: (l) {
                if (!l.projectExists) {
                  return roomNote(context.l10n.w3ProjectFolderGone);
                }
                final offers = stationOffers(path, l, placed: placed);
                final first = offers.where((o) => o.canPlace).firstOrNull;
                final free = offers.where((o) => o.canPlace).length;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Tutta la squadra in un colpo, senza un secondo
                    // dialogo (Scelta di Claude su delega, 2026-11-13).
                    if (onArrange case final arrange?)
                      _maybeFocus(
                        free == 0 ? null : firstFree,
                        roomRow(
                          key: ValueKey('workspace3d.catalog.arrange.$path'),
                          focusNode: free == 0 ? null : firstFree,
                          icon: AppIcons.officeArrange,
                          title: context.l10n.w3WholeTeam,
                          subtitle: wholeTeamWords(free, l10n: context.l10n),
                          onTap: free == 0
                              ? null
                              : () => arrange((name: name, path: path)),
                        ),
                      ),
                    for (final o in offers)
                      _maybeFocus(
                        o == first && onArrange == null ? firstFree : null,
                        roomRow(
                          key: ValueKey('workspace3d.station.${o.key}'),
                          focusNode: o == first && onArrange == null
                              ? firstFree
                              : null,
                          icon: switch (o.state) {
                            OfferState.free => AppIcons.officeSeat,
                            OfferState.placed => AppIcons.officeSeated,
                            OfferState.unreadable => AppIcons.warning,
                          },
                          title: o.title,
                          subtitle: o.subtitle,
                          onTap: o.canPlace
                              ? () => onPick(
                                  PickStation(
                                    o.ref!,
                                    o.ref!.kind == AgentRefKind.generalist
                                        ? 'Generalista di $name'
                                        : o.title,
                                  ),
                                )
                              : null,
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }
}

/// [child] che prende il focus su [node] quando compare; [child] e basta
/// senza un nodo.
Widget _maybeFocus(FocusNode? node, Widget child) =>
    node == null ? child : _FocusWhenShown(node: node, child: child);

/// «Rinomina…» di [current]: un campo col nome di adesso, pulito da
/// [cleanName] (niente controlli, al massimo 80 caratteri). Vuoto non si
/// conferma, e nemmeno il nome di adesso ([allowSame] falso): il pulsante
/// spento dice perché. Invio conferma. Null: non cambia niente.
///
/// Lo stesso campo chiede il nome di una creazione per «Il mio catalogo»:
/// [title], [helper] e [action] dicono a cosa serve il nome. [check], se
/// c'è, prova il nome prima di chiudere: il perché di un no (catalogo
/// pieno, in sola lettura, non si salva) resta nel dialogo, sotto il campo,
/// col testo scritto.
Future<String?> showRenameDialog(
  BuildContext context, {
  required String current,
  String? title,
  String? helper,
  String? action,
  IconData actionIcon = AppIcons.edit,
  String? emptyTip,
  bool allowSame = false,
  Future<String?> Function(String name)? check,
}) => showRoomDialog<String>(
  context,
  builder: (_) => _RenameDialog(
    current: current,
    title:
        title ??
        (current.trim().isEmpty
            ? context.l10n.w3Rename
            : context.l10n.w3RenameNamed(roomName(current))),
    helper: helper ?? context.l10n.rgRenameHelper,
    action: action ?? context.l10n.w3Rename,
    actionIcon: actionIcon,
    emptyTip: emptyTip ?? context.l10n.w3RenameEmpty,
    allowSame: allowSame,
    check: check,
  ),
);

/// Oltre questi caratteri il campo di un nome mostra il contatore.
const _counterFrom = 60;

/// Il contatore di un campo di nome: solo quando ci si avvicina al tetto.
Widget? _nameCounter(
  BuildContext context, {
  required int currentLength,
  required bool isFocused,
  required int? maxLength,
}) => currentLength <= _counterFrom
    ? null
    : Text(
        '$currentLength/$maxLength',
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.6),
          fontSize: 12,
        ),
      );

/// Le decorazioni di un campo di nome: etichetta, aiuto, ed errore con
/// segno e parole in ambra (mai solo il colore della riga).
InputDecoration _nameDecoration({
  required String label,
  String? hint,
  required String helper,
  String? error,
}) => InputDecoration(
  labelText: label,
  labelStyle: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
  hintText: hint,
  hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
  helperText: helper,
  helperMaxLines: 2,
  helperStyle: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
  error: error == null
      ? null
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(AppIcons.warning, size: 14, color: HudTheme.amber),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                error,
                style: const TextStyle(color: HudTheme.amber, fontSize: 12),
              ),
            ),
          ],
        ),
  errorBorder: const UnderlineInputBorder(
    borderSide: BorderSide(color: HudTheme.amber),
  ),
  focusedErrorBorder: const UnderlineInputBorder(
    borderSide: BorderSide(color: HudTheme.amber, width: 2),
  ),
);

class _RenameDialog extends StatefulWidget {
  final String current;
  final String title;
  final String helper;
  final String action;
  final IconData actionIcon;
  final String emptyTip;
  final bool allowSame;
  final Future<String?> Function(String name)? check;

  const _RenameDialog({
    required this.current,
    required this.title,
    required this.helper,
    required this.action,
    required this.actionIcon,
    required this.emptyTip,
    required this.allowSame,
    required this.check,
  });

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _text = TextEditingController(text: widget.current)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.current.length,
    );
  final _dirty = ValueNotifier(false);

  /// Il no di [_RenameDialog.check] all'ultimo tentativo.
  String? _error;

  /// Vero mentre [_RenameDialog.check] prova il nome.
  bool _busy = false;

  String? get _name => cleanName(_text.text);

  bool get _same => !widget.allowSame && _name == widget.current;

  Future<void> _apply() async {
    final name = _name;
    if (name == null || _same || _busy) return;
    if (widget.check case final check?) {
      setState(() => _busy = true);
      String? why;
      try {
        why = await check(name);
      } catch (_) {
        // Il dialogo non resta bloccato: il perché sotto il campo.
        why = mounted
            ? context.l10n.w3RenameFailed
            : italianL10n.w3RenameFailed;
      }
      if (!mounted) return;
      if (why != null) {
        setState(() {
          _busy = false;
          _error = why;
        });
        roomSay(context, why);
        return;
      }
    }
    // Il suo dialogo, non quello in cima: il nome è già salvato.
    roomClose(context, name);
  }

  @override
  void dispose() {
    _text.dispose();
    _dirty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final why = _name == null
        ? widget.emptyTip
        : _same
        ? context.l10n.rgSameName
        : null;
    return RoomDialog(
      title: widget.title,
      dirty: _dirty,
      // Mentre il nome si prova (e si salva) il dialogo resta: chiuso a
      // metà, il salvataggio finirebbe senza nessuno a dirlo.
      locked: _busy,
      discardMessage: context.l10n.w3NameDiscard,
      body: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: TextField(
            key: const ValueKey('workspace3d.rename.field'),
            controller: _text,
            autofocus: true,
            maxLength: kNameMax,
            buildCounter: _nameCounter,
            textInputAction: TextInputAction.done,
            style: const TextStyle(color: Colors.white),
            decoration: _nameDecoration(
              label: context.l10n.w3Name,
              helper: widget.helper,
              error: _error,
            ),
            onChanged: (_) {
              _dirty.value = _text.text != widget.current;
              setState(() => _error = null);
            },
            // Invio a nome invariato non fa niente, e il campo tiene il
            // focus.
            onEditingComplete: () {},
            onSubmitted: (_) => unawaited(_apply()),
          ),
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('workspace3d.rename.cancel'),
        label: context.l10n.rgCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('workspace3d.rename.apply'),
        label: widget.action,
        icon: widget.actionIcon,
        tone: RoomActionTone.primary,
        why: why,
        onPressed: why != null || _busy ? null : () => unawaited(_apply()),
      ),
    );
  }
}

// --- Aspetto: colore con luce propria, scritte sugli oggetti.

/// I colori «naturali» di un oggetto, quelli che non dicono niente: i
/// colori dei corpi e «notte». Vengono primi in «Colore…», e sono il giro
/// del tasto C.
const kNaturalFinishes = [...BodySpec.naturalTokens, HudToken.panel];

/// I colori che nella stanza dicono anche uno stato dell'ufficio (serve
/// te, finito, fermo): si possono scegliere, ma dopo e detti.
const kStateFinishes = [HudToken.amber, HudToken.ok, HudToken.danger];

/// Quanto un oggetto brilla di luce propria: le quattro scelte di
/// «Colore…» (il validatore accetta tutto fra 0 e 1).
const kGlowLevels = [0.0, 0.25, 0.5, 1.0];

/// Il colore dopo [t] nel giro veloce del tasto C: solo i naturali. Da un
/// colore di stato si torna al primo naturale.
HudToken nextNaturalToken(HudToken t) =>
    kNaturalFinishes[(kNaturalFinishes.indexOf(t) + 1) %
        kNaturalFinishes.length];

/// La luce propria a parole: «spenta», «25 %»…
String glowWords(double emissive, {AppLocalizations? l10n}) => emissive <= 0
    ? (l10n ?? italianL10n).w3GlowOff
    : '${(emissive * 100).round()} %';

/// Il colore di un oggetto a parole: «viola», «viola, luce propria 50 %».
String finishWords(Finish f, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  final color = hudTokenName(f.token, l10n: t);
  return f.emissive <= 0
      ? color
      : t.w3FinishGlow(color, glowWords(f.emissive, l10n: t));
}

/// «Colore…» di [name]: prima i colori naturali, poi quelli che dicono
/// anche uno stato dell'ufficio, e la luce propria. Ogni scelta si dice a
/// Orca; niente cambia finché non si applica (Ctrl+Invio applica da
/// qualunque chip). Null: non cambia niente.
///
/// *Scelta di Claude su delega (2026-11-13):* resta un dialogo (l'anteprima
/// dal vivo sull'oggetto chiede un colore di passaggio nel disegno, fuori
/// da questo giro); il riassunto a parole non è più una riga in più, sta
/// nella `Semantics` del campione in cima: i chip scelti lo dicono già.
Future<Finish?> showColorChooser(
  BuildContext context, {
  required String name,
  required Finish current,
}) => showRoomDialog<Finish>(
  context,
  builder: (context) => _ColorChooser(name: name, current: current),
);

class _ColorChooser extends StatefulWidget {
  final String name;
  final Finish current;

  const _ColorChooser({required this.name, required this.current});

  @override
  State<_ColorChooser> createState() => _ColorChooserState();
}

class _ColorChooserState extends State<_ColorChooser> {
  late HudToken _token = widget.current.token;
  late double _glow = widget.current.emissive;
  final _dirty = ValueNotifier(false);

  /// Il chip del colore di oggi: il focus parte da lì.
  final _today = FocusNode(debugLabel: 'color.today');

  Finish get _finish => Finish(token: _token, emissive: _glow);

  @override
  void dispose() {
    _dirty.dispose();
    _today.dispose();
    super.dispose();
  }

  void _pick({HudToken? token, double? glow, required String said}) {
    setState(() {
      _token = token ?? _token;
      _glow = glow ?? _glow;
    });
    _dirty.value = _finish != widget.current;
    roomSay(context, chosenWords(said, l10n: context.l10n));
  }

  Widget _colorChip(HudToken t) => roomChoiceChip(
    key: ValueKey('workspace3d.color.${t.name}'),
    focusNode: t == widget.current.token ? _today : null,
    avatar: roomColorDot(hudTokenColor(t), size: 12),
    label: hudTokenName(t, l10n: context.l10n),
    selected: _token == t,
    onSelected: (_) => _pick(
      token: t,
      said: hudTokenName(t, l10n: context.l10n),
    ),
  );

  Widget _glowChip(double level) => roomChoiceChip(
    key: ValueKey('workspace3d.color.glow.${(level * 100).round()}'),
    avatar: Icon(
      level <= 0 ? AppIcons.roomGlowOff : AppIcons.roomGlow,
      size: 14,
      color: Colors.white.withValues(alpha: 0.85),
    ),
    label: glowWords(level, l10n: context.l10n),
    selected: _glow == level,
    onSelected: (_) => _pick(
      glow: level,
      said: context.l10n.w3OwnLight(glowWords(level, l10n: context.l10n)),
    ),
  );

  /// Il campione: il colore scelto e quanto brilla. Si vede col segno, si
  /// legge (Orca) con le parole.
  Widget _swatch(String words) => Semantics(
    key: const ValueKey('workspace3d.color.swatch'),
    container: true,
    image: true,
    label: context.l10n.w3Preview(words),
    child: ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: hudTokenColor(_token),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                boxShadow: [
                  if (_glow > 0)
                    BoxShadow(
                      color: hudTokenColor(
                        _token,
                      ).withValues(alpha: 0.4 + 0.5 * _glow),
                      blurRadius: 4 + 14 * _glow,
                      spreadRadius: 1 + 3 * _glow,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              context.l10n.w3PreviewTitle,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.72),
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final finish = _finish;
    return RoomDialog(
      title: context.l10n.w3ColorOf(roomName(widget.name)),
      top: _swatch(finishWords(finish, l10n: context.l10n)),
      initialFocus: _today,
      dirty: _dirty,
      discardMessage: context.l10n.w3ColorDiscard,
      body: [
        // Una colonna sola: tutte le scelte costruite (e lette da Orca),
        // non solo quelle in vista.
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            roomSection(context.l10n.w3Colors),
            roomChips([for (final t in kNaturalFinishes) _colorChip(t)]),
            roomSection(context.l10n.w3StateColors),
            roomNote(context.l10n.w3StateColorsHelp),
            roomChips([for (final t in kStateFinishes) _colorChip(t)]),
            roomSection(context.l10n.w3OwnLightTitle),
            roomNote(context.l10n.w3OwnLightHelp),
            roomChips([for (final l in kGlowLevels) _glowChip(l)]),
          ],
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('workspace3d.color.cancel'),
        label: context.l10n.rgCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('workspace3d.color.apply'),
        label: context.l10n.w3Apply,
        icon: AppIcons.check,
        tone: RoomActionTone.primary,
        onPressed: () => Navigator.of(context).pop(finish),
      ),
    );
  }
}

/// Cosa si sceglie da «Scritta…».
sealed class LabelChoice {
  const LabelChoice();
}

/// Mettere (o cambiare) la scritta: [text] già pulito da [cleanName].
class WriteLabel extends LabelChoice {
  final String text;

  const WriteLabel(this.text);
}

/// «Togli la scritta».
class EraseLabel extends LabelChoice {
  const EraseLabel();
}

/// «Scritta…» di [name]: un campo di una riga ([current] se c'è già),
/// pulito come un nome ([cleanName]: niente a capo né controlli, al
/// massimo 80 caratteri). Vuota, o uguale a quella di oggi, non si
/// conferma; con una scritta c'è «Togli la scritta», a sinistra. Invio
/// conferma. Null: non cambia niente.
Future<LabelChoice?> showLabelEditor(
  BuildContext context, {
  required String name,
  String? current,
}) => showRoomDialog<LabelChoice>(
  context,
  builder: (_) => _LabelEditor(name: name, current: current),
);

class _LabelEditor extends StatefulWidget {
  final String name;
  final String? current;

  const _LabelEditor({required this.name, this.current});

  @override
  State<_LabelEditor> createState() => _LabelEditorState();
}

class _LabelEditorState extends State<_LabelEditor> {
  late final _text = TextEditingController(text: widget.current ?? '')
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: (widget.current ?? '').length,
    );
  final _dirty = ValueNotifier(false);

  String? get _label => cleanName(_text.text);

  bool get _same => _label != null && _label == widget.current;

  void _apply() {
    final label = _label;
    if (label != null && !_same) Navigator.of(context).pop(WriteLabel(label));
  }

  @override
  void dispose() {
    _text.dispose();
    _dirty.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final why = _label == null
        ? context.l10n.w3LabelEmpty
        : _same
        ? context.l10n.rgSameLabel
        : null;
    return RoomDialog(
      title: context.l10n.w3LabelOf(roomName(widget.name)),
      dirty: _dirty,
      discardMessage: context.l10n.w3LabelDiscard,
      body: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
          child: TextField(
            key: const ValueKey('workspace3d.labeleditor.field'),
            controller: _text,
            autofocus: true,
            maxLength: kNameMax,
            buildCounter: _nameCounter,
            maxLines: 1,
            textInputAction: TextInputAction.done,
            style: const TextStyle(color: Colors.white),
            decoration: _nameDecoration(
              label: context.l10n.w3Label,
              hint: context.l10n.w3LabelHint,
              helper: context.l10n.w3LabelHelp,
            ),
            onChanged: (_) {
              _dirty.value = _text.text != (widget.current ?? '');
              setState(() {});
            },
            onEditingComplete: () {},
            onSubmitted: (_) => _apply(),
          ),
        ),
      ],
      leading: [
        if (widget.current != null)
          RoomAction(
            key: const ValueKey('workspace3d.labeleditor.remove'),
            label: context.l10n.w3RemoveLabel,
            icon: AppIcons.roomLabelRemove,
            tone: RoomActionTone.dangerText,
            onPressed: () => Navigator.of(context).pop(const EraseLabel()),
          ),
      ],
      cancel: RoomAction(
        key: const ValueKey('workspace3d.labeleditor.cancel'),
        label: context.l10n.rgCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('workspace3d.labeleditor.apply'),
        label: context.l10n.w3Write,
        icon: AppIcons.roomLabel,
        tone: RoomActionTone.primary,
        why: why,
        onPressed: why == null ? _apply : null,
      ),
    );
  }
}

/// La barra dell'anteprima di «Importa una creazione…»: gli oggetti in
/// fantasma nella stanza, e qui la domanda. Niente si scrive, nemmeno nella
/// libreria, senza «Metti nella stanza»; quello che è rimasto fuori dal
/// file ([dropped]) è elencato a parole, una riga per cosa, sempre
/// leggibile da Orca.
class ShareBar extends StatelessWidget {
  /// «Mettere «Scaffale» nella stanza? (3 oggetti)»
  final String question;

  /// Cosa resta fuori e perché, una riga per cosa; vuoto se niente.
  final List<String> dropped;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  const ShareBar({
    super.key,
    required this.question,
    this.dropped = const [],
    required this.onConfirm,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) => RoomDecisionBar(
    key: const ValueKey('workspace3d.share'),
    icon: AppIcons.sharePreview,
    question: question,
    // Al più 16 oggetti e 16 modelli: le righe scorrono, e Orca le legge
    // tutte.
    notes: dropped,
    notesKey: const ValueKey('workspace3d.share.dropped'),
    cancel: RoomAction(
      key: const ValueKey('workspace3d.share.cancel'),
      label: context.l10n.rgCancel,
      onPressed: onCancel,
    ),
    primary: RoomAction(
      key: const ValueKey('workspace3d.share.confirm'),
      label: context.l10n.w3PlaceInRoom,
      icon: AppIcons.check,
      tone: RoomActionTone.primary,
      onPressed: onConfirm,
    ),
  );
}
