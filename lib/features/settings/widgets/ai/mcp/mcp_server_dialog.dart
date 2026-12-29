import 'dart:math' as math;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/platform/primary_shortcut.dart';
import '../../../../../core/platform/system_install.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../../core/widgets/glass/glass_kit.dart';
import '../../../../../core/widgets/heading_semantics.dart';
import '../../../../../core/widgets/install/system_install_banner.dart';
import '../../../../ai_assistant/mcp/mcp_paste.dart';
import '../../../../ai_assistant/mcp/mcp_server_config.dart';
import '../../../../connections/dependencies/dependencies_providers.dart';
import 'mcp_form_slots.dart';
import 'mcp_server_avatar.dart';
import 'mcp_server_brand.dart';
import 'mcp_server_picker.dart';
import 'mcp_server_templates.dart';

/// The form of one MCP server: adds a new one, or edits [initial].
///
/// Adding starts from a list ([McpServerPicker]): ready-made servers, or the
/// person's own, pasted from a README or typed. Beside it (after it, in a
/// narrow window) the chosen server says what it does and asks only for what
/// it cannot start without; the rest is filled in and folded away (design
/// 2026-12-29-mcp-add-dialog). Editing, or a server from the catalogue
/// ([draft]), goes straight to the fields.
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
  /// form opens filled in, its tile chosen. Ignored when editing.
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

/// Asks the person for a folder of theirs. Tests override it.
final mcpFolderPickerProvider = Provider<Future<String?> Function(String)>(
  (ref) =>
      (title) => FilePicker.platform.getDirectoryPath(dialogTitle: title),
);

class _McpServerDialogState extends State<McpServerDialog> {
  /// The list and the form side by side from this window width.
  static const _wide = 900.0;
  static const _mono = TextStyle(fontFamily: 'monospace', fontSize: 13);

  final _name = TextEditingController();
  final _command = TextEditingController();
  final _args = TextEditingController();
  final _timeout = TextEditingController();
  final _hint = TextEditingController();
  final _url = TextEditingController();
  final _paste = TextEditingController();
  final _env = <_EnvRow>[];
  final _headers = <_EnvRow>[];

  /// What the chosen server still needs, and where each answer is written.
  var _slots = <McpFormSlot>[];
  final _answers = <String, TextEditingController>{};
  final _shown = <String>{};

  /// Servers found in the pasted text; null while the box is empty.
  List<McpServerConfig>? _pasted;

  /// Remote server (an address) instead of a program to launch.
  bool _remote = false;
  McpServerTemplate? _template;

  /// Narrow window: the list is on screen, not the form.
  late bool _picking;

  /// Whether the filled-in configuration, and the rarer fields, are open.
  bool _setupOpen = true;
  bool _advanced = false;

  /// What is wrong, by field. The first one scrolls into view.
  final _errors = <String, String>{};
  final _anchors = <String, GlobalKey>{};

  /// The fields as the app wrote them: different means the person typed.
  String _clean = '';
  bool _asking = false;

  bool get _editing => widget.initial != null;

  /// Whether the form has the list beside or before it.
  bool get _hasPicker => !_editing && widget.draft == null;

