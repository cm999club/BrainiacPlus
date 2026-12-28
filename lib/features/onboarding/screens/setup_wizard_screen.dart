import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/brand_voice_lines.dart';
import '../../../core/services/brand_voice_player.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/brainiac/brainiac_guide.dart';
import '../../../core/widgets/brainiac/brainiac_lines.dart';
import '../../../routes/app_routes.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/brand_voice_provider.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../controllers/setup_wizard_controller.dart';
import '../widgets/brain_step.dart';
import '../widgets/github_step.dart';
import '../widgets/identity_step.dart';
import '../widgets/phone_step.dart';
import '../widgets/services_step.dart';
import '../widgets/station_step.dart';
import '../widgets/voice_step.dart';
import '../../../core/window/app_title_bar.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il tour di primo avvio: identità, servizi, cervello, voce, telefono, GitHub,
/// postazione — sul
/// fondo HUD della plancia, perché il wizard È il primo contatto con
/// l'identità del Core, non un modulo da compilare.
class SetupWizardScreen extends ConsumerStatefulWidget {
  const SetupWizardScreen({super.key});

  @override
  ConsumerState<SetupWizardScreen> createState() => _SetupWizardScreenState();
}

class _SetupWizardScreenState extends ConsumerState<SetupWizardScreen> {
  late final PageController _pageController = PageController();

  /// Bram's voice, read once: dispose must still reach it.
  late final BrandVoicePlayer _brandVoice;

