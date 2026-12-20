import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/l10n.dart';
import '../../core/theme/app_icons.dart';
import '../../core/widgets/cosmic/cosmic_backdrop.dart';

/// Quanto resta acceso il segno «il computer guarda» dopo l'ultima
/// fotografia: il computer ne chiede una ogni pochi secondi mentre la
/// guarda, quindi resta acceso finché la pagina è aperta là.
const kScreenWatchLinger = Duration(seconds: 8);

/// Vero mentre il computer collegato sta guardando lo schermo dell'app.
class PhoneScreenWatch extends StateNotifier<bool> {
  PhoneScreenWatch() : super(false);

  Timer? _off;

  /// Una fotografia è appena partita verso il computer.
  void touch() {
    _off?.cancel();
    if (!mounted) return;
    state = true;
    _off = Timer(kScreenWatchLinger, () {
      if (mounted) state = false;
    });
  }

  @override
  void dispose() {
    _off?.cancel();
    super.dispose();
  }
}

final phoneScreenWatchProvider = StateNotifierProvider<PhoneScreenWatch, bool>(
  (_) => PhoneScreenWatch(),
);

/// Il segno in testata del telefono: un occhio che dice che il computer sta
/// guardando questo schermo. Niente se nessuno guarda.
class PhoneScreenWatchBadge extends ConsumerWidget {
  const PhoneScreenWatchBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(phoneScreenWatchProvider)) return const SizedBox.shrink();
    return Tooltip(
      message: context.l10n.pmScreenWatched,
      child: Semantics(
        liveRegion: true,
        label: context.l10n.pmScreenWatched,
        child: Container(
          key: const ValueKey('phone.screen.watched'),
          margin: const EdgeInsets.only(right: 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Neon.lilac.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: Neon.lilac.withValues(alpha: 0.5)),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.typeDesktop, size: 14, color: Neon.lilac),
              SizedBox(width: 4),
              Icon(AppIcons.visibilityOn, size: 14, color: Neon.lilac),
            ],
          ),
        ),
      ),
    );
  }
}

/// I dettagli del telefono che il computer mostra: chiavi fisse, valori
/// letti dal sistema. Niente identificativi (seriale, IMEI, account).
Future<Map<String, String>> phoneDeviceDetails() async {
  final out = <String, String>{};
  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isNotEmpty) {
    final size = views.first.physicalSize;
    out['screen'] = '${size.width.round()}×${size.height.round()}';
  }
  if (Platform.isAndroid) {
    final info = await DeviceInfoPlugin().androidInfo;
    out['manufacturer'] = info.manufacturer;
    out['model'] = info.model;
    out['android'] = info.version.release;
    out['sdk'] = '${info.version.sdkInt}';
  }
  return out;
}
