import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/project_kind.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/contrast.dart';
import '../../../core/widgets/project_logo.dart';
import '../../ai_assistant/services/project_identity_service.dart';
import '../providers/project_title_provider.dart';
import '../providers/brand_apply_provider.dart' show brandApplyBusyProvider;
import '../providers/project_kit_provider.dart';
import 'hud/hud_panel.dart';
import 'hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The panel ids the card's section chips open, in the order they are
/// shown. The screen's `_float(id)` knows them all. Each chip says the state
/// of its section too («Descrizione ✓»): one chip per section, where there
/// used to be a row of actions and a row of states naming the same three.
/// The project's settings open from the run line, which is what they hold.
const List<(String id, String label)> kitPanels = [
  ('identity', 'Brand'),
  ('description', 'Descrizione'),
  ('rules', 'Regole'),
  ('plan', 'Piano'),
];

/// The chips' labels, in [kitPanels]' order: «Brand», then the section with
/// its state when the status is read («Descrizione ✓», «Regole –»,
/// «Piano 3/8»), its name alone when it is not.
List<String> kitChipLabels(KitStatus? status, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  if (status == null) return [for (final (id, _) in kitPanels) t.kitPanel(id)];
  return [t.kitPanel('identity'), ...kitPillLabels(status, l10n: t)];
}

/// How much room the Kit card asks of the rail, and when it gives way.
///
/// The card has two layouts: the full one (about 200 px: identity, the stale
/// row, the actions, the palette, the state chips, the run line) and a
/// compact one (about 110 px: one line of identity and state, the actions in
/// a row that scrolls sideways). The rail decides — the map and git below it
/// keep [panelFloor] px each, so the full card only fits when the rail is
/// tall enough for it and for them.
class KitCardLayout {
  KitCardLayout._();

  /// A rail shorter than this has no room for a full card at all.
  static const double minRailForFull = 380;

  /// A rail shorter than this cannot give even the compact card (≈110 px)
  /// and leave the map and git anything near their floor — a 760 px window
  /// with the console open: the card is its title row alone there.
  static const double minRailForCompact = 330;

  /// The least height each panel under the card keeps (the source map, git).
  static const double panelFloor = 120;

  /// The gap between the card and the panels.
  static const double gap = 8;

  /// Whether a [rail] this tall leaves the card its title row alone (the
  /// stale dot and the pop-out): only with the map and git below it.
  static bool collapses(double rail, {required bool panelsBelow}) =>
      panelsBelow && rail < minRailForCompact;

  /// What a [rail] tall can give the full card: what is left once the two
  /// panels below keep [panelFloor] each, or all of it when nothing is below.
  /// Zero under [minRailForFull]: the card is compact there.
  static double fullRoom(double rail, {required bool panelsBelow}) {
    if (!panelsBelow) return rail;
    if (rail < minRailForFull) return 0;
    return rail - 2 * panelFloor - gap;
  }

  /// The most height the full card takes in a card [cardWidth] wide showing
  /// [status] with text scaled by [textScaler] — counted, not measured: the
  /// rail has to decide before anything is laid out. Text is counted at one
  /// em per character, the widest any font gets (the test font, Ahem, is
  /// exactly that), and its lines grow with the scale, so the answer is an
  /// upper bound for every font: with real fonts the card comes out a
  /// fraction shorter, never taller. A null [status] is a card that could
  /// not read it.
  static double fullHeight({
    required double cardWidth,
    required KitStatus? status,
    TextScaler textScaler = TextScaler.noScaling,
    AppLocalizations? l10n,
  }) {
    final l = l10n ?? italianL10n;
    double t(double fontSize) => textScaler.scale(fontSize);
    final w = math.max(0.0, cardWidth - 36); // inside the frame's padding
    final identity = status?.identity;
    // The frame: padding, the title row with its 24 px pop-out, the rule.
    double h = 30 + math.max(24.0, t(11)) + 23;

    // Who the project is: the 40 px logo row, or the name over the tagline
    // when large text makes them taller — and without an identity the
    // invitation to make one, which wraps in a narrow rail.
    if (status == null || identity != null || status.identityCorrupt) {
      h += math.max(40.0, (t(13) + t(11)) * 1.25);
    } else {
      final lines = _lines(l.kitNoIdentityOpen, t(12), w - 50);
      h += math.max(40.0, 8 + lines * t(12) * 17 / 12);
    }

    // «Identità modificata, non applicata · Riapplica», with its icon and
    // padding, wraps in a narrow rail.
    if (status != null && status.staleGenerators.isNotEmpty) {
      h +=
          6 +
          14 +
          _lines('${l.kitStaleIdentity} · ${l.kitReapply}', t(11), w - 42) *
              t(11) *
              16 /
              11;
    }

    // The four section chips flow: 30 px rows, 2 px between them. A chip
    // is its label, the 6 px dot of its state and their gaps.
    final chipRow = math.max(30.0, t(11) + 20);
    final chips = _rows([
      for (final label in kitChipLabels(status, l10n: l))
        _text(label, t(11)) + 23 + _chipDot,
    ], w);
    h += 6 + chips * chipRow + (chips - 1) * 2;

    // The palette and the run line, with its settings icon, flow: 24 px
    // rows.
    if (status != null) {
      final items = [
        if (identity != null) _swatchesWidth + 3 * (t(11) - 11),
        if (!status.madeOfFiles)
          _runIcon +
              _text(kitRunText(status, l10n: l), t(11)) +
              (status.kind == ProjectKind.unknown
                  ? 0
                  : 8 + _text(status.kind.label, t(11)) + 18),
      ];
      if (items.isNotEmpty) {
        final rows = _rows(items, w);
        h += 6 + rows * math.max(24.0, t(11) + 14) + (rows - 1) * 6;
      }
    }
    return h;
  }