  /// True once «Entra» has played the last phrase: leaving must not cut it.
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    _brandVoice = ref.read(brandVoicePlayerProvider);
    // The first phrase waits for the saved settings: with the defaults it
    // would greet a person who had turned the welcome voice off.
    ref.read(extendedSettingsProvider.notifier).ready.then((_) {
      if (mounted && ref.read(setupWizardControllerProvider).currentStep == 0) {
        _speakStep(0);
      }
    });
  }

  @override
  void dispose() {
    if (!_finishing) _brandVoice.stop();
    _pageController.dispose();
    super.dispose();
  }

  /// Bram says the phrase of [step], when the welcome voice is on.
  void _speakStep(int step) {
    final line = BrandVoiceLine.forWizardStep(step);
    if (line != null) _speak(line);
  }

  void _speak(BrandVoiceLine line) {
    if (!mounted || !ref.read(extendedSettingsProvider).brandVoiceEnabled) {
      return;
    }
    _brandVoice.play(line, language: _language);
  }

  /// The language of the words on screen: Bram speaks only where his
  /// recordings match them.
  String get _language => context.l10n.localeName.split('_').first;

  void _toggleBrandVoice() {
    final s = ref.read(extendedSettingsProvider);
    final on = !s.brandVoiceEnabled;
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(s.copyWith(brandVoiceEnabled: on));
    if (on) {
      _speakStep(ref.read(setupWizardControllerProvider).currentStep);
    } else {
      _brandVoice.stop();
    }
  }

  void _advance(int delta) {
    final notifier = ref.read(setupWizardControllerProvider.notifier);
    if (delta > 0) {
      notifier.nextStep();
    } else {
      notifier.previousStep();
    }
    final step = ref.read(setupWizardControllerProvider).currentStep;
    _pageController.animateToPage(
      step,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
    _speakStep(step);
  }

  Future<void> _skip() async {
    _brandVoice.stop();
    await ref.read(setupWizardControllerProvider.notifier).skipWizard();
    _leave();
  }

  Future<void> _finish() async {
    _finishing = true;
    _speak(BrandVoiceLine.enterBoard);
    await ref.read(setupWizardControllerProvider.notifier).completeWizard();
    _leave();
  }

  /// Aperto dalle Impostazioni («Rivedi la configurazione iniziale») si
  /// torna là con un pop; al primo avvio il wizard È la home, quindi si
  /// entra in plancia con un replace.
  void _leave() {
    if (!mounted) return;
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      nav.pushReplacementNamed(AppRoutes.dashboard);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(setupWizardControllerProvider);

    return Scaffold(
      backgroundColor: Neon.night,
      body: CosmicBackdrop(
        focus: Alignment(
          -0.8 + 2 * state.currentStep / (state.totalSteps - 1),
          -0.9,
        ),
        child: SafeArea(
          child: Column(
            children: [
              _header(state.currentStep, state.totalSteps),
              Expanded(
                child: _withGuide(
                  state.currentStep,
                  PageView(
                    controller: _pageController,
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      IdentityStep(onNext: () => _advance(1), onSkip: _skip),
                      ServicesStep(
                        onNext: () => _advance(1),
                        onBack: () => _advance(-1),
                      ),
                      BrainStep(
                        onNext: () => _advance(1),
                        onBack: () => _advance(-1),
                      ),
                      VoiceStep(
                        onNext: () => _advance(1),
                        onBack: () => _advance(-1),
                      ),
                      PhoneStep(
                        onNext: () => _advance(1),
                        onBack: () => _advance(-1),
                      ),
                      GithubStep(
                        onNext: () => _advance(1),
                        onBack: () => _advance(-1),
                      ),
                      StationStep(
                        onComplete: _finish,
                        onBack: () => _advance(-1),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Below this width the steps keep the whole page: Brainiac would squeeze
  /// the forms.
  static const double guideMinWidth = 980;

  /// Brainiac beside the steps, saying each step's phrase (Bram's words),
  /// when the window is wide enough and she is on.
  Widget _withGuide(int step, Widget steps) {
    final on = ref.watch(
      extendedSettingsProvider.select((s) => s.brainiacGuideEnabled),
    );
    if (!on) return steps;
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < guideMinWidth) return steps;
        final figure = (box.maxHeight * 0.55).clamp(160.0, 340.0);
        return Row(
          children: [
            SizedBox(
              width: 320,
              child: Center(
                child: SingleChildScrollView(
                  child: BrainiacGuide(
                    key: const ValueKey('wizard-brainiac'),
                    pose: brainiacPoseForWizardStep(step),
                    line: brainiacLineForWizardStep(context.l10n, step),
                    figureHeight: figure,
                  ),
                ),
              ),
            ),
            Expanded(child: steps),
          ],
        );
      },
    );
  }

  Widget _header(int currentStep, int totalSteps) {
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
        child: Row(
          children: [
            ...List.generate(
              totalSteps,
              (index) => Expanded(
                child: Container(
                  height: 3,
                  margin: EdgeInsets.only(
                    right: index < totalSteps - 1 ? 6 : 0,
                  ),
                  decoration: BoxDecoration(
                    gradient: index <= currentStep ? Neon.buttonGradient : null,
                    color: index <= currentStep
                        ? null
                        : Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: [
                      if (index == currentStep)
                        BoxShadow(
                          color: Neon.magenta.withValues(alpha: 0.6),
                          blurRadius: 8,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Text(
              '${currentStep + 1} / $totalSteps',
              style: const TextStyle(
                color: Neon.lilac,
                fontFamily: 'monospace',
                fontSize: 11,
              ),
            ),
            _brandVoiceToggle(),
            // L'uscita di scorta vive nella prima tappa come bottone pieno;
            // dalle successive resta qui, piccola ma sempre visibile.
            if (currentStep > 0)
              TextButton(
                onPressed: _skip,
                style: TextButton.styleFrom(foregroundColor: Neon.lilac),
                child: Text(context.l10n.wzSkip),
              ),
          ],
        ),
      ),
    );
  }

  /// Bram's welcome on or off, here and in Settings → Voce. Shown only in
  /// the languages that have recordings: elsewhere it would switch nothing.
  Widget _brandVoiceToggle() {
    final language = _language;
    if (!BrandVoiceLine.languages.contains(language)) {
      return const SizedBox.shrink();
    }
    final on = ref.watch(
      extendedSettingsProvider.select((s) => s.brandVoiceEnabled),
    );
    return IconButton(
      key: const ValueKey('wizard-brand-voice'),
      onPressed: _toggleBrandVoice,
      icon: Icon(
        on ? AppIcons.speaker : AppIcons.speakerOff,
        color: on ? Neon.lilac : Colors.white38,
        size: 18,
      ),
      tooltip: on ? context.l10n.wzBrandVoiceOn : context.l10n.wzBrandVoiceOff,
      splashRadius: 18,
    );
  }
}
