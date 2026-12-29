import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/platform/port_owner.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../controllers/project_run_controller.dart';
import '../services/project_runner.dart';
import '../widgets/first_steps_card.dart' show openUrlProvider;
import 'console_commands_tab.dart';
import 'console_gestures.dart';
import 'console_inventory.dart';
import 'console_log.dart';
import 'console_menu.dart';
import 'console_output.dart';
import 'console_packages_tab.dart';
import 'console_sdk_tab.dart';
import 'console_service.dart';
import 'console_sky.dart';
import 'console_theme.dart';
import 'console_view.dart';
import 'project_console.dart';
import 'project_sdks.dart';

enum ConsoleTab { output, commands, packages, sdk }

/// The console of a project: a bar that says what is running and offers what
/// that service can do, and under it, when open, everything the project
/// writes, its packages and its SDKs.
class ConsoleDock extends ConsumerStatefulWidget {
  final String projectPath;
  final bool open;
  final double height;
  final VoidCallback onToggle;
  final VoidCallback onOpen;

  /// Opens a file of the project named in the output.
  final ValueChanged<String>? onOpenFile;

  /// Hands a piece of the output to the assistant; null while it works.
  final ValueChanged<String>? onAsk;

  /// Takes the whole page, or gives it back. Null: no such button.
  final VoidCallback? onMaximize;
  final bool maximized;

  /// The vertical drag while resizing (up is negative).
  final ValueChanged<double> onResize;

  /// Hands a log to the assistant; null while it is busy.
  final void Function(ProjectRunState run)? onResolve;

  const ConsoleDock({
    super.key,
    required this.projectPath,
    required this.open,
    required this.height,
    required this.onToggle,
    required this.onOpen,
    required this.onResize,
    required this.onResolve,
    this.onOpenFile,
    this.onAsk,
    this.onMaximize,
    this.maximized = false,
  });

  @override
  ConsumerState<ConsoleDock> createState() => _ConsoleDockState();
}

/// Which source the output shows: 0 is everything, -1 the service, -2 the
/// agent, the others a task.
const _all = 0, _service = -1, _agent = -2;

class _ConsoleDockState extends ConsumerState<ConsoleDock> {
  ConsoleTab _tab = ConsoleTab.output;
  int _source = _all;
  bool _problems = false;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _prompt = GlobalKey<_ConsolePromptState>();
  final _chips = ScrollController();
  DateTime _turned = DateTime(0);
  DateTime _clicked = DateTime(0);
  Timer? _clock;

  String get _path => widget.projectPath;
  ProjectRunController get _run => ref.read(projectRunProvider(_path).notifier);
  ProjectConsoleController get _console =>
      ref.read(projectConsoleProvider(_path).notifier);
  ConsoleInventoryController get _inventory =>
      ref.read(consoleInventoryProvider(_path).notifier);

  @override
  void initState() {
    super.initState();
    if (widget.open) _readPackages();
  }

  @override
  void didUpdateWidget(ConsoleDock old) {
    super.didUpdateWidget(old);
    if (widget.open && !old.open) _readPackages();
  }

