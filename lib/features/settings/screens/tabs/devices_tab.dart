import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../../../core/services/device_link/linked_device.dart';
import '../../../../core/services/device_pairing.dart';
import '../../../../core/services/network_audio_source.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../../devices/widgets/linked_devices_panel.dart';
import '../../../devices/widgets/phone_get_app_card.dart';
import '../../../devices/widgets/relay_card.dart';
import '../../models/autonomy_level.dart';
import '../../models/extended_settings.dart';
import '../../providers/ambient_ear_toggle.dart';
import '../../providers/extended_settings_provider.dart';
import '../../widgets/ear_raises_autonomy_note.dart';
import '../../widgets/settings_action.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_group_header.dart';
import '../../widgets/settings_radio.dart';
import '../../widgets/settings_spacing.dart';
import '../../widgets/settings_status_line.dart';
import '../../widgets/settings_text.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Telefoni: quali telefoni parlano con questa macchina (col loro schermo e
/// i dettagli), dove si prende l'app, e da dove ascolta l'orecchio sempre
/// aperto.
///
/// Il blocco stava nella Voce, fra il microfono e la voce del Core: ma
/// collegare un telefono, i suoi permessi e le sue sessioni non sono solo
/// voce, e chi cercava «telefono» non sapeva in quale scheda guardare. Qui
/// ha la sua scheda, con le stesse frasi e lo stesso comportamento.
///
/// Due gruppi (spec 2026-11-19-settings-ia, «Telefoni»): i telefoni
/// collegati, con i loro permessi, e il telefono come microfono
/// dell'orecchio. Erano una card sola, e la scelta della sorgente stava
/// sotto l'elenco dei telefoni come un loro dettaglio.
class DevicesTab extends StatelessWidget {
  const DevicesTab({super.key});

