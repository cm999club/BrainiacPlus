import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/contrast.dart';
import '../../../core/whatsapp/openwa_client.dart';
import '../../ai_assistant/models/work_kit.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/screens/pages/mcp_servers_page.dart';
import '../../settings/widgets/settings_text.dart';
import '../controllers/automation_kit_options.dart';
import '../services/automation_kit_words.dart';
import 'automation_feedback.dart';
import 'automation_ink.dart';
import 'schedule_field.dart';

/// Le tre schede della scelta.
enum KitTab { servers, whatsapp, skills }

/// «Cosa può usare»: i server MCP con i loro strumenti e se chiedono, le
/// chat WhatsApp, le skill. Restituisce la scelta con «Fatto», null
/// chiudendo in ogni altro modo.
Future<WorkKit?> showAutomationKitPicker(
  BuildContext context, {
  required WorkKit kit,
  KitTab tab = KitTab.servers,
  bool reduceMotion = false,
}) {
  announceWhereUnspoken(context, context.l10n.akPickerTitle);
  return showDialog<WorkKit>(
    context: context,
    animationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
    builder: (_) => Theme(
      data: AppTheme.darkTheme,
      child: AutomationKitPicker(kit: kit, tab: tab),
    ),
  );
}

class AutomationKitPicker extends ConsumerStatefulWidget {
  const AutomationKitPicker({
    super.key,
    required this.kit,
    this.tab = KitTab.servers,
  });

  final WorkKit kit;
  final KitTab tab;

  @override
  ConsumerState<AutomationKitPicker> createState() =>
      _AutomationKitPickerState();
}

class _AutomationKitPickerState extends ConsumerState<AutomationKitPicker> {
  late WorkKit _kit = widget.kit;
  late KitTab _tab = widget.tab;
  final _query = TextEditingController();

  /// I server di cui si vede l'elenco degli strumenti.
  late final _open = {
    for (final s in _kit.servers)
      if (s.tools != null) s.name,
  };

  AppLocalizations get _t => context.l10n;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  bool _matches(Iterable<String> texts) {
    final q = _query.text.trim().toLowerCase();
    return q.isEmpty || texts.any((s) => s.toLowerCase().contains(q));
  }

  void _set(WorkKit kit) => setState(() => _kit = kit);

  // ─── I server ─────────────────────────────────────────────────────────

  void _toggleServer(KitServerOption option, bool on) => _set(
    _kit.copyWith(
      servers: [
        for (final s in _kit.servers)
          if (s.name != option.name) s,
        if (on)
          KitServer(
            name: option.name,
            // Un server fidato lavora già da solo nelle automazioni; non
            // quando nella stessa entrano messaggi di altre persone.
            mode: option.trusted && _kit.whatsapp == null
                ? KitServerMode.auto
                : KitServerMode.ask,
          ),
      ],
    ),
  );

  void _changeServer(KitServer server) => _set(
    _kit.copyWith(
      servers: [
        for (final s in _kit.servers) s.name == server.name ? server : s,
      ],
    ),
  );

  void _toggleTool(KitServer server, KitServerOption option, String tool) {
    final all = [for (final t in option.tools) t.name];
    final now = {...?server.tools, if (server.tools == null) ...all};
    if (!now.remove(tool)) now.add(tool);
    if (now.isEmpty) return _toggleServer(option, false);
    _changeServer(
      now.containsAll(all)
          ? server.copyWith(allTools: true)
          : server.copyWith(
              tools: [
                for (final t in all)
                  if (now.contains(t)) t,
              ],
            ),
    );
  }

