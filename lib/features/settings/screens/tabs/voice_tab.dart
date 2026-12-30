import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import '../../../../core/widgets/bar/rail_frame.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../widgets/settings_group_header.dart';
import '../../widgets/settings_spacing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../../../core/navigation/navigation_service.dart';
import '../../../../core/services/device_pairing.dart';
import '../../../../core/services/voice_input_service.dart'
    show MicHealth, VoiceInputService;
import '../../../../core/services/voice_output_service.dart' show TtsEngine;
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../../ai_assistant/controllers/voice_capture_controller.dart'
    show voiceInputServiceProvider;
import '../../../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import '../../models/autonomy_level.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/ambient_ear_toggle.dart';
import '../../providers/voice_status_provider.dart';
import '../../settings_tabs.dart';
import '../../widgets/ear_raises_autonomy_note.dart';
import '../../widgets/settings_action.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_focus.dart';
import '../../widgets/settings_input.dart';
import '../../widgets/settings_link_row.dart';
import '../../widgets/settings_refresh_button.dart';
import '../../widgets/settings_status_line.dart';
import '../../widgets/settings_switch_row.dart';
import '../../widgets/settings_text.dart';
import '../../widgets/voice/voice_commands_dialog.dart';
import '../modern_settings_screen.dart';
import '../../../onboarding/widgets/service_setup.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The one place that answers "can I talk to BrainiacPlus, and why not".
///
/// Before this, voice lived only on the mic button in the chat composer:
/// there was nowhere to see which device would be recorded, whether whisper
/// and piper were installed, or why pressing the button did nothing.
class VoiceTab extends ConsumerStatefulWidget {
  const VoiceTab({super.key});

  @override
  ConsumerState<VoiceTab> createState() => _VoiceTabState();
}

class _VoiceTabState extends ConsumerState<VoiceTab> {
  /// How long "Prova microfono" records before transcribing.
  static const Duration testDuration = Duration(seconds: 4);

  bool _testingMic = false;

  /// Registrazione finita, trascrizione in corso. Prima il pulsante diceva
  /// «Parla adesso…» anche qui: fino a 3 s perché il registratore si
  /// chiuda, più il lavoro di whisper.
  bool _transcribing = false;
  String? _heard;
  String? _testError;

  /// «Prova voce» in corso, e perché non è partita.
  bool _testingVoice = false;
  String? _voiceError;

  /// Quale prova può ancora scrivere il suo esito. Cambia a ogni prova e a
  /// ogni cambio di sorgente o lingua.
  int _micTestRun = 0;

  /// Il servizio della prova in corso, e se la registrazione l'ha accesa
  /// lei. In dispose `ref` non si può più usare: prima chi lasciava la
  /// scheda durante la prova lasciava il registratore acceso fino al
  /// watchdog, e la dettatura dopo trascriveva quella registrazione. Ora
  /// dispose la ferma, ma solo se è sua: una dettatura già in corso quando
  /// la prova è partita non si tocca.
  VoiceInputService? _micTestService;
  bool _ownsMicRecording = false;

  @override
  void dispose() {
    if (_testingMic && _ownsMicRecording) {
      unawaited(_micTestService?.cancel());
    }
    super.dispose();
  }

  /// Il risultato di una prova vale per la sorgente e la lingua con cui è
  /// stata fatta: «Ho sentito: …» restava sotto la sorgente appena scelta,
  /// come se l'avesse detto lei. Vale anche per la prova ancora in corso:
  /// registra dalla sorgente di prima, e il suo esito arrivava dopo il
  /// cambio.
  void _forgetMicTest() => setState(() {
    _micTestRun++;
    _heard = null;
    _testError = null;
  });

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(voiceStatusProvider);

