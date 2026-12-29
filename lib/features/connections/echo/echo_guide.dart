import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/echo/echo_models.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../../core/widgets/heading_semantics.dart';
import 'echo_art.dart';
import 'echo_grid.dart';

/// A step of the guide. The names are what the preferences keep: renaming
/// one forgets who had done it.
enum EchoStep { code, alone, pc, cable, wires, setup, unlock, hand, keep, link }

/// The steps for [m], in order. The app runs none of them but the last.
List<EchoStep> echoStepsOf(EchoModel m) => [
  EchoStep.code,
  EchoStep.alone,
  EchoStep.pc,
  m.effort == EchoEffort.usb ? EchoStep.cable : EchoStep.wires,
  if (m.unlock == EchoUnlock.page) EchoStep.hand else EchoStep.setup,
  if (m.unlock == EchoUnlock.thread) ...[EchoStep.unlock, EchoStep.keep],
  EchoStep.link,
];

int echoStepsDone(EchoModel m, Map<String, Set<EchoStep>> done) {
  final mine = done[m.codename] ?? const <EchoStep>{};
  return echoStepsOf(m).where(mine.contains).length;
}

const kEchoProgressPref = 'echo_guide_v1';

/// The steps ticked for each model: an unlock takes an evening, and the app
/// may be closed meanwhile.
final echoProgressProvider =
    StateNotifierProvider<EchoProgress, Map<String, Set<EchoStep>>>(
      (ref) => EchoProgress(),
    );

class EchoProgress extends StateNotifier<Map<String, Set<EchoStep>>> {
  EchoProgress() : super(const {}) {
    _ready = _read();
  }

  late final Future<void> _ready;

  Future<void> _read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(
        kEchoProgressPref,
      );
      if (raw == null || !mounted) return;
      state = {
        for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map).entries)
          '$key': {
            for (final name in value as List)
              ?EchoStep.values.asNameMap()[name],
          },
      };
    } on Object {
      // Unreadable: the guide starts from nothing done.
    }
  }

  Future<void> set(EchoModel m, EchoStep step, {required bool done}) async {
    // A tick before the read is over would write away the other models'.
    await _ready;
    if (!mounted) return;
    state = {
      ...state,
      m.codename: {
        for (final s in state[m.codename] ?? const <EchoStep>{})
          if (s != step) s,
        if (done) step,
      },
    };
    await (await SharedPreferences.getInstance()).setString(
      kEchoProgressPref,
      jsonEncode({
        for (final MapEntry(:key, :value) in state.entries)
          key: [for (final s in value) s.name],
      }),
    );
  }
}

/// How to prepare one model: the risk first, then its steps, one open at a
/// time. The app never runs the unlock.
class EchoGuide extends ConsumerStatefulWidget {
  const EchoGuide({
    super.key,
    required this.model,
    required this.onBack,
    required this.onFind,
    required this.onOpen,
  });

  final EchoModel model;
  final VoidCallback onBack;

  /// Goes back and looks for the Echo on the network.
  final VoidCallback onFind;
  final ValueChanged<Uri> onOpen;

  @override
  ConsumerState<EchoGuide> createState() => _EchoGuideState();
}

class _EchoGuideState extends ConsumerState<EchoGuide> {
  /// The step the person opened, or none; until they choose, the first one
  /// still to do.
  EchoStep? _open;
  bool _chosen = false;
  String? _copied;