  List<Widget> _servers() {
    final options = ref.watch(kitServerOptionsProvider);
    final manage = Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton(
        key: const ValueKey('auto.kit.manageServers'),
        onPressed: () => unawaited(McpServersPage.open(context)),
        style: AutomationInk.secondary(context),
        child: Text(_t.akOpenServers),
      ),
    );
    // Scelto prima e tolto dalle impostazioni: resta qui, per toglierlo.
    final gone = [
      for (final s in _kit.servers)
        if (!options.any((o) => o.name == s.name))
          (
            name: s.name,
            state: KitServerState.down,
            trusted: false,
            tools: const <({String name, String description})>[],
          ),
    ];
    if (options.isEmpty && gone.isEmpty) {
      return [_empty(_t.akNoServers), const SizedBox(height: 12), manage];
    }
    final shown = [
      for (final o in [...options, ...gone])
        if (_matches([o.name, for (final t in o.tools) t.name])) o,
    ];
    return [
      if (shown.isEmpty) _empty(_t.akNothingFound(_query.text.trim())),
      for (final o in shown) _server(o, options),
      const SizedBox(height: 4),
      manage,
    ];
  }

  Widget _server(KitServerOption option, List<KitServerOption> options) {
    final chosen = _kit.servers.where((s) => s.name == option.name).firstOrNull;
    final problem = chosen == null
        ? switch (option.state) {
            KitServerState.off => _t.akServerOff,
            KitServerState.down => _t.akServerDown,
            _ => null,
          }
        : kitServerProblem(chosen, options, _t);
    final detail = [
      if (problem != null)
        problem
      else if (option.state == KitServerState.connecting)
        _t.akServerWait
      else
        _t.akSomeTools(option.tools.length),
      if (option.trusted) _t.akTrusted,
    ].join(' · ');
    final open = _open.contains(option.name);
    return _Card(
      children: [
        _PickTile(
          key: ValueKey('auto.kit.server.${option.name}'),
          title: option.name,
          detail: detail,
          warning: problem != null,
          value: chosen != null,
          onChanged: (on) => _toggleServer(option, on),
        ),
        if (chosen != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(46, 0, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _modes(chosen),
                const SizedBox(height: 8),
                Text(
                  switch (chosen.mode) {
                    KitServerMode.auto =>
                      option.trusted ? _t.akModeAutoNote : _t.akUntrustedAuto,
                    KitServerMode.ask =>
                      option.trusted
                          ? _t.akModeAskTrustedNote
                          : _t.akModeAskNote,
                  },
                  key: ValueKey('auto.kit.server.${option.name}.note'),
                  style: SettingsText.helper,
                ),
                if (option.tools.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _disclosure(option, chosen, open),
                ],
              ],
            ),
          ),
        if (chosen != null && open)
          for (final tool in option.tools)
            Padding(
              padding: const EdgeInsets.only(left: 32),
              child: _PickTile(
                key: ValueKey('auto.kit.tool.${option.name}.${tool.name}'),
                title: tool.name,
                mono: true,
                detail: tool.description,
                value: chosen.tools?.contains(tool.name) ?? true,
                onChanged: (_) => _toggleTool(chosen, option, tool.name),
              ),
            ),
        if (chosen != null && open) const SizedBox(height: 8),
      ],
    );
  }

  Widget _disclosure(KitServerOption option, KitServer chosen, bool open) =>
      TextButton.icon(
        key: ValueKey('auto.kit.server.${option.name}.tools'),
        onPressed: () => setState(
          () => open ? _open.remove(option.name) : _open.add(option.name),
        ),
        style: AutomationInk.focusRing(
          TextButton.styleFrom(
            foregroundColor: AutomationInk.title,
            minimumSize: const Size(40, 40),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            visualDensity: VisualDensity.standard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(7),
            ),
          ),
        ),
        icon: Icon(
          open ? AppIcons.chevronDown : AppIcons.chevronRight,
          size: 16,
          applyTextScaling: true,
        ),
        label: Text('${_t.akChooseTools} (${kitToolsLine(chosen, _t)})'),
      );

  /// «Fa da sola» o «Ti chiede»: una scelta fra due, radio per il lettore
  /// di schermo come i chip di «Quando».
  Widget _modes(KitServer server) => EditorChipTheme(
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in [KitServerMode.ask, KitServerMode.auto])
          Semantics(
            container: true,
            inMutuallyExclusiveGroup: true,
            checked: server.mode == mode,
            label: '${kitModeWord(mode, _t)}, ${server.name}',
            onTap: () => _changeServer(server.copyWith(mode: mode)),
            excludeSemantics: true,
            child: ChoiceChip(
              key: ValueKey('auto.kit.server.${server.name}.${mode.name}'),
              showCheckmark: false,
              visualDensity: VisualDensity.standard,
              label: Text(kitModeWord(mode, _t)),
              selected: server.mode == mode,
              onSelected: (_) => _changeServer(server.copyWith(mode: mode)),
            ),
          ),
      ],
    ),
  );

  // ─── WhatsApp ─────────────────────────────────────────────────────────

  void _toggleChat(KitChat chat, bool on) {
    final wa = _kit.whatsapp ?? const KitWhatsapp();
    _set(
      _kit.copyWith(
        whatsapp: wa.copyWith(
          chats: [
            for (final c in wa.chats)
              if (c.id != chat.id) c,
            if (on) chat,
          ],
        ),
      ),
    );
  }

  List<Widget> _whatsapp() {
    final wa = _kit.whatsapp;
    final linked = ref.watch(kitWhatsappLinkedProvider);
    return [
      _Card(
        children: [
          _PickTile(
            key: const ValueKey('auto.kit.whatsapp'),
            title: _t.akWaUse,
            detail: _t.akWaUseNote,
            detailLines: 6,
            value: wa != null,
            onChanged: linked || wa != null
                ? (on) => _set(
                    on
                        ? _kit.copyWith(whatsapp: const KitWhatsapp())
                        : _kit.copyWith(clearWhatsapp: true),
                  )
                : null,
          ),
          if (wa != null)
            _PickTile(
              key: const ValueKey('auto.kit.whatsapp.write'),
              title: _t.akWaWrite,
              detail: _t.akWaWriteNote,
              detailLines: 4,
              value: wa.write,
              onChanged: (on) =>
                  _set(_kit.copyWith(whatsapp: wa.copyWith(write: on))),
            ),
        ],
      ),
      if (!linked)
        _empty(_t.akWaNotLinked, warning: true)
      else if (wa != null) ...[
        if (_kit.servers.isNotEmpty) ...[
          Text(_t.akWaMcpNote, style: SettingsText.helper),
          const SizedBox(height: 14),
        ],
        Semantics(
          container: true,
          header: true,
          child: Text(_t.akWaChats, style: SettingsText.cardTitle),
        ),
        const SizedBox(height: 8),
        ..._chats(wa),
      ],
    ];
  }

  List<Widget> _chats(KitWhatsapp wa) {
    final read = ref.watch(kitChatsProvider);
    final there = read.valueOrNull ?? const <WaChat>[];
    // Le scelte in cima, anche quando l'elenco non si legge.
    final rows = <({KitChat chat, bool group})>[
      for (final c in wa.chats)
        (chat: c, group: WaChat.saved(id: c.id, name: c.name).isGroup),
      for (final c in there)
        if (!wa.chats.any((o) => o.id == c.id))
          (
            chat: (id: c.id, name: c.name.isEmpty ? c.phone ?? c.id : c.name),
            group: c.isGroup,
          ),
    ];
    final shown = [
      for (final r in rows)
        if (_matches([r.chat.name])) r,
    ];
    return [
      if (read.isLoading)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Center(
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      if (read.hasError)
        _empty(
          _t.akWaFailed(switch (read.error) {
            final OpenWaException e => e.message,
            final e => '$e',
          }),
          warning: true,
        ),
      if (shown.isNotEmpty)
        _Card(
          children: [
            for (final r in shown)
              _PickTile(
                key: ValueKey('auto.kit.chat.${r.chat.id}'),
                title: r.chat.name.isEmpty ? r.chat.id : r.chat.name,
                detail: r.group ? _t.akWaGroup : _t.akWaPerson,
                value: wa.chats.any((c) => c.id == r.chat.id),
                onChanged: (on) => _toggleChat(r.chat, on),
              ),
          ],
        )
      else if (read.hasValue && _query.text.trim().isNotEmpty)
        _empty(_t.akNothingFound(_query.text.trim())),
    ];
  }

  // ─── Le skill ─────────────────────────────────────────────────────────

  List<Widget> _skills() {
    final read = ref.watch(kitSkillOptionsProvider);
    final options = read.valueOrNull ?? const <KitSkillOption>[];
    final gone = <KitSkillOption>[
      if (read.hasValue)
        for (final s in _kit.skills)
          if (!options.any((o) => o.skill.key == s.key))
            (skill: s, description: _t.akSkillGone, from: s.server ?? ''),
    ];
    final all = [...options, ...gone];
    if (all.isEmpty) {
      return [
        if (read.isLoading)
          const Center(
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else
          _empty(_t.akNoSkills),
      ];
    }
    final shown = [
      for (final o in all)
        if (_matches([o.skill.name, o.description, o.from])) o,
    ];
    final groups = <String>{for (final o in shown) o.from};
    return [
      Text(_t.akSkillsNote, style: SettingsText.helper),
      const SizedBox(height: 12),
      if (shown.isEmpty) _empty(_t.akNothingFound(_query.text.trim())),
      for (final from in groups) ...[
        if (from.isNotEmpty) ...[
          Semantics(
            container: true,
            header: true,
            child: Text(
              shown.firstWhere((o) => o.from == from).skill.server == null
                  ? from
                  : _t.akSkillFrom(from),
              style: SettingsText.cardTitle,
            ),
          ),
          const SizedBox(height: 8),
        ],
        _Card(
          children: [
            for (final o in shown)
              if (o.from == from)
                _PickTile(
                  key: ValueKey('auto.kit.skill.${o.skill.key}'),
                  title: o.skill.name,
                  detail: o.description,
                  value: _kit.skills.any((s) => s.key == o.skill.key),
                  onChanged: (on) => _set(
                    _kit.copyWith(
                      skills: [
                        for (final s in _kit.skills)
                          if (s.key != o.skill.key) s,
                        if (on) o.skill,
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ],
    ];
  }

  Widget _empty(String text, {bool warning = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (warning) ...[
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              AppIcons.triangleAlert,
              size: 14,
              color: HudTheme.amber,
              applyTextScaling: true,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            text,
            style: SettingsText.helper.copyWith(color: AutomationInk.body),
          ),
        ),
      ],
    ),
  );

  // ─── Il guscio ────────────────────────────────────────────────────────

  Widget _tabs() {
    final count = {
      KitTab.servers: _kit.servers.length,
      KitTab.whatsapp: _kit.whatsapp?.chats.length ?? 0,
      KitTab.skills: _kit.skills.length,
    };
    final name = {
      KitTab.servers: _t.akAddServer,
      KitTab.whatsapp: 'WhatsApp',
      KitTab.skills: _t.akAddSkill,
    };
    return EditorChipTheme(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final tab in KitTab.values)
            Semantics(
              container: true,
              inMutuallyExclusiveGroup: true,
              checked: tab == _tab,
              label: count[tab] == 0
                  ? name[tab]
                  : '${name[tab]}, ${count[tab]}',
              onTap: () => _show(tab),
              excludeSemantics: true,
              child: ChoiceChip(
                key: ValueKey('auto.kit.tab.${tab.name}'),
                showCheckmark: false,
                visualDensity: VisualDensity.standard,
                label: Text(
                  count[tab] == 0 ? name[tab]! : '${name[tab]} · ${count[tab]}',
                ),
                selected: tab == _tab,
                onSelected: (_) => _show(tab),
              ),
            ),
        ],
      ),
    );
  }

  void _show(KitTab tab) => setState(() {
    _tab = tab;
    _query.clear();
  });

  @override
  Widget build(BuildContext context) {
    final needsChat = _kit.whatsapp?.chats.isEmpty ?? false;
    return Dialog(
      backgroundColor: HudTheme.background,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: AutomationInk.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        key: const ValueKey('auto.kit'),
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: _t.akPickerTitle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 700),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      container: true,
                      header: true,
                      child: Text(
                        _t.akPickerTitle,
                        style: TextStyle(
                          color: AutomationInk.title,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(_t.akPickerSub, style: SettingsText.helper),
                    const SizedBox(height: 14),
                    _tabs(),
                    const SizedBox(height: 12),
                    Semantics(
                      label: _t.akSearch,
                      child: TextField(
                        key: const ValueKey('auto.kit.search'),
                        controller: _query,
                        onChanged: (_) => setState(() {}),
                        style: TextStyle(
                          fontSize: 14,
                          color: AutomationInk.title,
                        ),
                        decoration: automationFieldDecoration(
                          hint: _t.akSearch,
                          prefixIcon: const Icon(AppIcons.search, size: 16),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: AutomationInk.hairline),
              Expanded(
                child: ListView(
                  key: ValueKey('auto.kit.list.${_tab.name}'),
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  children: switch (_tab) {
                    KitTab.servers => _servers(),
                    KitTab.whatsapp => _whatsapp(),
                    KitTab.skills => _skills(),
                  },
                ),
              ),
              Divider(height: 1, thickness: 1, color: AutomationInk.hairline),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (needsChat)
                      Text(
                        _t.akNoChatChosen,
                        key: const ValueKey('auto.kit.blocked'),
                        style: SettingsText.helper,
                      ),
                    TextButton(
                      key: const ValueKey('auto.kit.cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                      style: AutomationInk.dismiss(),
                      child: Text(_t.akCancel),
                    ),
                    FilledButton(
                      key: const ValueKey('auto.kit.done'),
                      onPressed: needsChat
                          ? null
                          : () => Navigator.of(context).pop(_kit),
                      style: AutomationInk.focusRing(
                        FilledButton.styleFrom(
                          backgroundColor: HudTheme.accent,
                          foregroundColor: onColor(HudTheme.accent),
                          minimumSize: const Size(80, 40),
                          visualDensity: VisualDensity.standard,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(7),
                          ),
                        ),
                        veil: false,
                      ),
                      child: Text(_t.akDone),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Un riquadro con le sue righe.
class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: AutomationInk.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: AutomationInk.edge),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

/// Una riga con la spunta: si tocca tutta, e per il lettore di schermo la
/// spunta porta il nome.
class _PickTile extends StatelessWidget {
  const _PickTile({
    super.key,
    required this.title,
    required this.detail,
    required this.value,
    required this.onChanged,
    this.detailLines = 2,
    this.mono = false,
    this.warning = false,
  });

  final String title;
  final String detail;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final int detailLines;
  final bool mono;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    final text = detail.replaceAll(RegExp(r'\s+'), ' ').trim();
    return MergeSemantics(
      child: InkWell(
        onTap: change == null ? null : () => change(!value),
        // Il fuoco è della spunta: una fermata sola col Tab.
        canRequestFocus: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 14, 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: 40,
                child: Checkbox(
                  value: value,
                  onChanged: change == null ? null : (v) => change(v ?? false),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: mono ? 12.5 : 13.5,
                          fontFamily: mono ? 'monospace' : null,
                          fontWeight: mono ? null : FontWeight.w500,
                          color: change == null
                              ? AutomationInk.faint
                              : AutomationInk.title,
                        ),
                      ),
                      if (text.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (warning) ...[
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(
                                  AppIcons.triangleAlert,
                                  size: 13,
                                  color: HudTheme.amber,
                                  applyTextScaling: true,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Text(
                                text,
                                maxLines: detailLines,
                                overflow: TextOverflow.ellipsis,
                                style: SettingsText.helper,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