    return status.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      // Sulla stessa griglia dei dati: prima la card dell'errore stava da
      // sola, da bordo a bordo della scheda, senza il margine a 24.
      error: (e, _) => Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Breakpoints.readableForm),
          child: ListView(
            padding: SettingsSpacing.page,
            children: [
              _Section(
                title: context.l10n.vcVoice,
                children: [
                  Text(
                    context.l10n.vcStatusError('$e'),
                    style: SettingsText.helper,
                  ),
                  const SizedBox(height: 10),
                  // Un errore senza un modo di riprovare obbligava a uscire e
                  // rientrare dalla scheda.
                  SettingsAction(
                    onPressed: () => ref.invalidate(voiceStatusProvider),
                    icon: AppIcons.refresh,
                    label: context.l10n.commonRetry,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      // Sette pannelli tutti dello stesso peso non dicevano quale
      // riguardasse cosa. Raggruppati per direzione del suono: quello che
      // entra, quello che esce, l'ascolto continuo e i comandi; ogni gruppo
      // con la riga che dice a cosa risponde (spec 2026-11-19-settings-ia,
      // «Voce»).
      //
      // Larghezza leggibile, in alto a sinistra: a 1400 px la colonna
      // arrivava al bordo, con menu larghi 1318 px e l'interruttore a
      // 1250 px dalla sua etichetta. A sinistra resta sulla griglia a 24
      // della striscia delle schede.
      data: (s) {
        // La stessa regola che decide da dove ascolta l'orecchio
        // (ambientListenerProvider): telefono scelto E collegato. Con la
        // sola scelta e nessun telefono l'orecchio ascolta da qui, e la
        // riga direbbe il falso.
        final earOnPhone = ref.watch(
          extendedSettingsProvider.select(
            (x) => shouldUseNetworkMic(x.micSource, x.linkedDevices),
          ),
        );
        final input = <Widget>[
          SettingsGroupHeader(
            context.l10n.vcGroupIn,
            key: const ValueKey('settings.voice.group.input'),
            description: context.l10n.vcGroupInDesc,
          ),
          _microphone(s),
          const SizedBox(height: SettingsSpacing.cardGap),
          _transcription(s),
          // I telefoni come microfono hanno una scheda loro, Telefoni:
          // collegarli, i loro permessi e la sorgente dell'orecchio non sono
          // solo voce.
        ];
        final output = <Widget>[
          SettingsGroupHeader(
            context.l10n.vcGroupOut,
            key: const ValueKey('settings.voice.group.output'),
            description: context.l10n.vcGroupOutDesc,
          ),
          _coreVoice(s),
        ];
        final ambient = <Widget>[
          SettingsGroupHeader(
            context.l10n.vcGroupAmbient,
            key: const ValueKey('settings.voice.group.ambient'),
            description: context.l10n.vcGroupAmbientDesc,
          ),
          _ambient(s),
          if (earOnPhone) ...[
            const SizedBox(height: SettingsSpacing.cardGap),
            _earOnPhone(),
          ],
        ];
        // La spec non dà una riga a questo gruppo: è quella delle altre,
        // detta per i comandi.
        final commands = <Widget>[
          SettingsGroupHeader(
            context.l10n.vcGroupCommands,
            key: const ValueKey('settings.voice.group.commands'),
            description: context.l10n.vcGroupCommandsDesc,
          ),
          _commands(),
        ];
        const gap = SizedBox(height: SettingsSpacing.groupGap);

        return LayoutBuilder(
          builder: (context, constraints) {
            // Su una finestra larga due colonne, come Sistema e Telefoni:
            // a sinistra quello che sente (microfono, trascrizione, ascolto
            // continuo), a destra quello che dice e come gli si parla. La
            // riga dello stato resta sopra, larga quanto le due.
            if (constraints.maxWidth >= Breakpoints.wide) {
              return ListView(
                padding: SettingsSpacing.page,
                scrollCacheExtent: settingsWholeTabCache,
                children: [
                  _headline(s),
                  const SizedBox(height: 24),
                  Row(
                    key: const ValueKey('settings.voice.columns'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: FocusTraversalGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [...input, gap, ...ambient],
                          ),
                        ),
                      ),
                      const SizedBox(width: 32),
                      Expanded(
                        child: FocusTraversalGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [...output, gap, ...commands],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              );
            }
            return ListView(
              padding: SettingsSpacing.readablePage(constraints.maxWidth),
              // Tutta la scheda: le righe scorse via in alto la lista le
              // buttava, e al giro dopo il Tab le saltava
              // (settings_focus.dart).
              scrollCacheExtent: settingsWholeTabCache,
              children: [
                _headline(s),
                const SizedBox(height: 24),
                ...input,
                gap,
                ...output,
                gap,
                ...ambient,
                gap,
                ...commands,
              ],
            );
          },
        );
      },
    );
  }

  Widget _headline(VoiceStatus s) {
    final good = s.canListen && s.canSpeak;
    final repliesOn = ref.watch(
      extendedSettingsProvider.select((x) => x.voiceRepliesEnabled),
    );
    final color = good
        ? HudTheme.ok
        : (s.canListen || s.canSpeak ? HudTheme.amber : HudTheme.danger);
    // Qui solo dove guardare: i comandi d'installazione stanno nella loro
    // sezione. Prima il titolo ripeteva s.blockers per intero, e lo stesso
    // paragrafo con cmake compariva due volte nella pagina.
    final lines = [
      if (!s.input.ready) context.l10n.vcMissingInput,
      if (s.input.ready && !s.canListen) s.mic.explanation,
      if (!s.output.ready) context.l10n.vcMissingOutput,
    ];

    // Nel tema chiaro il pannello sta sul vetro delle card: senza, titolo e
    // righe stavano sull'indaco del gradiente appena velato dal colore
    // dello stato, 2,3-2,6:1 col grigio scuro del tema e sotto 4,5:1 anche
    // in bianco. Nel tema scuro resta com'era.
    final tint = color.withValues(alpha: 0.08);
    final onGlass = Theme.of(context).brightness == Brightness.light;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: onGlass
            ? Color.alphaBlend(tint, HudTheme.panel.withValues(alpha: 0.5))
            : tint,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      // Icona, titolo e «Ricontrolla» su una riga, centrati fra loro; le
      // righe che spiegano stanno sotto, allineate al titolo. Prima il
      // pulsante era un IconButton da 48 px tinto col colore dello stato:
      // dettava l'altezza della card e stava una decina di pixel sotto il
      // titolo. Centrare tutta la riga non bastava: con la seconda riga
      // (la lettura spenta, il caso di partenza) finiva a metà fra le due.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                good ? AppIcons.audio : AppIcons.info,
                color: color,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                // Il colore che il tema scuro le dava già, ereditato dalla
                // pagina: nel chiaro era il grigio scuro delle pagine
                // bianche.
                child: Text(
                  s.headlineIn(context.l10n),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondaryDark,
                  ),
                ),
              ),
              SettingsRefreshButton(
                onPressed: () => ref.invalidate(voiceStatusProvider),
                tooltip: context.l10n.vcRecheck,
              ),
            ],
          ),
          Padding(
            // Sotto il titolo, non sotto l'icona: 22 dell'icona + 12.
            padding: const EdgeInsets.only(left: 34),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in lines) ...[
                  const SizedBox(height: 6),
                  Text(
                    line,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: AppColors.textSecondaryDark,
                    ),
                  ),
                ],
                // Titolo verde e lettura spenta: senza questa riga sembrava
                // che il Core avrebbe risposto a voce anche in chat.
                if (good && !repliesOn) ...[
                  const SizedBox(height: 6),
                  Text(
                    context.l10n.vcChatStaysWritten,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _microphone(VoiceStatus s) {
    final sources = s.pickableSourcesIn(context.l10n);

    return _Section(
      title: context.l10n.vcMic,
      icon: AppIcons.mic,
      subtitle: context.l10n.vcMicSub,
      children: [
        if (sources.isEmpty)
          // Il colore che il tema scuro le dava già: senza, nel chiaro era
          // il grigio scuro delle pagine bianche, 1,3:1 sulla card.
          Text(
            context.l10n.vcNoSources,
            style: TextStyle(color: AppColors.textSecondaryDark),
          )
        else ...[
          // L'etichetta sopra e la veste degli altri campi: col contorno di
          // default, l'etichetta nel bordo e il testo a 16-17 px la tendina
          // era la cosa più pesante della card. MergeSemantics la mette nel
          // nodo della tendina, come l'«Indirizzo» del motore: con la card
          // contenitore era un nodo suo, e la tendina diceva solo la voce
          // scelta.
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.l10n.vcSource, style: SettingsText.fieldLabel),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  initialValue: s.chosenDeviceId,
                  isExpanded: true,
                  style: settingsInputText,
                  dropdownColor: HudTheme.panel,
                  // Senza, la freccia segue il tema: bianca al 70% nello
                  // scuro, grigio 700 nel chiaro, 1,1:1 sul campo viola.
                  iconEnabledColor: Colors.white70,
                  decoration: settingsInputDecoration(),
                  items: [
                    // Senza scelta la dettatura non usa il predefinito di
                    // PipeWire, che può essere un monitor: prende il
                    // microfono migliore, cuffie prima. «Predefinita di
                    // sistema» diceva il contrario; ora la voce nomina
                    // quello che verrà registrato.
                    DropdownMenuItem<String>(
                      child: Text(
                        context.l10n.vcAutomatic(
                          s.mic.preferred?.label ?? context.l10n.vcNoMicFound,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    for (final source in sources)
                      DropdownMenuItem<String>(
                        value: source.id,
                        child: Text(
                          source.isMonitor
                              // Saying this plainly matters: a monitor
                              // records the speakers, so picking one by
                              // mistake captures the room's audio output
                              // instead of the user's voice.
                              ? context.l10n.vcRecordsSpeakers(source.label)
                              : source.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    _forgetMicTest();
                    final controller = ref.read(
                      extendedSettingsProvider.notifier,
                    );
                    final current = ref.read(extendedSettingsProvider);
                    controller.setSettings(
                      current.copyWith(
                        voiceInputDeviceId: value,
                        clearVoiceInputDevice: value == null,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            // Secondario, non corallo pieno: provare è utile ma non è la
            // ragione della scheda, e la Voce non ha un'azione principale.
            SettingsAction(
              onPressed: s.input.ready ? _runMicTest : null,
              busy: _testingMic,
              icon: AppIcons.mic,
              label: _transcribing
                  ? context.l10n.vcTranscribing
                  : _testingMic
                  ? context.l10n.vcSpeakNow
                  : context.l10n.vcTestMic('${testDuration.inSeconds}'),
            ),
            const SizedBox(width: 12),
            if (_heard != null)
              Expanded(
                child: Text(
                  _heard!.isEmpty
                      ? context.l10n.vcHeardNothing
                      : context.l10n.vcHeard(_heard!),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            if (_testError != null)
              Expanded(
                // Il rosso che si legge: quello pieno sta a 4,0:1 sulla card.
                child: Text(
                  _testError!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: SettingsText.errorColor,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// Language codes whisper understands, plus the honest description of what
  /// each choice costs.
  static const _languages = [
    ('it', 'Italiano'),
    ('en', 'English'),
    ('es', 'Español'),
    ('fr', 'Français'),
    ('de', 'Deutsch'),
    ('auto', 'Rileva da sola (sconsigliato)'),
  ];

  Widget _transcription(VoiceStatus s) {
    final language = ref.watch(
      extendedSettingsProvider.select((x) => x.voiceInputLanguage),
    );

    return _Section(
      title: context.l10n.vcTranscription,
      icon: AppIcons.languages,
      // Cominciava con «whisper.cpp»: il nome di un programma al posto di
      // quello che fa.
      subtitle: context.l10n.vcTranscriptionSub,
      children: [
        // Il nome del campo nel nodo della tendina, come per «Sorgente».
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n.vcSpokenLanguage,
                style: SettingsText.fieldLabel,
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: language,
                style: settingsInputText,
                dropdownColor: HudTheme.panel,
                iconEnabledColor: Colors.white70,
                decoration: settingsInputDecoration(),
                items: [
                  for (final (code, label) in _languages)
                    DropdownMenuItem(
                      value: code,
                      child: Text(
                        code == 'auto' ? context.l10n.vcDetectAuto : label,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  _forgetMicTest();
                  final current = ref.read(extendedSettingsProvider);
                  ref
                      .read(extendedSettingsProvider.notifier)
                      .setSettings(current.copyWith(voiceInputLanguage: value));
                },
              ),
            ],
          ),
        ),
        if (language == 'auto') ...[
          const SizedBox(height: 8),
          Text(
            context.l10n.vcAutoWarning,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: HudTheme.amber,
            ),
          ),
        ],
        const SizedBox(height: 12),
        // Cosa fa ciascun pezzo, e fra parentesi il programma che lo fa.
        // Erano «Registratore / whisper.cpp / Modello ggml»: un nome di
        // programma e un formato di file per dire cosa manca. Il
        // registratore è quello trovato (pw-record, parecord o arecord), o
        // quello che l'avviso propone d'installare: pw-record, e su un Mac
        // ffmpeg.
        StatusLine(
          ok: s.input.recorder != null,
          label: context.l10n.vcRecorder(
            s.input.recorder?.split('/').last ??
                (defaultTargetPlatform == TargetPlatform.macOS
                    ? 'ffmpeg'
                    : 'pw-record'),
          ),
        ),
        // Handy trascrive quando c'è (D11); whisper.cpp e il suo modello
        // contano solo senza Handy.
        StatusLine(
          ok: s.input.engine.isNotEmpty,
          label: context.l10n.vcRecognizer(
            s.input.engine.isEmpty
                ? context.l10n.vcHandyOrWhisper
                : s.input.engine,
          ),
        ),
        if (s.input.handy == null)
          StatusLine(
            ok: s.input.model != null,
            label: context.l10n.vcRecognitionModel,
          ),
        if (!s.input.ready) ...[
          const SizedBox(height: 8),
          // Il colore, come le righe sopra: senza era il bodyMedium del
          // tema, il grigio scuro delle pagine bianche nel tema chiaro,
          // 1,3:1 sulla card viola.
          VoiceSetup(
            hint: SelectableText(
              s.input.missingHint,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: AppColors.textSecondaryDark,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _coreVoice(VoiceStatus s) {
    final enabled = ref.watch(
      extendedSettingsProvider.select((x) => x.voiceRepliesEnabled),
    );
    final brandVoice = ref.watch(
      extendedSettingsProvider.select((x) => x.brandVoiceEnabled),
    );
    final guide = ref.watch(
      extendedSettingsProvider.select((x) => x.brainiacGuideEnabled),
    );
    final overlay = ref.watch(
      extendedSettingsProvider.select((x) => x.coreOverlayEnabled),
    );

    return _Section(
      title: context.l10n.vcCoreVoice,
      icon: AppIcons.speaker,
      subtitle: context.l10n.vcCoreVoiceSub,
      children: [
        // Era un SwitchListTile coi caratteri del tema (17 px il titolo,
        // 15 px quasi bianco il sottotitolo): parlava più forte del titolo
        // della card sopra di lui. La riga condivisa ha la voce delle altre.
        SettingsSwitchRow(
          padding: EdgeInsets.zero,
          value: enabled,
          onChanged: s.canSpeak
              ? (value) {
                  final current = ref.read(extendedSettingsProvider);
                  ref
                      .read(extendedSettingsProvider.notifier)
                      .setSettings(
                        current.copyWith(voiceRepliesEnabled: value),
                      );
                }
              : null,
          title: context.l10n.vcReadAloud,
          // Diceva «Vale anche per il pulsante 🔊 sui singoli messaggi»:
          // mai vero, il pulsante sotto ogni risposta non legge questo
          // interruttore. Chi voleva quel pulsante teneva accesa la
          // lettura automatica per niente. «Sotto ogni risposta», non
          // «messaggio»: sotto quelli di chi scrive non c'è.
          subtitle: s.canSpeak
              ? context.l10n.vcReadAloudSub
              : context.l10n.vcUnavailable,
        ),
        // Bram's recordings need only a player, not piper: the switch stays
        // usable even when the Core's own voice is missing something.
        SettingsSwitchRow(
          key: const ValueKey('voice-brand-welcome'),
          padding: EdgeInsets.zero,
          value: brandVoice,
          onChanged: (value) {
            final current = ref.read(extendedSettingsProvider);
            ref
                .read(extendedSettingsProvider.notifier)
                .setSettings(current.copyWith(brandVoiceEnabled: value));
          },
          title: context.l10n.vcBrandVoice,
          subtitle: context.l10n.vcBrandVoiceSub,
        ),
        // Brainiac, the Core's face: an image, no voice of her own, so it
        // sits beside Bram's switch and needs nothing installed.
        SettingsSwitchRow(
          key: const ValueKey('voice-brainiac-guide'),
          padding: EdgeInsets.zero,
          value: guide,
          onChanged: (value) {
            final current = ref.read(extendedSettingsProvider);
            ref
                .read(extendedSettingsProvider.notifier)
                .setSettings(current.copyWith(brainiacGuideEnabled: value));
          },
          title: context.l10n.brGuideTitle,
          subtitle: context.l10n.brGuideSub,
        ),
        // With the Binario the Core never floats over a page.
        if (!RailFrame.isShown(context))
          SettingsSwitchRow(
            key: const ValueKey('voice-core-overlay'),
            padding: EdgeInsets.zero,
            value: overlay,
            onChanged: guide
                ? (value) {
                    final current = ref.read(extendedSettingsProvider);
                    ref
                        .read(extendedSettingsProvider.notifier)
                        .setSettings(
                          current.copyWith(coreOverlayEnabled: value),
                        );
                  }
                : null,
            title: context.l10n.brOverlayTitle,
            subtitle: context.l10n.brOverlaySub,
          ),
        const SizedBox(height: 10),
        // «piper / Voce italiana / Player audio»: anche qui il programma
        // al posto della funzione, e un po' d'inglese.
        StatusLine(
          ok: s.output.piper != null,
          label: s.output.engine == TtsEngine.piper
              ? context.l10n.vcPiper
              : context.l10n.vcSystemSynth,
        ),
        StatusLine(
          ok: s.output.voice != null,
          label: context.l10n.vcItalianVoice,
        ),
        StatusLine(ok: s.output.player != null, label: context.l10n.vcPlayback),
        // One row for both: without listening it is already above.
        if (!s.canSpeak) ...[
          const SizedBox(height: 8),
          VoiceSetup(
            offered: !s.input.ready,
            hint: SelectableText(
              s.output.missingHint,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: AppColors.textSecondaryDark,
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            SettingsAction(
              onPressed: s.canSpeak ? _runVoiceTest : null,
              busy: _testingVoice,
              icon: AppIcons.speaker,
              label: context.l10n.vcTestVoice,
            ),
            if (_voiceError != null) ...[
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _voiceError!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: SettingsText.errorColor,
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// Fa dire una frase alla voce del Core e, se non parte, lo dice.
  ///
  /// Prima l'esito di speak andava perso: se piper non produceva audio il
  /// pulsante non faceva niente, in silenzio. E la frase era «Sono qui. In
  /// ascolto.», falsa a orecchio spento. speak risponde appena il suono
  /// parte, quindi un'uscita audio sbagliata resta invisibile: la frase
  /// d'errore incolpa solo la sintesi, l'unica cosa che sa.
  Future<void> _runVoiceTest() async {
    setState(() {
      _testingVoice = true;
      _voiceError = null;
    });
    final ok = await ref
        .read(voiceOutputServiceProvider)
        .speak('Ciao, questa è la voce del Core.');
    if (!mounted) return;
    setState(() {
      _testingVoice = false;
      if (!ok) {
        _voiceError = context.l10n.vcVoiceFailed;
      }
    });
  }

  Widget _ambient(VoiceStatus s) {
    final enabled = ref.watch(
      extendedSettingsProvider.select((x) => x.ambientListeningEnabled),
    );
    final level = ref.watch(
      extendedSettingsProvider.select((x) => x.autonomyLevel),
    );
    // La stessa regola che decide da dove ascolta l'orecchio
    // (ambientListenerProvider): telefono scelto E appaiato.
    final viaPhone = ref.watch(
      extendedSettingsProvider.select(
        (x) => shouldUseNetworkMic(x.micSource, x.linkedDevices),
      ),
    );
    final state = ref.watch(ambientListeningProvider);

    return _Section(
      title: context.l10n.vcEar,
      icon: AppIcons.ear,
      subtitle: context.l10n.vcEarSub,
      children: [
        SettingsSwitchRow(
          padding: EdgeInsets.zero,
          value: enabled,
          // Chiudere l'orecchio torna al livello di prima, non sempre
          // ad «Assistito» (che riaccende le automazioni).
          onChanged: (value) => setAmbientEar(ref.read, on: value),
          title: context.l10n.vcEarSwitch,
          subtitle: earSubtitle(
            enabled: enabled,
            state: state,
            status: s,
            viaPhone: viaPhone,
            l10n: context.l10n,
          ),
        ),
        const SizedBox(height: 10),
        if (level == AutonomyLevel.onDemand) const EarRaisesAutonomyNote(),
        const SizedBox(height: 4),
        Text(context.l10n.vcEarNote, style: SettingsText.helper),
      ],
    );
  }

  /// L'orecchio ascolta dal telefono: il telefono, la porta audio e la
  /// sorgente stanno nella scheda Telefoni, e questa riga ci porta. In una
  /// card sua, senza rientro: l'onda della riga arriva al bordo.
  ///
  /// Anche a orecchio spento, perché è la strada verso la scelta della
  /// sorgente; ma allora dice da dove ascolterà, non che sta ascoltando:
  /// subito sotto «Spento: il microfono resta chiuso.» la frase al presente
  /// era falsa.
  Widget _earOnPhone() {
    final earOn = ref.watch(
      extendedSettingsProvider.select((x) => x.ambientListeningEnabled),
    );
    return SettingsCard(
      padding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: SettingsLinkRow(
        key: const ValueKey('settings.voice.earOnPhone'),
        icon: AppIcons.smartphone,
        title: earOnPhoneTitle(earOn: earOn, l10n: context.l10n),
        subtitle: context.l10n.vcPhonesLinkSub,
        onTap: () => _showSettingsTab(context, SettingsTab.devices),
      ),
    );
  }

  /// Le scorciatoie erano un blocco sempre aperto in fondo alla scheda:
  /// servono la prima volta, poi si sanno. Ora una riga apre il dialogo.
  Widget _commands() => SettingsCard(
    padding: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: SettingsLinkRow(
      key: const ValueKey('settings.voice.commands'),
      icon: AppIcons.keyboard,
      title: context.l10n.vcTitle,
      subtitle: context.l10n.vcCommandsSub(voiceKeyLabel()),
      onTap: () => showVoiceCommandsDialog(context),
    ),
  );

  /// Records for [testDuration], transcribes, and shows the words back.
  ///
  /// End-to-end on purpose: "il dispositivo esiste" is not the same claim as
  /// "ti ho sentito", and only the second one is worth showing.
  Future<void> _runMicTest() async {
    final run = ++_micTestRun;
    setState(() {
      _testingMic = true;
      _heard = null;
      _testError = null;
    });
    // Scrive l'esito solo se nel frattempo sorgente e lingua sono rimaste
    // quelle con cui la prova è partita (vedi _forgetMicTest).
    bool stillMine() => mounted && run == _micTestRun;

    final service = ref.read(voiceInputServiceProvider);
    var deviceId = ref.read(extendedSettingsProvider).voiceInputDeviceId;
    // Nella lingua scelta, come la dettatura e l'orecchio: senza, la prova
    // trascriveva sempre in italiano. Letta prima di ogni attesa, perché
    // dopo la scheda può non esserci più.
    final language = ref.read(extendedSettingsProvider).voiceInputLanguage;
    _micTestService = service;

    try {
      // La stessa sorgente della dettatura (VoiceCaptureController.toggle).
      // Prima, senza scelta, la prova passava null al registratore — il
      // predefinito di PipeWire, anche quando era un monitor che registra
      // le casse — e riusciva o falliva a prescindere dal pulsante del
      // microfono che diceva di provare.
      if (deviceId == null) {
        final diagnosis = await service.diagnose();
        if (diagnosis.health != MicHealth.ok) {
          if (stillMine()) {
            setState(() => _testError = diagnosis.explanation);
          }
          return;
        }
        deviceId = diagnosis.preferred?.id;
      }
      // Scheda chiusa mentre cercava la sorgente: un registratore acceso
      // adesso non lo fermerebbe più nessuno.
      if (!mounted) return;
      _ownsMicRecording = !service.isRecording;
      final started = await service.startRecording(deviceId: deviceId);
      // Scheda chiusa mentre il registratore partiva: dispose non trovava
      // ancora niente da spegnere, e restava acceso fino al watchdog.
      if (!mounted) {
        if (started && _ownsMicRecording) unawaited(service.cancel());
        return;
      }
      if (!started) {
        if (stillMine()) {
          setState(() => _testError = context.l10n.vcRecordFailed);
        }
        return;
      }
      await Future<void>.delayed(testDuration);
      // Scheda chiusa: dispose ha già buttato la registrazione. Fermare qui
      // fermerebbe quella che gira adesso, magari una dettatura nuova.
      if (!mounted) return;
      setState(() => _transcribing = true);
      // Da qui la registrazione è nelle mani della trascrizione: chiudere la
      // scheda adesso non deve buttare quella di una dettatura partita dopo.
      _ownsMicRecording = false;
      final text = await service.stopAndTranscribe(language: language);
      if (!stillMine()) return;
      setState(() => _heard = text ?? '');
    } catch (e) {
      if (stillMine()) {
        setState(() => _testError = context.l10n.vcTestFailed('$e'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _testingMic = false;
          _transcribing = false;
        });
      }
    }
  }
}

class _Section extends StatelessWidget {
  final String title;
  final String? subtitle;

  /// L'icona della testata. Prima la scheda AI l'aveva e la Voce no:
  /// due schede della stessa schermata che sembravano di app diverse.
  final IconData? icon;
  final List<Widget> children;

  const _Section({
    required this.title,
    this.subtitle,
    this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    // Stesso pannello della scheda Generali: vetro del crepuscolo, non
    // il GlassCard generico con i colori del tema. Ora è SettingsCard,
    // condiviso, invece della copia a mano.
    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsCardHeader(icon: icon, title: title, subtitle: subtitle),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

/// Porta le impostazioni sulla scheda [tab], come un clic sulla striscia
/// delle schede. Nelle impostazioni vere lo fa [ModernSettingsScreen], che
/// porta anche il fuoco sulla linguetta della scheda: restato sulla riga, il
/// fuoco teneva in vita la Voce uscita dallo schermo, e il Tab dopo ci
/// tornava. Altrove lo stesso TabController, quello di una TabBarView (o di
/// un DefaultTabController); fuori da una TabBarView lo chiede alla shell,
/// come la barra laterale della chat.
void _showSettingsTab(BuildContext context, int tab) {
  if (ModernSettingsScreen.showTab(context, tab)) return;
  final controller =
      context.findAncestorWidgetOfExactType<TabBarView>()?.controller ??
      DefaultTabController.maybeOf(context);
  if (controller != null) {
    controller.animateTo(tab);
    return;
  }
  unawaited(
    NavigationService().navigateToTab(
      context,
      NavigationService.tabSettings,
      settingsTab: tab,
    ),
  );
}

/// Il titolo della riga che porta ai Telefoni quando l'orecchio ascolta dal
/// telefono: al presente solo a orecchio acceso. Spento, l'orecchio non
/// ascolta da nessuna parte, e la riga dice da dove ascolterà.
String earOnPhoneTitle({required bool earOn, AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  return earOn ? t.vcEarOnPhone : t.vcEarOnPhoneOff;
}

/// What the ear switch says under itself. It read only the runtime state,
/// so while the microphone was still opening (or right after a source
/// change) the switch showed ON over «Spento: il microfono resta chiuso».
///
/// [status] e [viaPhone] servono solo a dire perché l'orecchio è bloccato:
/// prima «senza un microfono» valeva per tutto, anche quando mancava
/// whisper o il suo modello, o la porta del telefono non si era aperta — e
/// si andava a cercare un microfono che c'era. Lo stesso col microfono
/// locale senza pw-record: il telefono non ne ha bisogno, questa macchina
/// sì.
String earSubtitle({
  required bool enabled,
  required AmbientState state,
  VoiceStatus? status,
  bool viaPhone = false,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (!enabled) return t.vcEarOff;
  return switch (state) {
    AmbientState.listening => t.vcEarListening,
    AmbientState.answering => t.vcEarAnswering,
    AmbientState.engaged => t.vcEarEngaged,
    AmbientState.unavailable =>
      status != null && !status.canTranscribe
          ? t.vcEarNoStt
          : viaPhone
          ? t.vcEarNoPort
          : status != null && status.input.recorder == null
          ? t.vcEarNoRecorder
          : t.vcEarNoMic,
    AmbientState.off => t.vcEarOpening,
  };
}