  EchoModel get _m => widget.model;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final all = echoStepsOf(_m);
    final ticked = ref.watch(echoProgressProvider)[_m.codename] ?? const {};
    final done = all.where(ticked.contains).length;
    final open = _chosen
        ? _open
        : all.where((s) => !ticked.contains(s)).firstOrNull;
    final face = _face(t, done, all.length);
    final steps = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassNotice(
          key: const ValueKey('echo.guide.risk'),
          text: t.echoGuideRisk,
          margin: const EdgeInsets.only(bottom: 14),
        ),
        for (final (i, step) in all.indexed)
          _StepRow(
            key: ValueKey('echo.step.${step.name}'),
            number: i + 1,
            last: i == all.length - 1,
            title: _title(t, step),
            done: ticked.contains(step),
            open: step == open,
            onToggle: () => setState(() {
              _chosen = true;
              _open = step == open ? null : step;
            }),
            body: step == open ? _body(t, step, ticked.contains(step)) : null,
          ),
        if (done == all.length)
          GlassNotice(
            key: const ValueKey('echo.guide.finished'),
            text: t.echoGuideFinished,
            icon: AppIcons.checkCircle,
            color: GlassInk.done,
            margin: const EdgeInsets.only(top: 4),
          ),
      ],
    );
    return Column(
      key: const ValueKey('echo.guide'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('echo.guide.back'),
            onPressed: widget.onBack,
            icon: const Icon(AppIcons.arrowBack, size: 16),
            label: Text(t.echoGuideBack),
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, box) => box.maxWidth < 700
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [face, const SizedBox(height: 14), steps],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 270, child: face),
                    const SizedBox(width: 18),
                    Expanded(child: steps),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _face(AppLocalizations t, int done, int all) => GlassSection(
    margin: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(child: EchoArt.of(_m, height: 160)),
        const SizedBox(height: 12),
        HeadingSemantics(
          level: 3,
          child: Text(
            t.echoGuideFor(_m.name),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          '${_m.code} · ${_m.year}',
          style: TextStyle(color: GlassInk.soft, fontSize: 13),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: echoModelPills(t, _m)),
        const SizedBox(height: 16),
        GlassMeter(value: done / all, label: t.echoGuideProgress(done, all)),
        const SizedBox(height: 10),
        _link('page', t.echoOpenPage, _m.page),
      ],
    ),
  );

  Widget _link(String key, String label, Uri url) => TextButton.icon(
    key: ValueKey('echo.open.$key'),
    style: echoFlushButton,
    onPressed: () => widget.onOpen(url),
    icon: const Icon(AppIcons.externalLink, size: 15),
    label: Text(label),
  );

  String _title(AppLocalizations t, EchoStep step) => switch (step) {
    EchoStep.code => t.echoStepCode,
    EchoStep.alone => t.echoStepAlone,
    EchoStep.pc => t.echoStepPc,
    EchoStep.cable => t.echoStepCable,
    EchoStep.wires => t.echoStepWires,
    EchoStep.setup => t.echoStepSetup,
    EchoStep.unlock => t.echoStepUnlock,
    EchoStep.hand => t.echoStepHand,
    EchoStep.keep => t.echoStepKeep,
    EchoStep.link => t.echoStepLink,
  };

  Widget _body(AppLocalizations t, EchoStep step, bool done) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ...switch (step) {
        EchoStep.code => [
          Text(t.echoStepCodeText(_m.code)),
          const SizedBox(height: 12),
          EchoCodeArt(code: _m.code),
        ],
        EchoStep.alone => [Text(t.echoStepAloneText)],
        EchoStep.pc => [
          Text(t.echoStepPcText),
          _command(t, kEchoCloneCommand),
          ..._host(t),
        ],
        EchoStep.cable => [Text(t.echoStepCableText)],
        EchoStep.wires => _wires(t, _m.pads!),
        EchoStep.setup => [
          Text(t.echoStepSetupText),
          if (_m.unlock == EchoUnlock.setup) ...[
            const SizedBox(height: 8),
            Text(t.echoStepSetupAll),
          ],
          _command(t, _m.setupCommand!),
          _link('guide', t.echoOpenGuide, kEchoInstallUrl),
        ],
        EchoStep.unlock => [
          Text(t.echoStepUnlockText),
          const SizedBox(height: 8),
          if (_m.threadUrl case final url?)
            _link('thread', t.echoOpenThread, url),
        ],
        EchoStep.hand => [
          Text(t.echoStepHandText),
          const SizedBox(height: 8),
          _link('hand', t.echoOpenPage, _m.page),
        ],
        EchoStep.keep => [Text(t.echoStepKeepText)],
        EchoStep.link => [
          Text(t.echoStepLinkText),
          const SizedBox(height: 12),
          GlassButton(
            key: const ValueKey('echo.guide.find'),
            label: t.echoFind,
            icon: AppIcons.radar,
            onPressed: widget.onFind,
          ),
        ],
      },
      const SizedBox(height: 12),
      GlassButton(
        key: ValueKey('echo.tick.${step.name}'),
        label: done ? t.echoStepUndo : t.echoStepDone,
        icon: done ? AppIcons.undo : AppIcons.check,
        tone: done ? null : KitTone.done,
        onPressed: () {
          unawaited(
            ref.read(echoProgressProvider.notifier).set(_m, step, done: !done),
          );
          // On to the next one still to do.
          setState(() => _chosen = false);
        },
      ),
    ],
  );

  /// What this computer is good for: the unlock wants a real Linux.
  List<Widget> _host(AppLocalizations t) {
    final os = ref.watch(hostOsProvider);
    final (String, bool)? said = switch (os) {
      HostOs.linux => (t.echoHostLinux, true),
      HostOs.macos => (t.echoHostMac, false),
      HostOs.windows => (t.echoHostWindows, false),
      HostOs.android || HostOs.other => null,
    };
    if (said == null) return const [];
    return [
      GlassNotice(
        key: const ValueKey('echo.host'),
        text: said.$1,
        icon: said.$2 ? AppIcons.checkCircle : AppIcons.info,
        color: said.$2 ? GlassInk.done : GlassInk.warn,
        margin: EdgeInsets.zero,
      ),
      if (os == HostOs.windows && _m.unlock == EchoUnlock.thread) ...[
        const SizedBox(height: 6),
        _link('windows', t.echoOpenWindows, kEchoWindowsUrl),
      ],
    ];
  }

  List<Widget> _wires(AppLocalizations t, EchoPads pads) {
    String place(String pad) => switch (pad) {
      EchoPads.centre => t.echoPadCentre,
      EchoPads.below => t.echoPadBelow,
      EchoPads.belowLeft => t.echoPadBelowLeft,
      _ => pad,
    };
    return [
      Text(t.echoStepWiresText),
      const SizedBox(height: 12),
      for (final (wire, name, signal, pad) in [
        (EchoWire.black, t.echoWireBlack, 'GND', pads.ground),
        (EchoWire.white, t.echoWireWhite, 'D−', pads.minus),
        (EchoWire.green, t.echoWireGreen, 'D+', pads.plus),
        (EchoWire.red, t.echoWireRed, '5 V', null),
      ])
        _WireRow(
          key: ValueKey('echo.wire.${wire.name}'),
          wire: wire,
          name: '$name · $signal',
          pad: pad == null ? t.echoWireNone : place(pad),
        ),
      if (pads.never case final never?)
        GlassNotice(
          text: t.echoPadNever(never),
          icon: AppIcons.zap,
          color: GlassInk.danger,
          margin: const EdgeInsets.only(top: 8),
        ),
      const SizedBox(height: 8),
      _link('board', t.echoOpenPage, _m.page),
      if (_m.codename == 'donut') ...[
        const SizedBox(height: 8),
        Text(t.echoHolderText),
        const SizedBox(height: 4),
        _link('holder', t.echoOpenHolder, kEchoDot3HolderUrl),
      ],
    ];
  }

  Widget _command(AppLocalizations t, String command) => Container(
    margin: const EdgeInsets.symmetric(vertical: 12),
    padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
    decoration: BoxDecoration(
      color: const Color.fromRGBO(10, 5, 36, .6),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
    ),
    child: Row(
      children: [
        Expanded(
          child: SelectableText(
            command,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'monospace',
              fontFamilyFallback: ['Menlo', 'Consolas'],
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('echo.copy'),
          tooltip: _copied == command ? t.echoCopied : t.echoCopy,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: command));
            if (mounted) setState(() => _copied = command);
          },
          icon: Icon(
            _copied == command ? AppIcons.check : AppIcons.copy,
            size: 17,
          ),
        ),
      ],
    ),
  );
}

