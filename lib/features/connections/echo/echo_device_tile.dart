import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/echo/echo_link.dart';
import '../../../core/echo/echo_models.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import 'echo_art.dart';
import 'echo_grid.dart' show echoFlushButton;
import 'echo_hub.dart';

/// One linked Echo: where it stands, its volume, its microphone and its
/// wake words.
class EchoDeviceTile extends ConsumerStatefulWidget {
  const EchoDeviceTile({
    super.key,
    required this.entry,
    required this.onForget,
    required this.onOpen,
  });

  final EchoEntry entry;
  final VoidCallback onForget;
  final ValueChanged<Uri> onOpen;

  @override
  ConsumerState<EchoDeviceTile> createState() => _EchoDeviceTileState();
}

class _EchoDeviceTileState extends ConsumerState<EchoDeviceTile> {
  final _name = TextEditingController();
  bool _renaming = false;

  /// The slider while it is dragged: the Echo hears only the last place.
  double? _dragged;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _rename() {
    unawaited(
      ref
          .read(echoHubProvider.notifier)
          .rename(widget.entry.device.id, _name.text),
    );
    setState(() => _renaming = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final e = widget.entry, s = e.status, id = e.device.id;
    final hub = ref.read(echoHubProvider.notifier);
    final (String line, Color tone, Color? glow) = switch (e.link) {
      EchoLinkState.connecting => (
        t.echoConnecting,
        GlassInk.warn,
        EchoGlow.waiting,
      ),
      EchoLinkState.offline => (t.echoOffline, GlassInk.warn, null),
      EchoLinkState.wrongKey => (t.echoWrongKey, GlassInk.danger, null),
      EchoLinkState.online => (
        switch (s.phase) {
          EchoPhase.idle => t.echoOnline,
          EchoPhase.listening => t.echoListening,
          EchoPhase.thinking => t.echoThinking,
        },
        GlassInk.done,
        // The colours of the ring on the Echo itself.
        s.muted ?? false
            ? EchoGlow.muted
            : s.phase == EchoPhase.idle
            ? EchoGlow.ready
            : EchoGlow.listening,
      ),
    };
    final model = echoModelOf(e.device.model);
    final volume = _dragged ?? s.volume;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_renaming)
          TextField(
            key: ValueKey('echo.name.$id'),
            controller: _name,
            autofocus: true,
            maxLength: 60,
            onSubmitted: (_) => _rename(),
            decoration: const InputDecoration(isDense: true, counterText: ''),
          )
        else
          Text(
            e.device.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        const SizedBox(height: 4),
        Text(
          line,
          key: ValueKey('echo.state.$id'),
          style: TextStyle(
            color: tone,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          [
            if (model != null)
              model.name
            else if (e.device.model.isNotEmpty)
              e.device.model,
            e.device.host,
            if (s.version.isNotEmpty) 'hassmic ${s.version}',
          ].join(' · '),
          style: TextStyle(color: GlassInk.soft, fontSize: 12),
        ),
      ],
    );
    return GlassTile(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              EchoArt(
                shape: model?.shape ?? EchoShape.fabricPuck,
                codename: model?.codename ?? '',
                glow: glow,
                height: 84,
              ),
              const SizedBox(width: 14),
              Expanded(child: words),
            ],
          ),
          if (e.online && volume != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(AppIcons.speaker, size: 17, color: GlassInk.soft),
                  Expanded(
                    child: Slider(
                      key: ValueKey('echo.volume.$id'),
                      value: volume.clamp(0, 1).toDouble(),
                      divisions: 20,
                      label: '${t.echoVolume} ${(volume * 100).round()}%',
                      semanticFormatterCallback: (v) =>
                          '${t.echoVolume} ${(v * 100).round()}%',
                      onChanged: (v) => setState(() => _dragged = v),
                      onChangeEnd: (v) {
                        hub.setVolume(id, v);
                        setState(() => _dragged = null);
                      },
                    ),
                  ),
                  SizedBox(
                    width: 42,
                    child: ExcludeSemantics(
                      child: Text(
                        '${(volume * 100).round()}%',
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (e.online && s.muted != null)
            MergeSemantics(
              child: Row(
                children: [
                  Icon(
                    s.muted! ? AppIcons.micOff : AppIcons.mic,
                    size: 17,
                    color: s.muted! ? GlassInk.danger : GlassInk.soft,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      t.echoMic,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                  Switch(
                    key: ValueKey('echo.mic.$id'),
                    value: !s.muted!,
                    onChanged: (on) => hub.setMuted(id, !on),
                  ),
                ],
              ),
            ),
          if (e.online && s.wakeWords.length > 1) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  t.echoWakeWords,
                  style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
                ),
                for (final w in s.wakeWords)
                  FilterChip(
                    key: ValueKey('echo.wake.$id.${w.id}'),
                    label: Text(w.name),
                    selected: s.activeWakeWords.contains(w.id),
                    onSelected: (on) => hub.setWakeWords(
                      id,
                      pickWakeWords(
                        s.activeWakeWords,
                        w.id,
                        on,
                        s.maxWakeWords,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            children: [
              if (e.online) ...[
                _action(
                  'identify',
                  AppIcons.locate,
                  t.echoIdentify,
                  () => hub.identify(id),
                ),
                _action(
                  'web',
                  AppIcons.settings,
                  t.echoSettings,
                  () => widget.onOpen(
                    Uri(
                      scheme: 'http',
                      host: e.device.host,
                      port: s.webPort,
                      path: '/',
                    ),
                  ),
                ),
              ] else if (e.link != EchoLinkState.connecting)
                _action(
                  'retry',
                  AppIcons.refresh,
                  t.echoRetry,
                  () => hub.retry(id),
                ),
              _action(
                'rename',
                _renaming ? AppIcons.check : AppIcons.edit,
                t.echoRename,
                _renaming
                    ? _rename
                    : () => setState(() {
                        _name.text = e.device.name;
                        _renaming = true;
                      }),
              ),
              _action('forget', AppIcons.unlink, t.echoForget, widget.onForget),
            ],
          ),
        ],
      ),
    );
  }

  Widget _action(
    String key,
    IconData icon,
    String label,
    VoidCallback onPressed,
  ) => TextButton.icon(
    key: ValueKey('echo.$key.${widget.entry.device.id}'),
    style: echoFlushButton,
    onPressed: onPressed,
    icon: Icon(icon, size: 15),
    label: Text(label),
  );
}

/// The wake words after a click on [id]: at least one stays (an Echo has no
/// way to listen for none), and past [most] the oldest choice makes room.
List<String> pickWakeWords(List<String> active, String id, bool on, int most) {
  final next = [
    for (final a in active)
      if (a != id) a,
    if (on) id,
  ];
  if (next.isEmpty) return active;
  return next.length > most ? next.sublist(next.length - most) : next;
}
