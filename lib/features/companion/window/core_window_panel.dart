import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../routes/app_routes.dart';
import '../../dashboard/control_center/control_center_wire.dart';
import '../companion_frame.dart';
import 'core_painter.dart';
import 'core_window_frame.dart';
import 'core_window_layout.dart';

/// The Core's panel in its own window: same pieces, words and colours as
/// the GNOME one (`core_panel.js` and `stylesheet.css` of the extension).
/// It opens over any wallpaper, so its glass is dark whatever the theme.

const _ink = Color(0xFFF4F2FB);
const _soft = Color(0xFFD5CDEE);
const _faint = Color(0xFFBFB4DE);
const _lilac = Color(0xFFCDBBFF);
const _ember = Color(0xFFC8461A);
const _emberEdge = Color(0xFFFF9A62);

/// Sends one of [ControlAction] with its arguments.
typedef CoreAct = void Function(String name, [Map<String, Object?> args]);

enum CorePanelView { notices, talk }

TextStyle _style(
  double size, {
  Color color = _ink,
  FontWeight weight = FontWeight.w400,
}) => TextStyle(fontSize: size, color: color, fontWeight: weight, height: 1.35);

class _Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final double padding;
  const _Glass({required this.child, this.radius = 22, this.padding = 14});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xF73A266C), Color(0xF7180C30)],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0x73C4AAFF)),
    ),
    child: Padding(padding: EdgeInsets.all(padding), child: child),
  );
}

class _IconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double size;
  final bool first;

  const _IconButton(
    this.icon,
    this.label,
    this.onTap, {
    super.key,
    this.size = 32,
    this.first = false,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Material(
      color: first
          ? _ember
          : size < 30
          ? Colors.transparent
          : const Color(0x14FFFFFF),
      shape: CircleBorder(
        side: BorderSide(color: first ? _emberEdge : Colors.transparent),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox.square(
          dimension: size,
          child: Icon(icon, size: 16, color: _ink),
        ),
      ),
    ),
  );
}

class _WordButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool first;
  const _WordButton(this.label, this.onTap, {this.first = false});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Material(
      color: first ? _ember : const Color(0x17FFFFFF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: first ? _emberEdge : const Color(0x3DFFFFFF)),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: _style(12, weight: FontWeight.w700),
          ),
        ),
      ),
    ),
  );
}

/// One notice: its sign, what it is, and what can be done about it.
class _NoticeRow extends StatelessWidget {
  final CoreFrameNotice notice;
  final String Function(String) words;
  final CoreAct onAct;
  const _NoticeRow(this.notice, this.words, this.onAct, {super.key});

  @override
  Widget build(BuildContext context) {
    final (icon, tone) = switch (notice.kind) {
      'ask' => (AppIcons.question, coreAccentOf(CompanionMood.ask)),
      'failed' => (AppIcons.warning, coreAccentOf(CompanionMood.failed)),
      'update' => (AppIcons.download, coreAccentOf(CompanionMood.thinking)),
      _ => (AppIcons.check, coreAccentOf(CompanionMood.done)),
    };
    final request = notice.request;
    final options = request == null ? const <String>[] : notice.options;
    final approve = notice.approve;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: const Color(0x12FFFFFF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tone),
          ),
          child: Icon(icon, size: 16, color: tone),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                notice.head,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _style(11, color: _faint),
              ),
              Text(notice.title, style: _style(13, weight: FontWeight.w700)),
              if (approve != null) ...[
                const SizedBox(height: 6),
                _ApprovalText(approve),
              ],
              if (notice.detail.isNotEmpty)
                Text(notice.detail, style: _style(13, color: _soft)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (approve != null) _ApprovalButtons(approve, onAct),
                  for (final o in options)
                    _WordButton(
                      o,
                      () => onAct(ControlAction.coreAnswer, {
                        'request': request,
                        'option': o,
                      }),
                    ),
                  // What cannot be decided here has only this.
                  if (notice.act.isNotEmpty)
                    _WordButton(
                      notice.act,
                      () => onAct(ControlAction.coreOpenNotice, {
                        'id': notice.id,
                      }),
                      first: notice.waits && options.isEmpty && approve == null,
                    ),
                ],
              ),
            ],
          ),
        ),
        if (!notice.waits)
          _IconButton(
            AppIcons.check,
            words('read'),
            () => onAct(ControlAction.coreRead, {'id': notice.id}),
            size: 26,
          ),
      ],
    );
  }
}

/// What leaves, whole: long, it scrolls in its box, and the box shows there
/// is more.
class _ApprovalText extends StatefulWidget {
  final CoreFrameApproval approve;
  const _ApprovalText(this.approve);

  @override
  State<_ApprovalText> createState() => _ApprovalTextState();
}

class _ApprovalTextState extends State<_ApprovalText> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        constraints: const BoxConstraints(maxHeight: 150),
        decoration: BoxDecoration(
          color: const Color(0x8C0A0518),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(widget.approve.text, style: _style(13)),
          ),
        ),
      ),
      if (widget.approve.note.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(widget.approve.note, style: _style(11.5, color: _faint)),
      ],
    ],
  );
}