  /// The palette: six 18 px swatches, the badge and the gaps (Ahem: 202).
  static const double _swatchesWidth = 203;

  /// A section chip's state dot and the gap before it.
  static const double _chipDot = 12;

  /// The run line's settings icon, its gap and the touch padding around.
  static const double _runIcon = 26;

  static double _text(String s, double fontSize) => s.runes.length * fontSize;

  /// How many lines [text] takes at [fontSize] px a character in [room] px,
  /// wrapped at the spaces as a paragraph is: a word that does not fit in
  /// what is left of a line starts the next one, and only a word wider than
  /// the whole room is broken. (Counting characters alone under-counts large
  /// text, whose few characters a line take whole words to the next.)
  static int _lines(String text, double fontSize, double room) {
    if (room <= 0) return 1;
    final perLine = math.max(1, (room / fontSize).floor());
    var lines = 1;
    var used = 0;
    for (final word in text.split(' ')) {
      var n = word.runes.length;
      if (used > 0 && used + 1 + n <= perLine) {
        used += 1 + n;
        continue;
      }
      if (used > 0) lines++;
      while (n > perLine) {
        lines++;
        n -= perLine;
      }
      used = n;
    }
    return lines;
  }

  /// How many rows [widths] make when they flow, 6 px apart, in [room] px: a
  /// child wider than the room is cut to it.
  static int _rows(List<double> widths, double room) {
    var rows = 1;
    var used = 0.0;
    for (final width in widths) {
      final x = math.min(width, room);
      if (used == 0) {
        used = x;
      } else if (used + 6 + x <= room) {
        used += 6 + x;
      } else {
        rows++;
        used = x;
      }
    }
    return rows;
  }
}

/// The three state chips' labels: «Descrizione ✓», «Regole –», «Piano 3/8».
List<String> kitPillLabels(KitStatus status, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  return [
    t.kitPillDescription(status.hasDescription ? '✓' : '–'),
    t.kitPillRules(status.hasRules ? '✓' : '–'),
    t.kitPillPlan(
      status.planTotal > 0 ? '${status.planDone}/${status.planTotal}' : '–',
    ),
  ];
}

/// The run line's text: `flutter run -d linux · :8080`, or what to say
/// when the manifest has no command.
String kitRunText(KitStatus status, {AppLocalizations? l10n}) {
  final run = status.runCommand;
  if (run == null) return (l10n ?? italianL10n).kitNoRun;
  final port = status.port;
  return port == null ? run : '$run · :$port';
}

/// The Kit of a project at a glance, in the rail above the source map: its
/// identity (logo, name, tagline, palette), how far the description, rules
/// and plan are, how it runs, and a way into each of the panels that set
/// them. A framed [HudPanel]; [ProjectKitContent] is the same without the
/// frame, for the floating window that has its own title bar.
///
/// Everything comes from `kitStatusProvider`: the files are read once, when
/// it is built or invalidated, never by this widget's `build`.
class ProjectKitCard extends ConsumerWidget {
  final String projectPath;