  /// The badge of the tab needs the files only: nothing is asked outside.
  void _readPackages() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) unawaited(_inventory.readPackages());
  });

  @override
  void dispose() {
    _clock?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    _chips.dispose();
    super.dispose();
  }

  void _keepTime(bool running) {
    if (running) {
      _clock ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    } else {
      _clock?.cancel();
      _clock = null;
    }
  }

  void _show(ConsoleTab tab) {
    setState(() => _tab = tab);
    if (tab == ConsoleTab.packages) unawaited(_inventory.readPackages());
    if (tab == ConsoleTab.sdk &&
        ref.read(consoleInventoryProvider(_path)).sdks == null) {
      unawaited(_inventory.readSdks());
    }
  }

  Future<void> _installAndRestart() async {
    final title = context.l10n.conPkgInstallAll;
    final ok = await _inventory.installAll(title);
    if (!ok || !mounted) return;
    // The install may have made the project's own Python (`.venv`), which the
    // command that failed knew nothing of.
    final command = ref.read(projectRunProvider(_path)).command;
    await _run.restart(
      command == null ? null : ProjectRunner.withProjectTools(_path, command),
    );
  }

  /// Says who is on [port] and, on a yes, closes it and starts again.
  Future<void> _freePort(int port) async {
    final t = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    void say(String text) =>
        messenger?.showSnackBar(SnackBar(content: Text(text)));
    final owner = await portOwner(port);
    if (!mounted) return;
    // Gone in the meantime, or somebody else's: starting again tells which.
    if (owner == null) {
      say(t.conFreePortUnknown);
      return;
    }
    final yes = await roomConfirm(
      context,
      title: t.conFreePortTitle('$port'),
      body: t.conFreePortBody,
      detail: Text(
        owner.command,
        style: ConsoleInk.mono.copyWith(color: ConsoleInk.orange),
      ),
      keepLabel: t.commonCancel,
      icon: Icons.power_settings_new,
      go: RoomAction(
        key: const ValueKey('console.freePort.go'),
        label: t.conFreePortGo,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!yes) return;
    final free = await freePort(port, owner);
    if (!mounted) return;
    if (!free) return say(t.conFreePortFailed);
    await _run.restart();
  }

  ServiceKind get _kind => ServiceKind.of(
    ProjectRunner.stackOf(_path)?.id,
    detectProjectKind(_path),
  );

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(projectRunProvider(_path));
    final console = ref.watch(projectConsoleProvider(_path));
    // Kept alive with the page, so the tabs find it as they left it.
    final inventory = ref.watch(consoleInventoryProvider(_path));
    _keepTime(run.running);
    final view = ref.read(consoleViewProvider.notifier);
    return CallbackShortcuts(
      bindings: widget.open
          ? {
              const SingleActivator(LogicalKeyboardKey.escape): _escape,
              _key(LogicalKeyboardKey.keyF): _find,
              _key(LogicalKeyboardKey.keyL): _empty,
              _key(LogicalKeyboardKey.equal): () => view.resizeText(1),
              _key(LogicalKeyboardKey.add): () => view.resizeText(1),
              _key(LogicalKeyboardKey.minus): () => view.resizeText(-1),
              _key(LogicalKeyboardKey.digit0): () => view.resizeText(0),
            }
          : const {},
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: ConsoleInk.night,
          border: Border(top: BorderSide(color: Color(0x667D44F1))),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.open) _handle(),
            _header(run, console),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              child: widget.open
                  ? SizedBox(
                      height: widget.height,
                      child: _body(run, console, inventory),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }

  static SingleActivator _key(LogicalKeyboardKey key) =>
      SingleActivator(key, control: !Platform.isMacOS, meta: Platform.isMacOS);

  /// Esc from inside the console closes its menu, then gives the page back.
  /// It never reaches the page's own Esc: that leaves the project, and
  /// leaving stops the server.
  void _escape() {
    if (ConsoleSelectionMenu.shown) {
      ContextMenuController.removeAny();
    } else if (widget.maximized) {
      widget.onMaximize?.call();
    }
  }

  void _find([String? text]) {
    if (text != null) _search.text = text;
    if (_tab != ConsoleTab.output) _show(ConsoleTab.output);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchFocus.requestFocus(),
    );
  }

  void _empty() {
    _run.clear();
    _console.clearFinished();
    setState(() => _source = _all);
  }

  /// The wheel over the tabs goes from one to the next, one step at a time.
  void _turn(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final now = DateTime.now();
    final way = event.scrollDelta.dy + event.scrollDelta.dx;
    if (way == 0 || now.difference(_turned).inMilliseconds < 160) return;
    final next = _tab.index + (way > 0 ? 1 : -1);
    if (next < 0 || next >= ConsoleTab.values.length) return;
    _turned = now;
    _show(ConsoleTab.values[next]);
  }

  /// The whole bar is a handle: pulled, it resizes; flicked, it closes,
  /// opens or takes the page.
  Widget _pull({required Widget child, VoidCallback? onTap}) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    // Counted by hand: a double tap recogniser would keep every button of
    // the bar waiting a third of a second.
    onTap: () {
      if (!widget.open) return onTap?.call();
      final now = DateTime.now();
      final twice = now.difference(_clicked) < kDoubleTapTimeout;
      _clicked = twice ? DateTime(0) : now;
      if (twice) widget.onMaximize?.call();
    },
    onVerticalDragUpdate: widget.open
        ? (d) => widget.onResize(d.delta.dy)
        : null,
    onVerticalDragEnd: (d) {
      final speed = d.primaryVelocity ?? 0;
      if (widget.open && speed > 1400) widget.onToggle();
      if (!widget.open && speed < -200) widget.onOpen();
      if (widget.open && speed < -1400 && !widget.maximized) {
        widget.onMaximize?.call();
      }
    },
    child: child,
  );

  Widget _handle() => MouseRegion(
    cursor: SystemMouseCursors.resizeRow,
    child: _pull(
      child: Container(
        height: 10,
        alignment: Alignment.center,
        child: Container(
          width: 40,
          height: 3,
          decoration: BoxDecoration(
            color: ConsoleInk.violet.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    ),
  );

  // --- the bar -------------------------------------------------------------

  static Color _stateColor(RunOutcome o) => switch (o) {
    RunOutcome.running => ConsoleInk.orange,
    RunOutcome.none => ConsoleInk.dim,
    RunOutcome.succeeded => ConsoleInk.violet,
    RunOutcome.failed || RunOutcome.unstartable => ConsoleInk.error,
    // Stopping is a choice, not a fault.
    RunOutcome.stopped => ConsoleInk.warning,
  };

  String _stateLabel(ProjectRunState run) => switch (run.outcome) {
    RunOutcome.running => context.l10n.conStateRunning,
    RunOutcome.none => context.l10n.conStateIdle,
    RunOutcome.succeeded => context.l10n.conStateDone,
    RunOutcome.failed => context.l10n.conStateFailed('${run.exitCode}'),
    RunOutcome.stopped => context.l10n.conStateStopped,
    RunOutcome.unstartable => context.l10n.conStateUnstartable,
  };

  Widget _header(ProjectRunState run, ProjectConsoleState console) {
    final t = context.l10n;
    final kind = _kind;
    final facts = run.facts;
    final wrong =
        run.outcome == RunOutcome.failed ||
        run.outcome == RunOutcome.unstartable;
    final url = run.running
        ? facts.url ?? ProjectRunner.serverUrlFor(_path)
        : null;
    final started = run.startedAt;
    final ended = run.endedAt;
    return Semantics(
      expanded: widget.open,
      child: _pull(
        // Open, a click must not close what is being read: the arrow does.
        onTap: widget.open ? null : widget.onOpen,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: SizedBox(
                height: 32,
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          const Icon(
                            Icons.terminal,
                            size: 16,
                            color: ConsoleInk.violet,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            t.pdConsole,
                            style: const TextStyle(
                              color: ConsoleInk.text,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 2,
                            ),
                          ),
                          if (w > 480) ...[
                            const SizedBox(width: 12),
                            _badge(kind, w > 760 ? facts.version : null),
                          ],
                          const SizedBox(width: 8),
                          Flexible(
                            child: _Pill(
                              color: _stateColor(run.outcome),
                              leading: _Dot(
                                color: _stateColor(run.outcome),
                                lit: run.running,
                              ),
                              text: _stateLabel(run),
                              strong: wrong,
                            ),
                          ),
                          if (w > 1040 && run.running && facts.readyIn != null)
                            Flexible(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: _Pill(
                                  color: ConsoleInk.pink,
                                  icon: Icons.speed,
                                  text: t.conReadyIn(tookLabel(facts.readyIn!)),
                                ),
                              ),
                            ),
                          // The time has a place of its own.
                          if (w > 820 && started != null)
                            Flexible(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: _Pill(
                                  color: ConsoleInk.violet,
                                  icon: Icons.schedule,
                                  text: run.running
                                      ? t.conSince(
                                          runningFor(
                                            DateTime.now().difference(started),
                                          ),
                                        )
                                      : t.conTook(
                                          tookLabel(
                                            (ended ?? started).difference(
                                              started,
                                            ),
                                          ),
                                        ),
                                  hint: t.conStartedAt(clockLabel(started)),
                                ),
                              ),
                            ),
                          if (url != null && w > 560) ...[
                            const SizedBox(width: 12),
                            _address(url, w > 760),
                          ],
                        ],
                      ),
                    ),
                    if (console.running)
                      const Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: SizedBox(
                          width: 13,
                          height: 13,
                          child: _Working(),
                        ),
                      ),
                    if (run.running) ...[
                      if (kind.hotReloads && facts.ready && w > 640) ...[
                        ConsoleButton(
                          Icons.local_fire_department_outlined,
                          t.conHotReload,
                          () => _run.sendKey('r'),
                          color: ConsoleInk.orange,
                        ),
                        ConsoleButton(
                          Icons.replay,
                          t.conHotRestart,
                          () => _run.sendKey('R'),
                        ),
                        if (facts.devToolsUrl case final String tools)
                          ConsoleButton(
                            Icons.build_circle_outlined,
                            t.conDevTools,
                            () => ref.read(openUrlProvider)(tools),
                          ),
                      ],
                      ConsoleButton(
                        Icons.restart_alt,
                        t.conRestart,
                        () => unawaited(_run.restart()),
                      ),
                      ConsoleButton(
                        Icons.stop_rounded,
                        t.pdStop,
                        _run.stop,
                        color: ConsoleInk.error,
                      ),
                    ] else if (run.output.isNotEmpty) ...[
                      if (widget.onResolve case final resolve?)
                        ConsoleButton(
                          Icons.auto_fix_high,
                          wrong ? t.pdFixWithAi : t.pdAnalyzeWithAi,
                          () => resolve(run),
                          color: wrong ? ConsoleInk.error : ConsoleInk.violet,
                        ),
                      if (run.command != null)
                        ConsoleButton(Icons.restart_alt, t.conRestart, () {
                          widget.onOpen();
                          unawaited(_run.restart());
                        }),
                    ],
                    if (widget.onMaximize case final maximize? when widget.open)
                      ConsoleButton(
                        widget.maximized
                            ? Icons.close_fullscreen
                            : Icons.open_in_full,
                        widget.maximized ? t.conShrink : t.conMaximize,
                        maximize,
                      ),
                    ConsoleButton(
                      widget.open
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_up,
                      widget.open ? t.conHide : t.conShow,
                      widget.onToggle,
                      key: const ValueKey('console.toggle'),
                      color: ConsoleInk.dim,
                      size: 20,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _badge(ServiceKind kind, String? version) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: ConsoleInk.raised,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: ConsoleInk.line),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(serviceIcon(kind), size: 13, color: ConsoleInk.orange),
        const SizedBox(width: 5),
        Text(
          [
            serviceName(kind) ??
                (kind == ServiceKind.site
                    ? context.l10n.conSite
                    : context.l10n.conOther),
            ?version,
          ].join(' '),
          style: const TextStyle(color: ConsoleInk.text, fontSize: 11.5),
        ),
      ],
    ),
  );

  Widget _address(String url, bool roomy) {
    final short = url
        .replaceFirst(RegExp('^https?://'), '')
        .replaceFirst(RegExp(r'/$'), '');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: context.l10n.conOpenAddress(url),
          child: TextButton.icon(
            key: const ValueKey('console.address'),
            style: TextButton.styleFrom(
              foregroundColor: ConsoleInk.orange,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => ref.read(openUrlProvider)(url),
            icon: const Icon(Icons.open_in_new, size: 13),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                short,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ConsoleInk.mono.copyWith(
                  fontSize: 12,
                  color: ConsoleInk.orange,
                ),
              ),
            ),
          ),
        ),
        if (roomy)
          ConsoleButton(
            Icons.copy,
            context.l10n.conCopyAddress,
            () => copyFromConsole(context, url),
            size: 14,
          ),
      ],
    );
  }

  // --- under the bar -------------------------------------------------------

  Widget _body(
    ProjectRunState run,
    ProjectConsoleState console,
    ConsoleInventory inventory,
  ) => Stack(
    children: [
      Positioned.fill(child: ConsoleSky(crowded: _crowded)),
      Column(
        children: [
          _tabs(inventory),
          Expanded(
            child: switch (_tab) {
              ConsoleTab.output => _output(run, console),
              ConsoleTab.commands => ConsoleCommandsTab(
                projectPath: _path,
                onRun: (c) => _runCommand(c.command, title: c.label),
                onEdit: (c) => _prompt.currentState?.type(c),
              ),
              ConsoleTab.packages => ConsolePackagesTab(projectPath: _path),
              ConsoleTab.sdk => ConsoleSdkTab(projectPath: _path),
            },
          ),
          if (_tab == ConsoleTab.output || _tab == ConsoleTab.commands)
            ConsolePrompt(
              key: _prompt,
              projectPath: _path,
              onSend: _runCommand,
            ),
        ],
      ),
    ],
  );

  void _runCommand(String command, {String? title}) {
    _console.remember(command);
    setState(() {
      _source = _all;
      _tab = ConsoleTab.output;
    });
    unawaited(_console.run(title ?? command, command));
  }

  int _seenSeq = 0;

  /// More than thirty lines since the last time it was asked (a second ago).
  bool _crowded() {
    final last = ref.read(projectRunProvider(_path)).lines.lastOrNull?.seq ?? 0;
    final many = last - _seenSeq > 30;
    _seenSeq = last;
    return many;
  }

  Widget _tabs(ConsoleInventory inventory) {
    final t = context.l10n;
    final packages = inventory.packages;
    final missing = packages?.missing ?? 0, old = packages?.outdated ?? 0;
    Widget tab(
      ConsoleTab tab,
      IconData icon,
      String label, {
      int count = 0,
      Color? color,
    }) => _TabPill(
      key: ValueKey('console.tab.${tab.name}'),
      icon: icon,
      label: label,
      on: tab == _tab,
      count: count,
      countColor: color,
      onTap: () => _show(tab),
    );

    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0x40351A6B), Color(0x1A7A3A1E)],
        ),
        border: Border(bottom: BorderSide(color: ConsoleInk.line)),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            // It scrolls before it overflows: long words, large text.
            Expanded(
              child: Listener(
                onPointerSignal: _turn,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: const Color(0x99080411),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: ConsoleInk.line),
                    ),
                    child: Row(
                      children: [
                        tab(ConsoleTab.output, Icons.notes, t.conTabOutput),
                        tab(
                          ConsoleTab.commands,
                          Icons.play_circle_outline,
                          t.conTabCommands,
                        ),
                        tab(
                          ConsoleTab.packages,
                          Icons.inventory_2_outlined,
                          t.conTabPackages,
                          count: missing > 0 ? missing : old,
                          color: missing > 0
                              ? ConsoleInk.error
                              : ConsoleInk.orange,
                        ),
                        tab(ConsoleTab.sdk, Icons.construction, t.conTabSdk),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_tab == ConsoleTab.output) ..._outputTools(box.maxWidth),
          ],
        ),
      ),
    );
  }

  List<Widget> _outputTools(double width) {
    final t = context.l10n;
    // A task that went wrong is handed to the assistant from here: the
    // button in the bar is the service's.
    final last = ref
        .read(projectConsoleProvider(_path))
        .tasks
        .where(
          (x) =>
              (_source == _all || x.id == _source) &&
              x.source != ConsoleSource.agent,
        )
        .lastOrNull;
    final resolve = widget.onResolve;
    return [
      if (resolve != null &&
          last != null &&
          last.run.outcome == RunOutcome.failed)
        ConsoleButton(
          Icons.auto_fix_high,
          t.pdFixWithAi,
          () => resolve(last.run),
          color: ConsoleInk.error,
        ),
      if (width > 720)
        SizedBox(
          width: 190,
          height: 26,
          child: ConsoleField(
            key: const ValueKey('console.search'),
            controller: _search,
            focusNode: _searchFocus,
            hint: t.conSearch,
            icon: Icons.search,
            onChanged: (_) => setState(() {}),
          ),
        ),
      ConsoleButton(
        Icons.warning_amber_rounded,
        t.conOnlyErrors,
        () => setState(() => _problems = !_problems),
        color: _problems ? ConsoleInk.warning : ConsoleInk.dim,
        selected: _problems,
      ),
      ConsoleButton(
        Icons.copy_all_outlined,
        t.conCopyAll,
        () => copyFromConsole(
          context,
          _shown(
            ref.read(projectRunProvider(_path)),
            ref.read(projectConsoleProvider(_path)),
          ).map((l) => l.line.text).join('\n'),
        ),
        color: ConsoleInk.dim,
      ),
      ConsoleButton(Icons.clear_all, t.pdClear, _empty, color: ConsoleInk.dim),
      Builder(
        builder: (context) => ConsoleButton(
          Icons.more_vert,
          t.conMore,
          () {
            final box = context.findRenderObject()! as RenderBox;
            unawaited(
              showConsoleMenu(
                context,
                box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                _moreActions(),
              ),
            );
          },
          key: const ValueKey('console.more'),
          color: ConsoleInk.dim,
        ),
      ),
    ];
  }

  String _shownText() => _shown(
    ref.read(projectRunProvider(_path)),
    ref.read(projectConsoleProvider(_path)),
  ).map((l) => l.line.text).join('\n');

  List<ConsoleMenuItem?> _moreActions() {
    final t = context.l10n;
    final view = ref.read(consoleViewProvider.notifier);
    final text = _shownText();
    return [
      if (text.trim().isNotEmpty) ...[
        if (widget.onAsk case final ask?)
          ConsoleMenuItem(
            Icons.auto_awesome,
            t.conAskAi,
            () => ask(text),
            color: ConsoleInk.orange,
          ),
        ConsoleMenuItem(
          Icons.save_alt,
          t.conSave,
          () => unawaited(_save(text)),
        ),
        ConsoleMenuItem(Icons.content_cut, t.conCutAll, () {
          unawaited(copyFromConsole(context, text));
          _empty();
        }),
        null,
      ],
      ConsoleMenuItem(
        ref.read(consoleViewProvider).times
            ? Icons.check_box_outlined
            : Icons.check_box_outline_blank,
        t.conTimes,
        view.toggleTimes,
      ),
      ConsoleMenuItem(
        Icons.text_increase,
        t.conTextBigger,
        () => view.resizeText(1),
        keys: consoleKeys('+'),
      ),
      ConsoleMenuItem(
        Icons.text_decrease,
        t.conTextSmaller,
        () => view.resizeText(-1),
        keys: consoleKeys('-'),
      ),
      ConsoleMenuItem(
        Icons.format_size,
        t.conTextNormal,
        () => view.resizeText(0),
        keys: consoleKeys('0'),
      ),
      null,
      ConsoleMenuItem(
        Icons.mouse_outlined,
        t.conGestures,
        () => unawaited(showConsoleGestures(context)),
        color: ConsoleInk.orange,
      ),
    ];
  }

  Future<void> _save(String text) async {
    final t = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final at = clockLabel(DateTime.now()).replaceAll(':', '');
    String? said;
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: t.conSave,
        fileName: 'console-$at.log',
      );
      if (path == null) return;
      await File(path).writeAsString('$text\n', flush: true);
      said = t.conSaved(path);
    } catch (_) {
      said = t.conSaveFailed;
    }
    messenger?.showSnackBar(SnackBar(content: Text(said)));
  }

  /// What the right button offers besides copying.
  List<ConsoleMenuItem?> _textActions(String text, bool selected) {
    final t = context.l10n;
    final word = text.split('\n').first.trim();
    final short = word.length > 24 ? '${word.substring(0, 24)}…' : word;
    return [
      ConsoleMenuItem(
        Icons.content_paste_go,
        t.conPasteHere,
        () => unawaited(_prompt.currentState?.paste()),
        color: ConsoleInk.orange,
      ),
      null,
      if (selected && word.isNotEmpty)
        ConsoleMenuItem(
          Icons.search,
          t.conSearchThis(short),
          () => _find(word),
          keys: consoleKeys('F'),
        ),
      if (widget.onAsk case final ask?)
        ConsoleMenuItem(
          Icons.auto_awesome,
          t.conAskAi,
          () => ask(text),
          color: ConsoleInk.orange,
        ),
      ConsoleMenuItem(
        Icons.save_alt,
        t.conSave,
        () => unawaited(_save(selected ? text : _shownText())),
      ),
    ];
  }

  String get _serviceLabel =>
      serviceName(_kind) ??
      (_kind == ServiceKind.site
          ? context.l10n.conSite
          : context.l10n.conOther);

  String _taskLabel(ConsoleTask task) =>
      task.source == ConsoleSource.agent ? context.l10n.conAgent : task.title;

  /// The lines of the chosen source, filtered.
  List<ShownLine> _shown(ProjectRunState run, ProjectConsoleState console) {
    final sources = <(String, Color, List<ConsoleLine>)>[
      if (_source == _all || _source == _service)
        (_serviceLabel, ConsoleInk.ofSource(ConsoleSource.service), run.lines),
      for (final task in console.tasks)
        if (_source == _all ||
            _source == task.id ||
            (_source == _agent && task.source == ConsoleSource.agent))
          (_taskLabel(task), ConsoleInk.ofSource(task.source), task.run.lines),
    ];
    final named = _source == _all && console.tasks.isNotEmpty;
    final lines = sources.length == 1
        ? [for (final l in sources.first.$3) (0, l)]
        : mergeLines([for (final s in sources) s.$3]);
    final wanted = _search.text.trim().toLowerCase();
    return [
      for (final (i, line) in lines)
        if ((!_problems ||
                line.tone == LineTone.error ||
                line.tone == LineTone.warning) &&
            (wanted.isEmpty || line.text.toLowerCase().contains(wanted)))
          (
            line: line,
            from: named ? sources[i].$1 : null,
            color: named ? sources[i].$2 : null,
          ),
    ];
  }

  Widget _output(ProjectRunState run, ProjectConsoleState console) {
    final t = context.l10n;
    // A task taken away while it was chosen: back to everything.
    if (_source > 0 && !console.tasks.any((task) => task.id == _source) ||
        _source == _agent &&
            !console.tasks.any((x) => x.source == ConsoleSource.agent)) {
      _source = _all;
    }
    final filtering = _problems || _search.text.trim().isNotEmpty;
    final trouble = _trouble(run, console);
    return Column(
      children: [
        if (console.tasks.isNotEmpty) _sources(run, console),
        ?trouble,
        Expanded(
          child: ConsoleOutput(
            lines: _shown(run, console),
            root: _path,
            onOpenFile: widget.onOpenFile,
            actions: _textActions,
            subject: (_source, run.startedAt, _problems, _search.text),
            empty:
                filtering && (run.output.isNotEmpty || console.tasks.isNotEmpty)
                ? t.conNoMatch
                : run.running
                ? t.pdStarting
                : t.pdPressRun,
          ),
        ),
      ],
    );
  }

  Widget _sources(ProjectRunState run, ProjectConsoleState console) {
    final t = context.l10n;
    Widget chip(
      int id,
      String label, {
      ProjectRunState? run,
      ConsoleTask? task,
    }) {
      final on = _source == id;
      final color = switch (id) {
        _all => ConsoleInk.text,
        _service => ConsoleInk.ofSource(ConsoleSource.service),
        _agent => ConsoleInk.ofSource(ConsoleSource.agent),
        _ => ConsoleInk.ofSource(task!.source),
      };
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        // The middle button puts a finished task away, like a browser's tab.
        child: Listener(
          onPointerDown: (e) {
            if (e.buttons == kMiddleMouseButton &&
                task != null &&
                !task.run.running) {
              _console.remove(id);
            }
          },
          child: Material(
            color: on
                ? Color.alphaBlend(
                    color.withValues(alpha: 0.2),
                    ConsoleInk.night,
                  )
                : ConsoleInk.raised,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              side: BorderSide(color: color.withValues(alpha: on ? 0.9 : 0.25)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              selected: on,
              child: InkWell(
                key: ValueKey('console.source.$id'),
                onTap: () => setState(() => _source = id),
                onSecondaryTapUp: (d) => unawaited(
                  showConsoleMenu(
                    context,
                    d.globalPosition,
                    _chipActions(id, label, run, task),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: Row(
                    children: [
                      if (run != null) ...[
                        _Dot(color: _stateColor(run.outcome), lit: run.running),
                        const SizedBox(width: 6),
                      ],
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: ConsoleInk.text,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                      if (task != null &&
                          (!task.run.running || _console.canStop(id)))
                        ConsoleButton(
                          task.run.running ? Icons.stop_rounded : Icons.close,
                          task.run.running
                              ? t.conStopTask(label)
                              : t.conRemoveTask(label),
                          () => task.run.running
                              ? _console.stop(id)
                              : _console.remove(id),
                          color: task.run.running
                              ? ConsoleInk.error
                              : ConsoleInk.dim,
                          size: 13,
                          box: 22,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final agent = console.tasks
        .where((x) => x.source == ConsoleSource.agent)
        .lastOrNull;
    return SizedBox(
      height: 34,
      child: Listener(
        // The usual wheel turns up and down; this row goes sideways.
        onPointerSignal: (e) {
          if (e is! PointerScrollEvent || !_chips.hasClients) return;
          if (e.scrollDelta.dy == 0) return;
          _chips.jumpTo(
            (_chips.offset + e.scrollDelta.dy).clamp(
              0,
              _chips.position.maxScrollExtent,
            ),
          );
        },
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(
            context,
          ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: ListView(
            controller: _chips,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
            children: [
              chip(_all, t.conAll),
              if (run.outcome != RunOutcome.none)
                chip(_service, _serviceLabel, run: run),
              if (agent != null) chip(_agent, t.conAgent, run: agent.run),
              for (final task in console.tasks)
                if (task.source != ConsoleSource.agent)
                  chip(task.id, task.title, run: task.run, task: task),
            ],
          ),
        ),
      ),
    );
  }

  List<ConsoleMenuItem?> _chipActions(
    int id,
    String label,
    ProjectRunState? run,
    ConsoleTask? task,
  ) {
    final t = context.l10n;
    final again = task?.again;
    final running = task?.run.running ?? false;
    return [
      ConsoleMenuItem(
        Icons.filter_alt_outlined,
        t.conOnlyThis,
        () => setState(() => _source = id),
      ),
      if (run != null && run.output.trim().isNotEmpty) ...[
        ConsoleMenuItem(
          Icons.copy,
          t.conCopy,
          () => unawaited(copyFromConsole(context, run.output.trimRight())),
        ),
        ConsoleMenuItem(
          Icons.save_alt,
          t.conSave,
          () => unawaited(_save(run.output.trimRight())),
        ),
        if (widget.onAsk case final ask?)
          ConsoleMenuItem(
            Icons.auto_awesome,
            t.conAskAi,
            () => ask(run.output),
            color: ConsoleInk.orange,
          ),
      ],
      if (task != null) null,
      if (again != null && !running)
        ConsoleMenuItem(
          Icons.restart_alt,
          t.conAgain,
          () => unawaited(again()),
          color: ConsoleInk.orange,
        ),
      if (task?.command case final command?)
        ConsoleMenuItem(
          Icons.edit_outlined,
          t.conEditFirst,
          () => _prompt.currentState?.type(command),
        ),
      if (running && _console.canStop(id))
        ConsoleMenuItem(
          Icons.stop_rounded,
          t.conStopTask(label),
          () => _console.stop(id),
          color: ConsoleInk.error,
        ),
      if (task != null && !running)
        ConsoleMenuItem(
          Icons.close,
          t.conRemoveTask(label),
          () => _console.remove(id),
          color: ConsoleInk.dim,
        ),
    ];
  }

  /// What went wrong, when the console recognises it, with the way out.
  Widget? _trouble(ProjectRunState run, ProjectConsoleState console) {
    final t = context.l10n;
    final port = run.facts.trouble != ConsoleTrouble.portBusy || run.running
        ? null
        : run.lines.map((l) => portTakenIn(l.text)).nonNulls.lastOrNull;
    final (String text, String action, VoidCallback? go)? shown = switch (run
        .facts
        .trouble) {
      ConsoleTrouble.packagesMissing => (
        t.conTroublePackages,
        t.conInstallRestart,
        console.changingPackages ? null : () => unawaited(_installAndRestart()),
      ),
      // A server that found another port by itself is fine.
      ConsoleTrouble.portBusy when !run.running => (
        t.conTroublePort,
        port == null ? t.conRestart : t.conFreePort,
        () => unawaited(port == null ? _run.restart() : _freePort(port)),
      ),
      ConsoleTrouble.toolMissing => (
        t.conTroubleTool(run.facts.missingTool ?? ''),
        t.conSeeSdk,
        () => _show(ConsoleTab.sdk),
      ),
      _ => null,
    };
    if (shown == null) return null;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      padding: const EdgeInsets.fromLTRB(10, 2, 4, 2),
      decoration: BoxDecoration(
        color: const Color(0xFF241019),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ConsoleInk.error.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 16, color: ConsoleInk.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              shown.$1,
              style: const TextStyle(color: ConsoleInk.text, fontSize: 12.5),
            ),
          ),
          TextButton(
            key: const ValueKey('console.trouble'),
            style: TextButton.styleFrom(
              foregroundColor: ConsoleInk.orange,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: shown.$3,
            child: Text(shown.$2, style: const TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }
}

/// Where a command is typed, with the ready ones beside it.
class ConsolePrompt extends ConsumerStatefulWidget {
  final String projectPath;
  final void Function(String command, {String? title}) onSend;

  const ConsolePrompt({
    super.key,
    required this.projectPath,
    required this.onSend,
  });

  @override
  ConsumerState<ConsolePrompt> createState() => _ConsolePromptState();
}

class _ConsolePromptState extends ConsumerState<ConsolePrompt> {
  final _text = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _onKey);
  int? _at;
  bool _over = false;

  List<String> get _past =>
      ref.read(projectConsoleProvider(widget.projectPath).notifier).typed;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Puts [command] here, ready to be changed.
  void type(String command) {
    _text.value = TextEditingValue(
      text: command,
      selection: TextSelection.collapsed(offset: command.length),
    );
    _focus.requestFocus();
  }

  /// Writes [text] where the cursor is, over what is selected.
  void insert(String text) {
    final value = _text.value;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _text.value = TextEditingValue(
      text: value.text.replaceRange(at.start, at.end, text),
      selection: TextSelection.collapsed(offset: at.start + text.length),
    );
    _focus.requestFocus();
  }

  Future<void> paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trimRight() ?? '';
    if (mounted && text.isNotEmpty) insert(text);
  }

  /// ↑ and ↓ bring back what was typed, like in every terminal; Shift+Enter
  /// goes to a new line, Esc empties the field.
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // With its menu open, Esc is the menu's.
    if (key == LogicalKeyboardKey.escape &&
        _text.text.isNotEmpty &&
        !ConsoleSelectionMenu.shown) {
      _text.clear();
      _at = null;
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter &&
        HardwareKeyboard.instance.isShiftPressed) {
      insert('\n');
      return KeyEventResult.handled;
    }
    final step = switch (key) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    final past = _past;
    // Inside more lines the arrows move the cursor.
    if (step == 0 || past.isEmpty || _text.text.contains('\n')) {
      return KeyEventResult.ignored;
    }
    final at = ((_at ?? past.length) + step).clamp(0, past.length);
    type(at == past.length ? '' : past[at]);
    _at = at;
    return KeyEventResult.handled;
  }

  void _send(String typed, {String? title}) {
    final command = typed.trim();
    if (command.isEmpty) return;
    _at = null;
    _text.clear();
    widget.onSend(command, title: title);
    _focus.requestFocus();
  }

  void _dropped(DropDoneDetails details) {
    setState(() => _over = false);
    if (details.files.isEmpty) return;
    final paths = details.files.map((f) => shellQuote(f.path)).join(' ');
    final before = _text.text;
    insert('${before.isEmpty || before.endsWith(' ') ? '' : ' '}$paths ');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: _dropped,
      child: Container(
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.only(left: 12, right: 6),
        decoration: BoxDecoration(
          color: _over ? const Color(0xFF2A1B4D) : const Color(0xB3110A1E),
          border: Border(
            top: BorderSide(color: _over ? ConsoleInk.violet : ConsoleInk.line),
          ),
        ),
        child: Row(
          children: [
            Text(
              '›',
              style: ConsoleInk.mono.copyWith(
                color: ConsoleInk.orange,
                fontSize: 16,
                height: 1,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('console.prompt'),
                controller: _text,
                focusNode: _focus,
                style: ConsoleInk.mono,
                cursorColor: ConsoleInk.orange,
                cursorWidth: 7,
                autocorrect: false,
                enableSuggestions: false,
                // A pasted script keeps its lines: on one line «cd web» and
                // «npm test» became one command.
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.send,
                contextMenuBuilder: consoleFieldMenu,
                onChanged: (_) => _at = null,
                decoration: InputDecoration.collapsed(
                  hintText: t.conPromptHint,
                  hintStyle: ConsoleInk.mono.copyWith(color: ConsoleInk.dim),
                ),
                onSubmitted: _send,
              ),
            ),
            PopupMenuButton<QuickCommand>(
              key: const ValueKey('console.quick'),
              tooltip: t.conQuick,
              color: ConsoleInk.raised,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
                side: BorderSide(
                  color: ConsoleInk.violet.withValues(alpha: 0.45),
                ),
              ),
              constraints: const BoxConstraints(
                maxHeight: 380,
                minWidth: 220,
                maxWidth: 420,
              ),
              icon: const Icon(
                Icons.playlist_play,
                size: 19,
                color: ConsoleInk.violet,
              ),
              padding: EdgeInsets.zero,
              onSelected: (c) => _send(c.command, title: c.label),
              itemBuilder: (context) {
                final ready = readyCommands(ref, widget.projectPath);
                return [
                  if (ready.isEmpty)
                    PopupMenuItem(enabled: false, child: Text(t.conQuick)),
                  for (final c in ready)
                    PopupMenuItem(
                      value: c,
                      height: 34,
                      child: Text.rich(
                        TextSpan(
                          text: c.label,
                          children: [
                            if (c.command != c.label)
                              TextSpan(
                                text: '   ${c.command}',
                                style: const TextStyle(color: ConsoleInk.dim),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ConsoleInk.mono.copyWith(fontSize: 12.5),
                      ),
                    ),
                ];
              },
            ),
            ConsoleButton(
              Icons.keyboard_return,
              t.conRunCommand,
              () => _send(_text.text),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  final bool lit;
  const _Dot({required this.color, required this.lit});

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      boxShadow: lit
          ? [BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 8)]
          : null,
    ),
  );
}

/// One fact of the bar, in a colour of its own.
class _Pill extends StatelessWidget {
  final Color color;
  final IconData? icon;
  final Widget? leading;
  final String text;
  final String? hint;
  final bool strong;

  const _Pill({
    required this.color,
    required this.text,
    this.icon,
    this.leading,
    this.hint,
    this.strong = false,
  });

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?leading,
          if (icon != null) Icon(icon, size: 13, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
    return hint == null ? pill : Tooltip(message: hint, child: pill);
  }
}

/// A tab of the console: lit from violet to orange when chosen.
class _TabPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;
  final int count;
  final Color? countColor;
  final VoidCallback onTap;

  const _TabPill({
    super.key,
    required this.icon,
    required this.label,
    required this.on,
    required this.onTap,
    this.count = 0,
    this.countColor,
  });

  static const _radius = BorderRadius.all(Radius.circular(6));

  @override
  Widget build(BuildContext context) => Semantics(
    selected: on,
    child: AnimatedContainer(
      duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        borderRadius: _radius,
        gradient: LinearGradient(
          colors: on
              ? const [Color(0xFF5B35B5), Color(0xFFA2502F)]
              : const [Color(0x005B35B5), Color(0x00A2502F)],
        ),
        boxShadow: [
          if (on) const BoxShadow(color: Color(0x557D44F1), blurRadius: 12),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: _radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            child: Row(
              children: [
                Icon(icon, size: 14, color: on ? Colors.white : ConsoleInk.dim),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.25,
                    color: on ? Colors.white : ConsoleInk.dim,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                if (count > 0)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: countColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '$count',
                      style: const TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: ConsoleInk.night,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A task is running: a ring, still when animations are off.
class _Working extends StatelessWidget {
  const _Working();

  @override
  Widget build(BuildContext context) => CircularProgressIndicator(
    strokeWidth: 2,
    color: ConsoleInk.violet,
    value: (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? 0.7 : null,
  );
}

/// A small button of the console, always with its name.
class ConsoleButton extends StatelessWidget {
  final IconData icon;
  final String name;
  final VoidCallback? onTap;
  final Color color;
  final double size;
  final double box;
  final bool? selected;

  const ConsoleButton(
    this.icon,
    this.name,
    this.onTap, {
    super.key,
    this.color = ConsoleInk.violet,
    this.size = 18,
    this.box = 30,
    this.selected,
  });

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(
      icon,
      size: size,
      color: onTap == null ? ConsoleInk.line : color,
    ),
    isSelected: selected,
    tooltip: name,
    onPressed: onTap,
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: Size.square(box),
      maximumSize: Size.square(box),
    ),
    constraints: BoxConstraints.tightFor(width: box, height: box),
  );
}

/// A one-line field of the console.
class ConsoleField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final IconData? icon;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  const ConsoleField({
    super.key,
    required this.controller,
    required this.hint,
    this.icon,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(7),
      borderSide: const BorderSide(color: ConsoleInk.line),
    );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      contextMenuBuilder: consoleFieldMenu,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: const TextStyle(color: ConsoleInk.text, fontSize: 12.5),
      cursorColor: ConsoleInk.orange,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: ConsoleInk.raised,
        hintText: hint,
        hintStyle: const TextStyle(color: ConsoleInk.dim, fontSize: 12.5),
        prefixIcon: icon == null
            ? null
            : Icon(icon, size: 15, color: ConsoleInk.dim),
        prefixIconConstraints: const BoxConstraints(minWidth: 28),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: ConsoleInk.violet),
        ),
      ),
    );
  }
}
