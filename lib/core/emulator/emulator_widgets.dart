import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_icons.dart';
import '../widgets/bar/island_bar.dart';
import '../../features/dashboard/widgets/hud/hud_theme.dart';
import 'android_devices.dart';
import 'emulator_controller.dart';
import 'emulator_screen.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The device an Android run should target: the one picked, if still
/// there; otherwise the running emulator; otherwise the first ready device.
/// Null means «let flutter pick» (`-d android`).
String? effectiveAndroidDevice(
  String? picked,
  List<AdbDevice> devices,
  EmulatorState emulator,
) {
  final ready = devices.where((d) => d.ready).map((d) => d.serial).toList();
  if (picked != null && ready.contains(picked)) return picked;
  if (emulator.isOn && ready.contains(emulator.serial)) return emulator.serial;
  return ready.isEmpty ? null : ready.first;
}

/// Next to the Android target: which device the run goes to, and — when
/// none is there — starting the emulator right from here.
class AndroidDevicePicker extends ConsumerStatefulWidget {
  final String? picked;
  final ValueChanged<String> onPicked;

  const AndroidDevicePicker({
    super.key,
    required this.picked,
    required this.onPicked,
  });

  @override
  ConsumerState<AndroidDevicePicker> createState() =>
      _AndroidDevicePickerState();
}

class _AndroidDevicePickerState extends ConsumerState<AndroidDevicePicker> {
  @override
  void initState() {
    super.initState();
    // The first time Android is the target: list the AVDs and attach to an
    // emulator that is already running.
    ref.read(emulatorProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final picked = widget.picked;
    final onPicked = widget.onPicked;
    final devices = ref.watch(androidDevicesProvider).valueOrNull ?? const [];
    final emulator = ref.watch(emulatorProvider);
    final current = effectiveAndroidDevice(picked, devices, emulator);
    final currentDevice = devices.where((d) => d.serial == current).firstOrNull;
    final booting = emulator.phase == EmulatorPhase.booting;
    final label = booting
        ? context.l10n.emBootingShort('${emulator.avd}')
        : currentDevice == null
        ? context.l10n.emNoDevice
        : currentDevice.isEmulator && emulator.serial == current
        ? context.l10n.emEmulatorOf(emulator.avd ?? current ?? '')
        : currentDevice.label;

    return PopupMenuButton<String>(
      tooltip: context.l10n.emAndroidDevice,
      color: HudTheme.panel,
      onSelected: (v) {
        if (v.startsWith('avd:')) {
          ref.read(emulatorProvider.notifier).start(v.substring(4));
        } else if (v == 'refresh') {
          ref.invalidate(androidDevicesProvider);
          ref.read(emulatorProvider.notifier).refresh();
        } else {
          onPicked(v);
        }
      },
      itemBuilder: (context) => [
        for (final d in devices.where((d) => d.ready))
          CheckedPopupMenuItem(
            value: d.serial,
            checked: d.serial == current,
            child: Text(
              d.serial == emulator.serial && emulator.avd != null
                  ? context.l10n.emEmulatorOf('${emulator.avd}')
                  : d.label,
            ),
          ),
        if (!emulator.isOn && !booting && emulator.avds.isNotEmpty) ...[
          if (devices.any((d) => d.ready)) const PopupMenuDivider(),
          for (final avd in emulator.avds)
            PopupMenuItem(
              value: 'avd:$avd',
              child: Row(
                children: [
                  const Icon(Icons.play_circle_outline, size: 18),
                  const SizedBox(width: 10),
                  Text(context.l10n.emStartEmu(avd)),
                ],
              ),
            ),
        ],
        const PopupMenuDivider(),
        PopupMenuItem(value: 'refresh', child: Text(context.l10n.emRefresh)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (booting)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                Icons.smartphone_rounded,
                size: 16,
                color: current == null ? HudTheme.amber : HudTheme.ok,
              ),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
            const Icon(Icons.expand_more, size: 16, color: Colors.white70),
          ],
        ),
      ),
    );
  }
}

/// The emulator, seen from anywhere: in the top bar while it is booting,
/// on or failed, with «Spegni» one tap away. Hidden when it is off.
class EmulatorChip extends ConsumerWidget {
  const EmulatorChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(emulatorProvider);
    if (s.phase == EmulatorPhase.off) return const SizedBox.shrink();
    final (color, text) = switch (s.phase) {
      EmulatorPhase.booting => (
        HudTheme.amber,
        context.l10n.emBootingShort('${s.avd}'),
      ),
      EmulatorPhase.on => (HudTheme.ok, '${s.avd ?? s.serial}'),
      EmulatorPhase.error => (HudTheme.danger, context.l10n.emError),
      EmulatorPhase.off => (Colors.white, ''),
    };
    return PopupMenuButton<String>(
      tooltip: s.message ?? context.l10n.emAndroidEmuOf(s.serial ?? '—'),
      color: HudTheme.panel,
      onSelected: (v) {
        final c = ref.read(emulatorProvider.notifier);
        if (v == 'stop') c.stop();
        if (v == 'screen') {
          Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const EmulatorPage()));
        }
        if (v == 'retry' && s.avd != null) {
          c.stop().then((_) => c.start(s.avd!));
        }
      },
      itemBuilder: (context) => [
        if (s.message != null)
          PopupMenuItem(enabled: false, child: Text(s.message!)),
        if (s.phase == EmulatorPhase.error && s.avd != null)
          PopupMenuItem(value: 'retry', child: Text(context.l10n.commonRetry)),
        if (s.isOn)
          PopupMenuItem(
            value: 'screen',
            child: Text(context.l10n.emShowScreen),
          ),
        PopupMenuItem(value: 'stop', child: Text(context.l10n.emStopEmu)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.smartphone_rounded, size: 16, color: color),
            const SizedBox(width: 6),
            Text(
              text,
              style: const TextStyle(color: Color(0xDDFFFFFF), fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// The emulator's screen on a page of its own, reachable from the chip on
/// any page (the project page also has it as a floating panel).
class EmulatorPage extends ConsumerWidget {
  const EmulatorPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(emulatorProvider);
    return Scaffold(
      backgroundColor: HudTheme.background,
      body: SafeArea(
        child: Column(
          children: [
            IslandBar(
              title: s.avd ?? context.l10n.emAndroidEmu,
              leading: const Icon(AppIcons.smartphone),
            ),
            const Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: EmulatorScreen(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