/// Under a card that has just come, a click meant for something else must
/// not decide.
const kCoreArmDelay = Duration(milliseconds: 800);

class _ApprovalButtons extends StatefulWidget {
  final CoreFrameApproval approve;
  final CoreAct onAct;
  const _ApprovalButtons(this.approve, this.onAct);

  @override
  State<_ApprovalButtons> createState() => _ApprovalButtonsState();
}

class _ApprovalButtonsState extends State<_ApprovalButtons> {
  bool _armed = false;
  late final Timer _arm;

  @override
  void initState() {
    super.initState();
    _arm = Timer(kCoreArmDelay, () => setState(() => _armed = true));
  }

  @override
  void dispose() {
    _arm.cancel();
    super.dispose();
  }

  VoidCallback? _say(bool yes) => !_armed
      ? null
      : () => widget.onAct(ControlAction.coreVerdict, {
          'request': widget.approve.request,
          'yes': yes,
          'title': widget.approve.title,
          'text': widget.approve.text,
        });

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: _armed ? 1 : 0.6,
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _WordButton(widget.approve.yes, _say(true), first: true),
        _WordButton(widget.approve.no, _say(false)),
      ],
    ),
  );
}

/// A new notice beside the closed Core.
class CoreNoticeCard extends StatelessWidget {
  final CoreFrameNotice notice;
  final String Function(String) words;
  final CoreAct onAct;

  /// Puts an approval aside: it stays in the panel, and counted.
  final VoidCallback? onLater;

  const CoreNoticeCard({
    super.key,
    required this.notice,
    required this.words,
    required this.onAct,
    this.onLater,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    width: kCorePopWidth,
    child: _Glass(
      radius: 18,
      padding: 12,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _NoticeRow(notice, words, onAct, key: ValueKey(notice.id)),
          ),
          if (onLater case final later?)
            _IconButton(AppIcons.close, words('later'), later, size: 26),
        ],
      ),
    ),
  );
}

/// The words of the moment, while the panel is closed.
class CoreCaption extends StatelessWidget {
  final String text;
  final Color accent;
  const CoreCaption({super.key, required this.text, required this.accent});

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 260),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xE0140E28),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: accent),
    ),
    child: Text(text, style: _style(13)),
  );
}

/// The menu of the right click.
class CoreMenuCard extends StatelessWidget {
  final List<(String, VoidCallback)> items;
  const CoreMenuCard({super.key, required this.items});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 240,
    child: _Glass(
      radius: 16,
      padding: 6,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (label, run) in items)
              InkWell(
                onTap: run,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Text(label, style: _style(13)),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Under her feet: the state in words and what can be done now.
class CoreBar extends StatelessWidget {
  final CoreFrame frame;
  final bool panelOpen;
  final CoreAct onAct;
  final VoidCallback onClose;
  const CoreBar({
    super.key,
    required this.frame,
    required this.panelOpen,
    required this.onAct,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final route = frame.route;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xE6140E28),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0x29FFFFFF)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: coreAccentOf(frame.mood),
              ),
            ),
            Flexible(
              child: Text(
                frame.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _style(13, weight: FontWeight.w700),
              ),
            ),
            if (frame.stoppable)
              _IconButton(
                AppIcons.stop,
                frame.word('stop'),
                () => onAct(ControlAction.coreStop),
              )
            else if (!panelOpen)
              _IconButton(
                AppIcons.mic,
                frame.word('talk'),
                () => onAct(ControlAction.coreTalk),
              ),
            if (route != null)
              _IconButton(
                AppIcons.list,
                frame.word('agents'),
                () => onAct(ControlAction.openRoute, {'route': route}),
              ),
            _IconButton(AppIcons.chevronDown, frame.word('close'), onClose),
          ],
        ),
      ),
    );
  }
}

/// The notices or the conversation, with the field to write in under both.
class CoreWindowPanel extends StatefulWidget {
  final CoreFrame frame;
  final CorePanelView view;
  final bool quiet;
  final FocusNode field;
  final ValueChanged<CorePanelView> onView;
  final VoidCallback onQuiet;
  final CoreAct onAct;

  const CoreWindowPanel({
    super.key,
    required this.frame,
    required this.view,
    required this.quiet,
    required this.field,
    required this.onView,
    required this.onQuiet,
    required this.onAct,
  });

  @override
  State<CoreWindowPanel> createState() => _CoreWindowPanelState();
}

