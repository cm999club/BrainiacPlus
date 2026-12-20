import 'package:material_ui/material_ui.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../../../core/theme/app_icons.dart';
import '../../widgets/agent/autonomy_section.dart';
import '../../widgets/ai/agent_models_section.dart';
import '../../widgets/ai/autopilot_card.dart';
import '../../widgets/ai/collapsible_section.dart';
import '../../widgets/ai/decision_engine_card.dart';
import '../../widgets/ai/model_params/profile_summary.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_link_row.dart';
import '../pages/model_params_page.dart';
import '../../widgets/settings_group_header.dart';
import '../../widgets/settings_focus.dart';
import '../../widgets/settings_spacing.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Agente: quanto fa da solo, cosa deve chiederti prima di agire, e chi
/// lavora ai compiti con quale modello.
///
/// Autopilota, motore decisioni e modelli per agente stavano nella scheda
/// AI, nel gruppo AGENTI fra le immagini e i server MCP: chi si chiedeva
/// «perché si è fermato?» o «perché mi chiede conferma?» doveva sapere che
/// la risposta era lì, fra i modelli. Sono le stesse sezioni, con gli stessi
/// titoli; qui sempre aperte, perché la scheda è corta. L'autonomia, che si
/// cambiava solo dalla plancia, apre la scheda: è la risposta più corta a
/// «quanto fa da solo».
///
/// I gruppi e le loro frasi sono quelli della spec
/// (docs/superpowers/specs/2026-11-19-settings-ia-design.md, «Agente»).
///
/// COME RISPONDE (ragionamento, lunghezza e tempo di ogni uso, e la riga
/// verso «Parametri del modello») stava in fondo alla scheda Motore: è come
/// lavorano la chat, l'Agente e la squadra, non quale programma risponde, e
/// il Motore era la scheda più lunga (l'utente, 2026-12-14: «ancora troppe
/// informazioni»). Sta accanto a SQUADRA: chi lavora, e quanto può durare.
///
/// Da [Breakpoints.wide] due colonne, come Sistema, Voce, Telefoni e
/// Strumenti: a sinistra quanto fa da solo e cosa chiede (AUTONOMIA,
/// SICUREZZA), a destra con cosa lavora (SQUADRA, COME RISPONDE). Sotto, la
/// colonna leggibile di prima, nello stesso ordine.
class AgentTab extends StatelessWidget {
  const AgentTab({super.key});

  @override
  Widget build(BuildContext context) {
    final behaviour = <Widget>[
      SettingsGroupHeader(
        context.l10n.agGroupAutonomy,
        key: const ValueKey('group.AUTONOMIA'),
        description: context.l10n.agGroupAutonomyDesc,
      ),
      // La stessa scelta della manopola della plancia: una sola
      // impostazione, due posti dove si cambia.
      CollapsibleSection(
        key: const ValueKey('Autonomia'),
        collapsible: false,
        icon: AppIcons.slidersHorizontal,
        title: context.l10n.gateAutonomy,
        subtitle: context.l10n.agAutonomySub,
        child: const AutonomySection(),
      ),
      const SizedBox(height: SettingsSpacing.cardGap),
      // Decide quanto un compito va avanti da solo, e chi si chiede
      // «perché si è fermato?» la cerca qui.
      CollapsibleSection(
        key: const ValueKey('Autopilota (modalità Agente)'),
        collapsible: false,
        icon: AppIcons.replay,
        title: context.l10n.agAutopilot,
        subtitle: context.l10n.agAutopilotSub,
        child: const AutopilotCard(),
      ),
      const SizedBox(height: SettingsSpacing.groupGap),
      SettingsGroupHeader(
        context.l10n.agGroupSafety,
        key: const ValueKey('group.SICUREZZA'),
        description: context.l10n.agGroupSafetyDesc,
      ),
      // Era un pannello a parte, sempre aperto anche dove le sezioni
      // si chiudevano pur dicendosi «Facoltativo»: ora è una sezione
      // come le altre.
      CollapsibleSection(
        key: const ValueKey('Motore decisioni'),
        collapsible: false,
        icon: AppIcons.decisions,
        title: context.l10n.agDecisionEngine,
        subtitle: context.l10n.agDecisionEngineSub,
        child: const DecisionEngineCard(),
      ),
    ];
    final work = <Widget>[
      SettingsGroupHeader(
        context.l10n.agGroupTeam,
        key: const ValueKey('group.SQUADRA'),
        description: context.l10n.agGroupTeamDesc,
      ),
      // Le persone, non il robot: «Modelli per agente» e «Server MCP»
      // avevano la stessa icona, una dopo l'altra. Il sottotitolo
      // diceva «Dai a una persona il suo modello — le altre seguono il
      // preset»: tre termini per due concetti, e nessuno era
      // «Globale», la parola scritta su ogni riga.
      CollapsibleSection(
        key: const ValueKey('Modelli per agente'),
        collapsible: false,
        icon: AppIcons.agents,
        title: context.l10n.agModels,
        subtitle: context.l10n.agModelsSub,
        child: const AgentModelsSection(),
      ),
      const SizedBox(height: SettingsSpacing.groupGap),
      // Con cosa gira ogni uso: motore e modello, ragionamento, lunghezza
      // con i minuti che costa sul motore in uso, tempo massimo. Un tocco su
      // una riga apre la pagina dei parametri già scesa sul suo editor.
      SettingsGroupHeader(
        context.l10n.aiGroupResponse,
        key: const ValueKey('agent.group.response'),
        description: context.l10n.aiGroupResponseDesc,
      ),
      CollapsibleSection(
        key: ValueKey(context.l10n.aiResponse),
        collapsible: false,
        icon: AppIcons.responseProfiles,
        title: context.l10n.aiResponse,
        subtitle: context.l10n.aiResponseSub,
        child: ProfileSummary(
          onOpen: (_) => ModelParamsPage.open(context, toEditor: true),
        ),
      ),
      const SizedBox(height: SettingsSpacing.cardGap),
      // La riga verso la pagina dei parametri, sotto il riepilogo: apre il
      // profilo scelto adesso, dall'alto, sulla scelta del profilo.
      SettingsCard(
        padding: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: SettingsLinkRow(
          key: const ValueKey('agent.paramsLink'),
          icon: AppIcons.edit,
          title: context.l10n.pgParamsTitle,
          subtitle: context.l10n.aiResponseLink,
          onTap: () => ModelParamsPage.open(context),
        ),
      ),
    ];
    const gap = SizedBox(height: SettingsSpacing.groupGap);

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.isWideDesktop) {
          // A sinistra, sulla griglia a 24 della striscia delle schede, e
          // fino a maxContent: oltre, su un monitor ultra-largo, le righe
          // della squadra finivano lontane dal loro menu.
          return Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: Breakpoints.maxContent,
              ),
              child: ListView(
                scrollCacheExtent: settingsWholeTabCache,
                padding: SettingsSpacing.page,
                children: [
                  Row(
                    key: const ValueKey('agent.columns'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SettingsTraversalGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: behaviour,
                          ),
                        ),
                      ),
                      const SizedBox(width: 32),
                      Expanded(
                        child: SettingsTraversalGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: work,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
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
            child: ListView(
              // Intera: il Tab trova solo i controlli costruiti
              // (settingsWholeTabCache).
              scrollCacheExtent: settingsWholeTabCache,
              padding: SettingsSpacing.page,
              children: [...behaviour, gap, ...work],
            ),
          ),
        );
      },
    );
  }
}
