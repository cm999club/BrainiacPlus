import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/platform/system_install.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/theme/glass_chips.dart';
import '../../../../../core/widgets/install/system_install_banner.dart';
import '../../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../../../connections/dependencies/dependencies_providers.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings_field_label.dart';
import '../../settings_input.dart';
import '../../settings_text.dart';
import 'mcp_server_avatar.dart';
import 'mcp_server_brand.dart';
import 'mcp_server_templates.dart';

/// The form of one MCP server: adds a new one, or edits [initial].
///
/// Kept public so a widget test can pump it directly. Pops the server, or
/// nothing on «Annulla». Editing keeps what the form does not show (switch,
/// trust, on demand, allowlist): those live on the server's card.
class McpServerDialog extends StatefulWidget {
  const McpServerDialog({
    super.key,
    this.existingNames = const {},
    this.initial,
    this.template,
    this.draft,
    this.required = const {},
  });

  /// Names already taken — a duplicate would make two servers share a tool
  /// namespace, and calls would route to whichever connected first. When
  /// editing, the server's own name is not among them.
  final Set<String> existingNames;

  /// The server being edited; null adds a new one.
  final McpServerConfig? initial;

  /// A ready-made server to start from, chosen in the page's gallery: the
  /// form opens filled in, the chip selected. Ignored when editing.
  final McpServerTemplate? template;

  /// A server to add, already written (from the catalogue): the form opens
  /// with it, in add mode. Ignored when editing.
  final McpServerConfig? draft;

  /// Names of environment variables or headers that must have a value
  /// before the form adds the server (the catalogue's `isRequired`).
  final Set<String> required;

  @override
  State<McpServerDialog> createState() => _McpServerDialogState();
}

/// One row of the environment: a name and a value hidden by default, since
/// that is where API keys go.
class _EnvRow {
  _EnvRow([String key = '', String value = ''])
    : key = TextEditingController(text: key),
      value = TextEditingController(text: value);

  final TextEditingController key;
  final TextEditingController value;
  bool visible = false;

  void dispose() {
    key.dispose();
    value.dispose();
  }
}

class _McpServerDialogState extends State<McpServerDialog> {
  final _name = TextEditingController();
  final _command = TextEditingController();
  final _args = TextEditingController();
  final _timeout = TextEditingController();
  final _hint = TextEditingController();
  final _env = <_EnvRow>[];
  final _url = TextEditingController();
  final _headers = <_EnvRow>[];

  /// Remote server (an address) instead of a program to launch.
  bool _remote = false;
  String? _error;
  McpServerTemplate? _template;
  late bool _advanced;

  bool get _editing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final s = widget.initial ?? widget.draft;
    if (s != null) {
      _remote = s.isRemote;
      _url.text = s.url ?? '';
      for (final h in s.headers.entries) {
        _headers.add(_EnvRow(h.key, h.value));
      }
      _name.text = s.name;
      _command.text = s.command;
      _args.text = s.args.join('\n');
      _timeout.text = s.timeoutSeconds?.toString() ?? '';
      _hint.text = s.hint ?? '';
      for (final e in s.env.entries) {
        _env.add(_EnvRow(e.key, e.value));
      }
    }
    // Una riga vuota pronta: la variabile si scrive senza cercare il «+».
    if (_env.isEmpty) _env.add(_EnvRow());
    if (_headers.isEmpty) _headers.add(_EnvRow());
    _advanced = s != null && (s.timeoutSeconds != null || s.hint != null);
    final tpl = widget.template;
    if (widget.initial == null && widget.draft == null && tpl != null) {
      _fillFrom(tpl);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _command.dispose();
    _args.dispose();
    _timeout.dispose();
    _hint.dispose();
    _url.dispose();
    for (final row in [..._env, ..._headers]) {
      row.dispose();
    }
    super.dispose();
  }

  void _applyTemplate(McpServerTemplate t) => setState(() => _fillFrom(t));

  void _fillFrom(McpServerTemplate t) {
    _template = t;
    _remote = t.isRemote;
    _name.text = t.name;
    _command.text = t.command;
    _args.text = t.args.join('\n');
    _url.text = t.url ?? '';
    _fillRows(_headers, t.headers);
    _fillRows(_env, t.env);
    // Tempo e suggerimento del modello finiscono nei campi avanzati, dove si
    // vedono e si cambiano prima di aggiungere.
    _timeout.text = t.timeoutSeconds?.toString() ?? '';
    _hint.text = t.hint ?? '';
    if (t.timeoutSeconds != null || t.hint != null) _advanced = true;
    _error = null;
  }

