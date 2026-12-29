import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/dashboard/widgets/hud/hud_theme.dart';
import '../l10n/l10n.dart';
import '../network/internet_status.dart';
import '../theme/app_icons.dart';
import 'cosmic/cosmic_backdrop.dart';

/// Lo stato in parole, per il suggerimento e per chi legge lo schermo: il
/// colore da solo non basta. Null = non si sa, e non si dice niente.
String? internetWords(InternetStatus status, AppLocalizations l) =>
    switch (status) {
      InternetStatus.unknown => null,
      InternetStatus.online => l.internetOnline,
      InternetStatus.connected => l.internetConnected,
      InternetStatus.limited => l.internetLimited,
      InternetStatus.offline => l.internetOffline,
    };

/// Il globo col pallino di internet in basso a destra: verde se funziona,
/// rosso se manca, nessuno se non si sa.
class InternetGlobe extends StatelessWidget {
  final InternetStatus status;
  final double size;
  final Color color;

  const InternetGlobe({
    super.key,
    required this.status,
    this.size = 17,
    this.color = Colors.white70,
  });

  @override
  Widget build(BuildContext context) {
    final dot = size * 0.47;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(AppIcons.globe, size: size, color: color),
          if (status != InternetStatus.unknown)
            Positioned(
              right: -dot * 0.35,
              bottom: -dot * 0.35,
              child: AnimatedContainer(
                key: ValueKey(
                  status.fails ? 'internet.dot.off' : 'internet.dot.on',
                ),
                duration: cosmicMotion(context)
                    ? const Duration(milliseconds: 180)
                    : Duration.zero,
                width: dot,
                height: dot,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: status.fails ? HudTheme.danger : HudTheme.ok,
                  // L'anello scuro stacca il pallino dai tratti del globo.
                  boxShadow: const [
                    BoxShadow(color: Color(0xFF140C22), spreadRadius: 1.5),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// La scritta che si apre accanto al globo quando la rete cade, e si
/// richiude da sola.
class InternetDropLabel extends StatelessWidget {
  final bool shown;
  final String text;

  const InternetDropLabel({super.key, required this.shown, required this.text});

  @override
  Widget build(BuildContext context) {
    final label = !shown
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              text,
              key: const ValueKey('internet.drop'),
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(
                color: Color(0xFFFF8F8F),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          );
    // Con «Rimuovi animazioni» niente AnimatedSize: con una durata zero si
    // sporca da sé durante il layout, e lancia.
    if (!cosmicMotion(context)) return label;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.centerRight,
      child: label,
    );
  }
}

/// Quando la rete cade: [internetDropShown] resta vero per un momento, e
/// caduta e ritorno si dicono a chi legge lo schermo.
mixin InternetDropState<T extends StatefulWidget> on State<T> {
  /// Quanto resta aperta la scritta.
  static const shownFor = Duration(milliseconds: 2500);

  Timer? _timer;
  bool internetDropShown = false;

  /// Da chiamare a ogni cambio dello stato, con le parole da dire. Solo una
  /// caduta apre la scritta: un'app aperta già senza rete mostra il pallino.
  void internetChanged(InternetStatus before, InternetStatus now, String? say) {
    if (before.works == now.works && before.fails == now.fails) return;
    final dropped = before.works && now.fails;
    final back = before.fails && now.works;
    _timer?.cancel();
    if (dropped) {
      _timer = Timer(shownFor, () {
        if (mounted) setState(() => internetDropShown = false);
      });
    }
    setState(() => internetDropShown = dropped);
    if ((dropped || back) && say != null) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          say,
          Directionality.of(context),
        ),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
