import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'automation.dart';
import 'automation_enums.dart';

/// Template for creating new automations
class AutomationTemplate {
  final String id;
  final String name;
  final String description;
  final AutomationCategory category;
  final ServiceProvider service;
  final AutomationMode preferredMode;
  final String? cronSchedule;
  final List<String> requiredFields;
  final List<String> tags;
  final bool isPremium;

  /// Cosa deve fare, per i template che l'agente sa eseguire davvero.
  /// Null = descrive un'integrazione di servizio che ancora non esiste.
  final String? prompt;

  const AutomationTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.service,
    this.preferredMode = AutomationMode.hybrid,
    this.cronSchedule,
    this.requiredFields = const [],
    this.tags = const [],
    this.isPremium = false,
    this.prompt,
  });

  /// Lo stesso modello col nome, la descrizione e l'istruzione nella lingua
  /// di [t]. Un modello senza traduzione (gli stub) resta com'è.
  AutomationTemplate localizedIn(AppLocalizations t) {
    final words = switch (id) {
      'tmpl_projects_checkup' => (
        t.tplCheckupName,
        t.tplCheckupDesc,
        t.tplCheckupPrompt,
      ),
      'tmpl_disk_watch' => (t.tplDiskName, t.tplDiskDesc, t.tplDiskPrompt),
      'tmpl_weekly_digest' => (
        t.tplWeeklyName,
        t.tplWeeklyDesc,
        t.tplWeeklyPrompt,
      ),
      'tmpl_dependency_check' => (
        t.tplDepsName,
        t.tplDepsDesc,
        t.tplDepsPrompt,
      ),
      _ => null,
    };
    if (words == null) return this;
    final (name, description, prompt) = words;
    // Nella lingua in cui è scritto è lui stesso: chi lo confronta per
    // identità (la galleria e i suoi test) lo ritrova.
    if (name == this.name &&
        description == this.description &&
        prompt == this.prompt) {
      return this;
    }
    return AutomationTemplate(
      id: id,
      name: name,
      description: description,
      category: category,
      service: service,
      preferredMode: preferredMode,
      cronSchedule: cronSchedule,
      requiredFields: requiredFields,
      tags: tags,
      isPremium: isPremium,
      prompt: prompt,
    );
  }

  /// True quando questo template, usato così com'è, parte davvero.
  bool get isRunnable => prompt != null && prompt!.trim().isNotEmpty;

  Automation toAutomation({Map<String, dynamic>? config, String? id}) {
    final now = DateTime.now();
    return Automation(
      id: id ?? 'auto_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      description: description,
      category: category,
      service: service,
      preferredMode: preferredMode,
      cronSchedule: cronSchedule,
      // `prompt` è l'unico campo che il motore consegna all'agente.
      config: config ?? {if (isRunnable) 'prompt': prompt},
      createdAt: now,
      updatedAt: now,
      tags: tags,
    );
  }
}

