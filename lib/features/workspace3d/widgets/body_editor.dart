import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../guide/room_guide.dart' show chosenWords;
import '../office/body_spec.dart';
import '../office/body_words.dart';
import '../render/room_camera.dart';
import '../render/room_quality.dart' show RoomTier;
import '../render/scene_painter.dart';
import '../scene/components.dart';
import '../scene/entity.dart';
import 'room_dialog.dart';
import 'room_panels.dart' show roomSection;

/// L'editor «Corpo…» di una postazione: solo scelte chiuse (figura, testa,
/// tre colori del tema, fino a due accessori, statura, scrivania),
/// un'anteprima disegnata come nella stanza, «Casuale» e, dopo un
/// «Casuale», «Com'era». Restituisce la postazione nuova (stesso agente) o
/// null se la persona annulla: la modifica la fa poi lo schermo, come op
/// della persona.
///
/// *Scelte di Claude su delega (2026-11-13):* «Forma» si chiama «Figura»
/// (nel Catalogo «Forme» sono cubo e sfera); «Casuale» cambia il corpo e
/// non tocca la scrivania; «Com'era» riporta il corpo di quando il dialogo
/// si è aperto. L'anteprima sta a sinistra e resta in vista mentre le
/// scelte scorrono (sopra di loro quando la finestra è stretta).
Future<Workstation?> showBodyEditor(
  BuildContext context, {
  required String name,
  required Workstation station,
  required math.Random random,
}) => showRoomDialog<Workstation>(
  context,
  builder: (context) =>
      _BodyEditor(name: name, station: station, random: random),
);

class _BodyEditor extends StatefulWidget {
  final String name;
  final Workstation station;
  final math.Random random;

  const _BodyEditor({
    required this.name,
    required this.station,
    required this.random,
  });

  @override
  State<_BodyEditor> createState() => _BodyEditorState();
}

/// Dove sta la postazione nell'anteprima del Corpo.
const kBodyPreviewPos = Vec3(0, 0.9, 0);

/// Guarda la postazione dal davanti, di tre quarti e dall'alto, sopra lo
/// schermo (dal basso lo schermo copriva la figura) e con l'obiettivo
/// stretto: la figura riempie l'anteprima verticale (200 × 260), e la
/// scrivania si legge nel bordo in basso.
const kBodyPreviewCamera = OrbitCamera.preset(
  yaw: 0.5,
  pitch: 0.58,
  distance: 2.9,
  target: Vec3(0, 0.95, -0.2),
  fovY: 0.42,
);

/// Un colore del corpo col suo gruppo, per Orca: «Accento: lavanda».
String bodyColorWords(String group, HudToken t, {AppLocalizations? l10n}) =>
    '$group: ${hudTokenName(t, l10n: l10n)}';

class _BodyEditorState extends State<_BodyEditor> {
  late BodySpec _body = widget.station.body;
  late DeskStyle _desk = widget.station.desk;

  /// Vero dopo un «Casuale»: allora c'è «Com'era».
  bool _shuffled = false;
  final _dirty = ValueNotifier(false);

  /// Il chip della figura di oggi: il focus parte da lì.
  final _figure = FocusNode(debugLabel: 'body.figure');

  /// «Casuale»: dopo «Com'era» (che sparisce) il focus torna qui.
  final _random = FocusNode(debugLabel: 'body.random');

  static const _camera = kBodyPreviewCamera;

  /// Il fotogramma dell'anteprima.
  final _frames = RoomFrameCache(tokenArgb: kHudTokenArgb);

  @override
  void dispose() {
    _dirty.dispose();
    _figure.dispose();
    _random.dispose();
    super.dispose();
  }

  void _changed() => _dirty.value =
      _body != widget.station.body || _desk != widget.station.desk;

  void _set(BodySpec Function(BodySpec b) change, String said) {
    setState(() => _body = change(_body));
    _changed();
    roomSay(context, said);
  }

