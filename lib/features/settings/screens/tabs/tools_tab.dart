import 'package:material_ui/material_ui.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/vault/widgets/vault_settings_card.dart';
import '../../widgets/ai/browser_section.dart';
import '../../widgets/ai/collapsible_section.dart';
import '../../widgets/ai/research_section.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_group_header.dart';
import '../../widgets/settings_focus.dart';
import '../../widgets/settings_spacing.dart';
import '../../widgets/tools/integrations_grid.dart';
import '../../widgets/tools/project_roots_section.dart';
import '../pages/mcp_servers_page.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Strumenti: cosa può usare l'assistente. Il browser e le fonti della
/// ricerca, i server MCP, le cartelle dove stanno i progetti e il vault
/// dove finisce la sua memoria.
///
/// Browser, ricerca e server MCP stavano nella scheda AI, nel gruppo AGENTI;
/// il vault in fondo a Generali; le cartelle dei progetti solo in un foglio
/// della plancia. Chi cercava «browser», «MCP» o «progetti» non sapeva in
/// quale scheda guardare. Sono le stesse sezioni, con gli stessi titoli; qui
/// sempre aperte, perché la scheda è corta. Browser e ricerca restano due
/// sezioni distinte, vicine: uno legge le pagine, l'altra trova le fonti. I
/// server MCP, la sezione più lunga e la più rara da toccare, hanno una
/// pagina loro: qui la riga che la apre, con quanti sono attivi e quanti
/// non rispondono.
///
/// I gruppi e le loro frasi sono quelli della spec
/// (docs/superpowers/specs/2026-11-19-settings-ia-design.md, «Strumenti»).
class ToolsTab extends StatelessWidget {
  const ToolsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final web = <Widget>[
      SettingsGroupHeader(
        context.l10n.tlGroupWeb,
        key: const ValueKey('group.WEB'),
        description: context.l10n.tlGroupWebDesc,
      ),
      // Il motore del browser dello strumento `browser`: Playwright o
      // Chrome DevTools, e se le pagine possono far girare script.
      CollapsibleSection(
        key: const ValueKey('Browser'),
        collapsible: false,
        icon: AppIcons.globe,
        title: context.l10n.tlBrowser,
        subtitle: context.l10n.tlBrowserSub,
        child: const BrowserSection(),
      ),
      const SizedBox(height: SettingsSpacing.cardGap),
      // Da dove l'assistente prende le fonti quando approfondisce: la
      // ricerca locale (SearXNG) e, per scelta del progetto, NotebookLM.
      // La lente: nessun'altra testata la usa.
      CollapsibleSection(
        key: const ValueKey('Ricerca'),
        collapsible: false,
        icon: AppIcons.search,
        title: context.l10n.tlResearch,
        subtitle: context.l10n.tlResearchSub,
        child: const ResearchSection(),
      ),
    ];
    final integrations = <Widget>[
      SettingsGroupHeader(
        context.l10n.tlGroupIntegrations,
        key: const ValueKey('group.INTEGRAZIONI'),
        description: context.l10n.tlGroupIntegrationsDesc,
      ),
      // GitHub, WhatsApp, SEO e servizi locali con il loro stato: un clic
      // apre la loro pagina di Connessioni.
      const IntegrationsGrid(),
      const SizedBox(height: SettingsSpacing.cardGap),
      // La riga tiene la chiave che aveva la sezione in linea: è lei, ora,
      // la «Server MCP» della scheda. Senza rientro attorno, l'onda
      // d'inchiostro arriva al bordo della card.
      const SettingsCard(
        key: ValueKey('tools.mcp'),
        padding: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: McpServersLinkRow(key: ValueKey('Server MCP')),
      ),
    ];
    final projects = <Widget>[
      SettingsGroupHeader(
        context.l10n.tlGroupProjects,
        key: const ValueKey('group.PROGETTI E MEMORIA'),
        description: context.l10n.tlGroupProjectsDesc,
      ),
      // Le cartelle che la plancia scandisce, e «Gestisci» che apre lo
      // stesso foglio della plancia.
      CollapsibleSection(
        key: const ValueKey('Cartelle dei progetti'),
        collapsible: false,
        icon: AppIcons.folder,
        title: context.l10n.tlProjectFolders,
        subtitle: context.l10n.tlProjectFoldersSub,
        child: const ProjectRootsSection(),
      ),
      // Sotto l'intestazione del gruppo, senza il suo occhiello; e niente,
      // dove il vault non c'è (Android).
      const VaultSettingsSection(label: false),
    ];
    const gap = SizedBox(height: SettingsSpacing.groupGap);

    return LayoutBuilder(
      builder: (context, constraints) {
        // Su una finestra larga due colonne, come Sistema, Telefoni e Voce:
        // a sinistra il web (browser e ricerca, le due sezioni lunghe), a
        // destra le integrazioni, le cartelle dei progetti e il vault. In
        // colonna le cartelle stavano a tre schermate dalla testata.
        if (constraints.maxWidth >= Breakpoints.wide) {
          return ListView(
            scrollCacheExtent: settingsWholeTabCache,
            padding: SettingsSpacing.page,
            children: [
              Row(
                key: const ValueKey('tools.columns'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: FocusTraversalGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: web,
                      ),
                    ),
                  ),
                  const SizedBox(width: 32),
                  Expanded(
                    child: FocusTraversalGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [...integrations, gap, ...projects],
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
            child: ListView(
              // Intera: il Tab trova solo i controlli costruiti
              // (settingsWholeTabCache).
              scrollCacheExtent: settingsWholeTabCache,
              padding: SettingsSpacing.page,
              children: [...web, gap, ...integrations, gap, ...projects],
            ),
          ),
        );
      },
    );
  }
}