  @override
  void initState() {
    super.initState();
    final tpl = widget.template;
    if (widget.initial ?? widget.draft case final s?) {
      _write(s);
      _advanced = s.timeoutSeconds != null || s.hint != null;
      _setupOpen = _editing;
    } else if (tpl != null) {
      _fillFrom(tpl);
    } else {
      _write(const McpServerConfig(name: '', command: ''));
    }
    _picking = _hasPicker && tpl == null;
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _command,
      _args,
      _timeout,
      _hint,
      _url,
      _paste,
      ..._answers.values,
    ]) {
      c.dispose();
    }
    for (final row in [..._env, ..._headers]) {
      row.dispose();
    }
    super.dispose();
  }

  // ── Filling in ────────────────────────────────────────────────────────

  /// Every field takes what [s] says, and the slots are looked for again.
  void _write(McpServerConfig s) {
    _remote = s.isRemote;
    _name.text = s.name;
    _command.text = s.command;
    _args.text = s.args.join('\n');
    _url.text = s.url ?? '';
    _timeout.text = s.timeoutSeconds?.toString() ?? '';
    _hint.text = s.hint ?? '';
    _fillRows(_headers, s.headers);
    _fillRows(_env, s.env);
    _slots = _editing
        ? const []
        : mcpSlotsIn([s.command, ...s.args], secrets: s.headers.values);
    _later([..._answers.values]);
    _answers.clear();
    for (final slot in _slots) {
      _answers[slot.token] = TextEditingController();
    }
    _shown.clear();
    _errors.clear();
    _clean = _snapshot();
  }

  void _fillFrom(McpServerTemplate t) {
    _template = t;
    _setupOpen = false;
    _write(
      McpServerConfig(
        // Two folders are two «files» servers: the second gets a free name.
        name: mcpFreeName(t.name, widget.existingNames),
        command: t.command,
        args: t.args,
        url: t.url,
        headers: t.headers,
        env: t.env,
        timeoutSeconds: t.timeoutSeconds,
        hint: t.hint,
      ),
    );
  }

  void _chooseTemplate(McpServerTemplate t) => setState(() {
    _picking = false;
    if (!identical(t, _template)) _fillFrom(t);
  });

  void _chooseOwn() => setState(() {
    _picking = false;
    if (_template == null) return;
    _template = null;
    _setupOpen = true;
    _paste.clear();
    _pasted = null;
    _write(const McpServerConfig(name: '', command: ''));
  });

  /// The rows of [rows] become [values], or one empty row to write in.
  void _fillRows(List<_EnvRow> rows, Map<String, String> values) {
    _later([for (final row in rows) row]);
    rows
      ..clear()
      ..addAll([for (final e in values.entries) _EnvRow(e.key, e.value)]);
    if (rows.isEmpty) rows.add(_EnvRow());
  }

  /// Lets go of [old] after the next frame: their fields may still be on
  /// screen until then.
  void _later(List<Object> old) {
    if (old.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final o in old) {
        o is _EnvRow ? o.dispose() : (o as TextEditingController).dispose();
      }
    });
  }

  void _readPaste(String text) => setState(() {
    if (text.trim().isEmpty) {
      _pasted = null;
      return;
    }
    final found = parseMcpPaste(text).servers;
    _pasted = found;
    if (found.length == 1) _takePasted(found.single);
  });

  void _takePasted(McpServerConfig s) {
    _write(s.copyWith(name: mcpFreeName(s.name.trim(), widget.existingNames)));
    // Pasted text is the person's: leaving asks first.
    _clean = '';
  }

  Future<void> _pasteClipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !mounted) return;
    _paste.text = text;
    _readPaste(text);
  }

  Future<void> _pickFolder(McpFormSlot slot, String title) async {
    final pick = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(mcpFolderPickerProvider);
    final path = await pick(title);
    if (path == null || !mounted) return;
    setState(() {
      _answers[slot.token]?.text = path;
      _errors.remove(slot.token);
    });
  }

  // ── Leaving ───────────────────────────────────────────────────────────

  String _snapshot() => [
    _name.text,
    _command.text,
    _args.text,
    _timeout.text,
    _hint.text,
    _url.text,
    for (final c in _answers.values) c.text,
    for (final r in [..._env, ..._headers]) ...[r.key.text, r.value.text],
  ].join('\u0000');

  Future<void> _leave() async {
    if (_asking) return;
    if (_snapshot() != _clean) {
      _asking = true;
      final drop = await roomConfirmDiscard(
        context,
        message: context.l10n.ctDiscardDefault,
      );
      _asking = false;
      if (!drop) return;
    }
    if (mounted) roomClose<McpServerConfig>(context);
  }

  // ── Adding ────────────────────────────────────────────────────────────

  Map<String, String> get _answered => {
    for (final e in _answers.entries) e.key: e.value.text.trim(),
  };

  /// The server as the fields say it now, the answers in their place.
  McpServerConfig _compose() {
    final answers = _answered;
    String fill(String s) => mcpFillSlots(s, answers);
    final old = widget.initial;
    final hint = _hint.text.trim();
    return McpServerConfig(
      name: _name.text.trim(),
      command: _remote ? '' : fill(_command.text.trim()),
      url: _remote ? _url.text.trim() : null,
      headers: _remote
          ? {for (final e in _envOf(_headers).entries) e.key: fill(e.value)}
          : const {},
      args: _remote ? const [] : _splitLines(_args.text).map(fill).toList(),
      env: _remote ? const {} : _envOf(_env),
      enabled: old?.enabled ?? true,
      // Aggiunto o modificato, la fiducia non arriva dal modulo: un server
      // nuovo non è fidato finché non lo dici tu dalla sua card.
      trusted: old?.trusted ?? false,
      onDemand: old?.onDemand ?? _template?.onDemand ?? false,
      allowedTools: old?.allowedTools ?? _template?.allowedTools,
      timeoutSeconds: int.tryParse(_timeout.text.trim()),
      hint: hint.isEmpty ? null : hint,
    );
  }

  /// What stops [s] from being added, by field, in the order they stand.
  Map<String, String> _problems(McpServerConfig s) {
    final t = context.l10n;
    final out = <String, String>{};
    final answers = _answered;
    final texts = [s.command, ...s.args, ...s.headers.values];
    for (final slot in _slots) {
      if (answers[slot.token]!.isEmpty &&
          texts.any((x) => x.contains(slot.token))) {
        out[slot.token] = switch (slot.kind) {
          McpSlotKind.folder || McpSlotKind.repository => t.mcpSlotFolderLeft,
          _ => t.mcpRequiredLeft(slot.name),
        };
      }
    }
    for (final key in widget.required) {
      if ((s.env[key] ?? s.headers[key] ?? '').isEmpty) {
        out['env:$key'] = t.mcpRequiredLeft(key);
      }
    }
    if (s.name.isEmpty) {
      out['name'] = _remote ? t.mcpNeedNameUrl : t.mcpNeedNameCmd;
    } else if (widget.existingNames.contains(s.name)) {
      out['name'] = t.mcpExists(s.name);
    }
    if (_remote) {
      final refusal = remoteUrlRefusal(s.url!);
      if (s.url!.isEmpty) {
        out['url'] = t.mcpNeedNameUrl;
      } else if (refusal != null) {
        out['url'] = t.mcpUrlInvalid(refusal);
      }
    } else if (s.command.isEmpty) {
      out['command'] = t.mcpNeedNameCmd;
    }
    // Un segnaposto scritto dopo, a mano o tornato modificando un server.
    if (out.isEmpty) {
      final left = mcpSlotsIn([
        s.command,
        ...s.args,
      ], secrets: s.headers.values).firstOrNull;
      if (left != null) {
        out[_remote ? 'headers' : 'args'] = t.mcpPlaceholderLeft(left.token);
      }
    }
    final timeout = _timeout.text.trim();
    final seconds = int.tryParse(timeout);
    if (timeout.isNotEmpty &&
        (seconds == null || seconds < 1 || seconds > 3600)) {
      out['timeout'] = t.mcpTimeoutInvalid;
    }
    return out;
  }

  static const _setupFields = {
    'name',
    'command',
    'args',
    'url',
    'headers',
    'timeout',
  };

  void _submit() {
    final server = _compose();
    final problems = _problems(server);
    if (problems.isEmpty) {
      roomClose<McpServerConfig>(context, server);
      return;
    }
    setState(() {
      _picking = false;
      _errors
        ..clear()
        ..addAll(problems);
      if (problems.keys.any(_setupFields.contains)) _setupOpen = true;
      if (problems.containsKey('timeout')) _advanced = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _anchors[problems.keys.first]?.currentContext;
      if (at != null && at.mounted) {
        Scrollable.ensureVisible(at, alignment: 0.2);
      }
    });
  }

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

  // ── Drawing ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final window = MediaQuery.sizeOf(context);
    final phone = window.width < 600;
    final inset = phone ? 10.0 : 24.0;
    final beside = _hasPicker && window.width >= _wide;
    final listOnly = _hasPicker && !beside && _picking;
    final picker = McpServerPicker(
      selected: listOnly ? null : _template,
      ownSelected: !listOnly && _template == null,
      existingNames: widget.existingNames,
      onTemplate: _chooseTemplate,
      onOwn: _chooseOwn,
    );
    final form = SingleChildScrollView(
      // Un altro server ricomincia dall'alto.
      key: ValueKey('mcp.form.scroll.${_template?.id}'),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: _form(t),
    );
    final height = math.min(760.0, window.height - inset * 2);
    return CallbackShortcuts(
      bindings: {
        if (!listOnly) primaryActivator(LogicalKeyboardKey.enter): _submit,
      },
      child: PopScope<McpServerConfig>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _leave();
        },
        child: Dialog(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          elevation: 0,
          insetPadding: EdgeInsets.all(inset),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: beside ? 1040 : 640,
              maxHeight: height,
              // With the list, one size for every choice: nothing jumps.
              minHeight: _hasPicker ? height : 0,
            ),
            child: Container(
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(17),
                child: GlassPane(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(t, listOnly: listOnly),
                      if (beside)
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: 348,
                                child: FocusTraversalGroup(child: picker),
                              ),
                              VerticalDivider(
                                width: 1,
                                thickness: 1,
                                color: Colors.white.withValues(alpha: 0.16),
                              ),
                              Expanded(child: FocusTraversalGroup(child: form)),
                            ],
                          ),
                        )
                      else if (listOnly)
                        Expanded(child: picker)
                      else if (_hasPicker)
                        Expanded(child: form)
                      else
                        Flexible(child: form),
                      if (!listOnly) _footer(t),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(AppLocalizations t, {required bool listOnly}) {
    final back =
        _hasPicker && !listOnly && MediaQuery.sizeOf(context).width < _wide;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        ),
      ),
      child: Row(
        children: [
          if (back) ...[
            GlassIconButton(
              key: const ValueKey('mcp.form.back'),
              icon: AppIcons.arrowBack,
              tooltip: t.mcpAllModels,
              onPressed: () => setState(() => _picking = true),
              size: 38,
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HeadingSemantics(
                  level: 2,
                  child: Text(
                    _editing ? t.mcpEditTitle : t.mcpAdd,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ),
                if (_editing || _hasPicker)
                  Text(
                    _editing ? t.mcpEditSub : t.mcpAddSub,
                    style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            key: const ValueKey('mcp.form.close'),
            tooltip: t.commonClose,
            onPressed: _leave,
            icon: const Icon(AppIcons.close, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _footer(AppLocalizations t) => GlassBar(
    status: _editing
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Icon(AppIcons.shieldCheck, size: 15, color: GlassInk.soft),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t.mcpComesUntrusted,
                    style: TextStyle(color: GlassInk.soft, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
    actions: [
      TextButton(onPressed: _leave, child: Text(t.commonCancel)),
      GlassButton(
        key: const ValueKey('mcp.form.submit'),
        label: _editing ? t.mcpSave : t.mpAdd,
        icon: _editing ? AppIcons.save : AppIcons.add,
        primary: true,
        onPressed: _submit,
      ),
    ],
  );

  Widget _form(AppLocalizations t) {
    final tpl = _template;
    final own = _hasPicker && tpl == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (own) ..._pasteBox(t) else _hero(t),
        ?_program(t),
        ..._needs(t),
        if (!own && !_editing) _setupToggle(t),
        if (_setupOpen) ...[
          if (own) ...[
            GlassTabs<bool>(
              tabs: [
                GlassTab(
                  false,
                  t.mcpKindLocal,
                  AppIcons.terminal,
                  key: const ValueKey('mcp.form.kind.local'),
                ),
                GlassTab(
                  true,
                  t.mcpKindRemote,
                  AppIcons.globe,
                  key: const ValueKey('mcp.form.kind.remote'),
                ),
              ],
              selected: _remote,
              onSelect: (v) => setState(() {
                _remote = v;
                _errors.clear();
              }),
            ),
            const SizedBox(height: 16),
          ],
          ..._setup(t),
        ],
      ],
    );
  }

  /// Who the server is, what it does, and how it comes in.
  Widget _hero(AppLocalizations t) {
    final tpl = _template;
    final s = _compose();
    final version = tpl?.installId != null ? null : mcpPinnedVersion(s);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              McpServerAvatar(
                brand: tpl?.brand ?? mcpBrandOfConfig(s),
                size: 48,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tpl?.labelOf(t) ?? s.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                      ),
                    ),
                    if (tpl != null)
                      Text(
                        tpl.shortOf(t),
                        style: TextStyle(color: GlassInk.soft, fontSize: 13),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GlassPill(
                _remote ? t.mcpKindRemote : t.mcpKindLocal,
                icon: _remote ? AppIcons.globe : AppIcons.terminal,
              ),
              if (version != null) GlassPill(t.mcpFactVersion(version)),
              if (tpl?.allowedTools case final tools?)
                GlassPill(t.mcpFactTools(tools.length)),
              if (s.onDemand) GlassPill(t.mcpOnDemandTitle),
            ],
          ),
          if (tpl != null) ...[
            const SizedBox(height: 14),
            Text(
              tpl.noteOf(t),
              style: TextStyle(
                color: GlassInk.body,
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _pasteBox(AppLocalizations t) {
    final found = _pasted;
    return [
      GlassSection(
        title: t.mcpPasteTitle,
        icon: AppIcons.paste,
        hint: t.mcpPasteSub,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('mcp.form.paste'),
              controller: _paste,
              minLines: 2,
              maxLines: 6,
              style: _mono,
              onChanged: _readPaste,
              decoration: const InputDecoration(
                hintText:
                    'npx -y @modelcontextprotocol/server-memory\n'
                    'https://mcp.example.com/mcp',
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('mcp.form.pasteClipboard'),
              onPressed: _pasteClipboard,
              icon: const Icon(AppIcons.paste, size: 16),
              label: Text(t.mcpPasteButton),
            ),
            if (found != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: switch (found.length) {
                  0 => _line(AppIcons.info, GlassInk.warn, t.mcpPasteUnknown),
                  1 => _line(
                    AppIcons.checkCircle,
                    GlassInk.done,
                    t.mcpPasteFound(found.single.name),
                  ),
                  final n => _line(
                    AppIcons.list,
                    GlassInk.going,
                    t.mcpPasteMany(n),
                  ),
                },
              ),
              if (found.length > 1) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final s in found)
                      ActionChip(
                        key: ValueKey('mcp.form.pasted.${s.name}'),
                        avatar: McpServerAvatar(
                          brand: mcpBrandOfConfig(s),
                          size: 18,
                        ),
                        label: Text(s.name),
                        onPressed: () => setState(() => _takePasted(s)),
                      ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
        child: HeadingSemantics(
          level: 3,
          child: Text(
            t.mcpByHand,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    ];
  }

  Widget _line(IconData icon, Color color, String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(icon, size: 15, color: color),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(text, style: TextStyle(color: color, fontSize: 12.5)),
      ),
    ],
  );

  /// The program the server runs on: how to get it, only while missing.
  Widget? _program(AppLocalizations t) {
    if (_editing || _remote) return null;
    if (_template?.install case final install?) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t.mcpInstallFirst,
              style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
            ),
            const SizedBox(height: 8),
            _CopyLine(install),
          ],
        ),
      );
    }
    final id = _template?.installId ?? mcpRuntimeOf(_command.text);
    return id == null ? null : _MissingProgram(id);
  }

  /// The fields only the person can fill, out in the open.
  List<Widget> _needs(AppLocalizations t) {
    final rows = _remote ? _headers : _env;
    final asked = [
      for (final slot in _slots) _slotField(t, slot),
      for (final row in rows)
        if (widget.required.contains(row.key.text))
          _labelled(
            row.key.text,
            AppIcons.key,
            _secretField(
              t,
              id: 'env:${row.key.text}',
              controller: row.value,
              visible: row.visible,
              onToggle: () => row.visible = !row.visible,
            ),
          ),
    ];
    if (asked.isEmpty) {
      return [
        if (_template != null || widget.draft != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _line(AppIcons.check, GlassInk.done, t.mcpNeedsNothing),
          ),
      ];
    }
    return [
      GlassSection(
        title: t.mcpNeedsYou,
        icon: AppIcons.stickyNote,
        tone: KitTone.going,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, field) in asked.indexed) ...[
              if (i > 0) const SizedBox(height: 14),
              field,
            ],
          ],
        ),
      ),
    ];
  }

  Widget _slotField(AppLocalizations t, McpFormSlot slot) {
    final controller = _answers[slot.token]!;
    final folder =
        slot.kind == McpSlotKind.folder || slot.kind == McpSlotKind.repository;
    final label = switch (slot.kind) {
      McpSlotKind.secret => t.mcpSlotSecret(slot.name),
      _ when slot.name.isNotEmpty =>
        slot.name[0].toUpperCase() + slot.name.substring(1),
      McpSlotKind.repository => t.mcpSlotRepository,
      _ => t.mcpSlotFolder,
    };
    if (slot.kind == McpSlotKind.secret) {
      return _labelled(
        label,
        AppIcons.key,
        _secretField(
          t,
          id: slot.token,
          controller: controller,
          visible: _shown.contains(slot.token),
          onToggle: () => _shown.contains(slot.token)
              ? _shown.remove(slot.token)
              : _shown.add(slot.token),
        ),
      );
    }
    final field = _field(slot.token, controller, mono: true);
    return _labelled(
      label,
      folder ? AppIcons.folderOpen : AppIcons.list,
      !folder
          ? field
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: field),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  key: ValueKey('mcp.form.pick.${slot.token}'),
                  onPressed: () => _pickFolder(slot, label),
                  icon: const Icon(AppIcons.folderOpen, size: 16),
                  label: Text(t.mcpSlotChoose),
                ),
              ],
            ),
    );
  }

  /// «Configurazione», folded: what will run, in one line.
  Widget _setupToggle(AppLocalizations t) {
    final s = _compose();
    return Padding(
      padding: EdgeInsets.only(bottom: _setupOpen ? 16 : 0),
      child: Semantics(
        expanded: _setupOpen,
        child: GlassTile(
          key: const ValueKey('mcp.form.setup'),
          margin: EdgeInsets.zero,
          icon: AppIcons.settings,
          title: t.mcpSetup,
          subtitle: t.mcpSetupReady,
          onTap: () => setState(() => _setupOpen = !_setupOpen),
          trailing: Icon(
            _setupOpen ? AppIcons.chevronUp : AppIcons.chevronDown,
            size: 18,
          ),
          body: _setupOpen
              ? null
              : Padding(
                  padding: const EdgeInsets.only(top: 8, right: 4),
                  child: Text(
                    s.url ?? '${s.command} ${s.args.join(' ')}'.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _mono.copyWith(fontSize: 12, color: GlassInk.soft),
                  ),
                ),
        ),
      ),
    );
  }

  List<Widget> _setup(AppLocalizations t) {
    const gap = SizedBox(height: 16);
    return [
      _labelled(t.mcpName, AppIcons.plug, _field('name', _name, hint: 'files')),
      gap,
      if (_remote) ...[
        _labelled(
          t.mcpUrl,
          AppIcons.globe,
          _field('url', _url, hint: 'https://mcp.example.com/mcp', mono: true),
        ),
        gap,
        _labelled(
          t.mcpHeadersTitle,
          AppIcons.shieldCheck,
          _rowsEditor(
            t,
            _headers,
            id: 'headers',
            keyHint: 'Authorization',
            addKey: 'mcp.form.headerAdd',
          ),
        ),
        const SizedBox(height: 12),
        _line(AppIcons.info, GlassInk.soft, t.mcpRemoteNote),
      ] else ...[
        _labelled(
          t.mcpCommand,
          AppIcons.terminal,
          _field('command', _command, hint: 'npx', mono: true),
        ),
        gap,
        _labelled(
          t.mcpArgs,
          AppIcons.list,
          _field(
            'args',
            _args,
            hint:
                '-y\n@modelcontextprotocol/server-filesystem\n'
                '/home/me/projects',
            mono: true,
            minLines: 2,
            maxLines: 8,
          ),
        ),
        gap,
        _labelled(
          t.mcpEnvTitle,
          AppIcons.key,
          _rowsEditor(
            t,
            _env,
            id: 'env',
            keyHint: 'API_KEY',
            addKey: 'mcp.form.envAdd',
          ),
        ),
      ],
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const ValueKey('mcp.form.advanced'),
          onPressed: () => setState(() => _advanced = !_advanced),
          icon: Icon(
            _advanced ? AppIcons.chevronUp : AppIcons.chevronDown,
            size: 16,
          ),
          label: Text(t.mcpAdvanced),
        ),
      ),
      if (_advanced) ...[
        const SizedBox(height: 8),
        _labelled(
          t.mcpTimeoutField,
          AppIcons.timer,
          _field(
            'timeout',
            _timeout,
            hint: '${McpServerConfig.defaultTimeoutSeconds}',
            number: true,
          ),
        ),
        gap,
        _labelled(
          t.mcpHint,
          AppIcons.stickyNote,
          _field('hint', _hint, hint: t.mcpHintHelp, minLines: 1, maxLines: 3),
        ),
      ],
    ];
  }

  Widget _labelled(String label, IconData icon, Widget field) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Icon(icon, size: 14, color: GlassInk.soft),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: GlassInk.body,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 7),
      field,
    ],
  );

  /// The field [id]: its error under it, gone as soon as it is written in.
  Widget _field(
    String id,
    TextEditingController controller, {
    String? hint,
    bool mono = false,
    bool number = false,
    int? minLines,
    int maxLines = 1,
    bool obscure = false,
    Widget? suffix,
  }) => KeyedSubtree(
    key: _anchors[id] ??= GlobalKey(),
    child: TextField(
      key: ValueKey('mcp.form.$id'),
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      obscureText: obscure,
      keyboardType: number ? TextInputType.number : null,
      style: mono ? _mono : const TextStyle(fontSize: 13.5),
      onChanged: (_) => setState(() => _errors.remove(id)),
      decoration: InputDecoration(
        hintText: hint,
        errorText: _errors[id],
        errorMaxLines: 4,
        suffixIcon: suffix,
      ),
    ),
  );

  Widget _secretField(
    AppLocalizations t, {
    required String id,
    required TextEditingController controller,
    required bool visible,
    required VoidCallback onToggle,
  }) => _field(
    id,
    controller,
    mono: true,
    obscure: !visible,
    suffix: IconButton(
      tooltip: visible ? t.mcpEnvHide : t.mcpEnvShow,
      onPressed: () => setState(onToggle),
      icon: Icon(
        visible ? AppIcons.visibilityOff : AppIcons.visibilityOn,
        size: 16,
      ),
    ),
  );

  Widget _rowsEditor(
    AppLocalizations t,
    List<_EnvRow> rows, {
    required String id,
    required String keyHint,
    required String addKey,
  }) => Column(
    key: _anchors[id] ??= GlobalKey(),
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
                  key: ValueKey('mcp.form.$id.$i.key'),
                  controller: row.key,
                  style: _mono,
                  decoration: InputDecoration(hintText: keyHint),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: TextField(
                  key: ValueKey('mcp.form.$id.$i.value'),
                  controller: row.value,
                  obscureText: !row.visible,
                  style: _mono,
                  decoration: InputDecoration(
                    hintText: t.mcpEnvValue,
                    suffixIcon: IconButton(
                      tooltip: row.visible ? t.mcpEnvHide : t.mcpEnvShow,
                      onPressed: () =>
                          setState(() => row.visible = !row.visible),
                      icon: Icon(
                        row.visible
                            ? AppIcons.visibilityOff
                            : AppIcons.visibilityOn,
                        size: 16,
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: t.mcpEnvRemove,
                onPressed: () => setState(() => _later([rows.removeAt(i)])),
                icon: const Icon(AppIcons.close, size: 16),
              ),
            ],
          ),
        ),
      if (_errors[id] case final error?)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _line(AppIcons.error, GlassInk.danger, error),
        ),
      const SizedBox(height: 4),
      TextButton.icon(
        key: ValueKey(addKey),
        onPressed: () => setState(() => rows.add(_EnvRow())),
        icon: const Icon(AppIcons.add, size: 16),
        label: Text(t.mcpEnvAdd),
      ),
    ],
  );
}

/// A command to run by hand, with the way to copy it.
class _CopyLine extends StatelessWidget {
  const _CopyLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
      decoration: BoxDecoration(
        color: const Color.fromRGBO(10, 5, 36, .5),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            ),
          ),
          IconButton(
            tooltip: t.mcpCopyCommand,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              ScaffoldMessenger.maybeOf(
                context,
              )?.showSnackBar(SnackBar(content: Text(t.mcpCopied)));
            },
            icon: const Icon(AppIcons.copy, size: 16),
          ),
        ],
      ),
    );
  }
}

/// The program a server runs on, while it is not on this computer, with the
/// way to install it.
class _MissingProgram extends ConsumerWidget {
  const _MissingProgram(this.id);

  /// Its id in `kInstallables`.
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final missing = ref
        .watch(dependencyStatesProvider)
        .any((s) => s.dependency.id == id && !s.present);
    if (!missing) return const SizedBox.shrink();
    final name = kInstallables[id]!.name;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: SystemInstallBanner(
        id: id,
        name: name,
        message: context.l10n.mcpProgramMissing(name),
        onInstalled: () => recheckDependencies(ref),
      ),
    );
  }
}
