import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/dashboard/widgets/hud/hud_theme.dart';
import '../theme/colors.dart';
import 'android_devices.dart';
import 'emulator_controller.dart';
import 'emulator_grpc_client.dart';
import 'emulator_wire.dart';
import 'phone_device.dart';
import 'phone_panel.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Opens the screen connection for the running emulator, or null when it
/// can't be reached. The token comes from the emulator's discovery file;
/// overridden in tests with a fake source.
final emulatorSourceFactoryProvider =
    Provider<EmulatorScreenSource? Function(EmulatorState)>((ref) {
      return (s) {
        final console = int.tryParse(s.serial?.split('-').last ?? '');
        if (console == null) return null;
        final found = findEmulatorDiscovery(consolePort: console);
        final port = found?.grpcPort ?? s.grpcPort;
        if (port == null) return null;
        return EmulatorGrpcClient(port: port, token: found?.token);
      };
    });

/// Device pixels for a point on the picture of the screen.
Offset toDevicePixels(Offset local, Size picture, Size device) => Offset(
  (local.dx / picture.width * device.width).clamp(0, device.width - 1),
  (local.dy / picture.height * device.height).clamp(0, device.height - 1),
);

/// W3C key names the emulator understands for keys that type nothing.
const _namedKeys = {
  'Enter': 'Enter',
  'Backspace': 'Backspace',
  'Tab': 'Tab',
  'Escape': 'Escape',
  'Delete': 'Delete',
  'Arrow Left': 'ArrowLeft',
  'Arrow Right': 'ArrowRight',
  'Arrow Up': 'ArrowUp',
  'Arrow Down': 'ArrowDown',
  'Home': 'Home',
  'End': 'End',
  'Page Up': 'PageUp',
  'Page Down': 'PageDown',
};

/// The Android emulator, inside BrainiacPlus: its screen streamed over
/// gRPC, mouse and touch as finger touches, the keyboard as key presses.
/// The same emulator in every project — this is a view of the app-wide
/// [emulatorProvider], not a device of its own.
class EmulatorScreen extends ConsumerStatefulWidget {
  const EmulatorScreen({super.key});

  @override
  ConsumerState<EmulatorScreen> createState() => _EmulatorScreenState();
}

class _EmulatorScreenState extends ConsumerState<EmulatorScreen> {
  EmulatorScreenSource? _source;
  StreamSubscription<EmulatorFrame>? _frames;
  String? _connectedSerial;
  ui.Image? _image;

  /// The device's real size in pixels (adb), for mapping touches. A frame
  /// is scaled, so its size only gives the aspect, kept in [_aspect].
  Size? _device;
  Size? _aspect;
  Size _requested = Size.zero;
  Timer? _resize;
  final _focus = FocusNode(debugLabel: 'emulator-screen');
  bool _down = false;

  /// The device whose tab the user picked; null follows the emulator on
  /// screen. [_adding]: the «Avvia» tab is open, the AVDs to start are shown.
  String? _selected;
  bool _adding = false;

  /// The «Telefono» panel of the physical phone on the card, when it is open.
  bool _phoneOpen = false;

  @override
  void initState() {
    super.initState();
    ref.read(emulatorProvider.notifier).refresh();
  }

  @override
  void dispose() {
    _disconnect();
    _resize?.cancel();
    _focus.dispose();
    _image?.dispose();
    super.dispose();
  }

  void _disconnect() {
    _frames?.cancel();
    _frames = null;
    _source?.close();
    _source = null;
    _connectedSerial = null;
  }

  Future<void> _connect(EmulatorState s, Size box) async {
    _disconnect();
    final source = ref.read(emulatorSourceFactoryProvider)(s);
    if (source == null) return;
    _source = source;
    _connectedSerial = s.serial;
    _device ??= await ref.read(emulatorProvider.notifier).screenSize();
    _subscribe(box);
  }

  void _subscribe(Size box) {
    final source = _source;
    if (source == null || box.isEmpty) return;
    _requested = box;
    _frames?.cancel();
    _frames = source
        .screen(width: box.width.round(), height: box.height.round())
        .listen(_onFrame, onError: (_) {});
  }

  void _onFrame(EmulatorFrame f) {
    ui.decodeImageFromPixels(
      f.pixels,
      f.width,
      f.height,
      ui.PixelFormat.rgba8888,
      (img) {
        if (!mounted) {
          img.dispose();
          return;
        }
        setState(() {
          _image?.dispose();
          _image = img;
          _aspect = Size(f.width.toDouble(), f.height.toDouble());
        });
      },
    );
  }

  /// Frames at the size they are shown (in physical pixels), re-asked when
  /// the panel is resized by more than 15% — not on every pixel of a drag.
  void _maybeResubscribe(Size box) {
    if (_source == null) return;
    final grew =
        (box.width - _requested.width).abs() > _requested.width * 0.15 ||
        (box.height - _requested.height).abs() > _requested.height * 0.15;
    if (!grew) return;
    _resize?.cancel();
    _resize = Timer(const Duration(milliseconds: 300), () => _subscribe(box));
  }