/// A step: its number (a tick when done) on a line that joins them, the
/// title that opens it, and its words when open.
class _StepRow extends StatelessWidget {
  const _StepRow({
    super.key,
    required this.number,
    required this.last,
    required this.title,
    required this.done,
    required this.open,
    required this.onToggle,
    required this.body,
  });

  final int number;
  final bool last;
  final String title;
  final bool done;
  final bool open;
  final VoidCallback onToggle;
  final Widget? body;

  @override
  Widget build(BuildContext context) {
    final tone = done
        ? KitTone.done
        : open
        ? KitTone.going
        : Colors.white;
    return Stack(
      children: [
        if (!last)
          Positioned(
            left: 16.5,
            top: 40,
            bottom: -6,
            child: Container(
              width: 1.5,
              color: Colors.white.withValues(alpha: 0.2),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tone.withValues(alpha: done || open ? 0.24 : 0.08),
                    border: Border.all(
                      color: tone.withValues(alpha: done || open ? 0.9 : 0.35),
                      width: 1.4,
                    ),
                  ),
                  child: done
                      ? const Icon(
                          AppIcons.check,
                          size: 17,
                          color: GlassInk.done,
                        )
                      : Text(
                          '$number',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  expanded: open,
                  child: GlassTile(
                    margin: EdgeInsets.zero,
                    padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
                    selected: open,
                    titleWidget: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: onToggle,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Icon(
                              open ? AppIcons.chevronUp : AppIcons.chevronDown,
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    ),
                    body: body == null
                        ? null
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(0, 2, 4, 10),
                            child: body,
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One wire of the cable, drawn up to the pad it goes to.
class _WireRow extends StatelessWidget {
  const _WireRow({
    super.key,
    required this.wire,
    required this.name,
    required this.pad,
  });

  final EchoWire wire;
  final String name;
  final String pad;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: MergeSemantics(
      child: Row(
        children: [
          SizedBox(width: 92, child: Text(name)),
          SizedBox(
            width: 64,
            height: 26,
            child: CustomPaint(painter: _WirePainter(wire)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              pad,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _WirePainter extends CustomPainter {
  const _WirePainter(this.wire);

  final EchoWire wire;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2, w = size.width;
    final cut = wire == EchoWire.red;
    final end = cut ? w * .55 : w - 13;
    final path = Path()
      ..moveTo(0, y)
      ..cubicTo(end * .35, y - 9, end * .65, y + 9, end, y);
    final color = switch (wire) {
      EchoWire.black => const Color(0xFF17171F),
      EchoWire.white => const Color(0xFFF4F4F8),
      EchoWire.green => const Color(0xFF35C46B),
      EchoWire.red => const Color(0xFFE5484D),
    };
    Paint line(double width, Color c) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width
      ..color = c;
    // A light edge: the black wire would vanish on the night.
    canvas
      ..drawPath(path, line(7, Colors.white.withValues(alpha: .4)))
      ..drawPath(path, line(5, color));
    if (cut) {
      canvas.drawLine(
        Offset(end, y),
        Offset(end + 7, y),
        line(9, const Color(0xFFFFC766)),
      );
      return;
    }
    canvas
      ..drawCircle(
        Offset(w - 9, y),
        8,
        Paint()..color = const Color(0xFFD9A441),
      )
      ..drawCircle(
        Offset(w - 9, y),
        4.6,
        Paint()..color = const Color(0xFFFFE2A0),
      );
  }

  @override
  bool shouldRepaint(_WirePainter old) => old.wire != wire;
}
