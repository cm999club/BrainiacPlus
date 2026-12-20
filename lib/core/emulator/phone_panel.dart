import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_icons.dart';
import '../theme/glassmorphism.dart';
import '../../features/dashboard/widgets/hud/hud_theme.dart';
import 'phone_device.dart';
import 'phone_input.dart';
import 'phone_panel_providers.dart';
import 'phone_panel_tabs.dart';
import 'phone_screen_source.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

export 'phone_panel_providers.dart';

/// The tabs of the «Telefono» panel. Only the shown tab is built: the mirror
/// of the Schermo tab exists while that tab is on screen and nothing else.
enum PhoneTab {
  screen('Schermo', Icons.smartphone_rounded),
  app('App', AppIcons.apps),
  file('File', AppIcons.file),
  info('Info', Icons.info_outline),
  commands('Comandi', AppIcons.terminal);

  const PhoneTab(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// The panel of one physical phone, reached from the Emulatore card: the
/// screen (mirror, touch, keys), apps, files, info and the destructive
/// commands, each behind its tab. [onClose] goes back to the card; closing
/// the panel stops the mirror.
class PhonePanel extends ConsumerStatefulWidget {
  final PhoneDevice phone;
  final PhoneTab initialTab;
  final VoidCallback? onClose;

  const PhonePanel({
    super.key,
    required this.phone,
    this.initialTab = PhoneTab.screen,
    this.onClose,
  });

  @override
  ConsumerState<PhonePanel> createState() => _PhonePanelState();
}

class _PhonePanelState extends ConsumerState<PhonePanel> {
  late PhoneTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final phone = widget.phone;
    final muted = TextStyle(color: Colors.white.withValues(alpha: 0.7));
    return GlassCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(AppIcons.smartphone, size: 18, color: HudTheme.ok),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  phone.label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  key: const ValueKey('phone-panel.close'),
                  tooltip: context.l10n.ppClosePanel,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(AppIcons.close, size: 18),
                  color: Colors.white,
                  onPressed: widget.onClose,
                ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(context.l10n.emSerial(phone.serial), style: muted),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in PhoneTab.values)
                ChoiceChip(
                  key: ValueKey('phone-panel.tab.${t.name}'),
                  avatar: Icon(t.icon, size: 16),
                  label: Text(context.l10n.paTab(t.name)),
                  selected: _tab == t,
                  onSelected: (_) => setState(() => _tab = t),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(child: _body(phone)),
        ],
      ),
    );
  }

  Widget _body(PhoneDevice phone) => switch (_tab) {
    PhoneTab.screen => _MirrorTab(phone: phone),
    PhoneTab.app => PhoneAppsTab(phone: phone),
    PhoneTab.file => PhoneFileTab(phone: phone),
    PhoneTab.info => PhoneInfoTab(phone: phone),
    PhoneTab.commands => PhoneCommandsTab(phone: phone),
  };
}

/// The Schermo tab: the phone's picture, touch on it, and the system keys.
/// It owns the [PhoneScreenSource], so the mirror starts when this tab is
/// built and stops when it is left or the panel closes.
class _MirrorTab extends ConsumerStatefulWidget {
  final PhoneDevice phone;

  const _MirrorTab({required this.phone});

  @override
  ConsumerState<_MirrorTab> createState() => _MirrorTabState();
}

/// A pointer that moves less than this many logical pixels is a tap.
const _tapSlop = 12.0;

class _MirrorTabState extends ConsumerState<_MirrorTab> {
  late final PhoneScreenSource _source;
  late final PhoneInput _input;
  final _pictureKey = GlobalKey();
  final _text = TextEditingController();
  Offset? _downAt;

  /// The size of the last frame: when it changes (the phone turned), the
  /// screen size read for the touch mapping is stale and is read again.
  Size? _frameSize;

  @override
  void initState() {
    super.initState();
    _source = ref.read(phoneScreenSourceProvider)(widget.phone.serial);
    _input = PhoneInput(
      serial: widget.phone.serial,
      run: ref.read(phoneAdbRunProvider),
    );
    _source.frames.addListener(_onFrame);
    _source.start();
  }

  @override
  void dispose() {
    _source.frames.removeListener(_onFrame);
    _source.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFrame() {
    final image = _source.frames.value;
    if (image == null) return;
    final size = Size(image.width.toDouble(), image.height.toDouble());
    if (size != _frameSize) {
      _frameSize = size;
      _input.forgetScreenSize();
    }
  }

  void _release(Offset up) {
    final from = _downAt;
    _downAt = null;
    final picture = _pictureKey.currentContext?.size;
    if (from == null || picture == null) return;
    if ((up - from).distance < _tapSlop) {
      unawaited(_input.tapOnPanel(from, picture));
    } else {
      unawaited(
        _input.swipeOnPanel(
          from,
          up,
          picture,
          const Duration(milliseconds: 300),
        ),
      );
    }
  }

  void _sendText() {
    final text = _text.text;
    if (text.isEmpty) return;
    _text.clear();
    unawaited(_input.text(text));
  }

  @override
  Widget build(BuildContext context) {
    Widget sysKey(IconData icon, String tip, PhoneKey k) => IconButton(
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 20),
      color: Colors.white.withValues(alpha: 0.85),
      onPressed: () => unawaited(_input.key(k)),
    );
    return Column(
      children: [
        Expanded(
          child: Center(
            child: ValueListenableBuilder<ui.Image?>(
              valueListenable: _source.frames,
              builder: (context, image, _) {
                if (image == null) {
                  return const CircularProgressIndicator(strokeWidth: 2);
                }
                return AspectRatio(
                  aspectRatio: image.width / image.height,
                  child: Listener(
                    key: _pictureKey,
                    onPointerDown: (e) => _downAt = e.localPosition,
                    onPointerUp: (e) => _release(e.localPosition),
                    onPointerCancel: (_) => _downAt = null,
                    child: RawImage(image: image, fit: BoxFit.fill),
                  ),
                );
              },
            ),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            sysKey(AppIcons.arrowBack, 'Indietro', PhoneKey.back),
            sysKey(AppIcons.home, 'Home', PhoneKey.home),
            sysKey(AppIcons.apps, 'App recenti', PhoneKey.appSwitch),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('phone-mirror.text'),
                controller: _text,
                onSubmitted: (_) => _sendText(),
                decoration: InputDecoration(
                  hintText: context.l10n.ppTypeHint,
                  isDense: true,
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('phone-mirror.send'),
              tooltip: context.l10n.ppSendText,
              icon: const Icon(AppIcons.send, size: 18),
              color: Colors.white,
              onPressed: _sendText,
            ),
          ],
        ),
      ],
    );
  }
}
