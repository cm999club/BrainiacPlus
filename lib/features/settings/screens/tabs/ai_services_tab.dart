import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/services/decision_service.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/core/services/local_ai_installer.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_jobs_provider.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_service_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/heretic/heretic_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/lophius/lophius_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/image_engine/image_engine_deck.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mac_engine_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/machine_strip.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ollama_models_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/routing_section.dart';

import '../../widgets/ai/reading_images_section.dart';
import '../../widgets/settings_action.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_group_header.dart';
import '../../widgets/ai/cloud_projects_section.dart';
import '../../widgets/settings_focus.dart';
import '../../widgets/settings_spacing.dart';
import '../../widgets/settings_text.dart';
import '../../widgets/settings_warning.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The Motore tab (`SettingsTab.engine`; the class keeps its old name, the
/// tab was «AI», so as not to rename thousands of lines of tests for
/// nothing).
///
/// Five groups, each with the question it answers (spec
/// 2026-11-19-settings-ia, reordered 2026-12-14): MOTORE (the engine deck —
/// a big card for the engine you look at, with who it is, its model and its
/// actions, and the three others small beside it (spec
/// 2026-11-21-engine-deck) — then the route and the projects on a cloud
/// engine), MODELLI (Ollama's installation and Ollama's models), IMMAGINI
/// (the model that reads images), then the GPU programs that do not answer
/// in chat: MOTORE DELLE IMMAGINI (ComfyUI's deck, spec
/// 2026-11-23-image-engine-deck §6) and OFFICINA DEI MODELLI (Heretic,
/// folded to its header until it works). How each use answers (COME
/// RISPONDE) moved to the Agente tab. Each engine's log and the parameter
/// editors have pages of their own (`EngineLogPage`, from «Log» in the
/// engine's card, and `ModelParamsPage`, from Agente): read when something
/// is to be found or changed, they made the tab long for everyone. Sections
/// are collapsible only in the narrow layout, always-open panels on a wide
/// desktop. The agents, the tools and the diagnostics have their own tabs
/// (Agente, Strumenti, Sistema).

class AIServicesTab extends ConsumerStatefulWidget {
  const AIServicesTab({super.key});

  @override
  ConsumerState<AIServicesTab> createState() => _AIServicesTabState();
}

class _AIServicesTabState extends ConsumerState<AIServicesTab> {
  /// Around «Modelli di Ollama»: «Tutti i modelli», in Ollama's card,
  /// brings it into view.
  final _ollamaModelsKey = GlobalKey();

  /// Opens «Modelli di Ollama» when folded (the narrow layout).
  final _openOllamaModels = ValueNotifier<int>(0);

  /// Around «Modelli di Ollama», for its first control: never focused
  /// itself, never a Tab stop.
  final _ollamaModelsArea = FocusNode(
    debugLabel: 'Modelli di Ollama',
    skipTraversal: true,
    canRequestFocus: false,
  );