  BodySpec _with({
    BodyArchetype? archetype,
    BodyHead? head,
    HudToken? primary,
    HudToken? secondary,
    HudToken? accent,
    Set<BodyAccessory>? accessories,
    double? stature,
  }) => BodySpec(
    archetype: archetype ?? _body.archetype,
    head: head ?? _body.head,
    primary: primary ?? _body.primary,
    secondary: secondary ?? _body.secondary,
    accent: accent ?? _body.accent,
    accessories: accessories ?? _body.accessories,
    stature: stature ?? _body.stature,
  );

  /// Un corpo a caso dal seme; la scrivania resta quella scelta.
  void _randomize() {
    setState(() {
      _body = BodySpec.fromSeed(widget.random.nextInt(1 << 32));
      _shuffled = true;
    });
    _changed();
    roomSay(
      context,
      context.l10n.w3RandomBody(bodyWords(_body, _desk, l10n: context.l10n)),
    );
  }

  /// Il corpo di quando il dialogo si è aperto.
  void _restore() {
    setState(() => _body = widget.station.body);
    _changed();
    _random.requestFocus();
    roomSay(
      context,
      context.l10n.w3AsItWas(bodyWords(_body, _desk, l10n: context.l10n)),
    );
  }

  Workstation get _result =>
      Workstation(agent: widget.station.agent, body: _body, desk: _desk);