  void _touch(Offset local, Size picture, {required bool down}) {
    final device = _device;
    if (device == null) return;
    final p = toDevicePixels(local, picture, device);
    _source?.touch(p.dx.round(), p.dy.round(), down: down);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final named = _namedKeys[e.logicalKey.keyLabel];
    if (named != null) {
      _source?.key(key: named);
      return KeyEventResult.handled;
    }
    final ch = e.character;
    if (ch != null && ch.isNotEmpty && ch.codeUnitAt(0) >= 0x20) {
      _source?.key(text: ch);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(emulatorProvider);
    final devices =
        ref.watch(androidDevicesProvider).asData?.value ?? const <AdbDevice>[];
    final picked = _selected == null
        ? null
        : devices.where((d) => d.serial == _selected).firstOrNull;
    final showingEmulator =
        !_adding &&
        s.isOn &&
        (picked == null || (picked.isEmulator && picked.serial == s.serial));

    final Widget body;
    if (showingEmulator) {
      body = _emulatorView(s);
    } else {
      if (_source != null) _disconnect();
      // A ready physical phone has the «Telefono» panel one tap away; an
      // emulator never does (its picture is the gRPC screen above).
      final phone = picked == null || picked.isEmulator || !picked.ready
          ? null
          : readyPhones([picked]).firstOrNull;
      body = _adding
          ? _OffView(state: s)
          : phone != null && _phoneOpen
          ? PhonePanel(
              phone: phone,
              onClose: () => setState(() => _phoneOpen = false),
            )
          : picked != null && (!picked.isEmulator || !picked.ready)
          ? _DeviceCard(
              device: picked,
              onOpenPhone: phone == null
                  ? null
                  : () => setState(() => _phoneOpen = true),
            )
          : _OffView(state: s);
    }
    return Column(
      children: [
        _DeviceTabs(
          devices: devices,
          activeSerial: _adding ? null : (_selected ?? s.serial),
          adding: _adding,
          onPick: _pick,
          onAdd: () => setState(() => _adding = true),
        ),
        const SizedBox(height: 8),
        Expanded(child: body),
      ],
    );
  }

  /// A device tab was tapped: the panel goes to it. An emulator becomes the
  /// one on screen; a physical device shows its card.
  void _pick(AdbDevice d) {
    setState(() {
      _adding = false;
      _phoneOpen = false;
      _selected = d.serial;
    });
    if (d.isEmulator) ref.read(emulatorProvider.notifier).attach(d);
  }

  /// The picture and the system keys of the emulator on screen.
  Widget _emulatorView(EmulatorState s) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final device = _device ?? _aspect ?? const Size(1080, 2400);
              final scale = [
                c.maxWidth / device.width,
                c.maxHeight / device.height,
              ].reduce((a, b) => a < b ? a : b);
              final picture = Size(device.width * scale, device.height * scale);
              final box = Size(picture.width * dpr, picture.height * dpr);
              if (_connectedSerial != s.serial) {
                // First frame, or a different emulator: connect after this
                // build, at the size this layout gives.
                scheduleMicrotask(() {
                  if (mounted && _connectedSerial != s.serial) {
                    _connect(s, box);
                  }
                });
              } else {
                _maybeResubscribe(box);
              }
              return Center(
                child: Focus(
                  focusNode: _focus,
                  onKeyEvent: _onKey,
                  child: Listener(
                    onPointerDown: (e) {
                      _focus.requestFocus();
                      _down = true;
                      _touch(e.localPosition, picture, down: true);
                    },
                    onPointerMove: (e) {
                      if (_down) _touch(e.localPosition, picture, down: true);
                    },
                    onPointerUp: (e) {
                      _down = false;
                      _touch(e.localPosition, picture, down: false);
                    },
                    child: Container(
                      key: const ValueKey('emulator-picture'),
                      width: picture.width,
                      height: picture.height,
                      decoration: BoxDecoration(
                        color: Colors.black,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _image == null
                          ? const Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : RawImage(image: _image, fit: BoxFit.fill),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        _Toolbar(
          onKeyevent: ref.read(emulatorProvider.notifier).keyevent,
          onStop: () =>
              ref.read(emulatorProvider.notifier).stop(serial: s.serial),
        ),
      ],
    );
  }
}

class _Toolbar extends ConsumerWidget {
  final Future<void> Function(int) onKeyevent;
  final VoidCallback onStop;

  const _Toolbar({required this.onKeyevent, required this.onStop});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget b(IconData icon, String tip, VoidCallback onTap) => IconButton(
      tooltip: tip,
      onPressed: onTap,
      icon: Icon(icon, size: 20),
      color: Colors.white.withValues(alpha: 0.85),
      visualDensity: VisualDensity.compact,
    );
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        b(Icons.arrow_back, context.l10n.emBack, () => onKeyevent(4)),
        b(Icons.circle_outlined, 'Home', () => onKeyevent(3)),
        b(Icons.crop_square, context.l10n.emRecents, () => onKeyevent(187)),
        b(
          Icons.screen_rotation,
          context.l10n.emRotate,
          () => ref.read(emulatorProvider.notifier).rotate(),
        ),
        b(Icons.volume_down, context.l10n.emVolDown, () => onKeyevent(25)),
        b(Icons.volume_up, context.l10n.emVolUp, () => onKeyevent(24)),
        b(Icons.power_settings_new, context.l10n.emPower, () => onKeyevent(26)),
        b(Icons.power_off_outlined, context.l10n.emStopThis, onStop),
      ],
    );
  }
}

