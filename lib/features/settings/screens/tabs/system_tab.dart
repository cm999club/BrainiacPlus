import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/theme/accessibility_prefs.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/language_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_log_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/hardware_diagnostics_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/observability_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_focus.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_switch_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/features/settings/widgets/system/about_app_card.dart';
import 'package:brainiac_plus/features/settings/widgets/system/desktop_extensions_section.dart';
import 'package:brainiac_plus/features/settings/widgets/system/live_machine_card.dart';
import 'package:brainiac_plus/features/settings/widgets/system/updates_section.dart';
import 'package:brainiac_plus/features/settings/widgets/text_size_section.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Verde «verificato», lo stesso della plancia.
const Color _ok = HudTheme.ok;

/// Il testo secondario che porta comunque un'informazione: «Verifica in
/// corso…», «Avvio automatico spento.», la versione. Era bianco al 35%,
/// circa 3,1:1 — e «spento» lo diceva solo quella riga. Al 55% supera
/// 4,5:1 sulla card e sulla pagina.
final Color _muted = Colors.white.withValues(alpha: 0.55);

/// Sistema (era Generali): come appare l'app, i suoi avvisi, come parte,
/// cosa c'è sotto per capire un problema, e — in fondo, senza rubare una
/// scheda intera — chi è. Il vecchio «About» era tre righe statiche dietro
/// una linguetta tutta sua.
///
/// Il vault Obsidian è andato in Strumenti, accanto agli altri posti dove
/// finisce il lavoro dell'assistente; «Il tuo sistema» e l'osservabilità
/// sono arrivati dalla scheda AI, dove stavano in mezzo ai modelli. Il
/// risparmio energia si cambiava solo dalla plancia: ora anche qui, con la
/// stessa scrittura (spec 2026-11-19-settings-ia, «Sistema»).
class SystemTab extends ConsumerWidget {
  const SystemTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final notifier = ref.read(extendedSettingsProvider.notifier);
    // L'avvio automatico c'è solo su Linux. Il sistema dal provider, non da
    // Platform: un test su Linux può chiedere cosa vedrebbe il Mac.
    final linux = ref.watch(hostOsProvider) == HostOs.linux;
    final a11y = ref.watch(accessibilityPrefsProvider);
    final l10n = context.l10n;