  Widget _preview(String words) {
    final preview = SceneEntity(
      id: 'anteprima',
      components: [
        const Placement(pos: kBodyPreviewPos),
        _result,
      ],
    );
    return Semantics(
      key: const ValueKey('workspace3d.body.preview'),
      container: true,
      image: true,
      label: context.l10n.w3Preview(words),
      child: ExcludeSemantics(
        child: Container(
          height: 260,
          decoration: BoxDecoration(
            color: HudTheme.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
            painter: ScenePainter(
              frames: _frames,
              input: () => (
                camera: _camera,
                width: 0,
                height: 0,
                // Il Core all'occhio (profondità 0): tutto sta dal lato
                // lontano.
                core: _camera.eye,
                entities: [preview],
                models: const {},
                tints: const {},
                looks: const {},
                tier: RoomTier.full,
                lightNav: false,
                ghosts: const {},
              ),
              side: CoreSide.far,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = bodyWords(_body, _desk, l10n: context.l10n);
    final full = _body.accessories.length >= BodySpec.maxAccessories;
    final start = widget.station.body;
    return RoomDialog(
      title: context.l10n.w3BodyOf(roomName(widget.name)),
      size: RoomDialogSize.wide,
      maxHeight: 720,
      aside: _preview(words),
      initialFocus: _figure,
      dirty: _dirty,
      discardMessage: context.l10n.w3BodyNotApplied,
      body: [
        // Una colonna sola: tutte le scelte costruite (e lette da Orca),
        // non solo quelle in vista.
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            roomSection(context.l10n.w3Figure),
            roomChips([
              for (final a in BodyArchetype.values)
                _choice(
                  'archetype.${a.name}',
                  archetypeName(a, l10n: context.l10n),
                  _body.archetype == a,
                  () => _with(archetype: a),
                  focusNode: a == start.archetype ? _figure : null,
                ),
            ]),
            roomSection(context.l10n.w3Head),
            roomChips([
              for (final h in BodyHead.values)
                _choice(
                  'head.${h.name}',
                  headName(h, l10n: context.l10n),
                  _body.head == h,
                  () => _with(head: h),
                ),
            ]),
            ..._colors(
              context.l10n.w3MainColor,
              'primary',
              _body.primary,
              (t) => _with(primary: t),
            ),
            ..._colors(
              context.l10n.w3SecondColor,
              'secondary',
              _body.secondary,
              (t) => _with(secondary: t),
            ),
            ..._colors(
              context.l10n.idAccent,
              'accent',
              _body.accent,
              (t) => _with(accent: t),
            ),
            roomSection(context.l10n.w3Accessories),
            roomChips([
              for (final a in BodyAccessory.values)
                _accessory(a, blocked: !_body.accessories.contains(a) && full),
            ]),
            roomSection(context.l10n.w3Height),
            roomChips([
              for (final s in BodySpec.statures)
                _choice(
                  'stature.$s',
                  statureName(s),
                  _body.stature == s,
                  () => _with(stature: s),
                ),
            ]),
            roomSection(context.l10n.w3Desk),
            roomChips([
              for (final d in DeskStyle.values)
                roomChoiceChip(
                  key: ValueKey('workspace3d.body.desk.${d.name}'),
                  label: deskName(d, l10n: context.l10n),
                  selected: _desk == d,
                  onSelected: (_) {
                    setState(() => _desk = d);
                    _changed();
                    roomSay(
                      context,
                      chosenWords(
                        deskName(d, l10n: context.l10n),
                        l10n: context.l10n,
                      ),
                    );
                  },
                ),
            ]),
          ],
        ),
      ],
      leading: [
        RoomAction(
          key: const ValueKey('workspace3d.body.random'),
          label: context.l10n.w3Random,
          icon: AppIcons.shuffle,
          focusNode: _random,
          onPressed: _randomize,
        ),
        if (_shuffled && _body != start)
          RoomAction(
            key: const ValueKey('workspace3d.body.undo'),
            label: context.l10n.w3AsItWasShort,
            icon: AppIcons.undo,
            semanticsLabel: context.l10n.w3AsItWasTip,
            onPressed: _restore,
          ),
      ],
      cancel: RoomAction(
        key: const ValueKey('workspace3d.body.cancel'),
        label: context.l10n.rgCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
      primary: RoomAction(
        key: const ValueKey('workspace3d.body.apply'),
        label: context.l10n.w3Apply,
        icon: AppIcons.check,
        tone: RoomActionTone.primary,
        onPressed: () => Navigator.of(context).pop(_result),
      ),
    );
  }

  Widget _choice(
    String key,
    String label,
    bool on,
    BodySpec Function() pick, {
    FocusNode? focusNode,
  }) => roomChoiceChip(
    key: ValueKey('workspace3d.body.$key'),
    focusNode: focusNode,
    label: label,
    selected: on,
    onSelected: (_) =>
        _set((_) => pick(), chosenWords(label, l10n: context.l10n)),
  );

  /// Un accessorio: si mette e si toglie; con due già messi gli altri sono
  /// spenti e dicono perché.
  Widget _accessory(BodyAccessory a, {required bool blocked}) {
    final on = _body.accessories.contains(a);
    final name = accessoryName(a, l10n: context.l10n);
    return roomChoiceChip(
      key: ValueKey('workspace3d.body.accessory.${a.name}'),
      label: name,
      selected: on,
      why: context.l10n.w3MaxTwo,
      onSelected: blocked
          ? null
          : (_) => _set(
              (b) => _with(
                accessories: on
                    ? ({...b.accessories}..remove(a))
                    : {...b.accessories, a},
              ),
              on
                  ? context.l10n.w3Removed(name)
                  : chosenWords(name, l10n: context.l10n),
            ),
    );
  }

  /// I colori del tema, ognuno col suo nome: il colore non è mai da solo.
  /// Niente verde, rosso o ambra, che nella stanza dicono uno stato
  /// (finito, fermo, serve te); uno già scelto altrove resta visibile.
  /// I tre gruppi hanno gli stessi nomi: per Orca ogni chip e ogni scelta
  /// dicono anche il gruppo («Accento: lavanda»), che la testata non può
  /// dire (non prende il focus).
  List<Widget> _colors(
    String title,
    String key,
    HudToken current,
    BodySpec Function(HudToken t) change,
  ) => [
    roomSection(title),
    roomChips([
      for (final t in HudToken.values)
        if (BodySpec.naturalTokens.contains(t) ||
            t == HudToken.panel ||
            t == current)
          roomChoiceChip(
            key: ValueKey('workspace3d.body.$key.${t.name}'),
            avatar: roomColorDot(hudTokenColor(t), size: 12),
            label: hudTokenName(t, l10n: context.l10n),
            semanticsLabel: bodyColorWords(title, t, l10n: context.l10n),
            selected: current == t,
            onSelected: (_) => _set(
              (_) => change(t),
              chosenWords(
                bodyColorWords(title, t, l10n: context.l10n),
                l10n: context.l10n,
              ),
            ),
          ),
    ]),
  ];
}