  /// Opens the panel with this id (`identity`, `description`, `rules`,
  /// `plan`, `settings`).
  final void Function(String panelId) onOpen;

  /// «Riapplica» on the stale row: apply the identity to the project again.
  /// Null while there is nothing to apply with: the row then says the
  /// identity changed and offers no button.
  final VoidCallback? onReapply;

  /// Floats the card into its own window; the button is hidden when null.
  final VoidCallback? onPopOut;

  /// The most height the full card may take (see [KitCardLayout.fullRoom]):
  /// when it would take more, the card is the compact one. Null means no
  /// limit — always the full card.
  final double? maxHeight;

  /// The card is its title row alone (see [KitCardLayout.collapses]): the
  /// stale dot, which offers «Riapplica», and the pop-out, which shows the
  /// whole Kit in its own window.
  final bool collapsed;

  const ProjectKitCard({
    super.key,
    required this.projectPath,
    required this.onOpen,
    this.onReapply,
    this.onPopOut,
    this.maxHeight,
    this.collapsed = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(kitStatusProvider(projectPath)).valueOrNull;
    final applying = ref.watch(brandApplyBusyProvider);
    final popOut = onPopOut;
    final stale = status != null && status.staleGenerators.isNotEmpty;
    return LayoutBuilder(
      builder: (context, box) {
        final limit = maxHeight;
        final compact =
            limit != null &&
            KitCardLayout.fullHeight(
                  cardWidth: box.maxWidth,
                  status: status,
                  textScaler: MediaQuery.textScalerOf(context),
                  l10n: context.l10n,
                ) >
                limit;
        final Widget? popOutButton = popOut == null
            ? null
            : IconButton(
                icon: const Icon(Icons.open_in_new, size: 15),
                tooltip: context.l10n.kitFloat,
                color: HudTheme.accent.withValues(alpha: 0.8),
                onPressed: popOut,
                splashRadius: 14,
                padding: EdgeInsets.zero,
                // 24 px and no 48 px tap target: the card is short, and
                // this button sets the height of its title row.
                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              );
        if (collapsed) {
          return HudPanel(
            key: const ValueKey('kit-collapsed'),
            title: 'KIT',
            icon: AppIcons.palette,
            dense: true,
            titleOnly: true,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (stale)
                  _StaleDot(
                    onReapply: applying ? null : onReapply,
                    applying: applying,
                  ),
                ?popOutButton,
              ],
            ),
            child: const SizedBox.shrink(),
          );
        }
        return HudPanel(
          title: 'KIT',
          icon: AppIcons.palette,
          dense: compact,
          trailing: popOutButton,
          child: compact
              ? ProjectKitCompact(
                  projectPath: projectPath,
                  onOpen: onOpen,
                  onReapply: onReapply,
                )
              : ProjectKitContent(
                  projectPath: projectPath,
                  onOpen: onOpen,
                  onReapply: onReapply,
                ),
        );
      },
    );
  }
}

/// The four sections of the Kit, as chips that say their state and open
/// their panel: «Brand», «Descrizione ✓», «Regole –», «Piano 3/8». A null
/// [status] (not read) shows the names alone, with no state to claim.
List<Widget> _sectionChips(
  void Function(String panelId) onOpen,
  KitStatus? status,
  AppLocalizations t, {
  bool stale = false,
}) {
  final labels = kitChipLabels(status, l10n: t);
  final muted = Colors.white.withValues(alpha: 0.35);
  final planned = status != null && status.planTotal > 0;
  final tones = <Color>[
    // The brand: amber while the identity waits to be applied again.
    stale ? HudTheme.amber : HudTheme.accent,
    if (status == null) ...[
      muted,
      muted,
      muted,
    ] else ...[
      status.hasDescription ? HudTheme.ok : muted,
      status.hasRules ? HudTheme.ok : muted,
      !planned
          ? muted
          : status.planDone == status.planTotal
          ? HudTheme.ok
          : HudTheme.violetSoft,
    ],
  ];
  return [
    for (final (i, (id, _)) in kitPanels.indexed)
      ActionChip(
        key: ValueKey('kit.section.$id'),
        avatar: Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: tones[i], shape: BoxShape.circle),
        ),
        label: Text(labels[i]),
        labelStyle: const TextStyle(color: Colors.white, fontSize: 11),
        labelPadding: const EdgeInsets.only(left: 0, right: 2),
        backgroundColor: HudTheme.panel,
        side: BorderSide(color: tones[i].withValues(alpha: 0.45)),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onPressed: () => onOpen(id),
      ),
  ];
}

