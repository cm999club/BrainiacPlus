import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/browser/browser_backend.dart';
import '../../../../core/browser/browser_choice.dart';
import '../../../../core/browser/chrome_profiles.dart';
import '../../../../core/browser/dedicated_chrome.dart';
import '../../../../core/providers/chrome_link_provider.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../ai_assistant/widgets/chat/chrome_link_guide.dart';
import '../../models/extended_settings.dart';
import '../../providers/extended_settings_provider.dart';
import '../settings_input.dart';
import '../settings_switch_row.dart';
import '../settings_text.dart';
import '../settings_warning.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../settings_field_label.dart';

/// «Browser»: se l'agente può usare il Chrome della persona, e il motore che
/// lo guida.
/// Una scelta personale: Playwright (il default di sempre) o Chrome DevTools
/// (il server di Google). In più, solo per Chrome DevTools, se le pagine e il
/// modello possono far girare JavaScript. Vale alla prossima apertura del
/// browser: il collegamento in corso non cambia da solo.
class BrowserSection extends ConsumerWidget {
  const BrowserSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final backend = browserBackendOrDefault(settings.browserBackend);
    final devtools = backend == kBrowserBackendChromeDevtools;

    void save(ExtendedAppSettings next) =>
        ref.read(extendedSettingsProvider.notifier).setSettings(next);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.l10n.bsIntro, style: SettingsText.helper),
        const SizedBox(height: 12),
        const _MyChrome(),
        const SizedBox(height: 16),
        // Lo stile delle altre scelte delle impostazioni («Dove gira»,
        // «Prudenza», i tetti dell'autopilota). Senza uno stile, il segmento
        // non scelto prendeva il colore del testo del tema: quasi nero nel
        // tema chiaro, e «Chrome DevTools» si leggeva a 1,8:1 sul vetro
        // viola della card. E niente spunta: nel tema chiaro anche lei
        // sarebbe scura su scuro, e la scelta la dicono il fondo corallo e
        // la riga bianca qui sotto.
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(
              value: kBrowserBackendPlaywright,
              icon: Icon(AppIcons.braces, size: 16),
              label: Text('Playwright'),
            ),
            ButtonSegment(
              value: kBrowserBackendChromeDevtools,
              icon: Icon(AppIcons.terminal, size: 16),
              label: Text('Chrome DevTools'),
            ),
          ],
          selected: {backend},
          showSelectedIcon: false,
          onSelectionChanged: (s) =>
              save(settings.copyWith(browserBackend: s.first)),
          style: SegmentedButton.styleFrom(
            foregroundColor: Colors.white70,
            selectedForegroundColor: Colors.white,
            selectedBackgroundColor: AppColors.brandCoral.withValues(
              alpha: 0.3,
            ),
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        const SizedBox(height: 10),
        _OptionLine(
          key: const Key('browser.backend.playwright'),
          selected: backend == kBrowserBackendPlaywright,
          text: context.l10n.bsPlaywright,
        ),
        const SizedBox(height: 6),
        _OptionLine(
          key: const Key('browser.backend.chromeDevtools'),
          selected: devtools,
          text: context.l10n.bsDevtools,
        ),
        if (devtools) ...[
          const SizedBox(height: 12),
          SettingsSwitchRow(
            key: const Key('browser.allowScripts'),
            padding: EdgeInsets.zero,
            icon: AppIcons.fileCode,
            title: context.l10n.bsAllowScripts,
            subtitle: context.l10n.bsAllowScriptsSub,
            value: settings.browserAllowScripts,
            onChanged: (v) => save(settings.copyWith(browserAllowScripts: v)),
          ),
          if (settings.browserAllowScripts) ...[
            const SizedBox(height: 6),
            SettingsWarning(context.l10n.bsScriptsWarn),
          ],
        ],
        const SizedBox(height: 16),
        Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
        const _Reserve(),
      ],
    );
  }
}

/// Se l'agente può usare il Chrome della persona, con «Collega» quando manca.
/// Guarda il browser che le scelte offrono per primo.
class _MyChrome extends ConsumerWidget {
  const _MyChrome();

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ChromeLinkStrip(choice: ref.watch(_firstChromeProvider));
}

final _firstChromeProvider = Provider.autoDispose<EverydayChrome>((ref) {
  final p = ref.watch(chromeProfilesProvider).list().firstOrNull;
  return EverydayChrome(
    flavor: p?.flavor ?? ChromeFlavor.chrome,
    directory: p?.directory ?? 'Default',
  );
});

/// Il Chrome di riserva, chiuso: la persona non lo sceglie, e di solito non
/// ha niente da cambiarci.
class _Reserve extends StatefulWidget {
  const _Reserve();

  @override
  State<_Reserve> createState() => _ReserveState();
}