class _OffView extends ConsumerWidget {
  final EmulatorState state;

  const _OffView({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final muted = TextStyle(color: Colors.white.withValues(alpha: 0.7));
    if (state.phase == EmulatorPhase.booting) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2),
            const SizedBox(height: 12),
            Text(context.l10n.emBooting('${state.avd}'), style: muted),
          ],
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.smartphone_rounded, size: 40, color: Colors.white),
          const SizedBox(height: 12),
          if (state.message != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                state.message!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: HudTheme.danger),
              ),
            ),
          if (state.avds.isEmpty)
            Text(context.l10n.emNoAvd, style: muted)
          else
            for (final avd in state.avds)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FilledButton.icon(
                  onPressed: () =>
                      ref.read(emulatorProvider.notifier).start(avd),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(context.l10n.emStartAvd(avd)),
                  style: FilledButton.styleFrom(
                    backgroundColor: HudTheme.accent,
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// One tab per device the adb sees: each emulator (by its AVD name), the
/// phones and the rest; then «Avvia», which opens the AVDs to start another
/// emulator beside the others. Scrolls sideways when the panel is narrow.
class _DeviceTabs extends ConsumerWidget {
  final List<AdbDevice> devices;
  final String? activeSerial;
  final bool adding;
  final void Function(AdbDevice) onPick;
  final VoidCallback onAdd;

  const _DeviceTabs({
    required this.devices,
    required this.activeSerial,
    required this.adding,
    required this.onPick,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('emulator-device-tabs'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                for (final d in devices)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: _DeviceTab(
                      device: d,
                      selected: !adding && d.serial == activeSerial,
                      onTap: () => onPick(d),
                    ),
                  ),
                ChoiceChip(
                  key: const ValueKey('device-tab.add'),
                  avatar: const Icon(Icons.add, size: 16),
                  label: Text(context.l10n.emStart),
                  selected: adding,
                  onSelected: (_) => onAdd(),
                ),
              ],
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('device-tabs.refresh'),
          tooltip: context.l10n.emRefreshDevices,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.refresh, size: 18),
          onPressed: () {
            ref.invalidate(androidDevicesProvider);
            ref.read(emulatorProvider.notifier).refresh();
          },
        ),
      ],
    );
  }
}

class _DeviceTab extends ConsumerWidget {
  final AdbDevice device;
  final bool selected;
  final VoidCallback onTap;

  const _DeviceTab({
    required this.device,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(emulatorProvider).serial == device.serial;
    final avd = device.isEmulator
        ? ref.watch(emulatorAvdNameProvider(device.serial)).asData?.value
        : null;
    final name =
        avd ?? (on ? ref.read(emulatorProvider).avd : null) ?? device.label;
    final dot = device.ready
        ? AppColors.systemGreen
        : device.state == 'offline'
        ? AppColors.systemOrange
        : AppColors.systemRed;
    return ChoiceChip(
      key: ValueKey('device-tab.${device.serial}'),
      avatar: Icon(
        device.isEmulator
            ? Icons.developer_board_outlined
            : Icons.smartphone_rounded,
        size: 16,
      ),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(name),
          const SizedBox(width: 6),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
        ],
      ),
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }
}

/// A device that has no picture here (a phone, or one not ready): what adb
/// knows of it, and what can be done with it.
class _DeviceCard extends StatelessWidget {
  final AdbDevice device;

  /// Opens the «Telefono» panel; null when the device has none (not ready).
  final VoidCallback? onOpenPhone;

  const _DeviceCard({required this.device, this.onOpenPhone});

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: Colors.white.withValues(alpha: 0.7));
    return Center(
      key: const ValueKey('device-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.smartphone_rounded, size: 40, color: Colors.white),
            const SizedBox(height: 12),
            Text(
              device.label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(context.l10n.emSerial(device.serial), style: muted),
            Text(
              context.l10n.emStatus(context.l10n.emState(device.state)),
              style: muted,
            ),
            const SizedBox(height: 12),
            Text(
              onOpenPhone != null
                  ? context.l10n.emPanelHint
                  : device.isEmulator
                  ? context.l10n.emNotReadyEmu
                  : context.l10n.emNotReady,
              textAlign: TextAlign.center,
              style: muted,
            ),
            if (onOpenPhone != null) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const ValueKey('device-card.open-phone'),
                onPressed: onOpenPhone,
                icon: const Icon(Icons.smartphone_rounded),
                label: Text(context.l10n.emOpenPanel),
                style: FilledButton.styleFrom(
                  backgroundColor: HudTheme.accent,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