  @override
  void dispose() {
    _openOllamaModels.dispose();
    _ollamaModelsArea.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(extendedSettingsProvider);
    final isLinux = defaultTargetPlatform == TargetPlatform.linux;
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Desktop-primary: on a wide window with a local runtime, spread the
        // content across two columns (control | diagnostics) instead of a tall
        // single mobile-style column. Narrower windows fall back to the
        // stacked, collapsible layout below.
        if (isLinux && constraints.isWideDesktop) {
          return _buildWideLayout(settings);
        }
        if ((isMac || isWindows) && constraints.isWideDesktop) {
          return _buildWideEngines(settings, isMac: isMac);
        }
        // Larghezza leggibile, in alto a sinistra, come Voce e Sistema:
        // fra 760 e 1199 px la colonna andava da bordo a bordo, con
        // interruttori e campi lontani dalla loro etichetta, e passando di
        // scheda il contenuto cambiava larghezza.
        return ListView(
          // Intera: il Tab trova solo i controlli costruiti
          // (settingsWholeTabCache).
          scrollCacheExtent: settingsWholeTabCache,
          // Era 20 ai lati e 20 sopra: le card sporgevano di 4 px oltre
          // la striscia delle schede, e la scheda partiva più in basso
          // delle altre.
          padding: SettingsSpacing.readablePage(constraints.maxWidth),
          children: _buildPlatformCards(
            settings: settings,
            isLinux: isLinux,
            isAndroid: isAndroid,
            isMac: isMac,
            isWindows: isWindows,
          ),
        );
      },
    );
  }

  // Il registro di ogni motore ha la sua pagina, aperta da «Log» nella card
  // del motore (`EngineLogPage`); il binario di ds4 sostituito e gli errori
  // nel suo log li dice la card stessa. Prima una riga sotto
  // l'instradamento, solo per DS4 e Qwen in uso (`EngineLogLinkRow`, che
  // resta nella scheda Sistema).

  /// Porta a «Modelli di Ollama»: «Tutti i modelli» della card di Ollama.
  /// La apre se era chiusa (layout stretto), la porta in vista (subito con
  /// «riduci movimento») e ci sposta il fuoco, sul suo primo controllo: la
  /// testata quando si chiude, se no quello che viene prima dentro. Orca
  /// sente il nome della sezione, due fotogrammi dopo il fuoco. Prima
  /// scorreva soltanto: il fuoco restava sul pulsante, ormai fuori dallo
  /// schermo, il Tab dopo riportava su, e Orca non sentiva niente.
  void _showOllamaModels() {
    _openOllamaModels.value++;
    // Dopo il fotogramma che la apre: i suoi controlli ci sono.
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _ollamaModelsKey.currentContext;
      if (target == null) return;
      final reduced =
          MediaQuery.disableAnimationsOf(context) ||
          ref.read(extendedSettingsProvider).powerSaveEnabled;
      Scrollable.ensureVisible(
        target,
        duration: reduced ? Duration.zero : const Duration(milliseconds: 250),
      );
      _firstControlIn(_ollamaModelsArea)?.requestFocus();
      _announceAfter(2, context.l10n.aiOllamaModels);
    });
    binding.ensureVisualUpdate();
  }

  /// Il primo controllo sotto [area] nell'ordine del codice, quello del Tab
  /// nelle impostazioni ([settingsTraversalPolicy]); null se non ne ha.
  static FocusNode? _firstControlIn(FocusNode area) {
    final nodes = <Element, FocusNode>{
      for (final node in area.traversalDescendants)
        if (node.context case final Element element) element: node,
    };
    FocusNode? first;
    void visit(Element element) {
      if (first != null) return;
      first = nodes[element];
      if (first == null) element.visitChildren(visit);
    }

    final root = area.context;
    if (root is Element) root.visitChildren(visit);
    return first;
  }

  /// Dice [text] al lettore di schermo alla fine del fotogramma [frames] da
  /// adesso: un fuoco che si sposta interrompe quello che Orca dice.
  void _announceAfter(int frames, String text) {
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted) return;
      if (frames > 1) {
        _announceAfter(frames - 1, text);
        return;
      }
      final view = View.maybeOf(context);
      if (view == null) return;
      unawaited(
        SemanticsService.sendAnnouncement(view, text, TextDirection.ltr),
      );
    });
    binding.ensureVisualUpdate();
  }

  /// Le sezioni della scheda, definite UNA volta.
  ///
  /// Prima vivevano due volte — una in [_buildWideLayout], una in
  /// [_buildPlatformCards] — con titoli e sottotitoli copiati a mano:
  /// bastava correggerne uno per far divergere in silenzio il layout
  /// stretto da quello largo. Qui la copia è una sola; i due layout
  /// decidono solo DOVE mettere ogni sezione, non cosa dice.
  ///
  /// Fuori da Linux non c'è un motore locale: la scheda dice dove gira
  /// l'AI. Era «Servizi cloud», che su Linux diceva quasi sempre
  /// «nessuno»: lì la sua sola cosa vera, un Personalizzato fuori da
  /// questa macchina, è diventata la nota sotto il mazzo dei motori
  /// ([_remoteNote]).
  _AiSection _sectionWhereAiRuns(ExtendedAppSettings settings) => _AiSection(
    icon: AppIcons.machine,
    title: context.l10n.aiWhereRuns,
    subtitle: _remoteCustomHost(settings) == null
        ? context.l10n.aiOnlyHere
        : context.l10n.aiRemoteServer,
    build: () => _buildWhereAiRuns(settings),
  );

  /// L'host del server personalizzato quando NON è su questa macchina;
  /// null altrimenti.
  ///
  /// I preset sono in loopback per scelta, ma «Personalizzato» accetta
  /// qualunque indirizzo http/https: prima la sezione prometteva «nessun
  /// dato che esce» anche con un server remoto, ed era falso.
  String? _remoteCustomHost(ExtendedAppSettings settings) {
    if (LocalAiPresets.parse(settings.aiBackendPreset) !=
        LocalAiBackend.custom) {
      return null;
    }
    final url = LocalAiPresets.resolve(
      ds4ModelId: settings.ds4ModelId,
      presetId: settings.aiBackendPreset,
      customEndpoint: settings.ollamaEndpoint,
    ).baseUrl;
    if (DecisionService.isLoopbackUrl(url)) return null;
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? null : host;
  }

  /// I motori locali di un Mac (Ollama e llama-server, con Metal).
  _AiSection _sectionMacEngines() => _AiSection(
    icon: AppIcons.machine,
    title: context.l10n.aiMacEngines,
    subtitle: context.l10n.aiMacEnginesSub,
    build: () => const MacEngineSection(),
  );

  /// Gli stessi due motori su un PC Windows (installatore e winget).
  _AiSection _sectionWindowsEngines() => _AiSection(
    icon: AppIcons.machine,
    title: context.l10n.aiWinEngines,
    subtitle: context.l10n.aiWinEnginesSub,
    build: () => const MacEngineSection(windows: true),
  );

  /// Dove va una richiesta e dove ripiega: sempre aperta, nel gruppo del
  /// motore. La riserva era un interruttore nella card del motore, col
  /// modello preso di nascosto da Ollama, e il 2026-10-11 un compito è
  /// morto per questo senza che niente lo mostrasse.
  _AiSection _sectionRouting() => _AiSection(
    icon: AppIcons.route,
    title: context.l10n.aiRouting,
    subtitle: context.l10n.aiRoutingSub,
    build: () => const RoutingSection(),
  );

  /// I progetti che rispondono con un motore cloud e la loro chiave: solo
  /// lettura, perché il cloud si accende per progetto, dal suo pannello, e
  /// un interruttore globale non c'è. Sotto l'instradamento: è l'eccezione
  /// a dove va una richiesta.
  _AiSection _sectionCloudProjects() => _AiSection(
    icon: AppIcons.cloud,
    title: context.l10n.aiCloudProjects,
    subtitle: context.l10n.aiCloudProjectsSub,
    build: () => const CloudProjectsSection(),
  );

  /// I modelli di Ollama sempre in vista, qualunque sia il motore: servono
  /// alla riserva, alle immagini e agli agenti anche con Qwen in uso, e
  /// prima si vedevano solo come nomi in un menu, e solo con Ollama scelto.
  /// Qui anche si trovano e si scaricano i modelli nuovi; il modello della
  /// chat si sceglie nella card di Ollama.
  _AiSection _sectionOllamaModels() => _AiSection(
    icon: AppIcons.library,
    title: context.l10n.aiOllamaModels,
    subtitle: context.l10n.aiOllamaModelsSub,
    build: () => const OllamaModelsSection(),
  );

  /// «Modelli di Ollama» con la chiave che «Tutti i modelli» cerca, e il
  /// nodo del fuoco attorno a cui trova il primo controllo.
  Widget _ollamaModels({
    bool initiallyExpanded = false,
    bool collapsible = true,
  }) => KeyedSubtree(
    key: _ollamaModelsKey,
    child: Focus(
      focusNode: _ollamaModelsArea,
      includeSemantics: false,
      child: _sectionOllamaModels().toSection(
        collapsible: collapsible,
        initiallyExpanded: initiallyExpanded,
        openOn: _openOllamaModels,
      ),
    ),
  );

  /// Il campo vision aveva una card e un titolo suoi, «MODELLO VISION
  /// (immagini)» in maiuscolo spaziato. Sta in IMMAGINI, non nella card del
  /// motore: le immagini le legge sempre Ollama, qualunque sia il motore in
  /// uso. Si chiamava «Modello per le immagini», accanto a «Immagini»: due
  /// modelli diversi, uno che legge e uno che crea, con nomi che non lo
  /// dicevano. Poi un verbo per titolo (spec 2026-11-20-images-settings);
  /// crearle ora è il motore delle immagini, col suo gruppo.
  _AiSection _sectionVision() => _AiSection(
    icon: AppIcons.visibilityOn,
    title: context.l10n.aiReadImages,
    subtitle: context.l10n.aiReadImagesSub,
    build: () => const ReadingImagesSection(),
  );

  // «Come risponde, uso per uso» e la riga verso «Parametri del modello»
  // stanno nella scheda Agente, gruppo COME RISPONDE (2026-12-14): sono
  // come lavorano la chat, l'Agente e la squadra, non quale programma
  // risponde.

  // «Creare immagini» (ImageModelsSection) era il motore delle immagini in
  // una sezione della colonna destra: ora è il suo gruppo, MOTORE DELLE
  // IMMAGINI, col mazzo di ComfyUI (ImageEngineDeck).

  _AiSection _sectionRuntime({required bool fullWidth}) => _AiSection(
    icon: AppIcons.download,
    title: context.l10n.aiOllamaInstall,
    subtitle: context.l10n.aiOllamaInstallSub,
    // L'esito sotto i pulsanti che lo producono, in entrambi i layout.
    // Era una scheda «Registro» in fondo alla pagina, lontana dai pulsanti
    // e con lo stesso nome del registro di DS4.
    build: () => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildRuntimeActions(fullWidth: fullWidth),
          // L'esito di un'installazione; quello di uno scaricamento sta in
          // «Modelli di Ollama», sotto lo scaricamento.
          if (_installLog() != null) ...[
            const SizedBox(height: 12),
            _buildLogPanel(),
          ],
        ],
      ),
    ),
  );

  /// I gruppi della scheda, ognuno con la domanda a cui risponde
  /// (spec 2026-11-19-settings-ia, nell'ordine della spec; il motore delle
  /// immagini dalla spec 2026-11-23-image-engine-deck, §6).
  ///
  /// Prima la scheda più lunga era l'unica senza occhielli: nel layout
  /// stretto sette righe chiuse tutte uguali, una dopo l'altra. Poi i gruppi
  /// furono cinque, con solo il nome: MANUTENZIONE e PARAMETRI DEL MODELLO
  /// non dicevano cosa ci fosse dentro. L'installazione di Ollama sta ora
  /// coi modelli (installa Ollama e scarica i modelli); il riepilogo dei
  /// parametri è nella scheda Agente, gruppo COME RISPONDE. Come le sezioni,
  /// sono scritti una volta; i due layout decidono solo dove metterli.
  SettingsGroupHeader get _groupEngine => SettingsGroupHeader(
    context.l10n.aiGroupEngine,
    key: ValueKey('engine.group.engine'),
    description: context.l10n.aiGroupEngineDesc,
  );

  /// Subito sotto il motore: il programma che crea le immagini, col suo
  /// mazzo. Prima era «Creare immagini», una sezione della colonna destra.
  SettingsGroupHeader get _groupImageEngine => SettingsGroupHeader(
    context.l10n.aiGroupImageEngine,
    key: ValueKey('engine.group.imageEngine'),
    description: context.l10n.aiGroupImageEngineDesc,
  );

  /// Sotto il motore delle immagini: i programmi che cambiano un modello
  /// sulla GPU, o ci guardano dentro, invece di farlo rispondere (Heretic,
  /// spec 2026-12-05-heretic; Lophius, spec 2026-12-22-lophius).
  SettingsGroupHeader get _groupHeretic => SettingsGroupHeader(
    context.l10n.aiGroupHeretic,
    key: ValueKey('engine.group.heretic'),
    description: context.l10n.aiGroupHereticDesc,
  );
  SettingsGroupHeader get _groupModels => SettingsGroupHeader(
    context.l10n.aiGroupModels,
    key: ValueKey('engine.group.models'),
    description: context.l10n.aiGroupModelsDesc,
  );

  /// Chi legge le immagini; crearle sta nel gruppo del motore delle
  /// immagini, nominato e mai indicato col posto (nessun «qui sopra»: le
  /// spec del mazzo hanno tolto i rimandi di posizione).
  SettingsGroupHeader get _groupImages => SettingsGroupHeader(
    context.l10n.aiGroupImages,
    key: ValueKey('engine.group.images'),
    description: context.l10n.aiGroupImagesDesc,
  );

  /// Fra due sezioni dello stesso gruppo, e fra due gruppi: le misure di
  /// Voce e Sistema.
  static const _inGroup = SizedBox(height: SettingsSpacing.cardGap);
  static const _betweenGroups = SizedBox(height: SettingsSpacing.groupGap);

  /// Wide desktop layout: the engine deck across the full width; under it
  /// a row with the route (55) on the left and, on the right (45), the
  /// projects on a cloud engine and IMMAGINI (the machine and the reader);
  /// then MODELLI across (Ollama's installation and Ollama's models); then
  /// the image engine's deck and the model workshop across. Width-capped at
  /// Breakpoints.maxContent, left on the tab strip's 24 px grid like Voce
  /// and Sistema, so it fills an ultra-wide monitor with panels rather than
  /// smearing one column.
  Widget _buildWideLayout(ExtendedAppSettings settings) {
    // Il gruppo del motore finisce prima che cominci quello del motore
    // delle immagini: l'instradamento e i progetti cloud stavano nella
    // colonna sinistra della riga che aveva MODELLI e IMMAGINI a destra, e
    // sotto la testata nuova sembrerebbero parte del motore delle immagini.
    // A destra dell'instradamento, che è lungo, i progetti cloud e chi
    // legge le immagini (2026-12-14): prima sotto i progetti cloud restava
    // mezza riga vuota alta quanto l'instradamento, e IMMAGINI stava una
    // schermata più in basso. «Chi risponde», in fondo all'instradamento,
    // dice anche chi legge le immagini: ora sono una accanto all'altra.
    final routeRow = _row(
      key: const ValueKey('engine.row.routing'),
      left: _sectionRouting().toSection(collapsible: false),
      right: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionCloudProjects().toSection(collapsible: false),
          _betweenGroups,
          _groupImages,
          // La macchina su cui si giudicano i modelli, prima delle scelte.
          const MachineStrip(),
          _sectionVision().toSection(collapsible: false),
        ],
      ),
    );

    // A sinistra, non al centro: oltre i 1600 px la scheda partiva a metà
    // dello spazio libero, 160 px più a destra di Voce e Sistema a 1920.
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Breakpoints.maxContent),
        child: ListView(
          // Intera: il Tab trova solo i controlli costruiti
          // (settingsWholeTabCache).
          scrollCacheExtent: settingsWholeTabCache,
          padding: SettingsSpacing.page,
          children: [
            // Il motore che guardi in grande, gli altri tre accanto: a
            // tutta larghezza, in cima.
            _groupEngine,
            EngineDeck(wide: true, onShowOllamaModels: _showOllamaModels),
            ?_remoteNote(settings),
            _inGroup,
            routeRow,
            // I modelli di linguaggio subito sotto il loro motore
            // (2026-12-14): prima stavano sotto ComfyUI e Heretic, e chi
            // cercava i modelli di Ollama attraversava due programmi che
            // con la chat non c'entrano.
            // MODELLI a tutta larghezza: l'installazione di Ollama (una riga
            // quasi sempre) e l'elenco che cresce con quello che c'è sul
            // disco. In colonna lasciava metà della riga vuota per uno o due
            // schermi.
            _betweenGroups,
            _groupModels,
            _sectionRuntime(fullWidth: false).toSection(collapsible: false),
            _inGroup,
            _ollamaModels(collapsible: false),
            // Poi i programmi della GPU che non rispondono in chat: ComfyUI
            // in grande con le sue tre porte, e l'officina chiusa alla sua
            // testata finché non lavora.
            _betweenGroups,
            _groupImageEngine,
            const ImageEngineDeck(wide: true),
            _betweenGroups,
            _groupHeretic,
            const HereticCard(foldable: true),
            _inGroup,
            const LophiusCard(),
          ],
        ),
      ),
    );
  }

  /// The wide layout of a Mac and of Windows: the engines on the left, what
  /// goes with them on the right (cloud projects, Ollama's models, the
  /// workshop). It was one column with the right half of the window empty.
  Widget _buildWideEngines(
    ExtendedAppSettings settings, {
    required bool isMac,
  }) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: Breakpoints.maxContent),
      child: ListView(
        // Intera: il Tab trova solo i controlli costruiti
        // (settingsWholeTabCache).
        scrollCacheExtent: settingsWholeTabCache,
        padding: SettingsSpacing.page,
        children: [
          _row(
            key: const ValueKey('engine.row.engines'),
            left: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _groupEngine,
                (isMac ? _sectionMacEngines() : _sectionWindowsEngines())
                    .toSection(collapsible: false),
                ?_remoteNote(settings),
              ],
            ),
            right: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _groupModels,
                _ollamaModels(collapsible: false),
                _inGroup,
                _sectionCloudProjects().toSection(collapsible: false),
                _betweenGroups,
                _groupHeretic,
                const LophiusCard(),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  /// A row of the wide layout: [left] 55 wide and [right] 45 wide, 20 px
  /// apart, each at its top.
  ///
  /// A traversal group per column: with the reading order, which goes by
  /// lines, Tab jumped between the two columns at every line they shared.
  /// And the two columns in a group that goes in the order of the widgets:
  /// by the reading order, scrolled up, they sat in the same band as the
  /// fixed header (the title bar, the tab strip), and Tab went from the last
  /// control of the left column to the tabs on top, and only then to the
  /// right one. The settings' policy (settings_focus.dart): the order of the
  /// code, and the control that takes the focus brought into view, from
  /// below and from above. It is the request of the group the focus leaves:
  /// that is why it is on the two columns too.
  Widget _row({
    required Key key,
    required Widget left,
    required Widget right,
  }) => SettingsTraversalGroup(
    key: key,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 55, child: SettingsTraversalGroup(child: left)),
        const SizedBox(width: 20),
        Expanded(flex: 45, child: SettingsTraversalGroup(child: right)),
      ],
    ),
  );

  List<Widget> _buildPlatformCards({
    required ExtendedAppSettings settings,
    required bool isLinux,
    required bool isAndroid,
    bool isMac = false,
    bool isWindows = false,
  }) {
    final cards = <Widget>[];

    if (isLinux) {
      cards.add(_groupEngine);
      // Il motore che guardi in grande, gli altri tre sotto.
      cards.add(EngineDeck(wide: false, onShowOllamaModels: _showOllamaModels));
      final remoteNote = _remoteNote(settings);
      if (remoteNote != null) cards.add(remoteNote);
      cards.add(_inGroup);
      cards.add(_sectionRouting().toSection(collapsible: false));
      cards.add(_inGroup);
      cards.add(_sectionCloudProjects().toSection(collapsible: false));
      // «Modelli di Ollama» aperta: il modello della chat si sceglie nella
      // card del motore, e qui si vede cosa c'è e si scarica il resto.
      cards.add(_betweenGroups);
      cards.add(_groupModels);
      cards.add(_ollamaModels(initiallyExpanded: true));
      cards.add(_inGroup);
      // Con un esito da leggere la sezione rinasce aperta: la lista smonta
      // ciò che esce dallo schermo, e chi risaliva durante uno
      // scaricamento la ritrovava chiusa, con l'esito nascosto dentro.
      // E con Ollama che non risponde e non c'è: installarlo è il rimedio
      // solo allora, e la sezione si apre da sola. Un Ollama fermo col suo
      // servizio si avvia dalla sua card: la sezione resta chiusa. Prima era
      // una riga chiusa in fondo alla pagina, nel gruppo MANUTENZIONE.
      final ollama = _ollamaState();
      cards.add(
        _sectionRuntime(fullWidth: true).toSection(
          initiallyExpanded:
              _installLog() != null ||
              (ollama.up == false && ollama.unit == OllamaUnit.missing),
        ),
      );
      cards.add(_betweenGroups);
      cards.add(_groupImages);
      cards.add(const MachineStrip());
      cards.add(_sectionVision().toSection());
      // ComfyUI in grande a tutta larghezza, le sue tre porte sotto: sempre
      // aperto, come il mazzo dei motori.
      cards.add(_betweenGroups);
      cards.add(_groupImageEngine);
      cards.add(const ImageEngineDeck(wide: false));
      cards.add(_betweenGroups);
      cards.add(_groupHeretic);
      cards.add(const HereticCard(foldable: true));
      cards.add(_inGroup);
      cards.add(const LophiusCard());
    } else if (isWindows) {
      // Come sul Mac, senza la riga della memoria unificata: prima su
      // Windows la scheda diceva solo dove gira l'AI, senza un modo per
      // installare o scegliere un motore.
      cards.add(_groupEngine);
      cards.add(_sectionWindowsEngines().toSection(collapsible: false));
      final remoteNote = _remoteNote(settings);
      if (remoteNote != null) cards.add(remoteNote);
      cards.add(_inGroup);
      cards.add(_sectionCloudProjects().toSection(collapsible: false));
      cards.add(_betweenGroups);
      cards.add(_groupModels);
      cards.add(_ollamaModels(initiallyExpanded: true));
      // Heretic resta di Linux; Lophius gira anche qui.
      cards.add(_betweenGroups);
      cards.add(_groupHeretic);
      cards.add(const LophiusCard());
    } else if (isMac) {
      // Sul Mac il mazzo di Linux non ha niente da comandare (systemd,
      // qwenctl, DS4): i due motori locali che girano con Metal, la
      // memoria che dividono col processore, poi i progetti sul cloud e i
      // modelli di Ollama, valutati sulla memoria unificata. Prima la
      // scheda diceva una riga sola.
      cards.add(_groupEngine);
      cards.add(_sectionMacEngines().toSection(collapsible: false));
      final remoteNote = _remoteNote(settings);
      if (remoteNote != null) cards.add(remoteNote);
      cards.add(_inGroup);
      cards.add(_sectionCloudProjects().toSection(collapsible: false));
      cards.add(_betweenGroups);
      cards.add(_groupModels);
      cards.add(_ollamaModels(initiallyExpanded: true));
      // Heretic resta di Linux; Lophius gira anche qui.
      cards.add(_betweenGroups);
      cards.add(_groupHeretic);
      cards.add(const LophiusCard());
    } else {
      // Niente runtime locale fuori da Linux: resta la sezione che dice
      // dove gira l'AI, con la testata delle sezioni di Linux. Prima era un
      // GlassCard senza titolo, e la nota sotto diceva «servono le chiavi
      // API» mentre il testo sopra diceva «nessuna chiave da inserire».
      cards.add(_groupEngine);
      cards.add(_sectionWhereAiRuns(settings).toSection(collapsible: false));
      if (isAndroid) {
        cards.add(const SizedBox(height: SettingsSpacing.cardGap));
        cards.add(
          SettingsCard(
            child: Row(
              children: [
                Icon(
                  AppIcons.info,
                  color: Colors.white70,
                  size: AppIcons.smallSize,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    context.l10n.aiAndroidNote,
                    style: SettingsText.helper,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    return cards;
  }

  /// La frase per un Personalizzato fuori da questa macchina: la stessa
  /// nella nota sotto il mazzo dei motori (Linux) e in «Dove gira l'AI»
  /// (fuori da Linux).
  String _remoteSentence(String host) => context.l10n.aiRemoteSentence(host);

  /// La nota sotto il mazzo dei motori quando «Personalizzato» punta a un
  /// server fuori da questa macchina; null altrimenti.
  ///
  /// Era la sezione «Servizi cloud», in fondo alla scheda, che quasi
  /// sempre diceva «nessuno»: la sua sola informazione vera sta ora sotto
  /// la card dove si sceglie l'indirizzo. In una card, come la testata:
  /// sul gradiente del tema chiaro l'ambra da sola non si legge.
  Widget? _remoteNote(ExtendedAppSettings settings) {
    final host = _remoteCustomHost(settings);
    if (host == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SettingsCard(
        key: const ValueKey('engine.remoteNote'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: SettingsWarning(_remoteSentence(host)),
      ),
    );
  }

  /// Dove gira l'AI, fuori da Linux.
  ///
  /// Era «Servizi cloud»: mostrava OpenAI e Higgsfield con «Setup», e il
  /// pulsante apriva una schermata che non salvava la chiave da nessuna
  /// parte, e nessun codice la leggerebbe comunque — l'AI di BrainiacPlus
  /// gira solo in locale, per scelta. Un posto dove incollare una chiave
  /// che finisce nel vuoto è peggio di nessun posto: qui si dice com'è.
  Widget _buildWhereAiRuns(ExtendedAppSettings settings) {
    // Plain text inside its section: it was a card of its own near the top
    // of the tab, the most prominent place, to say «none».
    final remoteHost = _remoteCustomHost(settings);
    if (remoteHost != null) {
      // Ambra della plancia, come gli altri avvisi della scheda. Era
      // l'arancione di sistema iOS: l'ultima tinta fuori palette rimasta
      // nelle impostazioni.
      return Text(
        _remoteSentence(remoteHost),
        style: const TextStyle(
          color: HudTheme.amber,
          fontSize: 13,
          height: 1.4,
        ),
      );
    }
    // Il sottotitolo dice già «Solo su questa macchina»: qui solo ciò che
    // aggiunge, invece di ripeterlo.
    return Text(
      context.l10n.aiAllLocal,
      style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
    );
  }

  /// Whether Ollama answers, from the engines' probe that the engine cards
  /// read too (null until it answers; a failed probe is «no»), and, only
  /// while it does not, whether its system service is there ([unit], null
  /// until `systemctl` answers). Up, Ollama is installed whatever the unit
  /// says: the unit is not even read.
  ({bool? up, OllamaUnit? unit}) _ollamaState() {
    final live = ref.watch(enginesLiveProvider);
    final up = live.hasError && !live.hasValue
        ? false
        : live.valueOrNull?.isUp(LocalAiBackend.ollama);
    return (
      up: up,
      unit: up == false ? ref.watch(ollamaUnitProvider).valueOrNull : null,
    );
  }

  /// One-time installation actions, kept away from the everyday
  /// connection/model controls: install Ollama, or update it. Downloading a
  /// model is in «Modelli di Ollama».
  Widget _buildRuntimeActions({bool fullWidth = false}) {
    // Prima «Installa il runtime» e «Installa con snap» c'erano sempre,
    // anche con Ollama acceso. Poi un Ollama che non risponde era sempre
    // da installare; ma con «Ferma» nella card un Ollama fermo è normale, e
    // uno snap litigherebbe col suo servizio per la porta 11434. Ora la
    // sonda dei motori dice se risponde, come alle card, e da spento il suo
    // servizio dice se c'è: si installa solo un Ollama che manca.
    final (:up, :unit) = _ollamaState();
    final missing = up == false && unit == OllamaUnit.missing;
    final checking = up == null || (up == false && unit == null);
    final installing = ref.watch(ollamaJobsProvider).installing;
    final note = TextStyle(
      color: Colors.white.withValues(alpha: 0.6),
      fontSize: 12,
    );
    // Manutenzione fatta una volta: niente qui è l'azione principale della
    // pagina. Erano due pulsanti pieni, blu e verde, i più forti della
    // scheda insieme a «Ferma».
    final install = <Widget>[
      if (missing) ...[
        SettingsAction(
          label: installing
              ? context.l10n.aiInstalling
              : context.l10n.aiInstallOllama,
          icon: AppIcons.download,
          busy: installing,
          onPressed: _installOllama,
        ),
        SettingsAction(
          label: context.l10n.aiInstallSnap,
          weight: ActionWeight.quiet,
          onPressed: installing
              ? null
              : () => _installOllama(method: LocalAiInstallMethod.snap),
        ),
      ],
      // Rilanciare lo script ufficiale aggiorna Ollama: l'unica cosa
      // sensata da offrire quando c'è già.
      if (up == true)
        SettingsAction(
          label: installing
              ? context.l10n.aiUpdatingOllama
              : context.l10n.aiUpdateOllama,
          icon: AppIcons.refresh,
          weight: ActionWeight.quiet,
          busy: installing,
          onPressed: _installOllama,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (up == true)
          Text(
            context.l10n.aiOllamaUp,
            style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
          ),
        if (checking) Text(context.l10n.aiOllamaChecking, style: note),
        // Fermo col suo servizio: non manca niente, si avvia dalla card.
        if (up == false && unit == OllamaUnit.present)
          Text(
            context.l10n.aiOllamaStopped,
            style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
          ),
        // Disattivato: installarlo non servirebbe, va riattivato.
        if (up == false && unit == OllamaUnit.masked)
          const SettingsWarning(OllamaServiceControl.maskedNote),
        if (install.isNotEmpty) ...[
          if (up == true) const SizedBox(height: 8),
          _actionGroup(install, fullWidth: fullWidth),
        ],
        // Cosa fanno davvero i due pulsanti: lo script passa da pkexec,
        // snap chiede la stessa password. Prima non lo diceva niente.
        if (missing) ...[
          const SizedBox(height: 8),
          Text(context.l10n.aiInstallNote, style: note),
        ],
      ],
    );
  }

  /// Affiancati nel layout largo, uno sotto l'altro a tutta larghezza in
  /// quello stretto.
  Widget _actionGroup(List<Widget> actions, {required bool fullWidth}) {
    if (!fullWidth) {
      return Wrap(spacing: 12, runSpacing: 8, children: actions);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, b) in actions.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          b,
        ],
      ],
    );
  }

  /// L'esito dell'ultima installazione o dell'ultimo aggiornamento di
  /// Ollama; null senza, o quando l'ultimo lavoro è stato uno scaricamento
  /// (il suo esito sta sotto lo scaricamento, in «Modelli di Ollama»).
  String? _installLog() {
    final jobs = ref.watch(ollamaJobsProvider);
    final log = jobs.log?.trim() ?? '';
    return log.isEmpty || jobs.lastJob == OllamaJob.download ? null : log;
  }

  /// Dentro la sezione, che è già una scheda: un riquadro appena
  /// segnato, non una seconda card.
  Widget _buildLogPanel() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                AppIcons.download,
                size: AppIcons.smallSize,
                color: Colors.white.withValues(alpha: 0.8),
              ),
              const SizedBox(width: 10),
              Text(
                context.l10n.aiInstallResult,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            _installLog() ?? '',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
  }

  /// L'installazione continua anche lasciando la scheda: TabBarView la
  /// smonta, e l'esito ora resta in ollamaJobsProvider.
  Future<void> _installOllama({
    LocalAiInstallMethod method = LocalAiInstallMethod.script,
  }) => ref.read(ollamaJobsProvider.notifier).install(method);
}

/// Una sezione della scheda AI: cosa dice e cosa mostra, senza sapere in
/// quale layout finirà. I due layout la rendono con la densità che
/// preferiscono — non ricopiano la sua copia.
class _AiSection {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget Function() build;

  const _AiSection({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.build,
  });

  /// La chiave è il titolo: aperta o chiusa è uno stato della sezione, non
  /// del posto che occupa. Senza, cambiando motore le sezioni scorrevano di
  /// posizione e ognuna ereditava lo stato di quella che stava lì prima:
  /// passando a DS4 il «Binario ds4», che non ha freccia, prendeva lo stato
  /// chiuso del motore decisioni e restava chiuso per sempre. (L'unica
  /// sezione col titolo che cambia da sé, il profilo scelto, sta nella
  /// pagina dei parametri, con la sua chiave fissa.)
  CollapsibleSection toSection({
    bool collapsible = true,
    bool initiallyExpanded = false,
    Listenable? openOn,
  }) => CollapsibleSection(
    key: ValueKey(title),
    collapsible: collapsible,
    initiallyExpanded: initiallyExpanded,
    openOn: openOn,
    icon: icon,
    title: title,
    subtitle: subtitle,
    child: build(),
  );
}
