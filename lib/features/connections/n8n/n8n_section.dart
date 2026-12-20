import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/local_services/local_services.dart' show localServiceById;
import '../../../core/n8n/n8n_client.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../connections_screen.dart' show CommandBox;
import '../github_app_login.dart' show githubOpenUrlProvider;
import '../local_services/local_web_screen.dart' show openLocalPage;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// n8n's key store of this machine. A seam for the tests.
final n8nStoreProvider = Provider<N8nStore>(
  (ref) => N8nStore(userHomeDir() ?? ''),
);

/// A client for [key]. A seam for the tests.
final n8nClientForProvider = Provider<N8nClient Function(String key)>(
  (ref) =>
      (key) => N8nClient(apiKey: key),
);

/// What the section shows, read once and on «Ricontrolla».
class N8nState {
  const N8nState({
    required this.up,
    required this.hasKey,
    this.workflows = const [],
    this.last = const {},
    this.error,
  });

  final bool up;
  final bool hasKey;
  final List<N8nWorkflow> workflows;
  final Map<String, N8nExecution?> last;
  final String? error;
}

final n8nStateProvider = FutureProvider.autoDispose<N8nState>((ref) async {
  final key = ref.read(n8nStoreProvider).readKey();
  final client = ref.read(n8nClientForProvider)(key ?? '');
  try {
    if (!await client.healthy()) {
      return const N8nState(up: false, hasKey: false);
    }
    if (key == null) return const N8nState(up: true, hasKey: false);
    final flows = await client.workflows();
    final last = <String, N8nExecution?>{};
    for (final w in flows.take(20)) {
      try {
        last[w.id] = await client.lastExecution(w.id);
      } on N8nException {
        last[w.id] = null;
      }
    }
    return N8nState(up: true, hasKey: true, workflows: flows, last: last);
  } on N8nException catch (e) {
    return N8nState(up: true, hasKey: key != null, error: e.message);
  } finally {
    client.close();
  }
});

/// The n8n section of the Automazioni page (spec 2026-12-10, F5): n8n's
/// workflows next to BrainiacPlus's own automations, each switched on and
/// off by the person's click, with its last run. n8n itself is edited in
/// its own page inside the app («Apri n8n»), or by the chat agent through n8n's MCP.
class N8nSection extends ConsumerStatefulWidget {
  const N8nSection({super.key});

  @override
  ConsumerState<N8nSection> createState() => _N8nSectionState();
}

class _N8nSectionState extends ConsumerState<N8nSection> {
  final _key = TextEditingController();
  String? _note;
  final _busy = <String>{};

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _saveKey() async {
    try {
      await ref.read(n8nStoreProvider).writeKey(_key.text);
      _key.clear();
      setState(() => _note = null);
      ref.invalidate(n8nStateProvider);
    } catch (e) {
      setState(() => _note = '$e');
    }
  }

  Future<void> _toggle(N8nWorkflow w, bool on) async {
    final key = ref.read(n8nStoreProvider).readKey();
    if (key == null) return;
    setState(() => _busy.add(w.id));
    final client = ref.read(n8nClientForProvider)(key);
    try {
      await client.setActive(w.id, on);
      _note = null;
    } on N8nException catch (e) {
      _note = e.message;
    } finally {
      client.close();
    }
    if (!mounted) return;
    setState(() => _busy.remove(w.id));
    ref.invalidate(n8nStateProvider);
  }

  /// «Apri n8n»: n8n's editor inside the app, like WhatsApp (spec
  /// 2026-12-15-local-services-hub-design); the system's browser stays one
  /// click away in the page's bar.
  void _open() {
    final n8n = localServiceById('n8n');
    if (n8n == null) {
      ref.read(githubOpenUrlProvider)(kN8nBaseUrl);
      return;
    }
    unawaited(openLocalPage(context, n8n));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final state = ref.watch(n8nStateProvider);
    final muted = TextStyle(
      color: Colors.white.withValues(alpha: 0.6),
      fontSize: 12.5,
      height: 1.45,
    );
    return Column(
      key: const ValueKey('n8n.section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(t.n8nIntro, style: muted)),
            IconButton(
              key: const ValueKey('n8n.recheck'),
              // Orca su Linux sente l'etichetta, non il suggerimento.
              iconSize: 16,
              tooltip: t.cnRecheck,
              icon: Semantics(
                label: t.cnRecheck,
                child: const Icon(AppIcons.refresh, size: 16),
              ),
              color: Colors.white.withValues(alpha: 0.55),
              onPressed: () => ref.invalidate(n8nStateProvider),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ...switch (state) {
          AsyncData(:final value) => _body(value, muted),
          AsyncError() => [Text(t.n8nOff, style: muted)],
          _ => [Text(t.cnChecking, style: muted)],
        },
        if (_note case final n?) ...[
          const SizedBox(height: 8),
          Text(
            n,
            key: const ValueKey('n8n.note'),
            style: const TextStyle(color: HudTheme.danger, fontSize: 12.5),
          ),
        ],
      ],
    );
  }

  List<Widget> _body(N8nState s, TextStyle muted) {
    final t = context.l10n;
    if (!s.up) {
      return [
        Text(t.n8nOff, key: const ValueKey('n8n.off'), style: muted),
        const SizedBox(height: 8),
        const CommandBox(
          command: 'docker compose -f ~/ai/compose/n8n.yml up -d',
        ),
      ];
    }
    final open = OutlinedButton.icon(
      key: const ValueKey('n8n.open'),
      onPressed: _open,
      icon: const Icon(AppIcons.externalLink, size: 15),
      label: Text(t.n8nOpen),
    );
    if (!s.hasKey) {
      return [
        Text(t.n8nNoKey, key: const ValueKey('n8n.nokey'), style: muted),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('n8n.key.field'),
                controller: _key,
                obscureText: true,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: t.n8nKeyHint,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('n8n.key.save'),
              onPressed: _saveKey,
              child: Text(t.wapSave),
            ),
          ],
        ),
        const SizedBox(height: 10),
        open,
      ];
    }
    return [
      if (s.error case final e?) Text(e, style: muted),
      if (s.workflows.isEmpty && s.error == null)
        Text(t.n8nNoWorkflows, key: const ValueKey('n8n.empty'), style: muted),
      for (final w in s.workflows)
        Container(
          key: ValueKey('n8n.wf.${w.id}'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      w.name.isEmpty ? w.id : w.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(_lastRun(s.last[w.id]), style: muted),
                  ],
                ),
              ),
              Semantics(
                label: w.name.isEmpty ? w.id : w.name,
                child: Switch(
                  key: ValueKey('n8n.wf.${w.id}.switch'),
                  value: w.active,
                  onChanged: _busy.contains(w.id)
                      ? null
                      : (on) => _toggle(w, on),
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 6),
      Text(t.n8nMcpHow, key: const ValueKey('n8n.mcp'), style: muted),
      const SizedBox(height: 10),
      open,
    ];
  }

  String _lastRun(N8nExecution? e) {
    final t = context.l10n;
    if (e == null) return t.n8nNeverRun;
    final at = e.startedAt;
    String two(int n) => n.toString().padLeft(2, '0');
    final when = at == null
        ? ''
        : ' · ${two(at.day)}/${two(at.month)} ${two(at.hour)}:${two(at.minute)}';
    return '${e.failed ? t.n8nRunFailed : t.n8nRunOk(e.status)}$when';
  }
}