/// What [ProjectKitCard] shows inside its frame when the rail has room.
/// The actions come right after who the project is (and the stale row, when
/// there is one): the palette and the state come after them.
class ProjectKitContent extends ConsumerWidget {
  final String projectPath;
  final void Function(String panelId) onOpen;
  final VoidCallback? onReapply;

  const ProjectKitContent({
    super.key,
    required this.projectPath,
    required this.onOpen,
    this.onReapply,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(kitStatusProvider(projectPath));
    final applying = ref.watch(brandApplyBusyProvider);
    // The last status stays on screen while a refresh reads again: no
    // skeleton flash each time a panel saves.
    final status = async.valueOrNull;
    if (status == null && async.isLoading) return const _Skeleton();

    final identity = status?.identity;
    final stale = status != null && status.staleGenerators.isNotEmpty;
    // Rows that flow: the palette, the state chips and the run line share
    // lines on a wide rail and stack in the narrow drawer.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (status == null)
          _KitError(projectPath: projectPath, size: 40)
        else if (identity == null)
          _NoIdentity(
            projectPath: projectPath,
            corrupt: status.identityCorrupt,
            corruptReason: status.identityCorruptReason,
            onOpenIdentity: () => onOpen('identity'),
          )
        else
          _IdentityBlock(projectPath: projectPath, identity: identity),
        if (stale) ...[
          const SizedBox(height: 6),
          _StaleRow(onReapply: applying ? null : onReapply, applying: applying),
        ],
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 2,
          children: _sectionChips(onOpen, status, context.l10n, stale: stale),
        ),
        // An error leaves the files unread: nothing is claimed about them.
        if (status != null && (identity != null || !status.madeOfFiles)) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (identity != null) _Swatches(identity: identity),
              if (!status.madeOfFiles)
                _RunLine(status: status, onOpen: () => onOpen('settings')),
            ],
          ),
        ],
      ],
    );
  }
}

/// What [ProjectKitCard] shows when the rail is short: one line — the logo,
/// the name, the state chips, a dot when the identity is stale — and the
/// actions under it, in a row that scrolls sideways. No palette, no run line,
/// no tagline: they are one tap away in the panels.
class ProjectKitCompact extends ConsumerWidget {
  final String projectPath;
  final void Function(String panelId) onOpen;
  final VoidCallback? onReapply;

  const ProjectKitCompact({
    super.key,
    required this.projectPath,
    required this.onOpen,
    this.onReapply,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(kitStatusProvider(projectPath));
    final applying = ref.watch(brandApplyBusyProvider);
    final status = async.valueOrNull;
    if (status == null && async.isLoading) {
      return const _Skeleton(compact: true);
    }

    final identity = status?.identity;
    final stale = status != null && status.staleGenerators.isNotEmpty;
    final Widget who;
    if (status == null) {
      who = _KitError(projectPath: projectPath, size: 24);
    } else if (identity == null) {
      who = _NoIdentity(
        projectPath: projectPath,
        corrupt: status.identityCorrupt,
        corruptReason: status.identityCorruptReason,
        onOpenIdentity: () => onOpen('identity'),
        size: 24,
        compact: true,
      );
    } else {
      who = Row(
        children: [
          ProjectLogo(projectPath: projectPath, size: 24, identity: identity),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              identity.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      key: const ValueKey('kit-compact'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: who),
            if (stale) ...[
              const SizedBox(width: 4),
              _StaleDot(
                onReapply: applying ? null : onReapply,
                applying: applying,
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (i, chip) in _sectionChips(
                onOpen,
                status,
                context.l10n,
                stale: stale,
              ).indexed) ...[if (i > 0) const SizedBox(width: 6), chip],
            ],
          ),
        ),
      ],
    );
  }
}

/// The amber dot of the compact card: the identity was changed and not
/// applied. The full card says it in a row of its own.
class _StaleDot extends StatelessWidget {
  final VoidCallback? onReapply;
  final bool applying;