/// Automation template library with pre-configured automations
class AutomationTemplates {
  /// I template che l'agente sa eseguire davvero: hanno un'istruzione, e
  /// quindi il motore li consegna alla coda invece di finire negli stub.
  /// Definiti una volta sola qui, e riportati in [templates] così che
  /// `getTemplateById` li risolva con lo stesso id.
  ///
  /// Sono i soli che la pagina mostra, nella galleria «Parti da un
  /// modello». La descrizione è il testo della loro scheda: dice quando
  /// parte, con l'ora scritta come nel resto della pagina («alle 08:00»), e
  /// cosa non fa. Prima diceva «ogni mattina» senza l'ora, poi «alle 8»
  /// sopra un chip «08:00»; e un limite lo prometteva anche quando
  /// l'istruzione non lo chiedeva («Non corregge niente» su un controllo
  /// che lancia i test). Ora ogni limite della scheda è una frase
  /// dell'istruzione («Non cancellare niente»): il test della galleria li
  /// confronta, come confronta l'ora con il cron. Senza progetto l'agente
  /// lavora nella sandbox, quindi nessuna scheda promette «i tuoi
  /// progetti»: dove lavora lo dice la nota sotto le schede.
  ///
  /// Il limite è scritto con spazi che non vanno a capo (\u00a0): «Non
  /// corregge niente» resta su una riga a ogni larghezza, invece di
  /// lasciare «niente.» da solo sotto la frase.
  static const List<AutomationTemplate> runnable = [
    AutomationTemplate(
      id: 'tmpl_projects_checkup',
      name: 'Controllo mattutino dei progetti',
      description:
          'Ogni mattina alle 08:00 controlla git e lancia i test dei '
          'progetti, poi ti dice cosa non va, il peggio per primo. '
          'Non\u00a0corregge\u00a0niente.',
      category: AutomationCategory.development,
      service: ServiceProvider.custom,
      cronSchedule: '0 8 * * *',
      tags: ['progetti', 'git', 'test'],
      prompt:
          'Controlla i progetti nel workspace. Per ognuno guarda lo stato '
          'git (modifiche non committate, branch avanti o indietro) e, dove '
          'esiste un gate di test, eseguilo. Riassumi in poche righe cosa '
          'richiede attenzione, mettendo per primo quello messo peggio. Se '
          'va tutto bene, dillo in una riga sola. Non correggere niente: '
          'riferisci e basta.',
    ),
    AutomationTemplate(
      id: 'tmpl_disk_watch',
      name: 'Guardia dello spazio su disco',
      description:
          // Uno spazio che non va a capo (\u00a0) prima del «%»: «85» e «%»
          // restano insieme a ogni larghezza.
          'Ogni sera alle 20:00 guarda lo spazio sui dischi: se uno è pieno '
          'oltre l\'85\u00a0%, ti elenca le cartelle più grandi della home. '
          'Non\u00a0cancella\u00a0niente.',
      category: AutomationCategory.monitoring,
      service: ServiceProvider.custom,
      cronSchedule: '0 20 * * *',
      tags: ['disco', 'sistema', 'pulizia'],
      prompt:
          'Controlla lo spazio libero sui dischi montati. Se qualcuno è '
          'sopra l\'85 per cento, trova le dieci cartelle più grandi sotto '
          'la home e dimmi quali sono, con la loro dimensione. Non '
          'cancellare niente: proponi e basta.',
    ),
    AutomationTemplate(
      id: 'tmpl_weekly_digest',
      name: 'Riepilogo della settimana',
      description:
          'Il venerdì alle 18:00 ti riassume i commit degli ultimi sette '
          'giorni, progetto per progetto. Non\u00a0modifica\u00a0niente.',
      category: AutomationCategory.reporting,
      service: ServiceProvider.custom,
      cronSchedule: '0 18 * * 5',
      tags: ['riepilogo', 'git', 'settimana'],
      prompt:
          'Per ogni progetto nel workspace, leggi i commit degli ultimi '
          'sette giorni e scrivi un riepilogo breve di cosa è cambiato, '
          'raggruppato per progetto. Salta i progetti senza commit. Non '
          'modificare niente: leggi e riassumi.',
    ),
    AutomationTemplate(
      id: 'tmpl_dependency_check',
      name: 'Dipendenze da aggiornare',
      description:
          'Il lunedì alle 09:00 ti elenca le dipendenze dei progetti rimaste '
          'indietro di una versione maggiore o con avvisi di sicurezza. '
          'Non\u00a0aggiorna\u00a0niente.',
      category: AutomationCategory.development,
      service: ServiceProvider.custom,
      cronSchedule: '0 9 * * 1',
      tags: ['dipendenze', 'manutenzione'],
      prompt:
          'Per ogni progetto nel workspace, controlla se ci sono dipendenze '
          'con versioni più recenti disponibili, usando il comando adatto al '
          'toolchain del progetto. Elenca solo quelle indietro di una '
          'versione major o con avvisi di sicurezza. Non aggiornare niente.',
    ),
  ];