    final appearance = <Widget>[
      SettingsGroupHeader(
        l10n.systemAppearanceTitle,
        key: const ValueKey('settings.system.group.appearance'),
        description: l10n.systemAppearanceDescription,
      ),
      _Panel(
        children: [
          SettingsSwitchRow(
            key: const ValueKey('settings.system.powerSave'),
            // Il Core smette di respirare (`core_tile.dart`), e plancia,
            // automazioni, dialoghi e stanza 3D smettono di animarsi o si
            // disegnano più leggeri. I «3 punti di processore» sono quelli
            // che la riga della plancia dà al respiro.
            title: l10n.systemPowerSaveTitle,
            subtitle: l10n.systemPowerSaveSubtitle,
            icon: AppIcons.powerSave,
            value: settings.powerSaveEnabled,
            // La stessa scrittura della riga in plancia (`AutonomyDial`):
            // lo stato di adesso, letto al tocco, con il solo
            // powerSaveEnabled cambiato.
            onChanged: (v) {
              final current = ref.read(extendedSettingsProvider);
              ref
                  .read(extendedSettingsProvider.notifier)
                  .setSettings(current.copyWith(powerSaveEnabled: v));
            },
          ),
        ],
      ),
      const SizedBox(height: SettingsSpacing.groupGap),
      // Leggere meglio e muoversi meno: la grandezza del testo stava in
      // ASPETTO, ora sta qui con le altre scelte per chi legge a fatica o
      // patisce il movimento (richiesta dell'utente, 2026-12-18).
      SettingsGroupHeader(
        l10n.systemA11yGroupTitle,
        key: const ValueKey('settings.system.group.accessibility'),
        description: l10n.systemA11yGroupDescription,
      ),
      const TextSizeSection(),
      const SizedBox(height: SettingsSpacing.cardGap),
      _Panel(
        children: [
          SettingsSwitchRow(
            key: const ValueKey('settings.a11y.reduceMotion'),
            title: l10n.systemA11yReduceMotionTitle,
            subtitle: l10n.systemA11yReduceMotionSubtitle,
            icon: AppIcons.reduceMotion,
            value: a11y.reduceMotion,
            onChanged: (v) => ref
                .read(accessibilityPrefsProvider.notifier)
                .setReduceMotion(v),
          ),
          SettingsSwitchRow(
            key: const ValueKey('settings.a11y.boldText'),
            title: l10n.systemA11yBoldTextTitle,
            subtitle: l10n.systemA11yBoldTextSubtitle,
            icon: AppIcons.boldText,
            value: a11y.boldText,
            onChanged: (v) =>
                ref.read(accessibilityPrefsProvider.notifier).setBoldText(v),
          ),
        ],
      ),
      const SizedBox(height: SettingsSpacing.groupGap),
      SettingsGroupHeader(
        l10n.systemNotificationsGroupTitle,
        key: const ValueKey('settings.system.group.notifications'),
        description: l10n.systemNotificationsGroupDescription,
      ),
      _Panel(
        children: [
          SettingsSwitchRow(
            title: l10n.systemNotificationsTitle,
            subtitle: l10n.systemNotificationsSubtitle,
            icon: AppIcons.notifications,
            value: settings.notificationsEnabled,
            onChanged: (v) => notifier.setSettings(
              settings.copyWith(notificationsEnabled: v),
            ),
          ),
        ],
      ),
      if (linux) ...[
        const SizedBox(height: SettingsSpacing.groupGap),
        SettingsGroupHeader(
          l10n.systemStartupGroupTitle,
          key: const ValueKey('settings.system.group.startup'),
          description: l10n.systemStartupGroupDescription,
        ),
        _Panel(
          children: [
            // «Riparti al login» non era il nome della sua stessa riga di
            // stato («Avvio automatico…»), e il sottotitolo andava riletto
            // per capirlo. Le automazioni nella frase solo con l'area accesa
            // (kAutomationsEnabled): partono solo ad app aperta, e dopo un
            // riavvio le fa ripartire questo.
            SettingsSwitchRow(
              title: l10n.systemAutostartTitle,
              subtitle: kAutomationsEnabled
                  ? l10n.systemAutostartSubtitleWithAutomations
                  : l10n.systemAutostartSubtitle,
              icon: AppIcons.power,
              value: settings.linuxAutostartEnabled,
              onChanged: (v) => notifier.setSettings(
                settings.copyWith(linuxAutostartEnabled: v),
              ),
              footer: const _AutostartStatus(),
            ),
          ],
        ),
        // Quello che l'app aggiunge al desktop intorno alla sua finestra:
        // oggi l'icona nella barra di GNOME.
        const SizedBox(height: SettingsSpacing.groupGap),
        const DesktopExtensionsSection(),
      ],
    ];