  /// The rows of [rows] become [values], plus one empty row to write in.
  /// The old rows' fields may still be on screen until the next frame:
  /// they are let go after it.
  void _fillRows(List<_EnvRow> rows, Map<String, String> values) {
    final old = [...rows];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final row in old) {
        row.dispose();
      }
    });
    rows
      ..clear()
      ..addAll([for (final e in values.entries) _EnvRow(e.key, e.value)])
      ..add(_EnvRow());
  }

  void _submit() {
    final t = context.l10n;
    final name = _name.text.trim();
    final command = _remote ? '' : _command.text.trim();
    final url = _url.text.trim();
    if (name.isEmpty || (_remote ? url.isEmpty : command.isEmpty)) {
      setState(() => _error = _remote ? t.mcpNeedNameUrl : t.mcpNeedNameCmd);
      return;
    }
    if (widget.existingNames.contains(name)) {
      setState(() => _error = t.mcpExists(name));
      return;
    }
    if (_remote) {
      final refusal = remoteUrlRefusal(url);
      if (refusal != null) {
        setState(() => _error = t.mcpUrlInvalid(refusal));
        return;
      }
    }
    final args = _remote ? const <String>[] : _splitLines(_args.text);
    final env = _remote ? const <String, String>{} : _envOf(_env);
    final headers = _remote ? _envOf(_headers) : const <String, String>{};
    final missing = widget.required
        .where((k) => (env[k] ?? headers[k] ?? '').isEmpty)
        .firstOrNull;
    if (missing != null) {
      setState(() => _error = t.mcpRequiredLeft(missing));
      return;
    }
    // Un segnaposto lasciato negli argomenti: quelli dei modelli pronti, e
    // i «<valore>» del catalogo.
    final placeholder =
        [
          McpServerTemplate.filesPlaceholder,
          McpServerTemplate.gitPlaceholder,
        ].where(args.contains).firstOrNull ??
        // Il programma da indicare (`<percorso di …>` della libreria).
        (_catalogPlaceholder.hasMatch(command) ? command : null) ??
        args.where(_catalogPlaceholder.hasMatch).firstOrNull ??
        // Il token di un modello remoto (`Bearer <GITHUB_PAT>`).
        headers.values.where(_catalogPlaceholder.hasMatch).firstOrNull;
    if (placeholder != null) {
      setState(() => _error = t.mcpPlaceholderLeft(placeholder));
      return;
    }
    final timeoutText = _timeout.text.trim();
    final timeout = int.tryParse(timeoutText);
    if (timeoutText.isNotEmpty &&
        (timeout == null || timeout < 1 || timeout > 3600)) {
      setState(() {
        _advanced = true;
        _error = t.mcpTimeoutInvalid;
      });
      return;
    }
    final hint = _hint.text.trim();
    final old = widget.initial;
    Navigator.of(context).pop(
      McpServerConfig(
        name: name,
        command: command,
        url: _remote ? url : null,
        headers: headers,
        args: args,
        env: env,
        enabled: old?.enabled ?? true,
        // Aggiunto o modificato, la fiducia non arriva dal modulo: un
        // server nuovo non è fidato finché non lo dici tu dalla sua card.
        trusted: old?.trusted ?? false,
        onDemand: old?.onDemand ?? _template?.onDemand ?? false,
        allowedTools: old?.allowedTools ?? _template?.allowedTools,
        timeoutSeconds: timeoutText.isEmpty ? null : timeout,
        hint: hint.isEmpty ? null : hint,
      ),
    );
  }

  /// A value the catalogue could not fill: `<valore>`.
  static final _catalogPlaceholder = RegExp(r'<[^<>]+>');

  /// One argument per line — args routinely contain spaces (paths, flags with
  /// values), so splitting on whitespace would corrupt them.
  static List<String> _splitLines(String raw) => [
    for (final line in raw.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  /// The rows as a map. A name written as `KEY=VALUE` with no value apart
  /// (pasted from a `.env`) splits at the first `=` only: the value may hold
  /// more of them, and splitting at every one would truncate tokens.
  static Map<String, String> _envOf(List<_EnvRow> rows) {
    final out = <String, String>{};
    for (final row in rows) {
      var key = row.key.text.trim();
      var value = row.value.text.trim();
      final eq = key.indexOf('=');
      if (eq > 0 && value.isEmpty) {
        value = key.substring(eq + 1).trim();
        key = key.substring(0, eq).trim();
      }
      if (key.isEmpty) continue;
      out[key] = value;
    }
    return out;
  }

  McpBrand? get _titleBrand {
    final s = widget.initial ?? widget.draft;
    if (s != null) {
      return mcpBrandOfConfig(s);
    }
    return _template?.brand;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final template = _template;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 4),
      title: Row(
        children: [
          // L'icona del server che si sta scrivendo: quella del modello
          // scelto, o del server modificato; altrimenti la spina.
          if (_titleBrand case final brand?)
            McpServerAvatar(brand: brand, size: 26)
          else
            Icon(AppIcons.plug, size: 20, color: HudTheme.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(_editing ? t.mcpEditTitle : t.mcpAdd)),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_editing) ...[
                _KindSwitch(
                  remote: _remote,
                  onChanged: (v) => setState(() {
                    _remote = v;
                    _error = null;
                    if (_template?.isRemote != v) _template = null;
                  }),
                ),
                const SizedBox(height: 16),
              ],
              if (!_editing && widget.draft == null) ...[
                SettingsFieldLabel(t.mcpTemplates, icon: AppIcons.sparkles),
                const SizedBox(height: 8),
                GlassChipTheme(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tpl in McpServerTemplate.all)
                        if (tpl.isRemote == _remote)
                          ChoiceChip(
                            key: ValueKey('mcp.template.${tpl.id}'),
                            avatar: McpServerAvatar(brand: tpl.brand, size: 18),
                            label: Text(tpl.labelOf(t)),
                            selected: identical(tpl, template),
                            showCheckmark: false,
                            onSelected: (_) => _applyTemplate(tpl),
                          ),
                    ],
                  ),
                ),
                if (template != null) ...[
                  const SizedBox(height: 10),
                  _Note(text: template.noteOf(t)),
                  if (template.installId case final id?) _MissingProgram(id),
                ],
                const SizedBox(height: 18),
              ],
              _labelled(
                t.mcpName,
                AppIcons.plug,
                TextField(
                  controller: _name,
                  style: settingsInputText,
                  decoration: settingsInputDecoration(hint: 'files'),
                ),
              ),
              if (_remote) ...[
                _labelled(
                  t.mcpUrl,
                  AppIcons.globe,
                  TextField(
                    key: const ValueKey('mcp.form.url'),
                    controller: _url,
                    style: settingsInputText.copyWith(fontFamily: 'monospace'),
                    decoration: settingsInputDecoration(
                      hint: 'https://mcp.example.com/mcp',
                    ),
                  ),
                ),
                _labelled(
                  t.mcpHeadersTitle,
                  AppIcons.shieldCheck,
                  _rowsEditor(
                    t,
                    _headers,
                    keyHint: 'Authorization',
                    addKey: 'mcp.form.headerAdd',
                  ),
                ),
                const SizedBox(height: 8),
                _Note(text: t.mcpRemoteNote),
              ] else ...[
                _labelled(
                  t.mcpCommand,
                  AppIcons.terminal,
                  TextField(
                    controller: _command,
                    style: settingsInputText.copyWith(fontFamily: 'monospace'),
                    decoration: settingsInputDecoration(hint: 'npx'),
                  ),
                ),
                _labelled(
                  t.mcpArgs,
                  AppIcons.list,
                  TextField(
                    controller: _args,
                    minLines: 2,
                    maxLines: 6,
                    style: settingsInputText.copyWith(fontFamily: 'monospace'),
                    decoration: settingsInputDecoration(
                      hint:
                          '-y\n@modelcontextprotocol/server-filesystem\n'
                          '/home/me/projects',
                    ),
                  ),
                ),
                _labelled(
                  t.mcpEnvTitle,
                  AppIcons.key,
                  _rowsEditor(
                    t,
                    _env,
                    keyHint: 'API_KEY',
                    addKey: 'mcp.form.envAdd',
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _advancedToggle(t),
              if (_advanced) ...[
                _labelled(
                  t.mcpTimeoutField,
                  AppIcons.timer,
                  SizedBox(
                    width: 200,
                    child: TextField(
                      key: const ValueKey('mcp.form.timeout'),
                      controller: _timeout,
                      keyboardType: TextInputType.number,
                      style: settingsInputText,
                      decoration: settingsInputDecoration(
                        hint: '${McpServerConfig.defaultTimeoutSeconds}',
                      ),
                    ),
                  ),
                ),
                _labelled(
                  t.mcpHint,
                  AppIcons.stickyNote,
                  TextField(
                    key: const ValueKey('mcp.form.hint'),
                    controller: _hint,
                    maxLines: 2,
                    minLines: 1,
                    style: settingsInputText,
                    decoration: settingsInputDecoration(hint: t.mcpHintHelp),
                  ),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        AppIcons.error,
                        size: 16,
                        color: SettingsText.errorColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: SettingsText.errorColor,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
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
          onPressed: _submit,
          icon: Icon(_editing ? AppIcons.save : AppIcons.add, size: 16),
          label: Text(_editing ? t.mcpSave : t.mpAdd),
        ),
      ],
    );
  }

  Widget _labelled(String label, IconData icon, Widget field) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsFieldLabel(label, icon: icon),
        const SizedBox(height: 6),
        field,
      ],
    ),
  );

  Widget _advancedToggle(AppLocalizations t) => TextButton.icon(
    key: const ValueKey('mcp.form.advanced'),
    onPressed: () => setState(() => _advanced = !_advanced),
    icon: Icon(_advanced ? AppIcons.chevronUp : AppIcons.chevronDown, size: 16),
    label: Text(t.mcpAdvanced),
    style: TextButton.styleFrom(
      foregroundColor: Colors.white.withValues(alpha: 0.85),
      padding: const EdgeInsets.symmetric(horizontal: 8),
    ),
  );

  Widget _rowsEditor(
    AppLocalizations t,
    List<_EnvRow> rows, {
    required String keyHint,
    required String addKey,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (i, row) in rows.indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: row.key,
                  style: settingsInputText.copyWith(fontFamily: 'monospace'),
                  decoration: settingsInputDecoration(hint: keyHint),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: TextField(
                  controller: row.value,
                  obscureText: !row.visible,
                  style: settingsInputText.copyWith(fontFamily: 'monospace'),
                  decoration: settingsInputDecoration(hint: t.mcpEnvValue),
                ),
              ),
              IconButton(
                tooltip: row.visible ? t.mcpEnvHide : t.mcpEnvShow,
                onPressed: () => setState(() => row.visible = !row.visible),
                icon: Icon(
                  row.visible ? AppIcons.visibilityOff : AppIcons.visibilityOn,
                  size: 16,
                ),
                color: Colors.white70,
              ),
              IconButton(
                tooltip: t.mcpEnvRemove,
                onPressed: () => setState(() {
                  rows.removeAt(i).dispose();
                }),
                icon: Icon(AppIcons.close, size: 16),
                color: Colors.white70,
              ),
            ],
          ),
        ),
      const SizedBox(height: 6),
      TextButton.icon(
        key: ValueKey(addKey),
        onPressed: () => setState(() => rows.add(_EnvRow())),
        icon: Icon(AppIcons.add, size: 16),
        label: Text(t.mcpEnvAdd),
        style: TextButton.styleFrom(
          foregroundColor: Colors.white.withValues(alpha: 0.85),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
      ),
    ],
  );
}