  static final List<Automation> templates = [
    // Gli eseguibili, con lo stesso id che vede la scheda.
    ...runnable.map((t) => t.toAutomation(id: t.id)),

    // ===== SOCIAL MEDIA =====
    _createTemplate(
      id: 'tmpl_instagram_daily_post',
      name: 'Daily Instagram Post',
      description:
          'Automatically post to Instagram daily with AI-generated content',
      category: AutomationCategory.socialMedia,
      service: ServiceProvider.instagram,
      cronSchedule: '0 18 * * *', // 6 PM daily
      tags: ['instagram', 'ai', 'content', 'daily'],
    ),

    _createTemplate(
      id: 'tmpl_instagram_story',
      name: 'Instagram Story Automation',
      description: 'Post engaging stories multiple times per day',
      category: AutomationCategory.socialMedia,
      service: ServiceProvider.instagram,
      cronSchedule: '0 9,15,21 * * *', // 9 AM, 3 PM, 9 PM
      tags: ['instagram', 'story', 'engagement'],
    ),

    _createTemplate(
      id: 'tmpl_twitter_thread',
      name: 'Twitter Thread Publisher',
      description: 'Create and publish Twitter threads from blog posts',
      category: AutomationCategory.socialMedia,
      service: ServiceProvider.twitter,
      tags: ['twitter', 'thread', 'content'],
    ),

    _createTemplate(
      id: 'tmpl_linkedin_article',
      name: 'LinkedIn Article Sync',
      description: 'Automatically post professional content to LinkedIn',
      category: AutomationCategory.socialMedia,
      service: ServiceProvider.linkedin,
      cronSchedule: '0 10 * * 1,3,5', // Mon, Wed, Fri at 10 AM
      tags: ['linkedin', 'article', 'professional'],
    ),

    _createTemplate(
      id: 'tmpl_cross_post',
      name: 'Cross-Platform Posting',
      description:
          'Post the same content to Instagram, Facebook, Twitter, and LinkedIn',
      category: AutomationCategory.socialMedia,
      service: ServiceProvider.custom,
      tags: ['cross-post', 'multi-platform'],
    ),

    // ===== PRODUCTIVITY =====
    _createTemplate(
      id: 'tmpl_gmail_to_notion',
      name: 'Gmail to Notion',
      description: 'Save important emails to Notion database',
      category: AutomationCategory.productivity,
      service: ServiceProvider.google,
      tags: ['gmail', 'notion', 'email', 'organization'],
    ),

    _createTemplate(
      id: 'tmpl_calendar_sync',
      name: 'Calendar Event Creator',
      description: 'Create Google Calendar events from emails or tasks',
      category: AutomationCategory.productivity,
      service: ServiceProvider.google,
      tags: ['calendar', 'scheduling', 'productivity'],
    ),

    _createTemplate(
      id: 'tmpl_task_reminder',
      name: 'Smart Task Reminders',
      description: 'Get reminders for upcoming tasks and deadlines',
      category: AutomationCategory.productivity,
      service: ServiceProvider.notion,
      cronSchedule: '0 8 * * *', // 8 AM daily
      tags: ['tasks', 'reminders', 'productivity'],
    ),

    _createTemplate(
      id: 'tmpl_file_backup',
      name: 'Auto File Backup to Drive',
      description: 'Automatically backup files to Google Drive',
      category: AutomationCategory.productivity,
      service: ServiceProvider.google,
      cronSchedule: '0 2 * * *', // 2 AM daily
      tags: ['backup', 'drive', 'files'],
    ),

    // ===== COMMUNICATION =====
    _createTemplate(
      id: 'tmpl_slack_digest',
      name: 'Daily Slack Digest',
      description: 'Get a summary of important Slack messages',
      category: AutomationCategory.communication,
      service: ServiceProvider.slack,
      cronSchedule: '0 17 * * 1-5', // 5 PM weekdays
      tags: ['slack', 'digest', 'summary'],
    ),

    _createTemplate(
      id: 'tmpl_auto_reply',
      name: 'Auto-reply Manager',
      description: 'Send automatic replies to emails and messages',
      category: AutomationCategory.communication,
      service: ServiceProvider.google,
      tags: ['email', 'auto-reply', 'communication'],
    ),

    _createTemplate(
      id: 'tmpl_telegram_alerts',
      name: 'Telegram Alert System',
      description: 'Get notifications for important events via Telegram',
      category: AutomationCategory.communication,
      service: ServiceProvider.telegram,
      tags: ['telegram', 'alerts', 'notifications'],
    ),

    // ===== DATA SYNC =====
    _createTemplate(
      id: 'tmpl_sheets_logger',
      name: 'Google Sheets Logger',
      description: 'Log data automatically to Google Sheets',
      category: AutomationCategory.dataSync,
      service: ServiceProvider.google,
      tags: ['sheets', 'logging', 'data'],
    ),

    _createTemplate(
      id: 'tmpl_notion_database_sync',
      name: 'Notion Database Sync',
      description: 'Sync data between multiple Notion databases',
      category: AutomationCategory.dataSync,
      service: ServiceProvider.notion,
      cronSchedule: '*/30 * * * *', // Every 30 minutes
      tags: ['notion', 'sync', 'database'],
    ),

    _createTemplate(
      id: 'tmpl_csv_import',
      name: 'CSV Auto-import',
      description: 'Import CSV files automatically to database',
      category: AutomationCategory.dataSync,
      service: ServiceProvider.custom,
      tags: ['csv', 'import', 'data'],
    ),

    // ===== MONITORING =====
    _createTemplate(
      id: 'tmpl_website_monitor',
      name: 'Website Uptime Monitor',
      description: 'Monitor website uptime and get alerts',
      category: AutomationCategory.monitoring,
      service: ServiceProvider.custom,
      cronSchedule: '*/5 * * * *', // Every 5 minutes
      tags: ['monitoring', 'uptime', 'alerts'],
    ),

    _createTemplate(
      id: 'tmpl_social_stats',
      name: 'Social Media Stats Tracker',
      description: 'Track follower growth and engagement metrics',
      category: AutomationCategory.monitoring,
      service: ServiceProvider.custom,
      cronSchedule: '0 0 * * *', // Midnight daily
      tags: ['analytics', 'social-media', 'stats'],
    ),

    // ===== REPORTING =====
    _createTemplate(
      id: 'tmpl_weekly_report',
      name: 'Weekly Summary Report',
      description: 'Generate and email weekly activity report',
      category: AutomationCategory.reporting,
      service: ServiceProvider.google,
      cronSchedule: '0 9 * * 1', // Monday 9 AM
      tags: ['report', 'weekly', 'summary'],
    ),

    _createTemplate(
      id: 'tmpl_analytics_dashboard',
      name: 'Analytics Dashboard Update',
      description: 'Update analytics dashboard with latest data',
      category: AutomationCategory.reporting,
      service: ServiceProvider.google,
      cronSchedule: '0 */6 * * *', // Every 6 hours
      tags: ['analytics', 'dashboard', 'reporting'],
    ),

    // ===== MARKETING =====
    _createTemplate(
      id: 'tmpl_email_campaign',
      name: 'Automated Email Campaign',
      description: 'Send scheduled marketing emails',
      category: AutomationCategory.marketing,
      service: ServiceProvider.google,
      tags: ['email', 'marketing', 'campaign'],
    ),

    _createTemplate(
      id: 'tmpl_content_curation',
      name: 'Content Curation Bot',
      description: 'Find and share relevant content automatically',
      category: AutomationCategory.marketing,
      service: ServiceProvider.custom,
      cronSchedule: '0 10,16 * * *', // 10 AM and 4 PM
      tags: ['content', 'curation', 'marketing'],
    ),

    // ===== DEVELOPMENT =====
    _createTemplate(
      id: 'tmpl_github_backup',
      name: 'GitHub Repo Backup',
      description: 'Backup GitHub repositories automatically',
      category: AutomationCategory.development,
      service: ServiceProvider.github,
      cronSchedule: '0 3 * * 0', // Sunday 3 AM
      tags: ['github', 'backup', 'development'],
    ),

    _createTemplate(
      id: 'tmpl_deploy_notify',
      name: 'Deployment Notifications',
      description: 'Get notified about deployments and builds',
      category: AutomationCategory.development,
      service: ServiceProvider.github,
      tags: ['deployment', 'notifications', 'ci-cd'],
    ),
  ];