class _CoreWindowPanelState extends State<CoreWindowPanel> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _write() {
    final words = _words.text.trim();
    if (words.isEmpty) return;
    widget.onAct(ControlAction.coreSay, {'text': words});
    _words.clear();
    widget.field.requestFocus();
    widget.onView(CorePanelView.talk);
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.frame;
    final talk = widget.view == CorePanelView.talk;
    final caption = f.caption;
    final head = caption == null
        ? ''
        : caption.substring(0, caption.length < 40 ? caption.length : 40);
    // Said, and not already in the conversation above.
    final said =
        caption != null &&
        !(talk && f.talk.any((l) => l.text.startsWith(head)));
    return _Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Text(
                  f.word(talk ? 'with' : 'notices'),
                  style: _style(17, weight: FontWeight.w700),
                ),
              ),
              if (!talk && f.notices.any((n) => !n.waits))
                _IconButton(
                  AppIcons.check,
                  f.word('readAll'),
                  () => widget.onAct(ControlAction.coreRead),
                ),
              if (!talk)
                _IconButton(
                  widget.quiet
                      ? AppIcons.notificationsOff
                      : AppIcons.notifications,
                  f.word(widget.quiet ? 'unmute' : 'mute'),
                  widget.onQuiet,
                ),
              _IconButton(
                key: const ValueKey('core.window.view'),
                talk ? AppIcons.notifications : AppIcons.chat,
                f.word(talk ? 'notices' : 'with'),
                () => widget.onView(
                  talk ? CorePanelView.notices : CorePanelView.talk,
                ),
              ),
            ],
          ),
          Expanded(child: talk ? _talk(f) : _notices(f)),
          if (said)
            Text(
              caption,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: _style(13, color: const Color(0xFFFFD9C2)),
            ),
          if (!talk)
            Row(
              spacing: 8,
              children: [
                for (final (id, action, args) in const [
                  (
                    'project',
                    ControlAction.coreNewProject,
                    <String, Object?>{},
                  ),
                  ('newChat', ControlAction.coreNewChat, <String, Object?>{}),
                  (
                    'work',
                    ControlAction.openRoute,
                    {'route': AppRoutes.agentRuns},
                  ),
                ])
                  Expanded(
                    child: _WordButton(
                      f.word(id),
                      () => widget.onAct(action, args),
                    ),
                  ),
              ],
            ),
          _writing(f),
        ],
      ),
    );
  }

  Widget _writing(CoreFrame f) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xBF0A0518),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0x33FFFFFF)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(6),
      child: Row(
        spacing: 6,
        children: [
          _IconButton(AppIcons.mic, f.word('talk'), () {
            widget.onView(CorePanelView.talk);
            widget.onAct(ControlAction.coreTalk);
          }),
          Expanded(
            child: TextField(
              controller: _words,
              focusNode: widget.field,
              maxLength: 4000,
              onSubmitted: (_) => _write(),
              style: _style(13),
              cursorColor: _emberEdge,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                border: InputBorder.none,
                hintText: f.stoppable ? f.label : f.word('hint'),
                hintStyle: _style(13, color: _faint),
              ),
            ),
          ),
          f.stoppable
              ? _IconButton(
                  AppIcons.stop,
                  f.word('stop'),
                  () => widget.onAct(ControlAction.coreStop),
                  first: true,
                )
              : _IconButton(
                  AppIcons.arrowUp,
                  f.word('send'),
                  _write,
                  first: true,
                ),
        ],
      ),
    ),
  );

  Widget _notices(CoreFrame f) {
    if (f.notices.isEmpty) return _nothing(f.word('none'));
    final waiting = f.notices.where((n) => n.waits).toList();
    final news = f.notices.where((n) => !n.waits).toList();
    return ListView(
      padding: const EdgeInsets.only(right: 8),
      children: [
        for (final (head, some) in [
          (f.word('waiting'), waiting),
          (f.word('news'), news),
        ])
          if (some.isNotEmpty) ...[
            Text(
              head,
              style: _style(12, color: _lilac, weight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            for (final n in some) ...[
              // Another list, another row under the pointer: the buttons
              // of an approval start waiting again.
              _NoticeRow(
                n,
                f.word,
                widget.onAct,
                key: ValueKey('${n.id}/${f.notices.map((x) => x.id).join()}'),
              ),
              const SizedBox(height: 10),
            ],
          ],
      ],
    );
  }

  Widget _talk(CoreFrame f) {
    if (f.talk.isEmpty) return _nothing(f.word('silence'));
    return Align(
      alignment: Alignment.topCenter,
      child: ListView(
        // The last words are the ones to read.
        reverse: true,
        shrinkWrap: true,
        children: [
          for (final l in f.talk.reversed)
            Align(
              alignment: l.you ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                margin: EdgeInsets.only(
                  bottom: 10,
                  left: l.you ? 48 : 0,
                  right: l.you ? 0 : 32,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: l.you
                      ? const Color(0xFFB23F17)
                      : const Color(0x1AFFFFFF),
                  borderRadius: BorderRadius.circular(14),
                  border: l.you
                      ? null
                      : Border.all(color: const Color(0x24FFFFFF)),
                ),
                child: Text(l.text, style: _style(13)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _nothing(String words) => Align(
    alignment: Alignment.topLeft,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
      child: Text(words, style: _style(13, color: _soft)),
    ),
  );
}