class _ReserveState extends State<_Reserve> {
  var _open = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        button: true,
        expanded: _open,
        child: InkWell(
          key: const Key('browser.reserve'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SettingsFieldLabel(
                        context.l10n.bsReserve,
                        icon: AppIcons.apps,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        context.l10n.bsReserveSub,
                        style: SettingsText.helper,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AnimatedRotation(
                  turns: _open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: const Icon(
                    AppIcons.chevronDown,
                    size: 18,
                    color: Colors.white54,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      if (_open) const _BrowserLaunchFields(),
    ],
  );
}

/// Il Chrome di riserva di BrainiacPlus: quale binario avviare, senza finestra o no, il
/// profilo e la telemetria. Vale alla prossima apertura del browser.
class _BrowserLaunchFields extends ConsumerStatefulWidget {
  const _BrowserLaunchFields();

  @override
  ConsumerState<_BrowserLaunchFields> createState() =>
      _BrowserLaunchFieldsState();
}

class _BrowserLaunchFieldsState extends ConsumerState<_BrowserLaunchFields> {
  late final TextEditingController _exe;
  late final TextEditingController _profile;
  String? _exeError;
  String? _profileError;

  /// Vero dopo la prima pressione di «Rileva»; [_found] è il percorso trovato.
  bool _detected = false;
  String? _found;

  @override
  void initState() {
    super.initState();
    final s = ref.read(extendedSettingsProvider);
    _exe = TextEditingController(text: s.browserExecutablePath);
    _profile = TextEditingController(text: s.browserProfileName);
  }

  @override
  void dispose() {
    _exe.dispose();
    _profile.dispose();
    super.dispose();
  }

  void _save(ExtendedAppSettings Function(ExtendedAppSettings s) change) => ref
      .read(extendedSettingsProvider.notifier)
      .setSettings(change(ref.read(extendedSettingsProvider)));

  /// Un percorso vuoto è «cerca da solo»; uno pieno si salva solo se è un
  /// programma eseguibile, altrimenti resta la frase d'errore.
  void _onExe(String raw) {
    final path = raw.trim();
    final problem = path.isEmpty
        ? null
        : DedicatedChrome.executableProblem(path, windows: Platform.isWindows);
    setState(() => _exeError = problem);
    if (problem == null) {
      _save((cur) => cur.copyWith(browserExecutablePath: path));
    }
  }

  void _onProfile(String raw) {
    final name = raw.trim();
    final ok = BrainiacChrome.isValidId(name);
    setState(() => _profileError = ok ? null : context.l10n.bsProfileRule);
    if (ok) _save((cur) => cur.copyWith(browserProfileName: name));
  }

  void _detect() {
    final found = DedicatedChrome().findExecutable();
    setState(() {
      _detected = true;
      _found = found;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(extendedSettingsProvider);

    final detectedLine = !_detected
        ? context.l10n.bsPressDetect
        : _found == null
        ? context.l10n.bsNotFound
        : context.l10n.bsFound('$_found');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsFieldLabel(context.l10n.bsExe, icon: AppIcons.apps),
        const SizedBox(height: 4),
        Text(context.l10n.bsExeSub, style: SettingsText.helper),
        const SizedBox(height: 6),
        TextField(
          key: const Key('browser.exe.path'),
          controller: _exe,
          style: settingsInputText,
          decoration: settingsInputDecoration(
            hint: context.l10n.bsEmptyAuto,
            errorText: _exeError,
          ),
          onChanged: _onExe,
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            OutlinedButton.icon(
              key: const Key('browser.exe.detect'),
              onPressed: _detect,
              icon: const Icon(AppIcons.search, size: 16),
              label: Text(context.l10n.bsDetect),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(detectedLine, style: SettingsText.helper)),
          ],
        ),
        const SizedBox(height: 12),
        SettingsSwitchRow(
          key: const Key('browser.headless'),
          padding: EdgeInsets.zero,
          icon: AppIcons.visibilityOff,
          title: context.l10n.bsHeadless,
          subtitle: context.l10n.bsHeadlessSub,
          value: s.browserHeadless,
          onChanged: (v) => _save((cur) => cur.copyWith(browserHeadless: v)),
        ),
        const SizedBox(height: 12),
        SettingsFieldLabel(
          context.l10n.bsProfile,
          icon: AppIcons.timelinePerson,
        ),
        const SizedBox(height: 4),
        Text(context.l10n.bsProfileSub, style: SettingsText.helper),
        const SizedBox(height: 6),
        TextField(
          key: const Key('browser.profile'),
          controller: _profile,
          style: settingsInputText,
          decoration: settingsInputDecoration(errorText: _profileError),
          onChanged: _onProfile,
        ),
        const SizedBox(height: 12),
        SettingsSwitchRow(
          key: const Key('browser.telemetry'),
          padding: EdgeInsets.zero,
          icon: AppIcons.shieldCheck,
          title: context.l10n.bsTelemetryOff,
          subtitle: context.l10n.bsTelemetrySub,
          value: s.browserTelemetryOff,
          onChanged: (v) =>
              _save((cur) => cur.copyWith(browserTelemetryOff: v)),
        ),
      ],
    );
  }
}

/// Una riga che dice cosa fa un motore; la scelta in uso si segna.
class _OptionLine extends StatelessWidget {
  const _OptionLine({super.key, required this.selected, required this.text});

  final bool selected;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: selected
          ? SettingsText.helper.copyWith(color: Colors.white)
          : SettingsText.helper,
    );
  }
}