  const _StaleDot({required this.onReapply, this.applying = false});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: applying
          ? '${context.l10n.kitStaleIdentity} · ${context.l10n.kitApplying}'
          : onReapply == null
          ? context.l10n.kitStaleIdentity
          : '${context.l10n.kitStaleIdentity} · ${context.l10n.kitReapply}',
      child: InkResponse(
        onTap: onReapply,
        radius: 12,
        child: const Padding(
          padding: EdgeInsets.all(6),
          child: DecoratedBox(
            key: ValueKey('kit-stale-dot'),
            decoration: BoxDecoration(
              color: HudTheme.amber,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(dimension: 8),
          ),
        ),
      ),
    );
  }
}

/// The status could not be read: say so, and claim nothing — not that the
/// project has no identity, nobody looked.
class _KitError extends ConsumerWidget {
  final String projectPath;
  final double size;

  const _KitError({required this.projectPath, required this.size});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      key: const ValueKey('kit-error'),
      children: [
        ProjectLogo(
          projectPath: projectPath,
          title: ref.watch(projectTitleProvider(projectPath)),
          size: size,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            context.l10n.kitUnavailable,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 12,
            ),
          ),
        ),
      ],
    );
  }
}

/// Where the card's content will be, while the status is first read.
class _Skeleton extends StatelessWidget {
  final bool compact;

  const _Skeleton({this.compact = false});

  @override
  Widget build(BuildContext context) {
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: HudTheme.accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),
      ),
    );
    if (compact) {
      return SizedBox(
        key: const ValueKey('kit-skeleton'),
        height: 58,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [bar(200, 24), const SizedBox(height: 4), bar(280, 28)],
        ),
      );
    }
    return SizedBox(
      key: const ValueKey('kit-skeleton'),
      height: 150,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              bar(40, 40),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    bar(120, 12),
                    const SizedBox(height: 6),
                    bar(80, 10),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          bar(140, 18),
          const SizedBox(height: 14),
          bar(200, 14),
          const SizedBox(height: 14),
          bar(240, 24),
        ],
      ),
    );
  }
}

/// Logo, name and tagline.
class _IdentityBlock extends StatelessWidget {
  final String projectPath;
  final ProjectIdentity identity;

  const _IdentityBlock({required this.projectPath, required this.identity});

  /// A long name does not push the palette off the line: it ellipsizes.
  static const double maxWidth = 220;

  @override
  Widget build(BuildContext context) {
    final i = identity;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxWidth),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ProjectLogo(projectPath: projectPath, size: 40, identity: i),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  i.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (i.tagline.trim().isNotEmpty)
                  Text(
                    i.tagline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Without an identity: the monogram of the project's name and the way to
/// make one — or, when `identity.json` is there and is not an identity, that
/// it cannot be read (saving a new one would overwrite it).
class _NoIdentity extends ConsumerWidget {
  final String projectPath;
  final bool corrupt;

  /// Why it is corrupt: a symbolic link is said as such (no save fixes it).
  final String? corruptReason;
  final VoidCallback onOpenIdentity;

  /// The monogram's size, and whether the invitation is the short one.
  final double size;
  final bool compact;

  const _NoIdentity({
    required this.projectPath,
    required this.corrupt,
    this.corruptReason,
    required this.onOpenIdentity,
    this.size = 40,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Widget text;
    if (corrupt) {
      text = Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          key: const ValueKey('kit-corrupt'),
          onTap: onOpenIdentity,
          borderRadius: BorderRadius.circular(10),
          // A pill does not wrap: in a narrow rail it shrinks instead.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: _Pill(
              label: corruptReason == ProjectIdentityStore.linkReason
                  ? context.l10n.kitLink
                  : context.l10n.kitUnreadable,
              color: HudTheme.amber,
              icon: AppIcons.warning,
            ),
          ),
        ),
      );
    } else {
      text = InkWell(
        key: const ValueKey('kit-empty'),
        onTap: onOpenIdentity,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            compact
                ? context.l10n.kitNoIdentityShort
                : context.l10n.kitNoIdentityOpen,
            maxLines: compact ? 1 : null,
            overflow: compact ? TextOverflow.ellipsis : null,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 12,
            ),
          ),
        ),
      );
    }
    return Row(
      children: [
        ProjectLogo(
          projectPath: projectPath,
          title: ref.watch(projectTitleProvider(projectPath)),
          size: size,
        ),
        const SizedBox(width: 10),
        Expanded(child: text),
      ],
    );
  }
}