/// A short note in a soft box: what a template does and what it needs.
class _Note extends StatelessWidget {
  const _Note({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: HudTheme.indigo.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(AppIcons.info, size: 16, color: Colors.white70),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: SettingsText.helper)),
      ],
    ),
  );
}

/// The program of a ready-made server, while it is not on this computer,
/// with the way to install it.
class _MissingProgram extends ConsumerWidget {
  const _MissingProgram(this.id);

  /// Its id in `kInstallables`, and the command it brings.
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final missing = ref
        .watch(dependencyStatesProvider)
        .any((s) => s.dependency.id == id && !s.present);
    if (!missing) return const SizedBox.shrink();
    final name = kInstallables[id]!.name;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SystemInstallBanner(
        id: id,
        name: name,
        message: context.l10n.mcpProgramMissing(name),
        onInstalled: () => recheckDependencies(ref),
      ),
    );
  }
}

/// «Programma locale» or «Server remoto», on top of the add form.
class _KindSwitch extends StatelessWidget {
  const _KindSwitch({required this.remote, required this.onChanged});

  final bool remote;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return GlassChipTheme(
      child: Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            key: const ValueKey('mcp.form.kind.local'),
            avatar: Icon(AppIcons.terminal, size: 15),
            label: Text(t.mcpKindLocal),
            selected: !remote,
            showCheckmark: false,
            onSelected: (_) => onChanged(false),
          ),
          ChoiceChip(
            key: const ValueKey('mcp.form.kind.remote'),
            avatar: Icon(AppIcons.globe, size: 15),
            label: Text(t.mcpKindRemote),
            selected: remote,
            showCheckmark: false,
            onSelected: (_) => onChanged(true),
          ),
        ],
      ),
    );
  }
}
