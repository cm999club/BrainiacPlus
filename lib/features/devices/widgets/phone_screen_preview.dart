import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/services/device_link/linked_device.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/settings_text.dart';
import '../providers/device_link_providers.dart';
import '../providers/phone_screen_providers.dart';

/// Larghezza della cornice del telefono, in punti.
const kPhoneFrameWidth = 216.0;

/// Proporzioni di un telefono di oggi (19,5:9) finché non arriva la prima
/// immagine, che porta le sue.
const _defaultAspect = 9 / 19.5;

/// «21:04:07»: l'ora di un'immagine, al secondo.
String clockOf(DateTime t) =>
    [t.hour, t.minute, t.second].map((v) => '$v'.padLeft(2, '0')).join(':');

/// Lo schermo di un telefono collegato dentro una cornice da telefono, con
/// «Aggiorna» e «Dal vivo» sotto. Si vede lo schermo di BrainiacPlus sul
/// telefono (`phone.screen`), non il resto di Android: il telefono mostra
/// un occhio in testata mentre lo si guarda.
///
/// Chiede la prima immagine appena il telefono è in linea; «Dal vivo» ne
/// chiede una ogni [kPhoneScreenLiveEvery] finché la pagina è aperta.
class PhoneScreenPreview extends ConsumerStatefulWidget {
  final LinkedDevice device;

  const PhoneScreenPreview({super.key, required this.device});

  @override
  ConsumerState<PhoneScreenPreview> createState() => _PhoneScreenPreviewState();
}

class _PhoneScreenPreviewState extends ConsumerState<PhoneScreenPreview> {
  String get _id => widget.device.id;

  @override
  void initState() {
    super.initState();
    // La prima immagine appena la pagina c'è, se il telefono è in linea.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_online(ref.read(onlinePhonesProvider).valueOrNull)) _refresh();
    });
  }

  bool _online(Set<String>? ids) => ids?.contains(_id) ?? false;

  void _refresh() =>
      unawaited(ref.read(phoneScreenProvider(_id).notifier).refresh());

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    // Tornato in linea: un'immagine nuova, senza aspettare un clic.
    ref.listen(onlinePhonesProvider, (before, now) {
      if (!_online(before?.valueOrNull) && _online(now.valueOrNull)) {
        _refresh();
      }
    });
    final online = _online(ref.watch(onlinePhonesProvider).valueOrNull);
    final s = ref.watch(phoneScreenProvider(_id));
    final aspect = s.width > 0 && s.height > 0
        ? s.width / s.height
        : _defaultAspect;

    return SizedBox(
      width: kPhoneFrameWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            image: true,
            label: t.phsSemantics(widget.device.name),
            child: _Bezel(aspect: aspect, child: _content(context, s, online)),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              IconButton(
                key: ValueKey('devices.screen.refresh.$_id'),
                tooltip: t.phsRefresh,
                onPressed: online && !s.loading ? _refresh : null,
                icon: const Icon(AppIcons.refresh, size: 18),
                color: Colors.white70,
              ),
              const Spacer(),
              Tooltip(
                message: t.phsLiveTip,
                child: FilterChip(
                  key: ValueKey('devices.screen.live.$_id'),
                  label: Text(t.phsLive),
                  avatar: s.live
                      ? Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: HudTheme.ok,
                            shape: BoxShape.circle,
                          ),
                        )
                      : null,
                  showCheckmark: false,
                  selected: s.live,
                  onSelected: online
                      ? (on) => ref
                            .read(phoneScreenProvider(_id).notifier)
                            .setLive(on)
                      : null,
                ),
              ),
            ],
          ),
          if (s.at != null)
            Text(
              t.phsUpdatedAt(clockOf(s.at!)),
              key: ValueKey('devices.screen.at.$_id'),
              style: SettingsText.detail,
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, PhoneScreenState s, bool online) {
    final t = context.l10n;
    final png = s.png;
    if (png != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.memory(
            png,
            key: ValueKey('devices.screen.image.$_id'),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          ),
          if (!online) _Scrim(icon: AppIcons.offline, text: t.phsOfflineStale),
        ],
      );
    }
    if (s.loading) {
      return _Placeholder(
        icon: AppIcons.smartphone,
        text: t.phsLoading,
        busy: true,
      );
    }
    final (icon, text) = switch (online
        ? s.problem
        : PhoneScreenProblem.offline) {
      PhoneScreenProblem.offline => (AppIcons.offline, t.phsOffline),
      PhoneScreenProblem.unsupported => (AppIcons.smartphone, t.phsUnsupported),
      PhoneScreenProblem.timeout ||
      PhoneScreenProblem.failed => (AppIcons.refresh, t.phsFailed),
      null => (AppIcons.smartphone, t.phsLoading),
    };
    return _Placeholder(icon: icon, text: text);
  }
}

/// La cornice nera del telefono con l'isola in alto.
class _Bezel extends StatelessWidget {
  final double aspect;
  final Widget child;

  const _Bezel({required this.aspect, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        color: const Color(0xFF0B0A14),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: HudTheme.violetSoft.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: HudTheme.violet.withValues(alpha: 0.28),
            blurRadius: 28,
            spreadRadius: -6,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(23),
        child: AspectRatio(
          aspectRatio: aspect,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFF120B24)),
              child,
              // L'isola della fotocamera: dice «telefono» anche a schermo
              // spento.
              Align(
                alignment: Alignment.topCenter,
                child: Container(
                  margin: const EdgeInsets.only(top: 7),
                  width: 56,
                  height: 14,
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(99),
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

class _Placeholder extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool busy;

  const _Placeholder({
    required this.icon,
    required this.text,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (busy)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(icon, size: 28, color: HudTheme.violetSoft),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _Scrim extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Scrim({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.55),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: Colors.white70),
              const SizedBox(width: 6),
              Text(
                text,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
