import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/theme/app_icons.dart';
import '../../../../ai_assistant/mcp/mcp_json_import.dart';
import '../../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings_input.dart';
import '../../settings_text.dart';
import 'mcp_server_avatar.dart';
import 'mcp_server_brand.dart';

/// «Incolla configurazione»: the `mcpServers` block of a README becomes
/// servers, with a preview of what will be added and what is left out.
///
/// Pops the servers to add (all untrusted), or nothing.
class McpImportDialog extends StatefulWidget {
  const McpImportDialog({super.key, this.existingNames = const {}});

  final Set<String> existingNames;

  @override
  State<McpImportDialog> createState() => _McpImportDialogState();
}

class _McpImportDialogState extends State<McpImportDialog> {
  final _text = TextEditingController();
  McpImport _parsed = const McpImport();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _reparse(String text) => setState(
    () => _parsed = parseMcpSnippet(text, existingNames: widget.existingNames),
  );

  String _skipReason(AppLocalizations t, McpImportSkip reason) =>
      switch (reason) {
        McpImportSkip.remote => t.mcpJsonSkipRemote,
        McpImportSkip.noCommand => t.mcpJsonSkipNoCommand,
        McpImportSkip.exists => t.mcpJsonSkipExists,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final parsed = _parsed;
    final ready = parsed.servers;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 4),
      title: Row(
        children: [
          Icon(AppIcons.braces, size: 20, color: HudTheme.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(t.mcpImport)),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.mcpJsonHelp, style: SettingsText.helper),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('mcp.import.text'),
                controller: _text,
                autofocus: true,
                minLines: 6,
                maxLines: 12,
                onChanged: _reparse,
                style: settingsInputText.copyWith(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                ),
                decoration: settingsInputDecoration(
                  hint:
                      '{\n  "mcpServers": {\n    "files": {\n'
                      '      "command": "npx",\n'
                      '      "args": ["-y", "@modelcontextprotocol/'
                      'server-filesystem", "/home/me"]\n    }\n  }\n}',
                ),
              ),
              const SizedBox(height: 12),
              if (parsed.error != null)
                _line(
                  AppIcons.error,
                  SettingsText.errorColor,
                  t.mcpJsonInvalid(parsed.error!),
                )
              else if (_text.text.trim().isNotEmpty &&
                  ready.isEmpty &&
                  parsed.skipped.isEmpty)
                _line(AppIcons.info, Colors.white70, t.mcpJsonNothing),
              if (ready.isNotEmpty) ...[
                Text(
                  t.mcpJsonFound(ready.length),
                  style: SettingsText.fieldLabel.copyWith(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                for (final s in ready) _serverLine(s),
              ],
              for (final skip in parsed.skipped)
                _line(
                  AppIcons.warning,
                  HudTheme.amber,
                  t.mcpJsonSkipped(skip.name, _skipReason(t, skip.reason)),
                ),
              if (ready.isNotEmpty) ...[
                const SizedBox(height: 10),
                _line(AppIcons.shieldAlert, Colors.white70, t.mcpJsonTrust),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.commonCancel),
        ),
        FilledButton.icon(
          key: const ValueKey('mcp.import.add'),
          onPressed: ready.isEmpty
              ? null
              : () => Navigator.of(context).pop(ready),
          icon: Icon(AppIcons.add, size: 16),
          label: Text(t.mcpJsonAdd(ready.length)),
        ),
      ],
    );
  }

  Widget _serverLine(McpServerConfig s) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        McpServerAvatar(
          brand: mcpBrandOfConfig(s),
          size: 22,
          status: HudTheme.ok,
        ),
        const SizedBox(width: 10),
        Text(
          s.name,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            s.url ?? '${s.command} ${s.args.join(' ')}'.trim(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 12,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
    ),
  );

  Widget _line(IconData icon, Color color, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: color, fontSize: 12.5, height: 1.4),
          ),
        ),
      ],
    ),
  );
}