/// The six colours that say what the project looks like, and how well its
/// text reads on its background — the light pairs, or the dark ones for an
/// identity that ships only the dark scheme (as the Identità panel's palette
/// and contrast do).
class _Swatches extends StatelessWidget {
  final ProjectIdentity identity;

  const _Swatches({required this.identity});

  @override
  Widget build(BuildContext context) {
    final i = identity;
    final dark = i.schemes == ColorSchemes.dark;
    final scheme = dark ? 'dark' : 'light';
    BrandColor pick(SchemePair pair) => dark ? pair.dark : pair.light;
    final roles = <(String, BrandColor?)>[
      ('primary', i.primary),
      ('secondary', i.secondary),
      ('accent', i.accent),
      ('background.$scheme', pick(i.background)),
      ('surface.$scheme', pick(i.surface)),
      ('text.$scheme', pick(i.text)),
    ];
    final ratio = contrastRatio(pick(i.text).color, pick(i.background).color);
    final level = wcagLevel(ratio);
    return Wrap(
      key: const ValueKey('kit-swatches'),
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (role, color) in roles) _Swatch(role: role, color: color),
        const SizedBox(width: 2),
        Tooltip(
          message: context.l10n.kitContrast(ratio.toStringAsFixed(1)),
          child: _Pill(
            label: switch (level) {
              WcagLevel.aaa => 'AAA',
              WcagLevel.aa => 'AA',
              WcagLevel.fail => '✗',
            },
            color: level == WcagLevel.fail ? HudTheme.danger : HudTheme.ok,
          ),
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  final String role;

  /// Null for a colour the identity leaves out: an empty box, so the six
  /// slots keep their places.
  final BrandColor? color;

  const _Swatch({required this.role, required this.color});

  @override
  Widget build(BuildContext context) {
    final c = color;
    return Tooltip(
      message: '$role · ${c?.hex ?? 'non impostato'}',
      child: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: c?.color,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
        ),
      ),
    );
  }
}

/// `flutter run -d linux · :8080` and the kind of project it is, after a
/// gear: a tap opens the project's settings, where the command and the port
/// are set.
class _RunLine extends StatelessWidget {
  final KitStatus status;
  final VoidCallback onOpen;

  const _RunLine({required this.status, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final hasRun = status.runCommand != null;
    return Tooltip(
      message: context.l10n.kitRunSettings,
      child: InkWell(
        key: const ValueKey('kit.run'),
        onTap: onOpen,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                AppIcons.settings,
                size: 14,
                color: Colors.white.withValues(alpha: 0.55),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  kitRunText(status, l10n: context.l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: hasRun ? 0.75 : 0.5),
                    fontFamily: hasRun ? 'monospace' : null,
                    fontSize: 11,
                  ),
                ),
              ),
              if (status.kind != ProjectKind.unknown) ...[
                const SizedBox(width: 8),
                _Pill(label: status.kind.label, color: HudTheme.accent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// «Identità modificata, non applicata · Riapplica»: the identity moved on
/// since the Kit last wrote the project.
class _StaleRow extends StatelessWidget {
  final VoidCallback? onReapply;

  /// An apply is under way: the row says so and does not react.
  final bool applying;

  const _StaleRow({required this.onReapply, this.applying = false});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: HudTheme.amber, fontSize: 11);
    final radius = BorderRadius.circular(8);
    return Material(
      key: const ValueKey('kit-stale'),
      color: HudTheme.amber.withValues(alpha: 0.1),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: HudTheme.amber.withValues(alpha: 0.45)),
      ),
      child: InkWell(
        onTap: onReapply,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              if (applying)
                // Still, not a spinner: the review dialog is open over the
                // card for most of the wait.
                Icon(
                  AppIcons.hourglass,
                  key: const ValueKey('kit-stale-applying'),
                  size: 14,
                  color: HudTheme.amber,
                )
              else
                Icon(AppIcons.warning, size: 14, color: HudTheme.amber),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: style,
                    children: [
                      TextSpan(text: context.l10n.kitStaleIdentity),
                      if (applying) ...[
                        const TextSpan(text: ' · '),
                        TextSpan(text: context.l10n.kitApplying),
                      ] else if (onReapply != null) ...[
                        const TextSpan(text: ' · '),
                        TextSpan(
                          text: context.l10n.kitReapply,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small rounded label in one colour: a state, a grade, a kind.
class _Pill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const _Pill({required this.label, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 12, color: color),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