    // Cosa c'è sotto, per capire un problema: stavano nella scheda AI, in
    // mezzo ai modelli e in fondo alla manutenzione.
    final diagnostics = <Widget>[
      SettingsGroupHeader(
        l10n.systemDiagnosticsGroupTitle,
        key: const ValueKey('settings.system.group.diagnostics'),
        description: l10n.systemDiagnosticsGroupDescription,
      ),
      // Prima cosa sta facendo la macchina, poi che macchina è: chi apre
      // Diagnostica per un problema cerca il carico di adesso.
      const LiveMachineCard(),
      const SizedBox(height: SettingsSpacing.cardGap),
      // «Il tuo sistema» e l'osservabilità in un figlio solo della lista.
      // La lista costruisce i suoi figli solo fino a 250 px oltre il bordo,
      // e il Tab trova solo i controlli costruiti: «Il tuo sistema», alto e
      // senza niente da premere, a 800×600 lasciava l'osservabilità oltre
      // quella fascia, e dopo «Avvia con il computer» il Tab tornava alla
      // barra del titolo. Insieme, l'osservabilità nasce con lui; quello
      // che viene dopo è vicino.
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Il server, non il processore: la cpu sta già sulla riga
          // «Thread della CPU» qui dentro, e la stessa icona diceva due cose
          // diverse. Le chiavi restano le parole italiane: i test e i salti
          // del Tab le cercano così, in ogni lingua.
          CollapsibleSection(
            key: const ValueKey('Il tuo sistema'),
            collapsible: false,
            icon: AppIcons.machine,
            title: l10n.systemHardwareTitle,
            subtitle: l10n.systemHardwareSubtitle,
            child: const HardwareDiagnosticsSection(),
          ),
          const SizedBox(height: SettingsSpacing.cardGap),
          // Era l'icona dell'impaginazione: qui si parla di esecuzioni
          // registrate.
          CollapsibleSection(
            key: const ValueKey('Osservabilità'),
            collapsible: false,
            icon: AppIcons.activity,
            title: l10n.systemObservabilityTitle,
            subtitle: l10n.systemObservabilitySubtitle,
            child: const ObservabilitySection(),
          ),
        ],
      ),
      // Il registro del motore in uso, con la sua pagina: c'è solo con DS4
      // o Qwen e il loro script (nella scheda Motore il registro di ogni
      // motore si apre da «Log» nella sua card). Nascosta non lascia
      // spazio: il margine sopra è della riga. Con i problemi di DS4
      // (binario sostituito, errori nel log): chi cerca un guasto in
      // Diagnostica li vede senza aprire la pagina.
      const EngineLogLinkRow(
        padding: EdgeInsets.only(top: SettingsSpacing.cardGap),
        showProblems: true,
      ),
    ];

    // Era «PRIMO AVVIO», subito sotto «AVVIO»: si leggeva come un caso
    // dell'avvio automatico, e invece riapre il tour. Il gruppo tiene anche
    // il marchio e la versione, in fondo.
    final guide = <Widget>[
      SettingsGroupHeader(
        l10n.systemGuideGroupTitle,
        key: const ValueKey('settings.system.group.guide'),
        description: l10n.systemGuideGroupDescription,
      ),
      _Panel(
        children: [
          SettingsLinkRow(
            title: l10n.systemReplaySetupTitle,
            // Le cinque tappe del tour, nell'ordine: diceva quattro, e
            // mancava il telefono (setup_wizard_screen.dart).
            subtitle: l10n.systemReplaySetupSubtitle,
            icon: AppIcons.replay,
            onTap: () => Navigator.of(context).pushNamed(AppRoutes.setupWizard),
          ),
        ],
      ),
      const SizedBox(height: SettingsSpacing.groupGap),
      // In fondo, accanto a chi è l'app: ogni lingua è scritta nella sua,
      // così chi non legge l'italiano la riconosce anche qui.
      const LanguageSection(),
    ];

    // In fondo, a tutta larghezza: chi è l'app, che versione gira, su che
    // macchina, e dove trovarci. Prima era una riga sola sotto il marchio.
    // Gli aggiornamenti le stanno sopra: «che versione ho» e «ce n'è una
    // nuova» sono la stessa domanda.
    final about = <Widget>[
      const UpdatesSection(),
      const SizedBox(height: SettingsSpacing.groupGap),
      SettingsGroupHeader(
        l10n.aboutGroupTitle,
        key: const ValueKey('settings.system.group.about'),
        description: l10n.aboutGroupDescription,
      ),
      const AboutAppCard(),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        // Su una finestra larga due colonne: a sinistra come si comporta
        // l'app (aspetto, avvisi, avvio, guida, lingua), a destra cosa c'è
        // sotto. Prima una colonna sola da 760 px lasciava vuoti due terzi
        // della finestra, e la diagnostica stava a due schermate di
        // distanza dagli interruttori. Sotto [Breakpoints.wide] resta la
        // colonna unica, nell'ordine di prima.
        final wide = constraints.maxWidth >= Breakpoints.wide;
        if (!wide) {
          // Larghezza leggibile, in alto a sinistra: su una finestra larga
          // ogni interruttore finiva a circa 1250 px dalla sua etichetta. A
          // sinistra i pannelli restano sulla griglia a 24 della striscia
          // delle schede.
          return Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: Breakpoints.readableForm,
              ),
              child: ListView(
                // Intera: il Tab trova solo i controlli costruiti
                // (settingsWholeTabCache); il giro dopo la barra del titolo
                // saltava ASPETTO, NOTIFICHE e AVVIO, buttati via dalla
                // lista.
                scrollCacheExtent: settingsWholeTabCache,
                padding: SettingsSpacing.page,
                children: [
                  ...appearance,
                  const SizedBox(height: SettingsSpacing.groupGap),
                  ...diagnostics,
                  const SizedBox(height: SettingsSpacing.groupGap),
                  ...guide,
                  const SizedBox(height: SettingsSpacing.groupGap),
                  ...about,
                ],
              ),
            ),
          );
        }
        // Tutta la larghezza, fino al bordo destro della striscia delle
        // schede: le due colonne dividono già le righe a una lunghezza che si
        // legge, e un tetto lasciava una fascia vuota sugli schermi full HD.
        return SizedBox.expand(
          child: Align(
            alignment: Alignment.topLeft,
            child: ListView(
              scrollCacheExtent: settingsWholeTabCache,
              padding: SettingsSpacing.page,
              children: [
                Row(
                  key: const ValueKey('settings.system.columns'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Ogni colonna è un gruppo del Tab: si finisce la
                    // sinistra prima di passare alla destra, invece di
                    // saltare da una all'altra per altezza.
                    Expanded(
                      flex: 5,
                      child: _ColumnFocusGroup(
                        child: Column(
                          key: const ValueKey('settings.system.column.app'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ...appearance,
                            const SizedBox(height: SettingsSpacing.groupGap),
                            ...guide,
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: _columnGap),
                    Expanded(
                      flex: 6,
                      child: FocusTraversalGroup(
                        child: Column(
                          key: const ValueKey('settings.system.column.machine'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: diagnostics,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: SettingsSpacing.groupGap),
                ...about,
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Lo spazio fra le due colonne della finestra larga: quello fra i gruppi
/// di una colonna, un po' più largo perché le colonne non si leggano come
/// una riga sola.
const double _columnGap = 32;

/// Una colonna della finestra larga come gruppo del Tab: si finisce la
/// sinistra prima di passare alla destra. Quando il fuoco salta in cima
/// alla destra, la prima misura di «Adesso» si porta in vista da sé
/// (`LiveMachineCard`).
class _ColumnFocusGroup extends StatelessWidget {
  final Widget child;

  const _ColumnFocusGroup({required this.child});

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(child: child);
}

class _Panel extends StatelessWidget {
  final List<Widget> children;

  const _Panel({required this.children});

  @override
  Widget build(BuildContext context) {
    // Le righe hanno l'onda d'inchiostro fino al bordo: niente rientro, e
    // gli angoli tagliano l'onda.
    return SettingsCard(
      padding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

/// Lo stato VERO dell'ultimo sync, non l'interruttore: «acceso» e
/// «acceso e verificato sul disco» sono due affermazioni diverse, e solo
/// la seconda è misurata.
class _AutostartStatus extends ConsumerWidget {
  const _AutostartStatus();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(linuxAutostartControllerProvider);
    if (result == null) {
      return Text(
        context.l10n.systemAutostartChecking,
        style: TextStyle(color: _muted, fontSize: 11.5),
      );
    }
    // Un fallimento è rosso, come nel passo d'avvio e nella Voce. Era
    // corallo, lo stesso dell'interruttore acceso: sembrava «acceso».
    // Il pallino tiene il rosso pieno; la frase il rosso che si legge,
    // perché quello pieno sta a 4,0:1 sulla card.
    final color = result.failed
        ? HudTheme.danger
        : (result.isEnabled ? _ok : _muted);
    final textColor = result.failed ? SettingsText.errorColor : color;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 5),
          width: 6,
          height: 6,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            result.message,
            style: TextStyle(color: textColor, fontSize: 11.5, height: 1.4),
          ),
        ),
      ],
    );
  }
}