  @override
  Widget build(BuildContext context) {
    final linked = <Widget>[
      SettingsGroupHeader(
        context.l10n.dvGroupLinked,
        key: const ValueKey('settings.devices.group.linked'),
        description: context.l10n.dvGroupLinkedDesc,
      ),
      // QR, inviti e piattaforme stanno nel foglio «Collega un telefono»:
      // qui l'elenco di chi è collegato e cosa può fare.
      // Ogni telefono col suo schermo e i suoi dettagli accanto.
      const SettingsCard(
        key: ValueKey('settings.devices.linked'),
        child: LinkedDevicesPanel(showScreens: true),
      ),
    ];
    // Dove si prende l'app: chi apre questa scheda senza telefoni cerca
    // proprio questo, e chi ne ha uno può passarla a un altro.
    final getApp = <Widget>[
      SettingsGroupHeader(
        context.l10n.gapGroup,
        key: const ValueKey('settings.devices.group.getApp'),
        description: context.l10n.gapGroupDesc,
      ),
      const PhoneGetAppCard(),
    ];
    // Fuori casa: il punto d'incontro su Cloudflare. Per
    // ultimo: si imposta una volta, il microfono si cambia più spesso.
    final away = <Widget>[
      SettingsGroupHeader(
        context.l10n.rlyGroup,
        key: const ValueKey('settings.devices.group.relay'),
        description: context.l10n.rlyGroupDesc,
      ),
      const RelayCard(),
    ];
    final microphone = <Widget>[
      SettingsGroupHeader(
        context.l10n.dvGroupMic,
        key: const ValueKey('settings.devices.group.microphone'),
        description: context.l10n.dvGroupMicDesc,
      ),
      const _PhonesAsMicrophone(),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        // Su una finestra larga i due gruppi stanno affiancati, come in
        // Sistema: chi è collegato a sinistra, da dove ascolta l'orecchio a
        // destra. In colonna lasciavano vuota più di metà della finestra, e
        // lo stato della porta audio stava sotto l'elenco dei telefoni.
        if (constraints.maxWidth >= Breakpoints.wide) {
          return ListView(
            padding: SettingsSpacing.page,
            children: [
              Row(
                key: const ValueKey('settings.devices.columns'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // I telefoni hanno lo schermo accanto: la colonna più
                  // larga.
                  Expanded(
                    flex: 3,
                    child: FocusTraversalGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: linked,
                      ),
                    ),
                  ),
                  const SizedBox(width: 32),
                  Expanded(
                    flex: 2,
                    child: FocusTraversalGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...getApp,
                          const SizedBox(height: SettingsSpacing.groupGap),
                          ...microphone,
                          const SizedBox(height: SettingsSpacing.groupGap),
                          ...away,
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        }
        // La colonna leggibile delle schede Voce e Sistema, in alto a
        // sinistra sulla griglia a 24 della striscia delle schede.
        return Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: Breakpoints.readableForm,
            ),
            // Tutto costruito, non pigro: con le card dei telefoni e dei
            // codici la colonna è più alta della finestra, e un ListView
            // buttava i controlli sopra lo scorrimento, così il secondo
            // giro di Tab ripartiva a metà scheda.
            child: SingleChildScrollView(
              padding: SettingsSpacing.page,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...linked,
                  const SizedBox(height: SettingsSpacing.groupGap),
                  ...getApp,
                  const SizedBox(height: SettingsSpacing.groupGap),
                  ...microphone,
                  const SizedBox(height: SettingsSpacing.groupGap),
                  ...away,
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Il telefono come microfono: senza telefoni cosa succederà collegandone
/// uno; con almeno uno, lo stato della porta audio e da dove ascolta
/// l'orecchio.
class _PhonesAsMicrophone extends ConsumerWidget {
  const _PhonesAsMicrophone();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    // Un telefono che si collega: un collegamento di prima non fa da
    // microfono (la porta non si apre per lui), e qui sembrerebbe pronto.
    final linked = settings.linkedDevices.linkable.isNotEmpty;
    // Il telefono che trasmette adesso, col nome che dà lui.
    final client = ref.watch(phoneClientProvider).valueOrNull;

    // Lo stesso pannello delle card della Voce: vetro del crepuscolo,
    // testata con l'icona, il contenuto sotto.
    return SettingsCard(
      key: const ValueKey('settings.devices.microphone'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // «Niente relay» era gergo, e «resta sulla rete di casa» non vale
          // più con la tailnet, che porta l'audio da ovunque. Vero in ogni
          // caso è che a trascrivere è questa macchina.
          SettingsCardHeader(
            icon: AppIcons.smartphone,
            title: context.l10n.dvPhonesAsMic,
            subtitle: context.l10n.dvPhonesAsMicSub,
          ),
          const SizedBox(height: 14),
          if (!linked)
            // Di chi è la scelta: micSource lo legge solo l'orecchio.
            Text(context.l10n.dvLinkNote.withKeys, style: SettingsText.helper),
          if (linked) ...[
            _EarStatus(settings),
            const SizedBox(height: 14),
            // Di chi è la scelta: solo l'orecchio la segue, non la dettatura.
            Text(context.l10n.dvEarFrom, style: SettingsText.fieldLabel),
            // La sorgente resta scelta esplicita: si può tornare al
            // microfono locale senza disappaiare.
            Material(
              type: MaterialType.transparency,
              child: RadioGroup<MicSource>(
                groupValue: settings.micSource,
                onChanged: (value) {
                  if (value == null) return;
                  ref
                      .read(extendedSettingsProvider.notifier)
                      .setSettings(settings.copyWith(micSource: value));
                },
                child: Column(
                  children: [
                    for (final source in MicSource.values)
                      // Stile e pallino delle scelte delle impostazioni:
                      // senza, nel tema chiaro titolo e riga sotto erano
                      // neri sulla card viola.
                      RadioListTile<MicSource>(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: source,
                        fillColor: SettingsRadio.fillOf(context),
                        title: Text(source.label, style: SettingsRadio.title),
                        // Diceva «Da «telefono»» anche quando nessun
                        // telefono si era mai collegato. «Adesso» e non
                        // «ancora»: null vale anche per un telefono che si
                        // è staccato.
                        subtitle: Text(
                          source == MicSource.local
                              ? context.l10n.dvLocalMic
                              : client != null
                              ? context.l10n.dvFromClient(client)
                              : context.l10n.dvFromPhone,
                          style: SettingsText.helper,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Lo stato vero della porta audio, senza promesse: aperta e dove, oppure
/// chiusa e perché. È la riga che mancava quando il telefono diceva
/// «Non riesco a raggiungere …» e qui era tutto muto.
class _EarStatus extends ConsumerWidget {
  final ExtendedAppSettings settings;

  const _EarStatus(this.settings);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ambient = ref.watch(ambientListeningProvider);
    final source = ref.read(ambientListeningProvider.notifier).activeSource;
    final network = source is NetworkAudioSource ? source : null;

    // Frasi intere, senza «presente»/«manca» in fondo, e il rosso solo per
    // il guasto vero. Prima la sorgente locale — una scelta che il pannello
    // stesso offre qui sotto — era «✗ … microfono locale» seguito da
    // «manca».
    if (settings.micSource != MicSource.phone) {
      return StatusLine.sentence(
        tone: StatusLineTone.neutral,
        label: context.l10n.dvPhoneUnused,
      );
    }
    if (ambient == AmbientState.off) {
      final closed = StatusLine.sentence(
        tone: StatusLineTone.warning,
        label: context.l10n.dvPortClosed,
      );
      // Acceso ma non ancora aperto passa di qui un istante: lì il
      // pulsante non avrebbe niente da accendere.
      if (settings.ambientListeningEnabled) return closed;
      // Prima la scheda diceva perché la porta era chiusa senza un modo
      // di aprirla: l'interruttore stava due sezioni più in basso.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          closed,
          if (settings.autonomyLevel == AutonomyLevel.onDemand)
            const EarRaisesAutonomyNote(),
          const SizedBox(height: 4),
          SettingsAction(
            label: context.l10n.dvEarOn,
            onPressed: () => setAmbientEar(ref.read, on: true),
          ),
        ],
      );
    }
    if (network == null || !network.isOpen) {
      return StatusLine.sentence(
        tone: StatusLineTone.missing,
        label: context.l10n.dvPortNotOpen,
      );
    }

    return StreamBuilder<String?>(
      stream: network.clientChanges,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Gli indirizzi (127.0.0.1 compreso) finivano nella riga, seguiti
          // da «presente»: servono a chi cerca un guasto, non a chi guarda
          // se il telefono può parlare. Restano fuori dalla frase, in una
          // riga più piccola sotto. Prima stavano in un tooltip su una riga
          // che non prende il fuoco: senza mouse non si leggevano, e il
          // Tooltip non si apre col fuoco da tastiera comunque.
          StatusLine.sentence(
            tone: StatusLineTone.ok,
            label: context.l10n.dvReady,
          ),
          // 24: l'icona da 16 più lo spazio da 8, sotto il testo della
          // riga sopra.
          Padding(
            padding: const EdgeInsets.only(left: 24),
            child: Text(
              context.l10n.dvPortOn(
                '${network.boundPort}',
                network.boundAddresses.join(', '),
              ),
              style: SettingsText.detail,
            ),
          ),
          if (network.isStreaming)
            StatusLine.sentence(
              tone: StatusLineTone.ok,
              label: context.l10n.dvStreaming(network.label),
            )
          else
            Padding(
              padding: EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(AppIcons.hourglass, size: 16, color: Colors.white54),
                  SizedBox(width: 8),
                  Text(context.l10n.dvWaiting, style: TextStyle(fontSize: 13)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
