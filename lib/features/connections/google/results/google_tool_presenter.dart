import 'package:material_ui/material_ui.dart';

import '../../../../core/google/google_remote_mcp.dart';
import '../../../../core/google/google_workspace.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/models/tool_outcome.dart';
import '../../../ai_assistant/widgets/chat/tool_presenter.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../google_parts.dart';
import 'google_box.dart';
import 'google_box_parts.dart';
import 'google_result.dart';
import 'hosted_results.dart';
import 'suite_results.dart';

/// How the chat shows what came from Google: the step by the name of the
/// product, and under the answer a box made for it.
class GoogleToolPresenter extends ToolPresenter {
  const GoogleToolPresenter();

  static GoogleRemoteService? _hosted(ToolOutcome o) =>
      GoogleRemoteService.values.where((s) => s.server == o.server).firstOrNull;

  @override
  bool handles(ToolOutcome outcome) =>
      outcome.name != null &&
      (outcome.server == kGoogleMcpServerName || _hosted(outcome) != null);

  /// Which product [outcome] came from; null for the sign-in of the suite.
  static GoogleSource? sourceOf(ToolOutcome outcome) {
    if (_hosted(outcome) case final s?) return GoogleHostedSource(s);
    final service = googleServiceOfTool(outcome.name ?? '');
    return service == null ? null : GoogleSuiteSource(service);
  }

  /// What the box shows; null when there is nothing worth one.
  static GoogleResult? resultOf(ToolOutcome outcome) {
    final tool = outcome.name;
    if (!outcome.ok || tool == null) return null;
    final cut = outcome.truncated;
    var text = outcome.output.trimRight();
    if (cut) {
      text = text.substring(0, text.length - ToolOutcome.truncatedMark.length);
    }
    return switch (_hosted(outcome)) {
      final s? => readHostedResult(s, tool, outcome.args, text, cut: cut),
      null => readSuiteResult(tool, outcome.args, text, cut: cut),
    };
  }

  @override
  String? title(BuildContext context, ToolOutcome outcome) {
    final t = context.l10n;
    final tool = outcome.name ?? '';
    final source = sourceOf(outcome);
    if (source == null) {
      return tool == 'start_google_auth' ? 'Google · ${t.ggrStepSignIn}' : null;
    }
    final action = '${outcome.args['action'] ?? ''}'.toLowerCase();
    final asked = switch (outcome.args['query'] ?? outcome.args['textQuery']) {
      final String q when q.trim().isNotEmpty => clipText(
        q.replaceAll('\n', ' '),
        60,
      ),
      _ => null,
    };
    bool starts(List<String> words) => words.any(tool.startsWith);
    final doing = switch (tool) {
      _ when starts(['execute_', 'run_script']) => t.ggrStepRun,
      _ when starts(['search_', 'answer_', 'ask_']) =>
        asked == null ? t.ggrStepSearch : t.ggrStepSearchFor(asked),
      _ when action == 'delete' || starts(['delete_']) => t.ggrStepDelete,
      _ when starts(['send_']) => t.ggrStepSend,
      _
          when starts([
            'get_', 'list_', 'read_', 'query_', 'inspect_', 'run_', //
            'check_', 'lookup_', 'compute_', 'resolve_', 'render_', 'debug_',
          ]) =>
        t.ggrStepRead,
      _
          when action == 'create' ||
              starts(['create_', 'import_', 'copy_', 'upload_']) =>
        t.ggrStepCreate,
      _ => t.ggrStepChange,
    };
    return '${source.name} · $doing';
  }

  @override
  Widget? icon(BuildContext context, ToolOutcome outcome, double size) =>
      switch (sourceOf(outcome)) {
        final source? => GoogleArt.product(source.product, size: size),
        null => Icon(AppIcons.info, size: size, color: HudTheme.violetSoft),
      };

  @override
  Widget? card(BuildContext context, ToolOutcome outcome) {
    final source = sourceOf(outcome);
    final result = source == null ? null : resultOf(outcome);
    if (source == null || result == null) return null;
    return GoogleResultBox(source: source, result: result);
  }
}

/// The product a tool of the suite belongs to, by its name (the tools of
/// workspace-mcp 2.10.2, `core/tool_tiers.yaml`).
GoogleService? googleServiceOfTool(String tool) {
  bool has(String s) => tool.contains(s);
  return switch (tool) {
    'start_google_auth' => null,
    'send_message' ||
    'get_messages' ||
    'search_messages' ||
    'create_reaction' ||
    'list_spaces' ||
    'download_chat_attachment' => GoogleService.chat,
    _ when has('gmail') => GoogleService.gmail,
    _ when has('script') || has('deployment') || has('trigger') =>
      GoogleService.appscript,
    _
        when has('calendar') ||
            has('event') ||
            has('freebusy') ||
            has('out_of_office') ||
            has('focus_time') =>
      GoogleService.calendar,
    // The import tools say where the file lands.
    'import_to_google_doc' ||
    'import_to_google_slides' ||
    'import_to_google_sheets' => GoogleService.drive,
    _ when has('drive') => GoogleService.drive,
    _ when has('contact') => GoogleService.contacts,
    _ when has('task') => GoogleService.tasks,
    _ when has('form') && !has('format') => GoogleService.forms,
    'set_publish_settings' => GoogleService.forms,
    _ when has('presentation') || has('page_to_image') => GoogleService.slides,
    _
        when has('sheet') ||
            has('conditional_formatting') ||
            has('named_range') ||
            tool == 'append_table_rows' =>
      GoogleService.sheets,
    _ when has('doc') || has('paragraph') || has('table') => GoogleService.docs,
    _ => null,
  };
}