  static Automation _createTemplate({
    required String id,
    required String name,
    required String description,
    required AutomationCategory category,
    required ServiceProvider service,
    String? cronSchedule,
    List<String> tags = const [],
    String? prompt,
  }) {
    return Automation(
      id: id,
      name: name,
      description: description,
      category: category,
      service: service,
      preferredMode: AutomationMode.hybrid,
      triggerType: cronSchedule != null
          ? TriggerType.scheduled
          : TriggerType.manual,
      status: AutomationStatus.idle,
      // `prompt` è l'unico campo che il motore consegna all'agente: un
      // template che ce l'ha si esegue davvero, uno che non ce l'ha
      // descrive un'integrazione che ancora non esiste.
      config: prompt == null ? const {} : {'prompt': prompt},
      cronSchedule: cronSchedule,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      isTemplate: true,
      tags: tags,
    );
  }

  static List<Automation> getByCategory(AutomationCategory category) {
    return templates.where((t) => t.category == category).toList();
  }

  static List<Automation> getByService(ServiceProvider service) {
    return templates.where((t) => t.service == service).toList();
  }

  static List<Automation> searchTemplates(String query) {
    final lowerQuery = query.toLowerCase();
    return templates.where((t) {
      return t.name.toLowerCase().contains(lowerQuery) ||
          t.description.toLowerCase().contains(lowerQuery) ||
          t.tags.any((tag) => tag.toLowerCase().contains(lowerQuery));
    }).toList();
  }

  static Automation? getTemplateById(String id) {
    try {
      return templates.firstWhere((t) => t.id == id);
    } catch (e) {
      return null;
    }
  }

