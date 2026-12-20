import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/cosmic/neon_orbit.dart';
import '../../../core/widgets/cosmic/neon_powers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Se il benvenuto è già stato visto: si mostra una volta, prima del primo
/// «Nuovo progetto». Sostituibile nei test.
class PhoneWelcomeStore {
  static const _key = 'phone_welcome_seen_v1';

  const PhoneWelcomeStore();

  /// Senza preferenze leggibili vale come visto: meglio un benvenuto in
  /// meno che uno a ogni progetto.
  Future<bool> seen() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_key) ?? false;
    } catch (_) {
      return true;
    }
  }

  Future<void> markSeen() async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_key, true);
    } catch (_) {
      // Lo si rivedrà una volta in più: niente di rotto.
    }
  }
}

final phoneWelcomeStoreProvider = Provider<PhoneWelcomeStore>(
  (_) => const PhoneWelcomeStore(),
);

/// Il benvenuto del telefono, due pagine nello spazio: chi è BrainiacPlus,
/// poi cosa ci si fa, ogni potere con una piccola scena dal vivo. Torna
/// `true` quando la persona tocca «Crea il primo progetto».
class PhoneWelcomeScreen extends ConsumerStatefulWidget {
  /// Riaperto da «Cosa puoi fare»: parte dalla seconda pagina.
  final bool powersOnly;

  const PhoneWelcomeScreen({super.key, this.powersOnly = false});

  @override
  ConsumerState<PhoneWelcomeScreen> createState() => _PhoneWelcomeScreenState();
}

class _PhoneWelcomeScreenState extends ConsumerState<PhoneWelcomeScreen> {
  late final _pages = PageController(initialPage: widget.powersOnly ? 1 : 0);
  late var _page = widget.powersOnly ? 1 : 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() => _pages.animateToPage(
    1,
    duration: const Duration(milliseconds: 420),
    curve: Curves.easeOutCubic,
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Neon.night,
      body: CosmicBackdrop(
        focus: Alignment(0, _page == 0 ? -0.4 : -1),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: context.l10n.commonClose,
                      icon: const Icon(AppIcons.close, color: Colors.white),
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                    const Spacer(),
                    _Dots(page: _page),
                    const Spacer(),
                    const SizedBox(width: 48),
                  ],
                ),
              ),
              Expanded(
                child: PageView(
                  controller: _pages,
                  onPageChanged: (p) => setState(() => _page = p),
                  children: [
                    _WelcomePage(onNext: _next),
                    _PowersPage(
                      onCreate: () => Navigator.of(context).pop(true),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  final int page;

  const _Dots({required this.page});

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.l10n.pwPage(page + 1),
    child: Row(
      children: [
        for (var i = 0; i < 2; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == page ? 22 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: i == page
                  ? Neon.orange
                  : Colors.white.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    ),
  );
}

class _WelcomePage extends StatelessWidget {
  final VoidCallback onNext;

  const _WelcomePage({required this.onNext});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: NeonOrbit()),
          const SizedBox(height: 28),
          Center(child: NeonEyebrow(context.l10n.pwSlogan)),
          const SizedBox(height: 10),
          Text(
            context.l10n.pwSub,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 32,
              height: 1.12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.pwBody,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 16,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 22),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _Pill(context.l10n.pwLocalAi),
              _Pill(context.l10n.pwNoCloud),
              _Pill(context.l10n.pwFiles64),
            ],
          ),
          const SizedBox(height: 36),
          NeonButton(
            key: const ValueKey('phone.welcome.next'),
            label: context.l10n.pwStart,
            icon: AppIcons.arrowRight,
            onPressed: onNext,
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String text;

  const _Pill(this.text);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(999),
      color: Colors.white.withValues(alpha: 0.08),
      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
    ),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 13),
    ),
  );
}

class _PowersPage extends StatelessWidget {
  final VoidCallback onCreate;

  const _PowersPage({required this.onCreate});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.l10n.pnpWhatYouCanDo,
            style: TextStyle(
              color: Colors.white,
              fontSize: 30,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.pwTapCard,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 16),
          const NeonPowersShowcase(keyPrefix: 'phone.welcome'),
          const SizedBox(height: 20),
          NeonButton(
            key: const ValueKey('phone.welcome.create'),
            label: context.l10n.pwFirstProject,
            icon: AppIcons.createFolder,
            onPressed: onCreate,
          ),
        ],
      ),
    );
  }
}