  /// Template list for UI (with better metadata)
  static final List<AutomationTemplate> all = [
    // Prima quelli che partono davvero.
    ...runnable,
    // Social Media
    const AutomationTemplate(
      id: 'tmpl_instagram_daily',
      name: 'Daily Instagram Post',
      description:
          'Automatically post to Instagram daily with AI-generated content',
      category: AutomationCategory.socialMedia,
      service: ServiceProvider.instagram,
      cronSchedule: '0 18 * * *',
      requiredFields: ['Caption', 'Hashtags', 'Image Source'],
      tags: ['instagram', 'ai', 'daily'],
    ),
    const AutomationTemplate(
      id: 'tmpl_instagram_story',
      name: 'Instagram Stories',
      description: 'Post engaging stories 3 times a day automatically',
      category: AutomationCategory.socialMedia,
      service: ServiceProvider.instagram,
      cronSchedule: '0 9,15,21 * * *',
      requiredFields: ['Story Content', 'Media Type'],
      tags: ['instagram', 'story'],
    ),
    const AutomationTemplate(
      id: 'tmpl_tiktok_video',
      name: 'TikTok Video Publisher',
      description: 'Upload and publish TikTok videos with trending hashtags',
      category: AutomationCategory.socialMedia,
      service: ServiceProvider.tiktok,
      requiredFields: ['Video File', 'Description', 'Hashtags'],
      tags: ['tiktok', 'video'],
      isPremium: true,
    ),

    // Productivity
    const AutomationTemplate(
      id: 'tmpl_notion_sync',
      name: 'Notion Database Sync',
      description: 'Sync data between Google Sheets and Notion databases',
      category: AutomationCategory.productivity,
      service: ServiceProvider.notion,
      preferredMode: AutomationMode.api,
      requiredFields: ['Notion Database ID', 'Google Sheet URL'],
      tags: ['notion', 'sync', 'data'],
    ),
    const AutomationTemplate(
      id: 'tmpl_email_digest',
      name: 'Daily Email Digest',
      description: 'Compile and send daily digest of important emails',
      category: AutomationCategory.productivity,
      service: ServiceProvider.google,
      cronSchedule: '0 8 * * *',
      requiredFields: ['Email Filters', 'Recipient Email'],
      tags: ['email', 'digest'],
    ),

    // Communication
    const AutomationTemplate(
      id: 'tmpl_slack_standup',
      name: 'Daily Standup Bot',
      description: 'Automated daily standup reminders and collection',
      category: AutomationCategory.communication,
      service: ServiceProvider.slack,
      cronSchedule: '0 9 * * 1-5',
      requiredFields: ['Slack Channel', 'Team Members'],
      tags: ['slack', 'standup', 'team'],
    ),

    // Marketing
    const AutomationTemplate(
      id: 'tmpl_analytics_report',
      name: 'Weekly Analytics Report',
      description: 'Generate and share weekly social media analytics',
      category: AutomationCategory.marketing,
      service: ServiceProvider.google,
      cronSchedule: '0 9 * * 1',
      requiredFields: ['Data Sources', 'Report Template'],
      tags: ['analytics', 'reporting'],
      isPremium: true,
    ),
  ];
}

/// Gli id dei modelli già fra le tue [automations]: quelli di cui
/// un'automazione ha il nome, o l'istruzione (`config['prompt']`), a meno
/// degli spazi attorno.
///
/// Prima la galleria mostrava «Controllo mattutino dei progetti» proprio
/// sotto l'automazione con lo stesso nome, senza dirlo: una seconda copia
/// sarebbe partita nello stesso minuto, in fila sulla stessa GPU. Usare un
/// modello due volte resta una scelta (la scheda tiene «Usa questo
/// modello»); la scheda dice solo che c'è già. Basta il nome o
/// l'istruzione: partendo da un modello, chi cambia l'uno di solito tiene
/// l'altro.
///
/// Sta qui, accanto ai modelli, e non nella galleria: così la può leggere
/// anche l'editor, per i suoi chip «Parti da un modello», che la galleria
/// non la può importare (`automation_guards_test`).
///
/// In ogni lingua: un modello usato in inglese resta «già tra le tue» anche
/// con l'app in italiano.
Set<String> templatesInUse(Iterable<Automation> automations) {
  final names = <String>{};
  final prompts = <String>{};
  for (final automation in automations) {
    names.add(automation.name.trim());
    final prompt = automation.config['prompt'];
    if (prompt is String) prompts.add(prompt.trim());
  }
  final languages = [
    for (final locale in AppLocalizations.supportedLocales)
      lookupAppLocalizations(locale),
  ];
  return {
    for (final template in AutomationTemplates.runnable)
      for (final t in languages)
        if (template.localizedIn(t) case final shown
            when names.contains(shown.name.trim()) ||
                prompts.contains(shown.prompt?.trim()))
          template.id,
  };
}
