# Crafting Apps — C: MCP servers of the suite — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The agent can drive the Crafting Apps through their own MCP servers without blowing the local model's context: per-server tool allowlist, path hint, longer timeout, servers that connect at startup and are not all restarted on every edit, and a per-app «Usa con l'agente» switch.

**Architecture:** Generic MCP client changes first (config fields + value semantics, registry filtering/refusal, reconcile, stdin close, startup connect, Settings status), then the suite layer: pure presets in `craft_mcp.dart` (argv with `--die-with-parent` + one `--filesystem` per project root, allowlist, hint, 120 s), and a switch on each installed card that adds/removes the suite server in `ExtendedAppSettings.mcpServers`; a roots sync rewrites suite servers' args when project roots change.

**Tech Stack:** Flutter (Linux), Riverpod, hand-rolled stdio JSON-RPC MCP client, SharedPreferences settings, flutter_test.

**Spec:** `docs/superpowers/specs/2026-10-13-craft-suite-design.md` («Measured facts», «C — MCP», «Security»).

## Global Constraints

- Branch `feat/craft-apps-mcp` from local `main` 6050880e (plan A merged). At the end `merge --no-ff` into `main`; pushing needs the user's explicit OK.
- Gates before "done": `dart format lib test && flutter analyze && flutter test` — all green (exit codes checked directly, never through a pipe). `dart format` output is authoritative.
- Locked, never touched: `lib/main.dart`, `pubspec.yaml`, `go_backend/.env`, `android/app/build.gradle.kts`.
- Suite servers: `name` = app id; command `/usr/bin/flatpak`; args `['run','--die-with-parent', for each root '--filesystem=<root>', '--command=<app>-cli', <flatpakId>, 'mcp', ...extraArgs]` (only vectorcraft has `--headless`); NO `--automation-*` or `--root` flags; `trusted: false` by default; `timeoutSeconds: 120`; allowlist per the spec table; hint lists the roots.
- Old settings JSON (no `allowedTools`/`timeoutSeconds`/`hint`) must read back exactly as before.
- A tool outside a server's allowlist is never sent to the model and never forwarded to the server.
- Toggling trust/enable on one server must not restart the others.
- Roots sync never removes, enables or disables a suite server (controller ruling on pre-flight D5).
- UI copy inline Italian; no print/debugPrint; argv only.
- Commits: semantic English, scope `mcp` (Tasks 1–5) / `craft_apps` (Tasks 6–7), what + why, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Pre-flight: all seven tasks were applied in a scratch copy — analyze clean, full suite +5551 ~7, 0 failures; the defects it found are fixed by the **Amendment** blocks at the top of Tasks 2, 3, 5, 6, 7, which override the task text.

---

### Task 1: `McpServerConfig` gets an allowlist, a timeout, a hint and value semantics

**Files:**
- Modify `lib/features/ai_assistant/mcp/mcp_server_config.dart`. Anchors: `final bool trusted;` (l.32), the constructor `const McpServerConfig({` (l.34–41), `toJson()` (l.51–58), and in `tryParse` the lines `if (command is! String …` (l.67) and `trusted: raw['trusted'] …` (l.87).
- Modify `lib/features/settings/widgets/ai/mcp_servers_section.dart`. Anchors: the `onToggle:` and `onTrust:` callbacks (l.57–68) and `static McpServerConfig _with(` (l.111–125). This change is required. `_with` copies the server by hand using only the 6 original fields. Without this change, toggling trust or the switch on a suite server would wipe its allowlist, timeout and hint, and the model would see every tool again.
- Create `test/features/ai_assistant/mcp_server_config_test.dart`
- Modify `test/features/settings/mcp_servers_persistence_test.dart`. Anchors: the import at l.1 and the test `'a settings file written before MCP reads back with no servers'` (l.37).
- Modify `test/features/settings/mcp_servers_section_test.dart`. Anchor: the comment `// Lo switch e la casella della fiducia non avevano nome, e toccare la` (l.551), right after the test `'toggling a server off persists without losing its config'` (l.532).

These are all the places that construct `McpServerConfig` (I checked with grep). Every other site uses named arguments and keeps compiling: `mcp_servers_section.dart:488` (the dialog), `mcp_registry.dart`/`mcp_client.dart` (read it only), `extended_settings.dart:378/422` (`decodeList`/`encodeList`), and the tests `mcp_registry_test`, `mcp_trust_gate_test`, `mcp_client_test` and `mcp_servers_section_test`. No `const` map or set uses `McpServerConfig` as a key, so overriding `==` does not break any constant. `mcpConnectionProvider` selects `s.mcpServers`, which is a `List` compared by identity, so its behaviour does not change.

**Interfaces:**
- Consumes: none.
- Produces (in `McpServerConfig`):
  ```dart
  final List<String>? allowedTools;   // null = every tool; [] = none
  final int? timeoutSeconds;          // null = client default (30 s)
  final String? hint;                 // appended to every tool description
  const McpServerConfig({required String name, required String command, List<String> args = const [], Map<String, String> env = const {}, bool enabled = true, bool trusted = false, List<String>? allowedTools, int? timeoutSeconds, String? hint});
  McpServerConfig copyWith({String? name, String? command, List<String>? args, Map<String, String>? env, bool? enabled, bool? trusted, List<String>? allowedTools, int? timeoutSeconds, String? hint});
  bool sameProcess(McpServerConfig other); // command, args (ordered), env (map, order-insensitive)
  @override bool operator ==(Object other);  // all 9 fields
  @override int get hashCode;                // all 9 fields, env unordered
  ```
  JSON keys: `allowedTools`, `timeoutSeconds`, `hint`.
  - `toJson` leaves out any of them that is null.
  - `tryParse`: an `allowedTools` that is not a list → null. Inside the list, non-string items are dropped, and an empty list stays `[]`. A `timeoutSeconds` that is not an `int` or is ≤ 0 → null. A `hint` that is not a string or is blank → null.

---

- [ ] **Step 1: Write the failing test**

New file `test/features/ai_assistant/mcp_server_config_test.dart` (full content):

```dart
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// The allowlist, the timeout and the hint ride on `McpServerConfig`, and
/// the registry reconciles servers by comparing configs: these tests pin the
/// JSON shape (old files must read back unchanged) and the value semantics.
void main() {
  // Built at runtime, not const: two consts with the same fields are the
  // same object, and would prove nothing about ==.
  McpServerConfig suite() => McpServerConfig(
    name: 'gridcraft',
    command: '/usr/bin/flatpak',
    args: ['run', '--die-with-parent', 'ai.storyteller.gridcraft', 'mcp'],
    env: {'LANG': 'it_IT.UTF-8'},
    allowedTools: ['list_commands', 'execute_command'],
    timeoutSeconds: 120,
    hint: 'File: usa percorsi assoluti dentro /home/u/sviluppo.',
  );

  group('defaults', () {
    test('a server without the new fields exposes every tool, uses the '
        'client timeout and adds no hint', () {
      const server = McpServerConfig(name: 'git', command: 'uvx');

      expect(server.allowedTools, isNull);
      expect(server.timeoutSeconds, isNull);
      expect(server.hint, isNull);
    });
  });

  group('JSON', () {
    test('toJson leaves the new keys out when they are not set — the file '
        'keeps the shape it had', () {
      final json = const McpServerConfig(name: 'git', command: 'uvx').toJson();

      expect(json.keys, [
        'name',
        'command',
        'args',
        'env',
        'enabled',
        'trusted',
      ]);
    });

    test('toJson writes the allowlist, the timeout and the hint', () {
      final json = suite().toJson();

      expect(json['allowedTools'], ['list_commands', 'execute_command']);
      expect(json['timeoutSeconds'], 120);
      expect(
        json['hint'],
        'File: usa percorsi assoluti dentro /home/u/sviluppo.',
      );
    });

    test('round-trips through toJson/tryParse', () {
      expect(McpServerConfig.tryParse(suite().toJson()), suite());
    });

    test('a server saved before allowlists existed reads back as before', () {
      final old = McpServerConfig.tryParse(<String, Object?>{
        'name': 'git',
        'command': 'uvx',
        'args': ['mcp-server-git'],
        'env': {'GIT_AUTHOR_NAME': 'agent'},
        'enabled': false,
        'trusted': true,
      });

      expect(
        old,
        const McpServerConfig(
          name: 'git',
          command: 'uvx',
          args: ['mcp-server-git'],
          env: {'GIT_AUTHOR_NAME': 'agent'},
          enabled: false,
          trusted: true,
        ),
      );
      expect(old!.allowedTools, isNull);
      expect(old.timeoutSeconds, isNull);
      expect(old.hint, isNull);
    });

    test('an empty allowlist stays empty — «nothing» is not «everything»', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'allowedTools': <Object?>[],
      });

      expect(parsed!.allowedTools, isEmpty);
      expect(parsed.allowedTools, isNotNull);
    });

    test('wrong types are dropped, not thrown', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'allowedTools': 'all',
        'timeoutSeconds': '120',
        'hint': 42,
      });

      expect(parsed, isNotNull);
      expect(parsed!.allowedTools, isNull);
      expect(parsed.timeoutSeconds, isNull);
      expect(parsed.hint, isNull);
    });

    test('non-string allowlist items are dropped, the rest kept in order', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'allowedTools': ['open', 3, null, 'save', <String, Object?>{}],
      });

      expect(parsed!.allowedTools, ['open', 'save']);
    });

    for (final bad in <Object?>[0, -5, 2.5, true]) {
      test('timeoutSeconds $bad falls back to the client default', () {
        final parsed = McpServerConfig.tryParse(<String, Object?>{
          'name': 'x',
          'command': 'y',
          'timeoutSeconds': bad,
        });

        expect(parsed!.timeoutSeconds, isNull);
      });
    }

    test('a blank hint is no hint', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'hint': '   ',
      });

      expect(parsed!.hint, isNull);
    });

    test('decodeList reads old and new entries side by side', () {
      final servers = McpServerConfig.decodeList([
        {'name': 'git', 'command': 'uvx'},
        suite().toJson(),
      ]);

      expect(servers, [
        const McpServerConfig(name: 'git', command: 'uvx'),
        suite(),
      ]);
    });
  });

  group('copyWith', () {
    test('without arguments is an equal copy', () {
      expect(suite().copyWith(), suite());
    });

    test('changing trust keeps the allowlist, the timeout and the hint', () {
      final trusted = suite().copyWith(trusted: true);

      expect(trusted.trusted, isTrue);
      expect(trusted.allowedTools, suite().allowedTools);
      expect(trusted.timeoutSeconds, 120);
      expect(trusted.hint, suite().hint);
      expect(trusted.args, suite().args);
      expect(trusted.env, suite().env);
    });

    test('replaces every field it is given', () {
      final changed = suite().copyWith(
        name: 'g2',
        command: 'flatpak',
        args: ['run'],
        env: {'A': 'B'},
        enabled: false,
        trusted: true,
        allowedTools: ['execute_command'],
        timeoutSeconds: 30,
        hint: 'altro',
      );

      expect(
        changed,
        const McpServerConfig(
          name: 'g2',
          command: 'flatpak',
          args: ['run'],
          env: {'A': 'B'},
          enabled: false,
          trusted: true,
          allowedTools: ['execute_command'],
          timeoutSeconds: 30,
          hint: 'altro',
        ),
      );
    });
  });

  group('== and hashCode', () {
    test('equal fields make equal configs with equal hashes', () {
      expect(suite(), suite());
      expect(suite().hashCode, suite().hashCode);
    });

    test('env order does not matter', () {
      final a = McpServerConfig(
        name: 'x',
        command: 'y',
        env: {'A': '1', 'B': '2'},
      );
      final b = McpServerConfig(
        name: 'x',
        command: 'y',
        env: {'B': '2', 'A': '1'},
      );

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('every field takes part', () {
      final variants = <String, McpServerConfig>{
        'name': suite().copyWith(name: 'other'),
        'command': suite().copyWith(command: 'other'),
        'args': suite().copyWith(args: ['other']),
        'env': suite().copyWith(env: {}),
        'enabled': suite().copyWith(enabled: false),
        'trusted': suite().copyWith(trusted: true),
        'allowedTools': suite().copyWith(allowedTools: ['other']),
        'timeoutSeconds': suite().copyWith(timeoutSeconds: 30),
        'hint': suite().copyWith(hint: 'other'),
      };

      for (final entry in variants.entries) {
        expect(entry.value, isNot(suite()), reason: entry.key);
      }
    });

    test('no allowlist and an empty allowlist differ', () {
      expect(
        const McpServerConfig(name: 'x', command: 'y'),
        isNot(const McpServerConfig(name: 'x', command: 'y', allowedTools: [])),
      );
    });
  });

  group('sameProcess', () {
    test('holds when only metadata changed — trust, switch, allowlist, '
        'timeout, hint, name', () {
      final other = suite().copyWith(
        name: 'renamed',
        enabled: false,
        trusted: true,
        allowedTools: ['execute_command'],
        timeoutSeconds: 30,
        hint: 'altro',
      );

      expect(suite().sameProcess(other), isTrue);
    });

    test('env order does not make a different process', () {
      final a = McpServerConfig(
        name: 'x',
        command: 'y',
        env: {'A': '1', 'B': '2'},
      );
      final b = McpServerConfig(
        name: 'x',
        command: 'y',
        env: {'B': '2', 'A': '1'},
      );

      expect(a.sameProcess(b), isTrue);
    });

    test('a different command, args or env is a different process', () {
      expect(suite().sameProcess(suite().copyWith(command: 'x')), isFalse);
      expect(
        suite().sameProcess(suite().copyWith(args: [...suite().args, 'x'])),
        isFalse,
      );
      expect(
        suite().sameProcess(
          suite().copyWith(args: suite().args.reversed.toList()),
        ),
        isFalse,
        reason: 'argv order is meaning',
      );
      expect(
        suite().sameProcess(suite().copyWith(env: {'LANG': 'C'})),
        isFalse,
      );
    });
  });
}
```

In `test/features/settings/mcp_servers_persistence_test.dart`, replace l.1:

```dart
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
```
with:
```dart
import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
```

Insert these two tests immediately **before** `  test('a settings file written before MCP reads back with no servers', () {` (l.37):

```dart
  // Le impostazioni passano da jsonEncode prima del disco
  // (extended_settings_storage.dart): il giro completo è quello vero.
  test('the allowlist, the timeout and the hint survive the disk', () {
    const settings = ExtendedAppSettings(
      mcpServers: [
        McpServerConfig(
          name: 'gridcraft',
          command: '/usr/bin/flatpak',
          args: ['run', 'ai.storyteller.gridcraft', 'mcp'],
          allowedTools: ['list_commands', 'execute_command'],
          timeoutSeconds: 120,
          hint: 'File: usa percorsi assoluti dentro /home/u/sviluppo.',
        ),
        McpServerConfig(name: 'git', command: 'uvx'),
      ],
    );

    final back = ExtendedAppSettings.fromJson(
      jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
    );

    expect(back.mcpServers, settings.mcpServers);
    expect(back.mcpServers.last.allowedTools, isNull);
  });

  test('a server saved before allowlists still exposes every tool', () {
    final settings = ExtendedAppSettings.fromJson(<String, dynamic>{
      'mcpServers': [
        {
          'name': 'git',
          'command': 'uvx',
          'args': ['mcp-server-git'],
          'env': <String, Object?>{},
          'enabled': true,
          'trusted': true,
        },
      ],
    });

    final git = settings.mcpServers.single;
    expect(git.allowedTools, isNull);
    expect(git.timeoutSeconds, isNull);
    expect(git.hint, isNull);
    expect(git.trusted, isTrue);
  });

```

In `test/features/settings/mcp_servers_section_test.dart`, insert immediately **before** `  // Lo switch e la casella della fiducia non avevano nome, e toccare la` (l.551). The test reuses the file's own `pump` helper and `_StubRegistry`:

```dart
  // I due interruttori ricostruivano il server a mano coi soli sei campi di
  // allora: fidarsi di un server della suite gli cancellava l'allowlist, e
  // il modello si ritrovava tutti i suoi strumenti.
  testWidgets('switch and trust keep the allowlist, the timeout and the hint', (
    tester,
  ) async {
    final container = await pump(
      tester,
      servers: const [
        McpServerConfig(
          name: 'gridcraft',
          command: '/usr/bin/flatpak',
          args: ['run', 'ai.storyteller.gridcraft', 'mcp'],
          allowedTools: ['list_commands', 'execute_command'],
          timeoutSeconds: 120,
          hint: 'File: usa percorsi assoluti.',
        ),
      ],
    );

    await tester.tap(find.textContaining('Non fidato'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    final saved = container.read(extendedSettingsProvider).mcpServers.single;
    expect(saved.trusted, isTrue);
    expect(saved.enabled, isFalse);
    expect(saved.allowedTools, ['list_commands', 'execute_command']);
    expect(saved.timeoutSeconds, 120);
    expect(saved.hint, 'File: usa percorsi assoluti.');
  });

```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/ai_assistant/mcp_server_config_test.dart test/features/settings/mcp_servers_persistence_test.dart test/features/settings/mcp_servers_section_test.dart
```
Expected: all three files fail to compile, with errors such as `Error: No named parameter with the name 'allowedTools'.`, `Error: The getter 'allowedTools' isn't defined for the type 'McpServerConfig'.` and `Error: The method 'copyWith' isn't defined for the type 'McpServerConfig'.`

- [ ] **Step 3: Implementation**

**3a — `lib/features/ai_assistant/mcp/mcp_server_config.dart`.** The file stays pure Dart with no Flutter import, so it can still be imported from `dart run` tools. It compares lists and maps with private helpers, the same way `DashboardLayout._sameOrder` does.

Old (l.32–41):
```dart
  final bool trusted;

  const McpServerConfig({
    required this.name,
    required this.command,
    this.args = const [],
    this.env = const {},
    this.enabled = true,
    this.trusted = false,
  });
```
New:
```dart
  final bool trusted;

  /// The only tools of this server the model sees and may call; null = every
  /// tool it offers. An empty list is not null: it allows nothing, and
  /// settings shows it as a warning instead of a silent zero.
  ///
  /// Absent from settings files written before it existed, which therefore
  /// read back exactly as they did: every tool.
  final List<String>? allowedTools;

  /// How long one request to this server may take; null = the client's
  /// default (30 s). A Flatpak app opening a large document needs more.
  final int? timeoutSeconds;

  /// A line appended to the description of every tool of this server — where
  /// to tell the model what the server cannot say for itself (e.g. which
  /// folders a sandboxed app can actually save into).
  final String? hint;

  const McpServerConfig({
    required this.name,
    required this.command,
    this.args = const [],
    this.env = const {},
    this.enabled = true,
    this.trusted = false,
    this.allowedTools,
    this.timeoutSeconds,
    this.hint,
  });

  /// Copy with the given fields replaced. A null argument keeps the current
  /// value, so this cannot clear [allowedTools], [timeoutSeconds] or [hint]:
  /// build a new config for that.
  McpServerConfig copyWith({
    String? name,
    String? command,
    List<String>? args,
    Map<String, String>? env,
    bool? enabled,
    bool? trusted,
    List<String>? allowedTools,
    int? timeoutSeconds,
    String? hint,
  }) => McpServerConfig(
    name: name ?? this.name,
    command: command ?? this.command,
    args: args ?? this.args,
    env: env ?? this.env,
    enabled: enabled ?? this.enabled,
    trusted: trusted ?? this.trusted,
    allowedTools: allowedTools ?? this.allowedTools,
    timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    hint: hint ?? this.hint,
  );

  /// Whether [other] launches the very same process: same command, same argv
  /// in the same order, same environment. Everything else (name, switch,
  /// trust, allowlist, timeout, hint) is metadata the registry can change on
  /// a running server without restarting it.
  bool sameProcess(McpServerConfig other) =>
      command == other.command &&
      _sameList(args, other.args) &&
      _sameMap(env, other.env);

  @override
  bool operator ==(Object other) =>
      other is McpServerConfig &&
      other.name == name &&
      other.enabled == enabled &&
      other.trusted == trusted &&
      other.timeoutSeconds == timeoutSeconds &&
      other.hint == hint &&
      sameProcess(other) &&
      _sameList(allowedTools, other.allowedTools);

  @override
  int get hashCode => Object.hash(
    name,
    command,
    Object.hashAll(args),
    Object.hashAllUnordered([
      for (final e in env.entries) Object.hash(e.key, e.value),
    ]),
    enabled,
    trusted,
    allowedTools == null ? null : Object.hashAll(allowedTools!),
    timeoutSeconds,
    hint,
  );

  static bool _sameList(List<String>? a, List<String>? b) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameMap(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (!b.containsKey(e.key) || b[e.key] != e.value) return false;
    }
    return true;
  }
```

Old (end of `toJson`, l.56–58):
```dart
    'enabled': enabled,
    'trusted': trusted,
  };
```
New:
```dart
    'enabled': enabled,
    'trusted': trusted,
    // Left out when unset, so a server without them writes the same JSON
    // as before they existed.
    if (allowedTools != null) 'allowedTools': allowedTools,
    if (timeoutSeconds != null) 'timeoutSeconds': timeoutSeconds,
    if (hint != null) 'hint': hint,
  };
```

Old (in `tryParse`, l.67–68):
```dart
    if (command is! String || command.trim().isEmpty) return null;
    return McpServerConfig(
```
New:
```dart
    if (command is! String || command.trim().isEmpty) return null;
    final allowed = raw['allowedTools'];
    final timeout = raw['timeoutSeconds'];
    final hint = raw['hint'];
    return McpServerConfig(
```

Old (end of `tryParse`, l.87–88):
```dart
      trusted: raw['trusted'] is bool ? raw['trusted'] as bool : false,
    );
```
New:
```dart
      trusted: raw['trusted'] is bool ? raw['trusted'] as bool : false,
      // Absent or not a list = every tool, as before allowlists existed. A
      // list keeps its strings even when none survive: an empty allowlist
      // allows nothing, it does not fall back to everything.
      allowedTools: allowed is List
          ? [
              for (final t in allowed)
                if (t is String) t,
            ]
          : null,
      timeoutSeconds: timeout is int && timeout > 0 ? timeout : null,
      hint: hint is String && hint.trim().isNotEmpty ? hint : null,
    );
```

**3b — `lib/features/settings/widgets/ai/mcp_servers_section.dart`.** I validated this order in the scratch copy. With 3a in place but not 3b, the config and persistence tests pass, but the section test fails with `Expected: ['list_commands', 'execute_command'] Actual: <null>`. That failure proves `_with` was dropping the new fields.

Old (l.57–68):
```dart
              onToggle: (enabled) => _replace(
                ref,
                servers,
                server,
                _with(server, enabled: enabled),
              ),
              onTrust: (trusted) => _replace(
                ref,
                servers,
                server,
                _with(server, trusted: trusted),
              ),
```
New:
```dart
              // copyWith porta con sé ogni campo, anche allowlist, timeout e
              // suggerimento: la copia a mano di prima ne conosceva sei.
              onToggle: (enabled) => _replace(
                ref,
                servers,
                server,
                server.copyWith(enabled: enabled),
              ),
              onTrust: (trusted) => _replace(
                ref,
                servers,
                server,
                server.copyWith(trusted: trusted),
              ),
```

Old (l.111–126; delete the block, including the blank line that follows it):
```dart
  /// Copy of [server] with one flag changed. `McpServerConfig` has no
  /// copyWith; this keeps the two toggles from each rebuilding it by hand and
  /// silently dropping the other's field.
  static McpServerConfig _with(
    McpServerConfig server, {
    bool? enabled,
    bool? trusted,
  }) => McpServerConfig(
    name: server.name,
    command: server.command,
    args: server.args,
    env: server.env,
    enabled: enabled ?? server.enabled,
    trusted: trusted ?? server.trusted,
  );

```
New: *(nothing — `void _replace(` now directly follows `_statusFor`)*

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter test test/features/ai_assistant/mcp_server_config_test.dart test/features/settings/mcp_servers_persistence_test.dart test/features/settings/mcp_servers_section_test.dart test/features/ai_assistant/mcp_registry_test.dart test/features/ai_assistant/mcp_client_test.dart test/features/ai_assistant/mcp_trust_gate_test.dart test/features/ai_assistant/mcp_launch_path_test.dart && flutter analyze
```
Expected: `All tests passed!` and `No issues found!`. `dart format` changes nothing; the code above is already in its formatted shape.

I validated this in a scratch copy (`/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-suite-installation-config-cfed05/3c3ed9d5-d855-4d51-9b92-7ccc1018bc44/scratchpad/planC/scratch-1`):
- **Before the implementation:** all three test files failed to compile.
- **After 3a only:** the section test failed as described in 3b.
- **After 3a + 3b:** the 7 MCP test files passed (95 tests), all of `test/features/settings` plus the MCP tests passed (807 tests), `flutter analyze` reported no issues, and `dart format --set-exit-if-changed lib test` exited 0.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/ai_assistant/mcp/mcp_server_config.dart lib/features/settings/widgets/ai/mcp_servers_section.dart test/features/ai_assistant/mcp_server_config_test.dart test/features/settings/mcp_servers_persistence_test.dart test/features/settings/mcp_servers_section_test.dart && git commit -m "$(cat <<'EOF'
feat(mcp): server config carries allowlist, timeout and hint with value semantics

McpServerConfig gains allowedTools (null = every tool, [] = none),
timeoutSeconds (null = client default) and hint (appended to tool
descriptions), plus copyWith, ==/hashCode over every field and
sameProcess (command, ordered args, env) so the registry can later
reconcile servers instead of restarting them all. The new JSON keys are
omitted when unset and parsed leniently, so settings files written
before them read back unchanged. The settings toggles now use copyWith:
their hand-made copy knew six fields and would have wiped a suite
server's allowlist on a trust click.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: Registry applies allowlist, hint and timeout

> **Amendment (pre-flight review D6, binding):** delete item 3 of «Flagged, not fixed» (`code_map_agent_test.dart` / `metrics_labels_test.dart`): both pass on HEAD 6050880e.


**Files:**
- Modify: `lib/features/ai_assistant/mcp/mcp_registry.dart`. Verified anchors: `_spawnStdio` at L41-44; the `toolSchemas` doc comment and getter at L71-87; `toolCountByServer` at L89-95; inside `call(...)`, the `if (entry == null) { … }` block ends at L153, and the new check goes right before `final Map<String, dynamic> arguments;` at L155.
- `lib/features/ai_assistant/mcp/mcp_client.dart` is **not** modified. `McpClient` already has `this.timeout = const Duration(seconds: 30)` at L125-129.
- Test: `test/features/ai_assistant/mcp_registry_test.dart`. It extends `_FakeTransport` (fields at L21-22, `case 'tools/call':` at L58), adds top-level helpers before `void main() {` at L93, and adds a new group before `group('the agent path end to end', () {` at L274.

**Interfaces:**
- Consumes (Task 1, `McpServerConfig`): `final List<String>? allowedTools;`, `final int? timeoutSeconds;`, `final String? hint;`, set through named constructor parameters of the `const McpServerConfig(...)` constructor.
- Consumes (existing): `McpClient({required McpServerConfig config, required McpTransport transport, Duration timeout = const Duration(seconds: 30)})`, `McpTool.name/.description/.inputSchema`, `StdioMcpTransport.spawn(McpServerConfig)`.
- Produces:
  - `List<Map<String, dynamic>> get toolSchemas`: only the tools in `config.allowedTools` when it is non-null, in the server's order. `description` is the original description (or the existing fallback), then `'\n' + hint` when `hint` is non-null and non-empty.
  - `Map<String, int> get toolCountByServer`: the tools the model sees, after filtering.
  - `Map<String, ({int shown, int total})> get toolStatsByServer`: new, keyed by `config.name` like `toolCountByServer`.
  - `Future<({String output, bool ok})> call(String namespacedName, String rawArguments)`: a name outside the allowlist returns `(ok: false, output: 'Refused: the tool "<tool>" is not enabled for the MCP server "<server name>".')`. The server is never called, and the arguments are never parsed.
  - The default spawn uses `McpClient(timeout: Duration(seconds: config.timeoutSeconds ?? 30))`.
  - `mcpToolCountProvider` (`registry.toolSchemas.length`) needs no change: it now counts the filtered tools automatically.
  - `_StubRegistry implements McpRegistry` in `mcp_servers_section_test.dart` uses `noSuchMethod`, so the new getter does not break it. Task 5 overrides it there.

- [ ] **Step 1: Write the failing test**

In `test/features/ai_assistant/mcp_registry_test.dart`, `_FakeTransport` records every `tools/call` that reaches it.

Old (L21-24):
```dart
  final String reply;
  final bool replyIsError;

  _FakeTransport({
```
New:
```dart
  final String reply;
  final bool replyIsError;

  /// Server-side names of every `tools/call` that reached this server, so a
  /// test can prove a refused call never left the registry.
  final List<String> called = [];

  _FakeTransport({
```

Old (L58-59):
```dart
        case 'tools/call':
          _out.add(
```
New:
```dart
        case 'tools/call':
          called.add((decoded['params'] as Map)['name'] as String);
          _out.add(
```

Insert these helpers between the closing `};` of `_listTool` and `void main() {` (L93):
```dart
/// A server the size of pdfcraft: four tools the suite allowlists among 157
/// it does not, in the server's own order.
final _manyTools = [
  for (final name in [
    'command_list',
    'command_run',
    for (var i = 0; i < 157; i++) 'cmd_$i',
    'doc_inspect',
    'doc_save',
  ])
    {
      'name': name,
      'description': 'Does $name',
      'inputSchema': {'type': 'object'},
    },
];

const _allowed = ['command_list', 'command_run', 'doc_inspect', 'doc_save'];

String _toolName(Map<String, dynamic> schema) =>
    (schema['function'] as Map)['name'] as String;

String _toolDescription(Map<String, dynamic> schema) =>
    (schema['function'] as Map)['description'] as String;
```

Insert this group immediately before `  group('the agent path end to end', () {` (L274):
```dart
  group('allowlist, hint and timeout', () {
    test('an allowlist shows the model only the listed tools', () async {
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: _FakeTransport(tools: _manyTools),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(
          name: 'pdfcraft',
          command: 'fake',
          allowedTools: _allowed,
        ),
      ]);
      addTearDown(registry.disposeAll);

      // The server's order, not the allowlist's: the filter only removes.
      expect(registry.toolSchemas.map(_toolName), [
        'mcp__pdfcraft__command_list',
        'mcp__pdfcraft__command_run',
        'mcp__pdfcraft__doc_inspect',
        'mcp__pdfcraft__doc_save',
      ]);
    });

    test('without an allowlist every tool still reaches the model', () async {
      // Settings written before allowlists existed parse to a null list,
      // and must keep behaving exactly as they did.
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: _FakeTransport(tools: _manyTools),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'pdfcraft', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      expect(registry.toolSchemas, hasLength(161));
    });

    test(
      'an allowlisted name the server does not offer is simply absent',
      () async {
        final registry = McpRegistry(
          connect: (config) async => McpClient(
            config: config,
            transport: _FakeTransport(tools: _manyTools),
          ),
        );
        await registry.connectAll(const [
          McpServerConfig(
            name: 'pdfcraft',
            command: 'fake',
            allowedTools: ['command_list', 'renamed_upstream'],
          ),
        ]);
        addTearDown(registry.disposeAll);

        expect(registry.toolSchemas.map(_toolName), [
          'mcp__pdfcraft__command_list',
        ]);
        expect(registry.toolStatsByServer['pdfcraft'], (shown: 1, total: 161));
      },
    );

    test(
      'an empty allowlist hides every tool but keeps the server up',
      () async {
        final registry = McpRegistry(
          connect: (config) async => McpClient(
            config: config,
            transport: _FakeTransport(tools: _manyTools),
          ),
        );
        await registry.connectAll(const [
          McpServerConfig(name: 'pdfcraft', command: 'fake', allowedTools: []),
        ]);
        addTearDown(registry.disposeAll);

        expect(registry.toolSchemas, isEmpty);
        expect(registry.connectedServers, ['pdfcraft']);
        // Zero shown out of 161 is what lets Settings warn instead of
        // reading as an empty server.
        expect(registry.toolStatsByServer['pdfcraft'], (shown: 0, total: 161));
      },
    );

    test(
      'counts follow what the model sees; stats also give the total',
      () async {
        final registry = McpRegistry(
          connect: (config) async => McpClient(
            config: config,
            transport: _FakeTransport(
              tools: config.name == 'pdfcraft' ? _manyTools : const [_listTool],
            ),
          ),
        );
        await registry.connectAll(const [
          McpServerConfig(
            name: 'pdfcraft',
            command: 'fake',
            allowedTools: _allowed,
          ),
          McpServerConfig(name: 'files', command: 'fake'),
        ]);
        addTearDown(registry.disposeAll);

        expect(registry.toolCountByServer, {'pdfcraft': 4, 'files': 1});
        expect(registry.toolStatsByServer, {
          'pdfcraft': (shown: 4, total: 161),
          'files': (shown: 1, total: 1),
        });
      },
    );

    test('the hint follows every description of its own server only', () async {
      const hint =
          'File: usa percorsi assoluti dentro /home/u/sviluppo; '
          'altrove il salvataggio si perde.';
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: _FakeTransport(
            tools: config.name == 'pdfcraft'
                ? const [
                    {
                      'name': 'doc_save',
                      'description': 'Save the document',
                      'inputSchema': {'type': 'object'},
                    },
                    // No description: the fallback still gets the hint.
                    {
                      'name': 'doc_open',
                      'inputSchema': {'type': 'object'},
                    },
                  ]
                : const [_listTool],
          ),
        ),
      );
      await registry.connectAll(const [
        McpServerConfig(name: 'pdfcraft', command: 'fake', hint: hint),
        McpServerConfig(name: 'files', command: 'fake'),
      ]);
      addTearDown(registry.disposeAll);

      final byName = {
        for (final schema in registry.toolSchemas)
          _toolName(schema): _toolDescription(schema),
      };
      expect(byName['mcp__pdfcraft__doc_save'], 'Save the document\n$hint');
      expect(
        byName['mcp__pdfcraft__doc_open'],
        'Tool "doc_open" from the pdfcraft server.\n$hint',
      );
      expect(byName['mcp__files__list_dir'], 'List a directory');
    });

    test(
      'a call outside the allowlist is refused and never reaches the server',
      () async {
        final transport = _FakeTransport(tools: _manyTools, reply: 'done');
        final registry = McpRegistry(
          connect: (config) async =>
              McpClient(config: config, transport: transport),
        );
        await registry.connectAll(const [
          McpServerConfig(
            name: 'pdfcraft',
            command: 'fake',
            allowedTools: _allowed,
          ),
        ]);
        addTearDown(registry.disposeAll);

        // A model that read the name somewhere else (an old transcript, the
        // server's own docs) still cannot reach a hidden tool.
        final refused = await registry.call('mcp__pdfcraft__cmd_7', '{}');
        // Refused before the arguments are even read.
        final refusedBadJson = await registry.call(
          'mcp__pdfcraft__cmd_8',
          '{not json',
        );
        final allowed = await registry.call(
          'mcp__pdfcraft__command_list',
          '{}',
        );

        expect(refused.ok, isFalse);
        expect(
          refused.output,
          'Refused: the tool "cmd_7" is not enabled for the MCP server '
          '"pdfcraft".',
        );
        expect(refusedBadJson.ok, isFalse);
        expect(refusedBadJson.output, startsWith('Refused: the tool "cmd_8"'));
        expect(allowed.ok, isTrue);
        // Only the allowed call travelled: the recorder works, and the
        // refused ones never left the registry.
        expect(transport.called, ['command_list']);
      },
    );

    test(
      'timeoutSeconds bounds a spawned server instead of the 30 s default',
      () async {
        // A real process that never answers and exits on its own after 5 s,
        // so nothing outlives the test. With the default 30 s the handshake
        // would end on the exit instead of on the timeout.
        final registry = McpRegistry();
        await registry.connectAll(const [
          McpServerConfig(
            name: 'mute',
            command: '/bin/sh',
            args: ['-c', 'exec sleep 5'],
            timeoutSeconds: 1,
          ),
        ]);
        addTearDown(registry.disposeAll);

        expect(registry.connectedServers, isEmpty);
        expect(registry.failures['mute'], contains('within 1s'));
      },
      timeout: const Timeout(Duration(seconds: 15)),
    );
  });

```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/ai_assistant/mcp_registry_test.dart
```
Expected: compilation fails with `Error: The getter 'toolStatsByServer' isn't defined for the type 'McpRegistry'.`

I also checked the behavioural failures with a stub `toolStatsByServer` that returns full counts:
- 7 new tests fail for the right reason: unfiltered schemas, `{'pdfcraft': 161, …}`, a description with no hint, a refused call that returns `ok: true`, and `failures['mute'] == 'mute: server closed the connection'` instead of `within 1s`.
- `without an allowlist every tool still reaches the model` passes, because it is the regression guard.

- [ ] **Step 3: Implementation** (`lib/features/ai_assistant/mcp/mcp_registry.dart`)

Old (L41-44):
```dart
  static Future<McpClient> _spawnStdio(McpServerConfig config) async {
    final transport = await StdioMcpTransport.spawn(config);
    return McpClient(config: config, transport: transport);
  }
```
New:
```dart
  static Future<McpClient> _spawnStdio(McpServerConfig config) async {
    final transport = await StdioMcpTransport.spawn(config);
    return McpClient(
      config: config,
      transport: transport,
      // Absent = the 30 s every server had before the setting existed. A
      // creative app rendering a page can need more; the user's config says.
      timeout: Duration(seconds: config.timeoutSeconds ?? 30),
    );
  }
```

Old (L71-95):
```dart
  /// Every MCP tool, as OpenAI function schemas ready to append to the
  /// built-in catalogue. Empty when no server is connected, which is the
  /// default and reproduces today's behavior exactly.
  List<Map<String, dynamic>> get toolSchemas => [
    for (final entry in _connected)
      for (final tool in entry.client.tools)
        {
          'type': 'function',
          'function': {
            'name': mcpToolName(entry.config.slug, tool.name),
            'description': tool.description.isEmpty
                ? 'Tool "${tool.name}" from the ${entry.config.name} server.'
                : tool.description,
            'parameters': tool.inputSchema,
          },
        },
  ];

  /// Server name → how many tools it contributed. Drives the settings
  /// summary, where "connected" alone doesn't tell the user whether the
  /// server actually gave the agent anything.
  Map<String, int> get toolCountByServer => {
    for (final entry in _connected)
      entry.config.name: entry.client.tools.length,
  };
```
New:
```dart
  /// Every MCP tool the model may use, as OpenAI function schemas ready to
  /// append to the built-in catalogue. Empty when no server is connected,
  /// which is the default and reproduces today's behavior exactly.
  ///
  /// A server's `allowedTools` filters its catalogue here: these schemas go
  /// out on **every** agent request, and a 161-tool server would eat the
  /// context budget on its own.
  List<Map<String, dynamic>> get toolSchemas => [
    for (final entry in _connected)
      for (final tool in _shown(entry))
        {
          'type': 'function',
          'function': {
            'name': mcpToolName(entry.config.slug, tool.name),
            'description': _describe(entry.config, tool),
            'parameters': tool.inputSchema,
          },
        },
  ];

  /// Server name → how many tools it gives the model (after its allowlist).
  /// Drives the settings summary, where "connected" alone doesn't tell the
  /// user whether the server actually gave the agent anything.
  Map<String, int> get toolCountByServer => {
    for (final entry in _connected) entry.config.name: _shown(entry).length,
  };

  /// Server name → the tools the model sees and all the server offers, so
  /// Settings can say «4 di 161 strumenti» — and flag an allowlist that
  /// matches nothing instead of showing it as an empty server.
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    for (final entry in _connected)
      entry.config.name: (
        shown: _shown(entry).length,
        total: entry.client.tools.length,
      ),
  };

  /// Whether [config] lets the model see and call [toolName]. No allowlist
  /// admits every tool, as before allowlists existed.
  static bool _allows(McpServerConfig config, String toolName) =>
      config.allowedTools?.contains(toolName) ?? true;

  /// The tools of [entry] that pass its allowlist, in the server's order.
  static Iterable<McpTool> _shown(_Connected entry) =>
      entry.client.tools.where((t) => _allows(entry.config, t.name));

  /// The tool's own description, then the server's hint on its own line:
  /// the hint is what the model reads at the moment it picks the tool.
  static String _describe(McpServerConfig config, McpTool tool) {
    final description = tool.description.isEmpty
        ? 'Tool "${tool.name}" from the ${config.name} server.'
        : tool.description;
    final hint = config.hint;
    return hint == null || hint.isEmpty ? description : '$description\n$hint';
  }
```

In `call(...)`. Old (L150-155):
```dart
        ok: false,
      );
    }

    final Map<String, dynamic> arguments;
```
New:
```dart
        ok: false,
      );
    }

    // The allowlist is enforced here too, not only in what the model is
    // shown: a name read elsewhere (an old transcript, the server's docs)
    // must not reach a tool the user kept out.
    if (!_allows(entry.config, toolName)) {
      return (
        output:
            'Refused: the tool "$toolName" is not enabled for the MCP server '
            '"${entry.config.name}".',
        ok: false,
      );
    }

    final Map<String, dynamic> arguments;
```

The allowlist and hint are read from `_Connected.config`, the registry's copy, not from `client.config`. When Task 3 swaps a kept client's config in place, the new allowlist and hint apply without a respawn.

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/ai_assistant/mcp/mcp_registry.dart test/features/ai_assistant/mcp_registry_test.dart && flutter test test/features/ai_assistant/mcp_registry_test.dart test/features/ai_assistant/mcp_client_test.dart test/features/ai_assistant/mcp_trust_gate_test.dart test/features/settings/mcp_servers_section_test.dart test/features/settings/mcp_servers_persistence_test.dart && flutter analyze
```
Expected:
- `mcp_registry_test.dart`: `+19: All tests passed!`. The timeout test takes about 1 s and logs `MCP: server "mute" unavailable — mute: no response to "initialize" within 1s`.
- The five files together: `+70: All tests passed!`.
- `flutter analyze`: `No issues found!`.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/ai_assistant/mcp/mcp_registry.dart test/features/ai_assistant/mcp_registry_test.dart && git commit -m "$(cat <<'EOF'
feat(mcp): registry honours each server's allowlist, hint and timeout

The registry sent every tool of every server on every agent request and
forwarded any tool name to its server. A server's allowedTools now filters
what the model sees and refuses other names before they reach the server;
its hint is appended to each tool description (where the model reads it
when picking the tool); timeoutSeconds replaces the fixed 30 s for spawned
servers. toolCountByServer counts the tools the model sees, and the new
toolStatsByServer adds the server's total so Settings can say «4 di 161».

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

> **Validated in scratch** (`…/scratchpad/planC/scratch-2`, a copy of the worktree with its own git repo and only Task 1's three constructor fields added):
> - Before the implementation, compilation fails. With a stub getter, the 7 behavioural tests fail for the reasons in Step 2.
> - After the implementation: `mcp_registry_test.dart` `+19` passed. The five MCP test files together give `+70`, and the timeout test passed 3 runs in a row.
> - `flutter analyze` is clean and `dart format --set-exit-if-changed lib test` is clean.
>
> **Flagged, not fixed** (out of scope):
> 1. `connectAll` never disposes a client whose handshake throws, so a server that times out or fails `initialize` keeps its process alive. The test sidesteps this with `exec sleep 5`, which exits on its own. Task 3's reconcile is the natural place to fix it.
> 2. On an untrusted server, `AgentToolExecutor._mcpCall` asks the user to confirm before `registry.call` refuses a tool outside the allowlist. The user can approve a call that is then refused anyway.
> 3. On `feat/craft-apps-launch`, `code_map_agent_test.dart` (2 tests: `'apps'` at index 14) and `metrics_labels_test.dart` (19 vs 18) already fail without this task. Plan A's `apps` tool causes this, not Task 2.

---

### Task 3: Reconcile MCP servers instead of restarting all of them, and close stdin on dispose

> **Amendment (pre-flight review D7, binding):** make TWO commits, as the spec says «each of 1–4 is its own commit»: (1) `fix(mcp): reconcile servers instead of restarting all` — the `mcp_registry.dart` changes, `McpClient.timeout` made non-final, `isClosed`/`_ended`, the `_request` `limit`, and the registry test group; (2) `fix(mcp): close stdin before killing a stdio server` — `StdioMcpTransport.dispose` and the `StdioMcpTransport` group in `mcp_client_test.dart`. The two appended test groups have no exact anchor: add them at the end of `main()` in their files.


**Files:**
- Modify: `lib/features/ai_assistant/mcp/mcp_registry.dart`. The anchors are line numbers in the file before Task 2; Task 2 shifts them, so match on the code shown below:
  - `final Map<String, String> _failures = {};` (line 32): add the `_reconciling` field after it.
  - `connectAll` (lines 55-73, from its doc comment to its closing brace): replace it with `connectAll` and `_reconcile`. Task 2 does not touch this block.
  - `disposeAll` (lines 177-187): use a new `_disposeQuietly` helper.
  - `_Connected` (line 18) stays as it is. A kept client is re-published as a new `_Connected(newConfig, client)`, so its config field never has to change.
- Modify: `lib/features/ai_assistant/mcp/mcp_client.dart`:
  - `StdioMcpTransport.dispose` (line 88): close stdin before `kill()`.
  - `McpClient.timeout` (line 113): make it settable.
  - `_disposed` (line 118): add `_ended` and `isClosed` after it.
  - `connect()` listeners (line 135): set `_ended`.
  - `_request` (line 195): capture the timeout once per request.
- Test: `test/features/ai_assistant/mcp_registry_test.dart` gets helpers before `void main() {` and a new group at the end of `main()`.
- Test: `test/features/ai_assistant/mcp_client_test.dart` gets a new group at the end of `main()`.

**Interfaces:**
- Consumes (from Task 1):
  - `bool McpServerConfig.sameProcess(McpServerConfig other)`
  - `McpServerConfig McpServerConfig.copyWith({String? name, String? command, List<String>? args, Map<String, String>? env, bool? enabled, bool? trusted, List<String>? allowedTools, int? timeoutSeconds, String? hint})`
  - `int? McpServerConfig.timeoutSeconds`
- Consumes (from Task 2): `McpRegistry.toolSchemas` filters by `config.allowedTools` (one test reads it). `_spawnStdio` builds the client with `timeout: Duration(seconds: config.timeoutSeconds ?? 30)`.
- Produces:
  - `Future<void> McpRegistry.connectAll(List<McpServerConfig> configs)` keeps its signature. It now reconciles, and calls run one after another.
  - `bool get McpClient.isClosed` is new.
  - `Duration McpClient.timeout` is no longer `final`.
  - `Future<void> StdioMcpTransport.dispose()` now closes stdin before it kills the process.
  - No new public members on `McpRegistry`, because `_StubRegistry implements McpRegistry` in `test/features/settings/mcp_servers_section_test.dart`.

**Validation:** I ran these steps in a scratch copy with a minimal stand-in for Tasks 1 and 2: the config fields plus `copyWith`, `sameProcess` and `==`, the allowlist filter in `toolSchemas`, and the spawn timeout.
- Before the implementation: 6 of the 8 new registry tests failed, and the stdin test failed with `TimeoutException after 0:00:05`.
- After the implementation, all of these passed: `mcp_registry_test`, `mcp_client_test`, `mcp_trust_gate_test`, `mcp_servers_section_test` and `mcp_servers_persistence_test` (71 tests). `flutter analyze` reported no issues, and `dart format --set-exit-if-changed lib test` was clean.
- Mutation checks:
  - Calling `_reconcile` directly, without the queue, fails only «overlapping reconciles never start the same server twice».
  - Dropping the `!r.client.isClosed` check fails only «a server that died is started again, not kept».
  - Publishing kept servers first fails the settings-order assertion.

- [ ] **Step 1: Write the failing test**

In `test/features/ai_assistant/mcp_registry_test.dart`, insert these helpers right before `void main() {`, after the `_listTool` constant. They reuse that file's `_FakeTransport`, including its private `_closed` completer, which this file can reach.

```dart
/// A fake server that remembers whether it was shut down, and can die on its
/// own the way a crashed process does.
class _TrackedTransport extends _FakeTransport {
  bool disposed = false;

  _TrackedTransport() : super(tools: _reconcileTools);

  /// The process exited without being asked to.
  void die() {
    if (!_closed.isCompleted) _closed.complete();
  }

  @override
  Future<void> dispose() {
    disposed = true;
    return super.dispose();
  }
}

const _reconcileTools = [
  _listTool,
  {'name': 'read_file', 'inputSchema': <String, dynamic>{}},
];

/// The registry's `connect` hook, counting every server it starts so a test
/// can tell a kept process from a restarted one.
class _Spawner {
  /// Names that fail to start, the way a missing command does.
  final Set<String> failing;

  /// When set, every start waits for it — a slow server still handshaking.
  Completer<void>? gate;

  final List<McpServerConfig> started = [];
  final List<_TrackedTransport> transports = [];
  final List<McpClient> clients = [];

  _Spawner({this.failing = const {}});

  Future<McpClient> call(McpServerConfig config) async {
    started.add(config);
    if (gate != null) await gate!.future;
    if (failing.contains(config.name)) throw 'command not found';
    final transport = _TrackedTransport();
    final client = McpClient(config: config, transport: transport);
    transports.add(transport);
    clients.add(client);
    return client;
  }
}

```

In the same file, append this group as the last group inside `main()`, after the closing `});` of the last existing group (`'the agent path end to end'`, or whatever group Task 2 appended after it) and before the final `}`:

```dart

  group('connectAll reconciles instead of restarting everything', () {
    const files = McpServerConfig(name: 'files', command: 'fake', args: ['a']);
    const git = McpServerConfig(name: 'git', command: 'fake');

    test('toggling trust keeps the running server', () async {
      // The old connectAll killed and respawned every server on any edit:
      // one trust switch cost every integration its state.
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files]);
      await registry.connectAll([files.copyWith(trusted: true)]);

      expect(spawner.started, hasLength(1));
      expect(spawner.transports.single.disposed, isFalse);
      expect(registry.isTrusted('mcp__files__list_dir'), isTrue);
    });

    test('a new allowlist applies to the running server at once', () async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files]);
      expect(registry.toolSchemas, hasLength(2));
      await registry.connectAll([
        files.copyWith(allowedTools: const ['list_dir']),
      ]);

      expect(spawner.started, hasLength(1));
      expect(registry.toolSchemas.map((s) => (s['function'] as Map)['name']), [
        'mcp__files__list_dir',
      ]);
    });

    test('a new timeout reaches the running client', () async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files]);
      await registry.connectAll([files.copyWith(timeoutSeconds: 120)]);

      expect(spawner.started, hasLength(1));
      expect(spawner.clients.single.timeout, const Duration(seconds: 120));
    });

    test('a changed command line restarts that server only', () async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files, git]);
      await registry.connectAll([
        files.copyWith(args: const ['b']),
        git,
      ]);

      expect(spawner.started.map((c) => c.name), ['files', 'git', 'files']);
      expect(spawner.started.last.args, ['b']);
      expect(spawner.transports[0].disposed, isTrue);
      expect(spawner.transports[1].disposed, isFalse);
      // Settings order, not "kept first": the catalogue does not depend on
      // which server happened to be running already.
      expect(registry.connectedServers, ['files', 'git']);
    });

    test('removed, disabled and renamed servers are shut down', () async {
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [
        files,
        git,
        McpServerConfig(name: 'notes', command: 'fake'),
      ]);
      await registry.connectAll([
        files.copyWith(enabled: false),
        // git is gone from the list.
        const McpServerConfig(name: 'notes2', command: 'fake'),
      ]);

      expect(spawner.transports.take(3).map((t) => t.disposed), [
        true,
        true,
        true,
      ]);
      expect(spawner.started.map((c) => c.name).last, 'notes2');
      expect(registry.connectedServers, ['notes2']);
      // Disabled is a choice, not a failure.
      expect(registry.failures, isEmpty);
    });

    test(
      'a server that will not start leaves the running ones alone',
      () async {
        final spawner = _Spawner(failing: {'broken'});
        final registry = McpRegistry(connect: spawner.call);
        addTearDown(registry.disposeAll);

        await registry.connectAll(const [files]);
        await registry.connectAll(const [
          files,
          McpServerConfig(name: 'broken', command: 'nope'),
        ]);

        expect(registry.connectedServers, ['files']);
        expect(registry.failures.keys, ['broken']);
        expect(spawner.transports.single.disposed, isFalse);

        // Taking the broken server out clears its failure too.
        await registry.connectAll(const [files]);
        expect(registry.failures, isEmpty);
      },
    );

    test('a server that died is started again, not kept', () async {
      // Restart-all used to revive a crashed server on any settings edit;
      // keeping a dead client would leave it dead until the app restarts.
      final spawner = _Spawner();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      await registry.connectAll(const [files]);
      spawner.transports.single.die();
      await pumpEventQueue();
      await registry.connectAll(const [files]);

      expect(spawner.started, hasLength(2));
      expect(registry.connectedServers, ['files']);
      final reply = await registry.call('mcp__files__list_dir', '{}');
      expect(reply.ok, isTrue);
    });

    test('overlapping reconciles never start the same server twice', () async {
      // Settings can change again while a slow server is still handshaking.
      // Two reconciles reading the same "running" list would both start it:
      // two processes, and the same tool names twice in the catalogue.
      final spawner = _Spawner()..gate = Completer<void>();
      final registry = McpRegistry(connect: spawner.call);
      addTearDown(registry.disposeAll);

      final first = registry.connectAll(const [files]);
      final second = registry.connectAll(const [files, git]);
      await pumpEventQueue();
      spawner.gate!.complete();
      await Future.wait([first, second]);

      expect(spawner.started.map((c) => c.name), ['files', 'git']);
      expect(registry.connectedServers, ['files', 'git']);
      expect(registry.toolSchemas, hasLength(4));
    });
  });
```

In `test/features/ai_assistant/mcp_client_test.dart`, append this group as the last group inside `main()`, after the closing `});` of `group('McpServerConfig', ...)` and before the final `}`. It is a real child process that ignores SIGTERM and exits only when its stdin reaches EOF, which is how a server inside `flatpak run` behaves:

```dart

  group('StdioMcpTransport', () {
    test(
      'dispose closes stdin, so a server that outlives SIGTERM still ends',
      () async {
        // `flatpak run` behaves like this script: SIGTERM stops the wrapper,
        // and the sandboxed server lives on until its stdin closes. Without
        // the close, dispose waits on an exit that never comes.
        final transport = await StdioMcpTransport.spawn(
          const McpServerConfig(
            name: 'eof',
            command: '/bin/sh',
            args: ['-c', "trap '' TERM; read line; exit 0"],
          ),
        );

        await expectLater(
          transport.dispose().timeout(const Duration(seconds: 5)),
          completes,
        );
        await expectLater(transport.closed, completes);
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );
  });
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/ai_assistant/mcp_registry_test.dart test/features/ai_assistant/mcp_client_test.dart
```

Expected: 7 failures. Everything compiles, because `copyWith`, `timeoutSeconds` and `allowedTools` come from Task 1.
- «toggling trust keeps the running server»: `Expected: an object with length of <1>`, actual length 2.
- «a new allowlist applies to the running server at once»: `started` has length 2.
- «a new timeout reaches the running client»: `started` has length 2.
- «a changed command line restarts that server only»: actual `['files', 'git', 'files', 'git']`.
- «a server that will not start leaves the running ones alone»: `Bad state: Too many elements`.
- «overlapping reconciles never start the same server twice»: actual `['files', 'files', 'git']`.
- «dispose closes stdin, so a server that outlives SIGTERM still ends»: `TimeoutException after 0:00:05.000000: Future not completed`.

These two pass even before the change, because restart-all already shut down and restarted everything; they stay as regression guards:
- «removed, disabled and renamed servers are shut down»
- «a server that died is started again, not kept»

The `/bin/sh` child from the failing stdin test exits on its own when the test process closes the pipe.

- [ ] **Step 3: Implementation**

`lib/features/ai_assistant/mcp/mcp_registry.dart`, first change. Old:

```dart
  final Map<String, String> _failures = {};
```

New:

```dart
  final Map<String, String> _failures = {};

  /// The reconcile in progress. Each one reads which clients are running, so
  /// two at once would both start the same new server — two processes, and
  /// its tool names twice in the catalogue.
  Future<void> _reconciling = Future<void>.value();
```

`lib/features/ai_assistant/mcp/mcp_registry.dart`, second change. Old (Task 2 leaves this block unchanged):

```dart
  /// Connect every enabled server. Disabled ones are skipped entirely — they
  /// stay in settings without costing a process.
  Future<void> connectAll(List<McpServerConfig> configs) async {
    await disposeAll();
    for (final config in configs.where((c) => c.enabled)) {
      try {
        final client = await _connect(config);
        await client.connect();
        _connected.add(_Connected(config, client));
      } catch (e) {
        _failures[config.name] = e.toString();
        debugPrint('MCP: server "${config.name}" unavailable — $e');
      }
    }
  }
```

New:

```dart
  /// Bring the running servers in line with [configs]. Disabled ones are
  /// skipped entirely — they stay in settings without costing a process.
  ///
  /// A reconcile, not a restart: a server still running the same process
  /// (same name, [McpServerConfig.sameProcess], not exited) keeps its client
  /// and only takes the new trust, allowlist, hint and timeout. Servers that
  /// were removed, disabled, renamed or now need another process are shut
  /// down; new ones are connected one at a time, each failure recorded for
  /// that server alone. Calls queue behind each other.
  Future<void> connectAll(List<McpServerConfig> configs) {
    final run = _reconciling.then((_) => _reconcile(configs));
    // Never throws today; if it ever did, the next reconcile must still run.
    _reconciling = run.catchError((Object _) {});
    return run;
  }

  Future<void> _reconcile(List<McpServerConfig> configs) async {
    final running = List.of(_connected);
    final wanted = configs.where((c) => c.enabled).toList();
    // slots[i] is wanted[i]'s client: claimed from [running] when its process
    // is unchanged and alive, connected further down otherwise.
    final slots = List<McpClient?>.filled(wanted.length, null);
    for (var i = 0; i < wanted.length; i++) {
      final config = wanted[i];
      final at = running.indexWhere(
        (r) =>
            r.config.name == config.name &&
            r.config.sameProcess(config) &&
            !r.client.isClosed,
      );
      if (at < 0) continue;
      final kept = running.removeAt(at);
      if (kept.config.timeoutSeconds != config.timeoutSeconds) {
        kept.client.timeout = Duration(seconds: config.timeoutSeconds ?? 30);
      }
      slots[i] = kept.client;
    }

    // Settings order, whatever was running before.
    void publish() => _connected
      ..clear()
      ..addAll([
        for (var i = 0; i < wanted.length; i++)
          if (slots[i] case final client?) _Connected(wanted[i], client),
      ]);

    // Before the first await: from here on a call reaches the kept servers
    // under their new settings, and never a server about to be shut down.
    publish();
    _failures.clear();
    // What is left was removed, disabled, renamed, changed process or died.
    for (final stale in running) {
      await _disposeQuietly(stale.client);
    }
    for (var i = 0; i < wanted.length; i++) {
      if (slots[i] != null) continue;
      final config = wanted[i];
      try {
        final client = await _connect(config);
        await client.connect();
        slots[i] = client;
        publish();
      } catch (e) {
        _failures[config.name] = e.toString();
        debugPrint('MCP: server "${config.name}" unavailable — $e');
      }
    }
  }
```

`lib/features/ai_assistant/mcp/mcp_registry.dart`, third change. Old:

```dart
  Future<void> disposeAll() async {
    for (final entry in _connected) {
      try {
        await entry.client.dispose();
      } catch (_) {
        // Shutting down must not throw; the process is going away regardless.
      }
    }
    _connected.clear();
    _failures.clear();
  }
```

New:

```dart
  Future<void> disposeAll() async {
    for (final entry in _connected) {
      await _disposeQuietly(entry.client);
    }
    _connected.clear();
    _failures.clear();
  }

  static Future<void> _disposeQuietly(McpClient client) async {
    try {
      await client.dispose();
    } catch (_) {
      // Shutting down must not throw; the process is going away regardless.
    }
  }
```

`lib/features/ai_assistant/mcp/mcp_client.dart`, first change (`StdioMcpTransport`). Old:

```dart
  @override
  Future<void> dispose() async {
    _process.kill();
    await _process.exitCode;
  }
```

New:

```dart
  @override
  Future<void> dispose() async {
    // EOF on stdin first: it is how a stdio server is told to stop, and the
    // only signal that reaches one inside `flatpak run` — SIGTERM ends the
    // wrapper while the sandboxed server lives on until its stdin closes.
    // Bounded, because a server that stopped reading would otherwise hold
    // the close, and the kill after it, forever.
    try {
      await _process.stdin.close().timeout(const Duration(seconds: 1));
    } catch (_) {
      // Broken pipe or a stuck flush: the kill below still ends it.
    }
    _process.kill();
    await _process.exitCode;
  }
```

`lib/features/ai_assistant/mcp/mcp_client.dart`, second change (`McpClient` fields). Old:

```dart
  final McpServerConfig config;
  final McpTransport transport;
  final Duration timeout;

  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  StreamSubscription<String>? _sub;
  bool _disposed = false;
```

New:

```dart
  final McpServerConfig config;
  final McpTransport transport;

  /// How long one request waits for its answer. Not final: the registry
  /// gives a running server a new timeout without restarting it; a request
  /// already in flight keeps the one it started with.
  Duration timeout;

  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  StreamSubscription<String>? _sub;
  bool _disposed = false;
  bool _ended = false;

  /// Whether the server can no longer answer: its process exited, its
  /// output closed, or this client was disposed. The registry starts such a
  /// server again instead of keeping it.
  bool get isClosed => _ended || _disposed;
```

`lib/features/ai_assistant/mcp/mcp_client.dart`, third change (in `connect()`). Old:

```dart
    _sub = transport.lines.listen(
      _onLine,
      onError: (Object e) => _failAllPending('transport error: $e'),
      onDone: () => _failAllPending('server closed the connection'),
    );
    // A process that exits without closing stdout cleanly still has to
    // unblock anyone waiting.
    unawaited(
      transport.closed.then((_) => _failAllPending('server process exited')),
    );
```

New:

```dart
    _sub = transport.lines.listen(
      _onLine,
      onError: (Object e) => _failAllPending('transport error: $e'),
      onDone: () {
        _ended = true;
        _failAllPending('server closed the connection');
      },
    );
    // A process that exits without closing stdout cleanly still has to
    // unblock anyone waiting.
    unawaited(
      transport.closed.then((_) {
        _ended = true;
        _failAllPending('server process exited');
      }),
    );
```

`lib/features/ai_assistant/mcp/mcp_client.dart`, fourth change (in `_request`). Old:

```dart
    _send({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params});

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw McpException(
          '${config.name}: no response to "$method" within '
          '${timeout.inSeconds}s',
        );
      },
    );
```

New:

```dart
    _send({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params});

    final limit = timeout;
    return completer.future.timeout(
      limit,
      onTimeout: () {
        _pending.remove(id);
        throw McpException(
          '${config.name}: no response to "$method" within '
          '${limit.inSeconds}s',
        );
      },
    );
```

Out of scope, flagged and not fixed here: when `_connect(config)` succeeds but `client.connect()` throws (a handshake error or timeout), the process that was spawned is never disposed. That was already true before this task. Now that a failing server is retried on every reconcile, each retry can leave one more orphan process behind. It needs its own small fix and test, and the user should decide whether to do it.

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter test test/features/ai_assistant/mcp_registry_test.dart test/features/ai_assistant/mcp_client_test.dart test/features/ai_assistant/mcp_trust_gate_test.dart test/features/settings/mcp_servers_section_test.dart test/features/settings/mcp_servers_persistence_test.dart && flutter analyze
```

Expected: `All tests passed!`, with the stdin test finishing well under 5 s, and then `No issues found!`. `dart format` should change no files.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/ai_assistant/mcp/mcp_registry.dart lib/features/ai_assistant/mcp/mcp_client.dart test/features/ai_assistant/mcp_registry_test.dart test/features/ai_assistant/mcp_client_test.dart && git commit -F - <<'EOF'
fix(mcp): reconcile servers instead of restarting all; close stdin on dispose

Any edit of the server list, even a trust toggle, killed and respawned
every MCP server and lost their state. connectAll now keeps a client
whose process is unchanged (same name, sameProcess, still alive) and
only swaps its trust, allowlist, hint and timeout; removed, disabled,
renamed or changed servers are disposed and only new ones are
connected, in settings order, with failures still isolated per server.
A dead client is restarted rather than kept, as restart-all used to do.
Reconciles queue behind each other so two overlapping ones cannot start
the same server twice and duplicate its tool names.

StdioMcpTransport.dispose closes stdin before kill(): a server inside
`flatpak run` survives SIGTERM until its stdin closes, so kill alone
left it running.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
```

---

### Task 4: Servers connect at app start, and the chat runner sees tools that arrive late

**Files:**
- Create: `test/features/ai_assistant/mcp_runner_catalogue_test.dart`
- Create: `test/features/dashboard/dashboard_mcp_startup_test.dart`
- Modify: `lib/features/ai_assistant/mcp/mcp_providers.dart`. Add an import at line 1. Insert a new top-level function before line 32 (`/// How many tools the configured servers contribute, for a settings summary.`).
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart`. Change line 130 (`final agentRunnerProvider = Provider<AgenticRunner>((ref) {`). `mcp_providers.dart` is already imported at line 32.
- Modify: `lib/features/dashboard/dashboard_screen.dart`. Add an import at line 5 (`import '../ai_assistant/mcp/mcp_spool_provider.dart';`) and a listen after line 140 (`ref.watch(mcpSpoolDrainProvider);`).
- Modify these existing tests. Each needs a binding and an empty settings store because the runner now depends on settings:
  - `test/features/ai_assistant/agent_source_changes_test.dart` (`void main()` at :27, `setUp` at :32)
  - `test/features/ai_assistant/code_map_wiring_test.dart` (`void main()` at :157, `setUp` at :162)
  - `test/features/ai_assistant/observability/tool_metrics_test.dart` (`void main()` at :42, `setUp` at :46)

**Interfaces:**
- Consumes:
  - `mcpConnectionProvider` (`FutureProvider<McpRegistry>`)
  - `mcpRegistryProvider`
  - `McpRegistry.toolSchemas` / `connectedServers`
  - `McpRegistry({Future<McpClient> Function(McpServerConfig)? connect})`
  - `McpClient({required config, required transport})`
  - `McpTransport`, `kMcpProtocolVersion`
  - `extendedSettingsProvider` and `ExtendedAppSettings.copyWith(mcpServers:)`
  - `AgentToolExecutor.mcpRegistry`, `McpRegistry.isTrusted`, `McpRegistry.handles`
- Produces:
  - `String mcpCatalogueKey(AsyncValue<McpRegistry> connection)` in `mcp_providers.dart`.
  - `agentRunnerProvider` now depends on `mcpConnectionProvider.select(mcpCatalogueKey)`.
  - `DashboardScreen` keeps `mcpConnectionProvider` alive from startup through `ref.listen`.

**Design decisions (checked against the code):**
- **Why `buildOllamaChat` needs a rebuild.** It reads `extraTools: mcpRegistry?.toolSchemas` once, when the runner is built (ai_chat_controller.dart:317). That copy is a snapshot, so the runner has to be rebuilt to see new tools.
- **Why not `ref.watch(mcpConnectionProvider)`.** Watching it directly rebuilds the runner on every loading→data flip, even with no servers configured. I checked this in a scratch copy. It breaks the F7-ENG-01 invariants in `code_map_wiring_test.dart`:
  - `built, hasLength(1)` at :252
  - `same(runner)` at :295

  The runner instead watches `mcpConnectionProvider.select(mcpCatalogueKey)`. That is the JSON of the catalogue the model would get, compared with `!=` (riverpod 2.6.1 `selector.dart:79`).
- **What triggers a rebuild.** The runner rebuilds only when the tools actually change: servers finishing their connection, a server added or removed, or an allowlist or hint edit (Tasks 1–2). A trust toggle rebuilds nothing, because the executor reads trust live through the same registry instance (`isTrusted`).
- **A rebuild in the middle of a conversation is safe.**
  - `AiChatController.agentRunner` (:921-926) says "a task keeps the runner it started with". `sendAgentTask` takes `final runner = agentRunner` once (:1675, :1823).
  - This is the same thing that already happens when `ollamaServiceProvider` or `agentModeProvider` rebuild the runner.
  - The background queue is unchanged: it reads `mcpRegistryProvider` per task (background_agents_provider.dart:239).
- **Why the shell uses `ref.listen`, not `ref.watch`.** The other eager providers in that block are `Provider<void>`, so watching them never rebuilds anything. `mcpConnectionProvider` is a `FutureProvider`, so watching it would redraw the whole shell on every server save. A listener mounts the provider at startup and redraws nothing.
- **Why three existing tests change.**
  - `mcpConnectionProvider` watches `extendedSettingsProvider`. Building that provider runs `ExtendedSettingsController._load()`, which calls `SharedPreferences.getInstance()`.
  - Three plain-`test()` files build `agentRunnerProvider` without a binding. With this change, 10 of their tests fail with «Binding has not yet been initialized» (checked in scratch).
  - The fix is the pattern from `mcp_servers_section_test`: `TestWidgetsFlutterBinding.ensureInitialized()` plus `SharedPreferences.setMockInitialValues({})`.
- **Dashboard tests.** All other tests that mount `DashboardScreen` or the chat already pass with the change, because `extendedSettingsProvider` is already built there by `metricsExporterProvider`.

**Checked in a scratch copy** (`planC/scratch-4`, made with the rsync recipe):
- Before the implementation: 3 failures (2 runner tests and the dashboard test), and the three adapted existing tests pass.
- After the implementation:
  - The new tests plus the adapted ones pass: 46 passed, 1 skip that was already there.
  - A wider run passes: `test/features/ai_assistant test/features/dashboard test/features/settings test/routes test/core/navigation test/core/providers` → 3406 passed, 4 skipped.
  - `flutter analyze`: no issues.
  - `dart format --set-exit-if-changed` on all 8 files: clean.

- [ ] **Step 1: Write the failing tests**

Create `test/features/ai_assistant/mcp_runner_catalogue_test.dart`:

```dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Craft suite spec «C — MCP» 4: the chat runner takes its snapshot of the
// MCP tool catalogue when it is built (buildOllamaChat's extraTools). It is
// built again when servers finish connecting or their catalogue changes —
// and only then, so a task keeps its runner and a settings save that
// leaves the tools as they were rebuilds nothing.

/// A scripted MCP server offering [tools], as in mcp_registry_test.
class _FakeTransport implements McpTransport {
  _FakeTransport(this.tools);
  final List<String> tools;
  final _out = StreamController<String>.broadcast();
  final _closed = Completer<void>();

  @override
  Stream<String> get lines => _out.stream;
  @override
  Future<void> get closed => _closed.future;

  @override
  void send(String message) {
    final decoded = jsonDecode(message) as Map<String, dynamic>;
    final id = decoded['id'];
    if (id is! int) return;
    scheduleMicrotask(() {
      final result = switch (decoded['method']) {
        'initialize' => {'protocolVersion': kMcpProtocolVersion},
        'tools/list' => {
          'tools': [
            for (final t in tools)
              {
                'name': t,
                'description': 'Tool $t.',
                'inputSchema': {'type': 'object'},
              },
          ],
        },
        _ => null,
      };
      if (result == null) return;
      _out.add(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));
    });
  }

  @override
  Future<void> dispose() async {
    if (!_closed.isCompleted) _closed.complete();
    await _out.close();
  }
}

/// The model, under the transport: answers «Fatto.» and keeps the tools
/// each call offered.
class _Model extends OllamaService {
  final offered = <List<Map<String, dynamic>>?>[];

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    double temperature = 0.7,
    int? maxTokens,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    offered.add(tools);
    return 'Fatto.';
  }
}

Set<String> _mcpNames(List<Map<String, dynamic>>? schemas) => {
  for (final s in schemas ?? const <Map<String, dynamic>>[])
    if (McpRegistry.handles((s['function'] as Map)['name'] as String))
      (s['function'] as Map)['name'] as String,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory project;
  late List<String> spawned;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    project = Directory.systemTemp.createTempSync('mcp_runner_catalogue');
    spawned = [];
  });
  tearDown(() {
    if (project.existsSync()) project.deleteSync(recursive: true);
  });

  /// The app's providers, fakes only at the edges: the model, the decision
  /// engine, and the MCP processes (each server offers `echo`).
  ProviderContainer app(_Model llm) {
    final c = ProviderContainer(
      overrides: [
        // No real decision engine from a test: Rizzo may be up here.
        riskCheckProvider.overrideWith(
          (ref, _) =>
              (_) async => null,
        ),
        ollamaServiceProvider.overrideWithValue(llm),
        activeProjectProvider.overrideWith((ref) => project.path),
        mcpRegistryProvider.overrideWith((ref) {
          final registry = McpRegistry(
            connect: (config) async {
              spawned.add(config.name);
              return McpClient(
                config: config,
                transport: _FakeTransport(const ['echo']),
              );
            },
          );
          ref.onDispose(registry.disposeAll);
          return registry;
        }),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> setServers(
    ProviderContainer c,
    List<McpServerConfig> servers,
  ) async {
    await c
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          c.read(extendedSettingsProvider).copyWith(mcpServers: servers),
        );
    await c.read(mcpConnectionProvider.future);
  }

  test('nothing configured: the connection settling leaves the runner the '
      'chat already has', () async {
    final c = app(_Model());
    final runner = c.read(agentRunnerProvider);

    await c.read(mcpConnectionProvider.future);

    expect(c.read(agentRunnerProvider), same(runner));
  });

  test('a server that finishes connecting reaches the runner: a new one, '
      'and its model is offered the server\'s tools', () async {
    final llm = _Model();
    final c = app(llm);
    final before = c.read(agentRunnerProvider);
    await c.read(mcpConnectionProvider.future);

    await setServers(c, const [
      McpServerConfig(name: 'fake', command: '/bin/true'),
    ]);

    expect(spawned, ['fake']);
    final after = c.read(agentRunnerProvider);
    expect(after, isNot(same(before)));
    await after.run('ciao');
    expect(_mcpNames(llm.offered.last), {'mcp__fake__echo'});
  });

  test('a save that leaves the catalogue as it was (trust) keeps the '
      'runner, which reads trust live from the registry', () async {
    final c = app(_Model());
    c.read(agentRunnerProvider);
    await setServers(c, const [
      McpServerConfig(name: 'fake', command: '/bin/true'),
    ]);
    final runner = c.read(agentRunnerProvider);

    await setServers(c, const [
      McpServerConfig(name: 'fake', command: '/bin/true', trusted: true),
    ]);

    expect(c.read(agentRunnerProvider), same(runner));
    expect(runner.executor.mcpRegistry!.isTrusted('mcp__fake__echo'), isTrue);
  });

  test('a server removed: the next runner drops its tools', () async {
    final llm = _Model();
    final c = app(llm);
    c.read(agentRunnerProvider);
    await setServers(c, const [
      McpServerConfig(name: 'fake', command: '/bin/true'),
    ]);
    final runner = c.read(agentRunnerProvider);

    await setServers(c, const []);

    final after = c.read(agentRunnerProvider);
    expect(after, isNot(same(runner)));
    await after.run('ciao');
    expect(_mcpNames(llm.offered.last), isEmpty);
  });
}
```

Create `test/features/dashboard/dashboard_mcp_startup_test.dart`. Its shell setup (the `_MemStore` queue override and the dispose dance inside the body) mirrors `test/features/dashboard/dashboard_agents_badge_test.dart`:

```dart
import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Craft suite spec «C — MCP» 4: the MCP servers connect when the app
// starts, not when Settings → AI → «Server MCP» is first built. The shell
// is the one widget alive on every tab, so it holds the connection.

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// A scripted MCP server with one tool, as in mcp_registry_test.
class _FakeTransport implements McpTransport {
  final _out = StreamController<String>.broadcast();
  final _closed = Completer<void>();

  @override
  Stream<String> get lines => _out.stream;
  @override
  Future<void> get closed => _closed.future;

  @override
  void send(String message) {
    final decoded = jsonDecode(message) as Map<String, dynamic>;
    final id = decoded['id'];
    if (id is! int) return;
    scheduleMicrotask(() {
      final result = switch (decoded['method']) {
        'initialize' => {'protocolVersion': kMcpProtocolVersion},
        'tools/list' => {
          'tools': [
            {
              'name': 'echo',
              'description': 'Echoes.',
              'inputSchema': {'type': 'object'},
            },
          ],
        },
        _ => null,
      };
      if (result == null) return;
      _out.add(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}));
    });
  }

  @override
  Future<void> dispose() async {
    if (!_closed.isCompleted) _closed.complete();
    await _out.close();
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the shell connects the configured MCP servers at startup, '
      'with Settings never opened', (tester) async {
    final spawned = <String>[];
    final container = ProviderContainer(
      overrides: [
        backgroundAgentQueueProvider.overrideWith(
          (ref) => BackgroundAgentQueue(
            store: _MemStore(),
            run:
                (
                  task, {
                  required onStep,
                  required shouldContinue,
                  required signal,
                  required onTeamProgress,
                }) async => const AgentRunResult(
                  steps: [],
                  completed: true,
                  iterations: 0,
                ),
          ),
        ),
        mcpRegistryProvider.overrideWith((ref) {
          final registry = McpRegistry(
            connect: (config) async {
              spawned.add(config.name);
              return McpClient(config: config, transport: _FakeTransport());
            },
          );
          ref.onDispose(registry.disposeAll);
          return registry;
        }),
      ],
    );
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          const ExtendedAppSettings(
            mcpServers: [McpServerConfig(name: 'fake', command: '/bin/true')],
          ),
        );
    // Saved, and nobody holds the connection yet: nothing spawned.
    expect(spawned, isEmpty);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DashboardScreen()),
      ),
    );
    // The handshake and the tool list answer in microtasks.
    await tester.pump();
    await tester.pump();

    expect(spawned, ['fake']);
    expect(container.read(mcpRegistryProvider).connectedServers, ['fake']);
    expect(
      container
          .read(mcpRegistryProvider)
          .toolSchemas
          .map((s) => (s['function'] as Map)['name']),
      ['mcp__fake__echo'],
    );

    // Dispose inside the body: the binding checks for pending timers
    // before tearDown callbacks run.
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 3));
  });
}
```

- [ ] **Step 2: Run them, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/ai_assistant/mcp_runner_catalogue_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart
```

Expected: 3 failures. The other two runner tests ("nothing configured…" and "…(trust) keeps the runner…") already pass; they are regression guards for the select key.
- `a server that finishes connecting reaches the runner…` → `Expected: not same instance as <Instance of 'AgenticRunner'>` (the runner is never rebuilt).
- `a server removed: the next runner drops its tools` → same message.
- `the shell connects the configured MCP servers at startup…` → `Expected: ['fake']  Actual: []`. Nothing in the shell builds `mcpConnectionProvider`.

- [ ] **Step 3: Implementation**

**3a. `lib/features/ai_assistant/mcp/mcp_providers.dart`**

old (line 1):
```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
```
new:
```dart
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
```

old (the doc line of `mcpToolCountProvider`):
```dart
/// How many tools the configured servers contribute, for a settings summary.
```
new:
```dart
/// The MCP tool catalogue as the model receives it, as one comparable
/// value. The chat runner watches the connection through it
/// (`mcpConnectionProvider.select(mcpCatalogueKey)`): its snapshot of
/// [McpRegistry.toolSchemas] is retaken when servers finish connecting or
/// their catalogue changes, not on every loading/done flip. A save that
/// leaves the tools as they were (a trust toggle: trust is read live from
/// the registry) rebuilds nothing.
String mcpCatalogueKey(AsyncValue<McpRegistry> connection) =>
    jsonEncode(connection.valueOrNull?.toolSchemas ?? const []);

/// How many tools the configured servers contribute, for a settings summary.
```

**3b. `lib/features/ai_assistant/controllers/ai_chat_controller.dart`** (no new import; `../mcp/mcp_providers.dart` is at :32)

old (:130-131):
```dart
final agentRunnerProvider = Provider<AgenticRunner>((ref) {
  return buildAgenticRunner(
```
new:
```dart
final agentRunnerProvider = Provider<AgenticRunner>((ref) {
  // buildOllamaChat takes a snapshot of the MCP tools: built again when
  // servers finish connecting or their catalogue changes, so the first
  // send after startup offers them. A task keeps the runner it started
  // with (AiChatController.agentRunner), so a rebuild never swaps tools
  // under a running task.
  ref.watch(mcpConnectionProvider.select(mcpCatalogueKey));
  return buildAgenticRunner(
```

**3c. `lib/features/dashboard/dashboard_screen.dart`**

old (:5):
```dart
import '../ai_assistant/mcp/mcp_spool_provider.dart';
```
new:
```dart
import '../ai_assistant/mcp/mcp_providers.dart';
import '../ai_assistant/mcp/mcp_spool_provider.dart';
```

old (:140):
```dart
    ref.watch(mcpSpoolDrainProvider);
```
new:
```dart
    ref.watch(mcpSpoolDrainProvider);
    // I server MCP si collegano all'avvio, non la prima volta che si apre
    // Impostazioni → «Server MCP»: il runner della chat vede i loro
    // strumenti dal primo invio. Ascoltata e non osservata: la connessione
    // passa da «in corso» a «pronta» a ogni salvataggio dei server, e la
    // shell non ha niente da ridisegnare per questo.
    ref.listen(mcpConnectionProvider, (_, _) {});
```

**3d. Existing tests that build `agentRunnerProvider`.** Building the runner now builds `extendedSettingsProvider`, which reads `SharedPreferences`. Without these edits, 10 tests in these three files fail with «Binding has not yet been initialized».

`test/features/ai_assistant/agent_source_changes_test.dart`:

old:
```dart
import 'package:flutter_test/flutter_test.dart';
```
new:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
```
old:
```dart
void main() {
  late Directory workspace;
  late List<SourceChange> heard;
```
new:
```dart
void main() {
  // The chat's runner watches the MCP connection, which reads the
  // settings store: a binding and an empty store.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory workspace;
  late List<SourceChange> heard;
```
old:
```dart
  setUp(() {
    workspace = Directory.systemTemp.createTempSync('agent_changes');
```
new:
```dart
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    workspace = Directory.systemTemp.createTempSync('agent_changes');
```

`test/features/ai_assistant/observability/tool_metrics_test.dart`:

old:
```dart
import 'package:flutter_test/flutter_test.dart';
```
new:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
```
old:
```dart
void main() {
  late Directory workspace;
  late List<_Seen> seen;
```
new:
```dart
void main() {
  // The chat's runner watches the MCP connection, which reads the
  // settings store: a binding and an empty store.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory workspace;
  late List<_Seen> seen;
```
old:
```dart
  setUp(() {
    workspace = Directory.systemTemp.createTempSync('tool_metrics');
```
new:
```dart
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    workspace = Directory.systemTemp.createTempSync('tool_metrics');
```

`test/features/ai_assistant/code_map_wiring_test.dart`:

old:
```dart
import 'package:path/path.dart' as p;
```
new:
```dart
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
```
old:
```dart
void main() {
  late Directory home;
  late String root;
```
new:
```dart
void main() {
  // The chat's runner watches the MCP connection, which reads the
  // settings store: a binding and an empty store.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late String root;
```
old:
```dart
  setUp(() {
    home = Directory.systemTemp.createTempSync('code_map_wiring');
```
new:
```dart
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('code_map_wiring');
```

With an empty store, `mcpServers` stays `const []`, so `mcpCatalogueKey` is `'[]'` both while loading and once connected. The F7-ENG-01 assertions (`built, hasLength(1)`, `same(runner)`) stay true unchanged.

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/ai_assistant/mcp_runner_catalogue_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart test/features/ai_assistant/agent_source_changes_test.dart test/features/ai_assistant/code_map_wiring_test.dart test/features/ai_assistant/observability/tool_metrics_test.dart test/features/settings/mcp_servers_section_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/core/navigation/go_home_test.dart test/routes/home_for_platform_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format --output=none --set-exit-if-changed lib/features/ai_assistant/mcp/mcp_providers.dart lib/features/ai_assistant/controllers/ai_chat_controller.dart lib/features/dashboard/dashboard_screen.dart test/features/ai_assistant/mcp_runner_catalogue_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart test/features/ai_assistant/agent_source_changes_test.dart test/features/ai_assistant/code_map_wiring_test.dart test/features/ai_assistant/observability/tool_metrics_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter analyze
```

Expected:
- All tests pass. The only skip is the existing `first-turn weight on real projects` eval.
- format: `0 changed`, exit 0.
- analyze: `No issues found!`

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/ai_assistant/mcp/mcp_providers.dart lib/features/ai_assistant/controllers/ai_chat_controller.dart lib/features/dashboard/dashboard_screen.dart test/features/ai_assistant/mcp_runner_catalogue_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart test/features/ai_assistant/agent_source_changes_test.dart test/features/ai_assistant/code_map_wiring_test.dart test/features/ai_assistant/observability/tool_metrics_test.dart && git commit -m "$(cat <<'EOF'
feat(mcp): connect servers at startup and refresh the chat runner's tools

MCP servers only connected once Settings -> «Server MCP» was built, and
the chat runner snapshotted toolSchemas when first built, so tools that
arrived later never reached the model. The dashboard shell now listens
to mcpConnectionProvider (listen, not watch: a FutureProvider would
redraw the shell on every save), and agentRunnerProvider watches
mcpConnectionProvider.select(mcpCatalogueKey), the JSON of the
catalogue, so it rebuilds only when the tools the model sees change and
not on every loading/done flip (a trust toggle is read live from the
registry). A running task keeps the runner it started with.

The three runner tests that build agentRunnerProvider without a binding
now init one and mock SharedPreferences, since the runner depends on
the settings store through the connection.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

---

### Task 5: Settings shows the allowlist («k di N strumenti», warning on 0) and stops dropping it

> **Amendments (pre-flight review D1–D3, binding):**
> - Task 1 already moved both toggles to `server.copyWith(…)` and deleted `_with`. **Skip Step 3 (a) and (d)** and ignore the Files bullets about the `onToggle`/`onTrust` callbacks and `static McpServerConfig _with(...)`; this task only changes the status pill.
> - Step 2 expected: `+31 -3: Some tests failed.` — the 3 failing are `reads «4 di 161 strumenti»`, `agrees with a server of one tool`, `that matches no tool is a warning, not zero tools`; `trusting it keeps allowlist, timeout and hint` and `switching it off keeps allowlist, timeout and hint` already pass (guards). Step 4 expected: `+34: All tests passed!`.
> - Commit message: delete the paragraph that starts «The enable switch and the trust checkbox rebuilt the config field by field» (that was Task 1).


**Files:**
- Modify: `lib/features/settings/widgets/ai/mcp_servers_section.dart`
  - `onToggle` / `onTrust` callbacks in `build` (lines 57–68, the two `_with(server, …)` calls)
  - `_statusFor` doc and `data:` branch (lines 86–108)
  - delete `static McpServerConfig _with(...)` (lines 111–126)
  - `class _ServerStatus` (line 267): add `allowed` and `noneAllowed` constructors after `_ServerStatus.connected` (line 278)
- Test: `test/features/settings/mcp_servers_section_test.dart`
  - `class _StubRegistry` (lines 19–36): add `totals` and the `toolStatsByServer` override
  - new group inserted before `testWidgets('removing a server persists the shorter list', …)` (line 216, right after the test `'a disabled server is labelled disabled and never queried'` that starts at line 200)

**Why the `_with` change belongs here:** `_with` rebuilds the config by hand from 6 fields. After Task 1 it would silently drop `allowedTools`, `timeoutSeconds` and `hint` whenever the user flips «Attiva» or «Fidato». On the next connect the model would then get all 161 pdfcraft tools. This task owns the section, so the fix lands here, using Task 1's `copyWith`.

**Interfaces:**
- Consumes (Task 1): `McpServerConfig.allowedTools` (`List<String>?`), `.timeoutSeconds` (`int?`), `.hint` (`String?`), `McpServerConfig copyWith({..., bool? enabled, bool? trusted, ...})`. It also relies on the JSON round trip `toJson`/`tryParse` keeping these three keys. `ExtendedSettingsController._load()` finishes after the test's `setSettings` and replaces state with the decoded copy. Without the round trip the test configs lose their allowlist before the first frame.
- Consumes (Task 2): `Map<String, ({int shown, int total})> get toolStatsByServer` on `McpRegistry`. It is keyed by `config.name`, the same key as `toolCountByServer` (verified in `mcp_registry.dart`: `entry.config.name: entry.client.tools.length`).
- Produces (private, UI only): `_ServerStatus.allowed(int shown, int total)` → label `'$shown di $total strumento|strumenti'` (plural follows `total`), tone `StatusTone.ok`. `const _ServerStatus.noneAllowed()` → label `'Nessuno strumento ammesso (allowlist non corrisponde)'`, tone `StatusTone.warning`. The first letter is capitalised like the sibling pills «Disattivato» and «Non disponibile». A server without an allowlist keeps `_ServerStatus.connected(count)` with its copy unchanged («N strumenti» / «1 strumento»).

- [ ] **Step 1: Write the failing test**

In `test/features/settings/mcp_servers_section_test.dart`, replace the head of `_StubRegistry`:

```dart
class _StubRegistry implements McpRegistry {
  _StubRegistry({this.counts = const {}, this.fails = const {}});

  final Map<String, int> counts;
  final Map<String, String> fails;

  @override
  Map<String, int> get toolCountByServer => counts;
```

with:

```dart
class _StubRegistry implements McpRegistry {
  _StubRegistry({
    this.counts = const {},
    this.fails = const {},
    this.totals = const {},
  });

  /// Tools the model sees, per connected server (after its allowlist).
  final Map<String, int> counts;
  final Map<String, String> fails;

  /// Tools a server offers before its allowlist. A server missing here
  /// offers exactly what the model sees, as one without an allowlist does.
  final Map<String, int> totals;

  @override
  Map<String, int> get toolCountByServer => counts;

  @override
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    for (final e in counts.entries)
      e.key: (shown: e.value, total: totals[e.key] ?? e.value),
  };
```

The rest of the stub (`failures`, `connectedServers`, `noSuchMethod`) stays as is. Then insert this group immediately before `  testWidgets('removing a server persists the shorter list', (tester) async {`:

```dart
  // Con un'allowlist il modello vede solo una parte del server: «4
  // strumenti» taceva gli altri 157, e un'allowlist che non trova nessun
  // nome si leggeva «0 strumenti», verde come un server sano ma vuoto.
  group('a server with an allowlist', () {
    const pdf = McpServerConfig(
      name: 'pdfcraft',
      command: '/usr/bin/flatpak',
      args: ['run', 'ai.storyteller.pdfcraft', 'mcp'],
      allowedTools: ['doc_open', 'doc_info', 'doc_save', 'command_run'],
      timeoutSeconds: 120,
      hint: 'File: usa percorsi assoluti dentro /home/me/sviluppo.',
    );

    testWidgets('reads «4 di 161 strumenti»', (tester) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 4},
          totals: const {'pdfcraft': 161},
        ),
      );

      expect(pillOf(tester).label, '4 di 161 strumenti');
      expect(pillOf(tester).tone, StatusTone.ok);
    });

    testWidgets('agrees with a server of one tool', (tester) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(counts: const {'pdfcraft': 1}),
      );

      expect(pillOf(tester).label, '1 di 1 strumento');
    });

    testWidgets('that matches no tool is a warning, not zero tools', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 0},
          totals: const {'pdfcraft': 161},
        ),
      );

      expect(
        pillOf(tester).label,
        'Nessuno strumento ammesso (allowlist non corrisponde)',
      );
      expect(pillOf(tester).tone, StatusTone.warning);
      expect(find.text('0 di 161 strumenti'), findsNothing);
    });

    testWidgets('is still connecting while the registry has no record of it', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(),
        settle: false,
      );

      expect(pillOf(tester).label, 'Connessione…');
      expect(pillOf(tester).tone, StatusTone.busy);
    });

    testWidgets('that failed still says why', (tester) async {
      await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          fails: const {'pdfcraft': 'flatpak: app not installed'},
        ),
      );

      expect(pillOf(tester).label, 'Non disponibile');
      expect(find.textContaining('app not installed'), findsOneWidget);
    });

    // Lo switch e la fiducia ricostruivano il server campo per campo, e
    // dimenticavano allowlist, timeout e suggerimento: al collegamento dopo
    // il modello riceveva tutti i 161 strumenti.
    testWidgets('trusting it keeps allowlist, timeout and hint', (
      tester,
    ) async {
      final container = await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 4},
          totals: const {'pdfcraft': 161},
        ),
      );

      await tester.tap(find.textContaining('Non fidato'));
      await tester.pumpAndSettle();

      final saved = container.read(extendedSettingsProvider).mcpServers.single;
      expect(saved.trusted, isTrue);
      expect(saved.allowedTools, pdf.allowedTools);
      expect(saved.timeoutSeconds, 120);
      expect(saved.hint, pdf.hint);
    });

    testWidgets('switching it off keeps allowlist, timeout and hint', (
      tester,
    ) async {
      final container = await pump(
        tester,
        servers: const [pdf],
        registry: _StubRegistry(
          counts: const {'pdfcraft': 4},
          totals: const {'pdfcraft': 161},
        ),
      );

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      final saved = container.read(extendedSettingsProvider).mcpServers.single;
      expect(saved.enabled, isFalse);
      expect(saved.allowedTools, pdf.allowedTools);
      expect(saved.timeoutSeconds, 120);
      expect(saved.hint, pdf.hint);
    });
  });

```

The existing test `'a connected server shows its tool count'` (no allowlist → `'3 strumenti'`, `StatusTone.ok`) stays unchanged. It is the guard that the copy for servers without an allowlist does not change.

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/settings/mcp_servers_section_test.dart
```

Expected: `+28 -5: Some tests failed.` These 5 fail:
- `reads «4 di 161 strumenti»`: `Expected: '4 di 161 strumenti'`, `Actual: '4 strumenti'`
- `agrees with a server of one tool`: `Expected: '1 di 1 strumento'`, `Actual: '1 strumento'`
- `that matches no tool is a warning, not zero tools`: `Expected: 'Nessuno strumento ammesso (allowlist non corrisponde)'`, `Actual: '0 strumenti'`
- `trusting it keeps allowlist, timeout and hint`: `Expected: ['doc_open', 'doc_info', 'doc_save', 'command_run']`, `Actual: <null>`
- `switching it off keeps allowlist, timeout and hint`: same as above

`is still connecting…` and `that failed still says why` already pass. They guard the precedence order (failure → no record → allowlist).

- [ ] **Step 3: Implementation**

In `lib/features/settings/widgets/ai/mcp_servers_section.dart`:

(a) The callbacks in `build`. Old:

```dart
              onToggle: (enabled) => _replace(
                ref,
                servers,
                server,
                _with(server, enabled: enabled),
              ),
              onTrust: (trusted) => _replace(
                ref,
                servers,
                server,
                _with(server, trusted: trusted),
              ),
```

New:

```dart
              // copyWith, non il server rifatto a mano: rifatto campo per
              // campo perdeva allowlist, timeout e suggerimento, e al
              // collegamento dopo il modello riceveva tutti gli strumenti.
              onToggle: (enabled) => _replace(
                ref,
                servers,
                server,
                server.copyWith(enabled: enabled),
              ),
              onTrust: (trusted) => _replace(
                ref,
                servers,
                server,
                server.copyWith(trusted: trusted),
              ),
```

(b) The `_statusFor` doc. Old:

```dart
  /// What to show next to a server: disabled, still connecting, connected with
  /// its tool count, or the reason it failed.
```

New:

```dart
  /// What to show next to a server: disabled, still connecting, connected with
  /// its tool count (out of the server's total when an allowlist filters it),
  /// an allowlist that matches nothing, or the reason it failed.
```

(c) The end of the `data:` branch of `_statusFor`. Old:

```dart
        // mandava a cercare il problema in un server sano.
        return count == null
            ? const _ServerStatus.connecting()
            : _ServerStatus.connected(count);
      },
```

New:

```dart
        // mandava a cercare il problema in un server sano.
        if (count == null) return const _ServerStatus.connecting();
        if (server.allowedTools == null) return _ServerStatus.connected(count);
        // Con un'allowlist il modello vede solo una parte del server: «4
        // strumenti» taceva gli altri 157, e un'allowlist che non trova
        // nessun nome si leggeva «0 strumenti», verde come un server sano.
        final stats =
            registry.toolStatsByServer[server.name] ??
            (shown: count, total: count);
        return stats.shown == 0
            ? const _ServerStatus.noneAllowed()
            : _ServerStatus.allowed(stats.shown, stats.total);
      },
```

(d) Delete this whole block, including the blank line after it (it sits between `_statusFor` and `void _replace(`):

```dart
  /// Copy of [server] with one flag changed. `McpServerConfig` has no
  /// copyWith; this keeps the two toggles from each rebuilding it by hand and
  /// silently dropping the other's field.
  static McpServerConfig _with(
    McpServerConfig server, {
    bool? enabled,
    bool? trusted,
  }) => McpServerConfig(
    name: server.name,
    command: server.command,
    args: server.args,
    env: server.env,
    enabled: enabled ?? server.enabled,
    trusted: trusted ?? server.trusted,
  );

```

(e) In `class _ServerStatus`. Old:

```dart
  _ServerStatus.connected(int tools)
    : this._(tools == 1 ? '1 strumento' : '$tools strumenti', StatusTone.ok);
}
```

New:

```dart
  _ServerStatus.connected(int tools)
    : this._(tools == 1 ? '1 strumento' : '$tools strumenti', StatusTone.ok);

  /// The tools the model sees out of all the server offers: the plural
  /// follows the total, «1 di 161 strumenti».
  _ServerStatus.allowed(int shown, int total)
    : this._(
        '$shown di $total ${total == 1 ? 'strumento' : 'strumenti'}',
        StatusTone.ok,
      );

  /// Connected, but no name in the allowlist exists on the server: amber,
  /// not the green of a healthy server, because the agent gets nothing.
  const _ServerStatus.noneAllowed()
    : this._(
        'Nessuno strumento ammesso (allowlist non corrisponde)',
        StatusTone.warning,
      );
}
```

No new imports. `StatusTone.warning` already exists in `status_pill.dart`, and the record type comes from Task 2's getter.

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/settings/widgets/ai/mcp_servers_section.dart test/features/settings/mcp_servers_section_test.dart && flutter test test/features/settings/mcp_servers_section_test.dart && flutter test test/features/settings test/features/dashboard/hud_palette_guard_test.dart && flutter analyze
```

Expected: `+33: All tests passed!` for the section test, `All tests passed!` for the settings folder (665 tests in the scratch run) and the palette guard, and `No issues found!` from analyze. `dart format` changes 0 files.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/settings/widgets/ai/mcp_servers_section.dart test/features/settings/mcp_servers_section_test.dart && git commit -m "$(cat <<'EOF'
feat(mcp): settings show «k di N strumenti» and keep the allowlist

A server with an allowlist read «4 strumenti», hiding that it offers 161,
and an allowlist matching no tool read «0 strumenti» in green, like a
healthy empty server. The status pill now reads «4 di 161 strumenti» from
toolStatsByServer, and an allowlist that matches nothing is an amber
warning: «Nessuno strumento ammesso (allowlist non corrisponde)». Servers
without an allowlist keep their copy unchanged.

The enable switch and the trust checkbox rebuilt the config field by
field, so the first click dropped allowedTools, timeoutSeconds and hint
and the next connection handed the model every tool. They now go
through McpServerConfig.copyWith.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

Checked in a scratch copy (`/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-suite-installation-config-cfed05/3c3ed9d5-d855-4d51-9b92-7ccc1018bc44/scratchpad/planC/scratch-5`, with minimal Task 1 and Task 2 stand-ins: the 3 fields, `copyWith`, their JSON keys, and `toolStatsByServer` keyed by `config.name`):
- **Before the implementation:** `+28 -5`, with exactly the 5 failures listed in Step 2.
- **After:** `+33: All tests passed!`, `test/features/settings` 665 passed, the palette guard passed, `flutter analyze` reported no issues, and `dart format --set-exit-if-changed` exited 0.

---

### Task 6: Suite MCP presets (pure): `craft_mcp.dart`

> **Amendment (controller ruling on pre-flight D5, binding):** also add, in `lib/features/craft_apps/craft_mcp.dart`, the pure function
> ```dart
> /// Riscrive argv e suggerimento di OGNI server della suite per [roots],
> /// tenendo com'erano «acceso» e «fidato»: le radici cambiano dove l'app
> /// può leggere, non se l'utente la vuole o se ne fida. Gli altri server
> /// restano identici e al loro posto.
> List<McpServerConfig> rebuildCraftServers(List<McpServerConfig> current, List<String> roots) => [
>   for (final s in current)
>     if (isCraftServer(s))
>       craftMcpServer(craftAppById(s.name)!, roots, trusted: s.trusted).copyWith(enabled: s.enabled)
>     else
>       s,
> ];
> ```
> with tests in `craft_mcp_test.dart`: a disabled+trusted suite server keeps `enabled: false` and `trusted: true` with the new `--filesystem` args and hint; a non-suite server is identical (`same`-equal value and position); applying twice equals once; an empty/non-suite list is returned unchanged.


**Files:**
- Create: `lib/features/craft_apps/craft_mcp.dart`
- Test: `test/features/craft_apps/craft_mcp_test.dart` (new)
- Modify: none. `craft_suite_service.dart:44` keeps its own `'/usr/bin/flatpak'` default. Switching it to `kFlatpakPath` would be an opportunistic refactor, so it is out of scope.

**Interfaces:**
- Consumes (Task 1, `lib/features/ai_assistant/mcp/mcp_server_config.dart`):
  - The constructor's named optional params `allowedTools` (`List<String>?`), `timeoutSeconds` (`int?`) and `hint` (`String?`).
  - `McpServerConfig copyWith({... bool? enabled ...})`.
  - `operator ==` / `hashCode` over all fields. The idempotency and list-equality expectations depend on these.
  - `String get slug`, at line 46 before Task 1.
- Consumes (plan A, `lib/features/craft_apps/craft_suite.dart`, lines verified):
  - `CraftMcpProfile{allowedTools, extraArgs}` (L17-33)
  - `CraftApp.flatpakId` (L67) and `CraftApp.cliName` (L69)
  - `CraftAppKind` (L14)
  - `craftSuite` (L80) and `craftLauncher` (L314)
  - `CraftApp? craftAppById(String)` (L326, case-insensitive)
- Consumes (`lib/features/ai_assistant/mcp/mcp_registry.dart:14`): `String mcpToolName(String serverSlug, String toolName)`.
- Produces:
```dart
const String kFlatpakPath = '/usr/bin/flatpak';
String craftMcpHint(List<String> roots);
McpServerConfig craftMcpServer(CraftApp app, List<String> roots, {bool trusted = false}); // ArgumentError when app.mcp == null
bool isCraftServer(McpServerConfig server);
Set<String> enabledCraftIds(List<McpServerConfig> servers);
({List<McpServerConfig> servers, List<String> clashes}) withCraftServers(
  List<McpServerConfig> current, Set<String> enabledIds, List<String> roots);
```
- Semantics Task 7 relies on:
  - New apps are appended in **catalogue order**, whatever the order of the set.
  - `clashes` are also in catalogue order.
  - Unknown ids and `artcraft-launcher` are ignored.
  - If two suite entries exist for the same app, the first stays in its position and the second is dropped.
  - A suite entry the user disabled in Settings does not count as switched on. `enabledCraftIds` leaves it out, so the next `withCraftServers` removes it. That matches the contract line «Suite servers whose id is not in enabledIds are removed».
  - The clash check ignores case, like `craftAppById`.
  - The hint wording follows the contract («File: usa percorsi assoluti dentro …»). The spec's draft omits «usa».

- [ ] **Step 1: Write the failing test**

Create `test/features/craft_apps/craft_mcp_test.dart`. It follows the style of `test/features/craft_apps/craft_suite_test.dart` (Italian test names, `reason: app.id` loops over `craftSuite`).

```dart
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

/// Le due root di default di `effectiveProjectRoots` per HOME=/home/u.
const _roots = ['/home/u/BrainiacPlus/agent_workspace', '/home/u/sviluppo'];

/// Le stesse più una aggiunta nelle impostazioni.
const _moreRoots = [
  '/home/u/BrainiacPlus/agent_workspace',
  '/home/u/sviluppo',
  '/mnt/lavori',
];

/// Un server aggiunto a mano dall'utente: la suite non lo tocca mai.
const _browser = McpServerConfig(
  name: 'browser',
  command: 'npx',
  args: ['-y', '@playwright/mcp@0.0.83', '--headless', '--isolated'],
  trusted: true,
);

/// Un server dell'utente che si chiama come un'app della suite ma lancia
/// tutt'altro: niente flatpakId negli argomenti.
const _userPhoto = McpServerConfig(
  name: 'photocraft',
  command: 'npx',
  args: ['photo-mcp'],
  trusted: true,
);

CraftApp _app(String id) => craftAppById(id)!;

void main() {
  group('craftMcpServer', () {
    test('photocraft: flatpak run della CLI, una --filesystem per root', () {
      final s = craftMcpServer(_app('photocraft'), _roots);
      expect(s.name, 'photocraft');
      expect(kFlatpakPath, '/usr/bin/flatpak');
      expect(s.command, kFlatpakPath);
      expect(
        s.args,
        orderedEquals([
          'run',
          '--die-with-parent',
          '--filesystem=/home/u/BrainiacPlus/agent_workspace',
          '--filesystem=/home/u/sviluppo',
          '--command=photocraft-cli',
          'ai.storyteller.photocraft',
          'mcp',
        ]),
      );
      expect(s.env, isEmpty);
      expect(s.enabled, isTrue);
      expect(s.trusted, isFalse);
      expect(s.timeoutSeconds, 120);
      expect(
        s.allowedTools,
        orderedEquals([
          'command_list',
          'command_run',
          'doc_inspect',
          'doc_open',
          'doc_save',
        ]),
      );
      expect(s.hint, craftMcpHint(_roots));
    });

    test('ogni app lancia la propria CLI con l\'allowlist del catalogo', () {
      for (final app in craftSuite) {
        final s = craftMcpServer(app, _moreRoots);
        expect(s.command, kFlatpakPath, reason: app.id);
        expect(
          s.args.take(2),
          orderedEquals(['run', '--die-with-parent']),
          reason: app.id,
        );
        expect(
          s.args.where((a) => a.startsWith('--filesystem=')),
          orderedEquals([for (final r in _moreRoots) '--filesystem=$r']),
          reason: app.id,
        );
        final at = s.args.indexOf(app.flatpakId);
        expect(at, greaterThan(0), reason: app.id);
        expect(s.args[at - 1], '--command=${app.cliName}', reason: app.id);
        expect(s.args[at + 1], 'mcp', reason: app.id);
        expect(
          s.allowedTools,
          orderedEquals(app.mcp!.allowedTools),
          reason: app.id,
        );
        expect(s.timeoutSeconds, 120, reason: app.id);
        expect(isCraftServer(s), isTrue, reason: app.id);
      }
    });

    test('dopo «mcp» solo vectorcraft aggiunge un flag: --headless', () {
      for (final app in craftSuite) {
        final args = craftMcpServer(app, _roots).args;
        final tail = args.sublist(args.indexOf('mcp') + 1);
        expect(
          tail,
          app.id == 'vectorcraft' ? orderedEquals(['--headless']) : isEmpty,
          reason: app.id,
        );
      }
    });

    test(
      'nessun flag di confinamento delle app: né --automation-* né --root',
      () {
        // Prendono una cartella sola (vectorcraft e wordcraft escono,
        // photocraft tiene l'ultima) e le root sono due: il confine è il
        // sandbox Flatpak.
        for (final app in craftSuite) {
          for (final arg in craftMcpServer(app, _moreRoots).args) {
            expect(arg, isNot(startsWith('--automation')), reason: app.id);
            expect(arg, isNot(startsWith('--root')), reason: app.id);
          }
        }
      },
    );

    test('nome = slug = id, e ogni tool ammesso sta nei 64 caratteri', () {
      for (final app in craftSuite) {
        final s = craftMcpServer(app, _roots);
        expect(s.name, app.id);
        expect(s.slug, app.id);
        expect(s.name.length, lessThanOrEqualTo(11), reason: app.id);
        for (final tool in s.allowedTools!) {
          expect(
            mcpToolName(s.slug, tool).length,
            lessThanOrEqualTo(64),
            reason: '${app.id}/$tool',
          );
        }
      }
    });

    test('la fiducia è quella passata, di default no', () {
      final app = _app('gridcraft');
      expect(craftMcpServer(app, _roots).trusted, isFalse);
      expect(craftMcpServer(app, _roots, trusted: true).trusted, isTrue);
    });

    test('il launcher non ha un server MCP', () {
      expect(() => craftMcpServer(craftLauncher, _roots), throwsArgumentError);
    });
  });

  group('craftMcpHint', () {
    test('nomina le root, nell\'ordine dato', () {
      expect(
        craftMcpHint(_roots),
        'File: usa percorsi assoluti dentro '
        '/home/u/BrainiacPlus/agent_workspace, /home/u/sviluppo; '
        'altrove il salvataggio si perde.',
      );
      expect(
        craftMcpHint(_moreRoots),
        contains('/home/u/sviluppo, /mnt/lavori;'),
      );
    });
  });

  group('isCraftServer', () {
    test('serve il nome di un\'app della suite e il suo flatpakId', () {
      expect(isCraftServer(craftMcpServer(_app('wordcraft'), _roots)), isTrue);
      // Nome della suite, programma dell'utente.
      expect(isCraftServer(_userPhoto), isFalse);
      // Il flatpakId di un'altra app non basta.
      expect(
        isCraftServer(
          const McpServerConfig(
            name: 'wordcraft',
            command: kFlatpakPath,
            args: ['run', 'ai.storyteller.gridcraft', 'mcp'],
          ),
        ),
        isFalse,
      );
      // Il launcher non ha un server MCP, anche se qualcuno lo configura.
      expect(
        isCraftServer(
          const McpServerConfig(
            name: 'artcraft-launcher',
            command: kFlatpakPath,
            args: ['run', 'ai.storyteller.artcraft-launcher'],
          ),
        ),
        isFalse,
      );
      expect(isCraftServer(_browser), isFalse);
    });
  });

  group('enabledCraftIds', () {
    test('solo i server della suite accesi', () {
      final servers = [
        _browser,
        craftMcpServer(_app('pdfcraft'), _roots),
        craftMcpServer(_app('gridcraft'), _roots).copyWith(enabled: false),
        _userPhoto,
      ];
      expect(enabledCraftIds(servers), {'pdfcraft'});
      expect(enabledCraftIds(const []), isEmpty);
    });
  });

  group('withCraftServers', () {
    test('accendere aggiunge in coda; gli altri restano dove sono', () {
      final r = withCraftServers([_browser], {'photocraft'}, _roots);
      expect(r.servers, [_browser, craftMcpServer(_app('photocraft'), _roots)]);
      expect(identical(r.servers.first, _browser), isTrue);
      expect(r.clashes, isEmpty);
    });

    test('le app nuove entrano nell\'ordine del catalogo, non del set', () {
      final r = withCraftServers(const [], {
        'gridcraft',
        'photocraft',
        'pdfcraft',
      }, _roots);
      expect(
        r.servers.map((s) => s.name),
        orderedEquals(['photocraft', 'pdfcraft', 'gridcraft']),
      );
    });

    test('spegnere toglie solo quell\'app', () {
      final current = [
        craftMcpServer(_app('photocraft'), _roots),
        _browser,
        craftMcpServer(_app('gridcraft'), _roots),
      ];
      final r = withCraftServers(current, {'gridcraft'}, _roots);
      expect(r.servers, [_browser, craftMcpServer(_app('gridcraft'), _roots)]);
      expect(r.clashes, isEmpty);
    });

    test('un\'app già accesa resta al suo posto', () {
      final current = [
        craftMcpServer(_app('gridcraft'), _roots),
        _browser,
        craftMcpServer(_app('photocraft'), _roots),
      ];
      final r = withCraftServers(current, {
        'photocraft',
        'gridcraft',
        'pdfcraft',
      }, _roots);
      expect(
        r.servers.map((s) => s.name),
        orderedEquals(['gridcraft', 'browser', 'photocraft', 'pdfcraft']),
      );
    });

    test('root cambiate: argomenti e hint riscritti, fiducia tenuta', () {
      final current = [
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        _browser,
        craftMcpServer(_app('gridcraft'), _roots),
      ];
      final r = withCraftServers(current, {
        'photocraft',
        'gridcraft',
      }, _moreRoots);
      expect(r.servers, [
        craftMcpServer(_app('photocraft'), _moreRoots, trusted: true),
        _browser,
        craftMcpServer(_app('gridcraft'), _moreRoots),
      ]);
      expect(r.servers.first.args, contains('--filesystem=/mnt/lavori'));
      expect(r.servers.first.hint, contains('/mnt/lavori'));
      expect(r.servers.first.trusted, isTrue);
      expect(r.servers.last.trusted, isFalse);
      expect(identical(r.servers[1], _browser), isTrue);
    });

    test('una voce della suite ritoccata a mano torna al preset', () {
      const stale = McpServerConfig(
        name: 'vectorcraft',
        command: 'flatpak',
        args: [
          'run',
          'ai.storyteller.vectorcraft',
          'mcp',
          '--automation-read-root',
          '/tmp',
        ],
        enabled: false,
        trusted: true,
      );
      final r = withCraftServers([stale], {'vectorcraft'}, _roots);
      expect(r.servers, [
        craftMcpServer(_app('vectorcraft'), _roots, trusted: true),
      ]);
      expect(r.servers.single.enabled, isTrue);
    });

    test(
      'nome già preso da un server dell\'utente: conflitto, lui intatto',
      () {
        final r = withCraftServers(
          [_userPhoto, _browser],
          {'photocraft', 'pdfcraft'},
          _roots,
        );
        expect(r.clashes, ['photocraft']);
        expect(r.servers, [
          _userPhoto,
          _browser,
          craftMcpServer(_app('pdfcraft'), _roots),
        ]);
        expect(identical(r.servers.first, _userPhoto), isTrue);
      },
    );

    test('il conflitto ignora le maiuscole, come craftAppById', () {
      const mixed = McpServerConfig(name: 'PdfCraft', command: 'uvx');
      final r = withCraftServers([mixed], {'pdfcraft'}, _roots);
      expect(r.clashes, ['pdfcraft']);
      expect(r.servers, [mixed]);
    });

    test(
      'spegnere non toglie mai un server dell\'utente con lo stesso nome',
      () {
        final r = withCraftServers([_userPhoto, _browser], const {}, _roots);
        expect(r.servers, [_userPhoto, _browser]);
        expect(r.clashes, isEmpty);
      },
    );

    test('id sconosciute e il launcher sono ignorate', () {
      final r = withCraftServers(
        [_browser],
        {'artcraft-launcher', 'paintcraft'},
        _roots,
      );
      expect(r.servers, [_browser]);
      expect(r.clashes, isEmpty);
    });

    test('due voci della stessa app: resta la prima, al suo posto', () {
      // Due server con lo stesso slug si contenderebbero i nomi dei tool.
      final current = [
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        _browser,
        craftMcpServer(_app('photocraft'), _roots),
      ];
      final r = withCraftServers(current, {'photocraft'}, _roots);
      expect(r.servers, [
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        _browser,
      ]);
    });

    test('idempotente: applicata due volte = una', () {
      const userGrid = McpServerConfig(name: 'gridcraft', command: 'uvx');
      final current = [
        _browser,
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        userGrid,
        craftMcpServer(_app('soundcraft'), _roots),
      ];
      const ids = {'photocraft', 'pdfcraft', 'gridcraft'};
      final once = withCraftServers(current, ids, _moreRoots);
      expect(once.clashes, ['gridcraft']);
      final twice = withCraftServers(once.servers, ids, _moreRoots);
      expect(twice.servers, once.servers);
      expect(twice.clashes, once.clashes);
    });

    test('riapplicare le app accese con le stesse root non cambia nulla', () {
      // È ciò che fa la sincronizzazione delle root a ogni avvio.
      final current = withCraftServers(
        [_browser],
        {'photocraft', 'gridcraft'},
        _roots,
      ).servers;
      final r = withCraftServers(current, enabledCraftIds(current), _roots);
      expect(r.servers, current);
      expect(r.clashes, isEmpty);
    });

    test('pura: non tocca la lista che riceve', () {
      final current = List<McpServerConfig>.unmodifiable([
        _browser,
        craftMcpServer(_app('photocraft'), _roots),
      ]);
      final r = withCraftServers(current, {'gridcraft'}, _moreRoots);
      expect(current, hasLength(2));
      expect(r.servers, [
        _browser,
        craftMcpServer(_app('gridcraft'), _moreRoots),
      ]);
    });
  });
}
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_mcp_test.dart
```

Expected: a compile failure that loads 0 tests:
```
test/features/craft_apps/craft_mcp_test.dart:3:8: Error: Error when reading 'lib/features/craft_apps/craft_mcp.dart': No such file or directory
test/features/craft_apps/craft_mcp_test.dart:39:17: Error: Method not found: 'craftMcpServer'.
test/features/craft_apps/craft_mcp_test.dart:41:14: Error: Undefined name 'kFlatpakPath'.
```
If the errors name `allowedTools`, `timeoutSeconds`, `hint` or `copyWith` instead, Task 1 has not landed yet. Stop and do Task 1 first.

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/craft_mcp.dart`:

```dart
/// I server MCP della suite «Crafting Apps»: un preset per app e la
/// funzione che li mette o toglie dalla lista dei server dell'utente.
///
/// Puro (niente Flutter, niente I/O): lo usano lo switch «Usa con
/// l'agente» delle card e la sincronizzazione delle root di progetto.
/// Design: `docs/superpowers/specs/2026-10-13-craft-suite-design.md`,
/// «C — MCP».
library;

import '../ai_assistant/mcp/mcp_server_config.dart';
import 'craft_suite.dart';

/// Assoluto: la cartella `exports/bin` di Flatpak non è nel PATH dell'app.
const String kFlatpakPath = '/usr/bin/flatpak';

/// Un comando di un'app creativa (un render, un export) può durare ben più
/// dei 30 s di default del client MCP.
const int _timeoutSeconds = 120;

/// Il promemoria aggiunto alla descrizione di ogni tool della suite.
///
/// Il sandbox vede solo le root: un salvataggio altrove (`/tmp`, `$HOME`)
/// risponde «fatto» e il file non arriva mai sull'host (misurato con
/// gridcraft). Senza il promemoria il modello salva proprio lì.
String craftMcpHint(List<String> roots) =>
    'File: usa percorsi assoluti dentro ${roots.join(', ')}; '
    'altrove il salvataggio si perde.';

/// Il server MCP di [app], confinato alle [roots] di progetto.
///
/// `--die-with-parent`: senza, un SIGTERM a `flatpak run` lascia vivo il
/// server nel sandbox finché non gli si chiude lo stdin. Una
/// `--filesystem` per root è l'unico confine: i flag di root delle CLI
/// prendono una cartella sola (vedi [CraftMcpProfile.extraArgs]).
/// Il nome è l'id, quindi lo slug resta l'id e `mcp__<id>__<tool>` sta nei
/// 64 caratteri. [trusted] di default è falso, come ogni server nuovo.
McpServerConfig craftMcpServer(
  CraftApp app,
  List<String> roots, {
  bool trusted = false,
}) {
  final profile = app.mcp;
  if (profile == null) {
    throw ArgumentError.value(app.id, 'app', 'has no MCP server');
  }
  return McpServerConfig(
    name: app.id,
    command: kFlatpakPath,
    args: [
      'run',
      '--die-with-parent',
      for (final root in roots) '--filesystem=$root',
      '--command=${app.cliName}',
      app.flatpakId,
      'mcp',
      ...profile.extraArgs,
    ],
    enabled: true,
    trusted: trusted,
    allowedTools: profile.allowedTools,
    timeoutSeconds: _timeoutSeconds,
    hint: craftMcpHint(roots),
  );
}

/// L'app della suite che [server] avvia, o null se il server è dell'utente.
CraftApp? _suiteAppOf(McpServerConfig server) {
  final app = craftAppById(server.name);
  if (app == null || app.kind != CraftAppKind.app || app.mcp == null) {
    return null;
  }
  return server.args.contains(app.flatpakId) ? app : null;
}

/// Se [server] è un preset della suite: nome di un'app (maiuscole
/// indifferenti) **e** il suo flatpakId negli argomenti. Un server
/// dell'utente che si chiama soltanto come un'app non lo è.
bool isCraftServer(McpServerConfig server) => _suiteAppOf(server) != null;

/// Le id delle app della suite il cui server è acceso: lo stato degli
/// switch «Usa con l'agente».
Set<String> enabledCraftIds(List<McpServerConfig> servers) => {
  for (final server in servers.where((s) => s.enabled))
    ?_suiteAppOf(server)?.id,
};

/// Se [server] occupa il nome di [id]: due server con lo stesso slug si
/// contenderebbero i nomi dei tool. Maiuscole indifferenti, come
/// [craftAppById].
bool _takesName(McpServerConfig server, String id) =>
    server.name.trim().toLowerCase() == id || server.slug.toLowerCase() == id;

/// La lista dei server con accese esattamente le app in [enabledIds].
///
/// - I server dell'utente restano identici e al loro posto.
/// - Un'app accesa che ha già un server della suite lo ritrova rifatto dal
///   preset con le [roots] di oggi, nella stessa posizione e con la fiducia
///   scelta dall'utente; una seconda voce della stessa app sparisce.
/// - Un'app accesa senza server entra in coda, nell'ordine del catalogo;
///   se un server dell'utente ne occupa già il nome, non entra e la sua id
///   finisce in `clashes`.
/// - I server della suite di app non in [enabledIds] escono. Id
///   sconosciute e il launcher sono ignorate.
///
/// Pura e idempotente: riapplicarla al proprio risultato non cambia nulla.
({List<McpServerConfig> servers, List<String> clashes}) withCraftServers(
  List<McpServerConfig> current,
  Set<String> enabledIds,
  List<String> roots,
) {
  final servers = <McpServerConfig>[];
  final placed = <String>{};
  for (final server in current) {
    final app = _suiteAppOf(server);
    if (app == null) {
      servers.add(server);
      continue;
    }
    if (!enabledIds.contains(app.id) || !placed.add(app.id)) continue;
    servers.add(craftMcpServer(app, roots, trusted: server.trusted));
  }

  final clashes = <String>[];
  for (final app in craftSuite) {
    if (!enabledIds.contains(app.id) || placed.contains(app.id)) continue;
    // Qui chi occupa il nome è dell'utente: uno della suite sarebbe già in
    // `placed`.
    if (current.any((s) => _takesName(s, app.id))) {
      clashes.add(app.id);
      continue;
    }
    servers.add(craftMcpServer(app, roots));
  }
  return (servers: servers, clashes: clashes);
}
```

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/craft_apps/craft_mcp.dart test/features/craft_apps/craft_mcp_test.dart && flutter test test/features/craft_apps/craft_mcp_test.dart && flutter test test/features/craft_apps/ && flutter analyze
```

Expected:
- `dart format` reports «0 changed».
- `craft_mcp_test.dart` ends with `+24: All tests passed!`.
- The whole `test/features/craft_apps/` folder passes.
- `flutter analyze` reports `No issues found!`.

How this was checked: in a scratch copy at `/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-suite-installation-config-cfed05/3c3ed9d5-d855-4d51-9b92-7ccc1018bc44/scratchpad/planC/scratch-6`, with Task 1's `McpServerConfig` stubbed from the contract (fields, `copyWith`, `sameProcess`, `==`/`hashCode`):
- Before `craft_mcp.dart` existed, the test failed with exactly the Step 2 errors.
- After adding it, the test passed 24/24 and `test/features/craft_apps/` passed 123/123.
- `flutter analyze` on the whole copy found no issues.
- I tried four deliberate mutations, and each one turned a test red:
  - not keeping trust
  - not de-duplicating
  - making the clash check exact-case
  - (the fourth)
- One more mutation showed the `_suiteAppOf(s) == null` guard in the clash check could never matter, so I removed it.

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_mcp.dart test/features/craft_apps/craft_mcp_test.dart && git commit -m "$(cat <<'EOF'
feat(craft_apps): MCP presets for the suite, pure and idempotent

Each app gets a server built from the catalogue: flatpak run
--die-with-parent, one --filesystem per project root, the app's CLI in
mcp mode (vectorcraft adds --headless), the per-app tool allowlist, a
120 s timeout and a hint naming the roots, because a save outside them
reports success and is lost inside the sandbox. No app-level root
flags: they take one folder and the project roots are two.
withCraftServers adds, rebuilds and removes suite entries in place,
keeps the user's trust, never touches user servers and reports a name
clash instead of shadowing one; the agent toggle and the roots sync
build on it next.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

---

### Task 7: «Usa con l'agente» switch and roots sync

> **Amendments (pre-flight review D4 + controller ruling on D5, binding — they override the text below):**
> - D4: Task 4 adds `ref.listen(mcpConnectionProvider, (_, _) {});` to the dashboard eager block (not `ref.watch`). Anchor on that line: old `      ref.listen(mcpConnectionProvider, (_, _) {});` → new: that line, then the comment «// I server delle app creative seguono le cartelle dei progetti: una radice aggiunta in impostazioni riscrive i loro --filesystem.» and `      ref.watch(craftMcpRootsSyncProvider);`. Apply the same correction to the Files / Depends on / Step 3 (2) wording.
> - D5 ruling: the roots sync must NEVER remove or enable/disable a suite server — it only rewrites args and hint. In `craftMcpRootsSyncProvider`'s listener: first `if (!ref.read(extendedSettingsProvider.notifier).isLoaded) return;` and `if (previous != null && listEquals(previous, next)) return;` (comment: loading from disk changes the list's identity, not its value), then in the microtask save `rebuildCraftServers(current, roots)` (Task 6) when it differs from `current` — do NOT call `withCraftServers` / `enabledCraftIds` there. `setCraftAgentEnabled` (the switch) keeps using `withCraftServers` as planned.
> - Tests to add in `craft_mcp_controller_test.dart` (before `test('senza server della suite non riscrive la lista', …)`): (1) loading settings is not a roots change — photocraft on + gridcraft off & trusted, `c.read(craftMcpRootsSyncProvider)` while settings load, two `Future.delayed(Duration.zero)`, the list is unchanged; (2) a real roots change keeps gridcraft `enabled: false, trusted: true` and rewrites its `--filesystem` args and hint. Step 4 expected count grows accordingly (report the real number).


**Files:**
- Create: `lib/features/craft_apps/craft_mcp_controller.dart`
- Create: `lib/features/craft_apps/widgets/craft_agent_switch.dart`
- Modify: `lib/features/craft_apps/craft_apps_screen.dart`. Anchors checked against the current worktree:
  - imports at lines 6–10
  - `final unavailable = …` at line 98
  - `else _grid(suite, unavailable),` at lines 140–141
  - `Widget _grid(CraftSuiteState suite, String? unavailable) {` at line 197
  - the end of the `onOpen:` argument at lines 236–238
- Modify: `lib/features/dashboard/dashboard_screen.dart`. Anchors:
  - import `import 'controllers/projects_provider.dart';` at line 35 (the last import)
  - eager-watch block: the line `ref.watch(mcpConnectionProvider);` that **Task 4 adds** (Task 7 goes straight after it)
- Test (create): `test/features/craft_apps/craft_mcp_controller_test.dart`
- Test (modify): `test/features/craft_apps/craft_apps_screen_test.dart`. Anchors:
  - imports at lines 1–12
  - `void main() { group('la pagina', () { Future<void> pump(…` at lines 66–68
  - end of the «la pagina» group at lines 375–378

**Depends on:** Task 1 (`McpServerConfig ==`), Task 4 (the eager `ref.watch(mcpConnectionProvider);` line), Task 6 (`craft_mcp.dart`). Land them first.

**Interfaces:**
- Consumes:
  - From Task 6: `McpServerConfig craftMcpServer(CraftApp app, List<String> roots, {bool trusted = false})`, `bool isCraftServer(McpServerConfig c)`, `Set<String> enabledCraftIds(List<McpServerConfig> servers)` and `({List<McpServerConfig> servers, List<String> clashes}) withCraftServers(List<McpServerConfig> current, Set<String> enabledIds, List<String> roots)`.
  - From Task 1: `McpServerConfig.operator ==`, used through `listEquals`.
  - Existing code: `List<String> effectiveProjectRoots({required String home, List<String> extra = const []})` (projects_provider.dart:39), `extendedSettingsProvider` / `ExtendedSettingsController.setSettings` / `isLoaded`, `ExtendedAppSettings.copyWith(mcpServers:, projectRoots:)`, `CraftApp? craftAppById(String id)`, `CraftApp.mcp`, `craftLauncher`, `CraftAppCard.extra`.
- Produces:
  - `Future<List<String>> setCraftAgentEnabled(T Function<T>(ProviderListenable<T>) read, String appId, bool enabled, {String? home})`
    - **Signature choice:** it takes a `read` function. That is the pattern `listCraftAppsForAgent` already uses in this feature. The widget calls it as `setCraftAgentEnabled(ref.read, …)` with `WidgetRef.read`; tests call it as `setCraftAgentEnabled(container.read, …)`.
    - `home` defaults to `Platform.environment['HOME'] ?? Directory.current.path`. Tests pass `'/home/u'`.
    - It returns the clashes. It saves only when the server list actually changes.
    - It throws `ArgumentError` for the launcher or an unknown id.
  - `final craftMcpRootsSyncProvider = Provider<void>(…)`: it `ref.listen`s `extendedSettingsProvider.select((s) => s.projectRoots)`. When at least one suite server exists, it re-applies `withCraftServers(current, enabledCraftIds(current), roots)` in a microtask (not inside the notification) and saves only if the result differs.
  - `class CraftAgentSwitch extends ConsumerStatefulWidget { const CraftAgentSwitch({super.key, required CraftApp app}); }`:
    - a `Switch` with key `ValueKey('craft-agent-<id>')` and the label «Usa con l'agente»
    - its state comes from `enabledCraftIds(settings.mcpServers)`
    - a clash shows a SnackBar
  - On `CraftAppsScreen`:
    - **Where the switch appears:** on installed apps that have an MCP profile. It also appears on an app that is **no longer installed but still has its server on**, so it can be turned off from here. Without this the server would stay on and keep failing to start, with no way to turn it off from this page. Not-installed apps that are off still get no switch, so the contract's «not installed → no switch» holds.
    - The note goes under the grid.
    - The screen watches only `extendedSettingsProvider`. It does not watch `mcpConnectionProvider` or `mcpRegistryProvider`, so its tests never start a process. Settings come from the SharedPreferences mock.

**How this was checked:** in a scratch copy (`…/scratchpad/planC/scratch-7`) with stand-ins for Tasks 1, 4 and 6 written to the contract:
- Before the implementation, the controller test failed to compile (`Undefined name 'setCraftAgentEnabled'` / `'craftMcpRootsSyncProvider'`), and the screen test ran 20 passed, 4 failed (the 4 new ones).
- After the implementation, all 32 tests passed.
- Making the sync listener do nothing makes the roots-sync test fail.
- `flutter analyze` (whole project): no issues. `dart format --set-exit-if-changed lib test`: exit 0.
- `flutter test test/features/craft_apps test/features/dashboard`: 741 passed, including `dashboard_agents_badge_test`, which pumps `DashboardScreen`.

- [ ] **Step 1: Write the failing test**

Create `test/features/craft_apps/craft_mcp_controller_test.dart`:

```dart
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp_controller.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// La chiave di ExtendedSettingsStorage: il file delle impostazioni vero,
/// letto e scritto attraverso il mock di SharedPreferences.
const _key = 'extended_app_settings';

const _home = '/home/u';

/// Un server che l'utente ha aggiunto a mano: la suite non deve toccarlo.
const _git = McpServerConfig(
  name: 'git',
  command: 'uvx',
  args: ['mcp-server-git'],
  trusted: true,
);

CraftApp _app(String id) => craftAppById(id)!;

/// Un container con [settings] già lette dal disco, come all'avvio.
Future<ProviderContainer> _loaded(ExtendedAppSettings settings) async {
  SharedPreferences.setMockInitialValues({_key: jsonEncode(settings.toJson())});
  final container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(extendedSettingsProvider);
  await Future<void>.delayed(Duration.zero);
  expect(container.read(extendedSettingsProvider.notifier).isLoaded, isTrue);
  return container;
}

List<McpServerConfig> _servers(ProviderContainer c) =>
    c.read(extendedSettingsProvider).mcpServers;

/// Quello che è finito sul disco, riletto come lo rileggerà l'app.
Future<List<McpServerConfig>> _saved() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_key)!;
  return ExtendedAppSettings.fromJson(
    jsonDecode(raw) as Map<String, dynamic>,
  ).mcpServers;
}

void main() {
  group('setCraftAgentEnabled', () {
    test('accesa: il server della suite si aggiunge in coda, con le radici '
        'dei progetti, ed è salvato su disco', () async {
      final c = await _loaded(const ExtendedAppSettings(mcpServers: [_git]));

      final clashes = await setCraftAgentEnabled(
        c.read,
        'photocraft',
        true,
        home: _home,
      );

      expect(clashes, isEmpty);
      final expected = craftMcpServer(
        _app('photocraft'),
        effectiveProjectRoots(home: _home),
      );
      expect(_servers(c), [_git, expected]);
      expect(expected.trusted, isFalse);
      expect(enabledCraftIds(_servers(c)), {'photocraft'});
      expect(await _saved(), [_git, expected]);
    });

    test(
      'le radici aggiunte nelle impostazioni diventano --filesystem',
      () async {
        final c = await _loaded(
          const ExtendedAppSettings(projectRoots: ['/srv/lavori']),
        );

        await setCraftAgentEnabled(c.read, 'gridcraft', true, home: _home);

        expect(
          _servers(c).single.args,
          containsAll([
            '--filesystem=$_home/BrainiacPlus/agent_workspace',
            '--filesystem=$_home/sviluppo',
            '--filesystem=/srv/lavori',
          ]),
        );
      },
    );

    test('spenta: toglie solo quel server; gli altri della suite e quelli '
        'dell\'utente restano, la fiducia data compresa', () async {
      final roots = effectiveProjectRoots(home: _home);
      final c = await _loaded(
        ExtendedAppSettings(
          mcpServers: [
            craftMcpServer(_app('photocraft'), roots, trusted: true),
            _git,
            craftMcpServer(_app('wordcraft'), roots),
          ],
        ),
      );

      final clashes = await setCraftAgentEnabled(
        c.read,
        'wordcraft',
        false,
        home: _home,
      );

      expect(clashes, isEmpty);
      expect(_servers(c), [
        craftMcpServer(_app('photocraft'), roots, trusted: true),
        _git,
      ]);
      expect(await _saved(), _servers(c));
    });

    test('un server dell\'utente con lo stesso nome: lo dice, non lo tocca '
        'e non scrive niente', () async {
      const mine = McpServerConfig(
        name: 'photocraft',
        command: 'npx',
        args: ['photo-mcp'],
      );
      final c = await _loaded(const ExtendedAppSettings(mcpServers: [mine]));
      final before = _servers(c);

      final clashes = await setCraftAgentEnabled(
        c.read,
        'photocraft',
        true,
        home: _home,
      );

      expect(clashes, ['photocraft']);
      expect(identical(_servers(c), before), isTrue);
      expect(await _saved(), [mine]);
    });

    test('il launcher e un nome ignoto non hanno un server MCP: errore, '
        'niente scritto', () async {
      final c = await _loaded(const ExtendedAppSettings(mcpServers: [_git]));

      await expectLater(
        setCraftAgentEnabled(c.read, craftLauncher.id, true, home: _home),
        throwsArgumentError,
      );
      await expectLater(
        setCraftAgentEnabled(c.read, 'nessuna', true, home: _home),
        throwsArgumentError,
      );
      expect(_servers(c), [_git]);
    });
  });

  group('craftMcpRootsSyncProvider', () {
    // Il provider usa la HOME vera, come la scansione dei progetti.
    final home = Platform.environment['HOME'] ?? Directory.current.path;

    test('cambiare le radici dei progetti riscrive i server della suite e '
        'lascia com\'è quello dell\'utente', () async {
      final roots = effectiveProjectRoots(home: home);
      final c = await _loaded(
        ExtendedAppSettings(
          mcpServers: [
            _git,
            craftMcpServer(_app('photocraft'), roots, trusted: true),
          ],
        ),
      );
      c.read(craftMcpRootsSyncProvider);

      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(projectRoots: ['/srv/lavori']));
      await Future<void>.delayed(Duration.zero);

      final newRoots = effectiveProjectRoots(
        home: home,
        extra: ['/srv/lavori'],
      );
      expect(_servers(c), [
        _git,
        craftMcpServer(_app('photocraft'), newRoots, trusted: true),
      ]);
      expect(_servers(c).last.args, contains('--filesystem=/srv/lavori'));
      expect(_servers(c).last.hint, contains('/srv/lavori'));
      expect(await _saved(), _servers(c));
    });

    test('senza server della suite non riscrive la lista', () async {
      final c = await _loaded(const ExtendedAppSettings(mcpServers: [_git]));
      c.read(craftMcpRootsSyncProvider);
      final before = _servers(c);

      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(projectRoots: ['/srv/lavori']));
      await Future<void>.delayed(Duration.zero);

      expect(identical(_servers(c), before), isTrue);
    });

    test('con le radici già giuste non riscrive la lista', () async {
      final roots = effectiveProjectRoots(home: home, extra: ['/srv/lavori']);
      final c = await _loaded(
        ExtendedAppSettings(
          projectRoots: const ['/srv/lavori'],
          mcpServers: [craftMcpServer(_app('pdfcraft'), roots)],
        ),
      );
      c.read(craftMcpRootsSyncProvider);
      final before = _servers(c);

      // Stesse radici in una lista nuova: il listener scatta, il risultato
      // è identico, e non si salva.
      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(projectRoots: ['/srv/lavori']));
      await Future<void>.delayed(Duration.zero);

      expect(identical(_servers(c), before), isTrue);
    });
  });
}
```

Modify `test/features/craft_apps/craft_apps_screen_test.dart` (it mirrors the file's own `pump` and `card` helpers and the `ValueKey` finders).

(a) Imports, lines 1–12. Old:
```dart
import 'dart:async';

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/craft_apps/craft_apps_screen.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_app_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
```
New:
```dart
import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/craft_apps/craft_apps_screen.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_app_card.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
```

(b) Seed helper and the group's `setUp`, lines 66–68. The existing page tests now build the switch on photocraft, and the switch reads the settings, so they need the mock too. Old:
```dart
void main() {
  group('la pagina', () {
    Future<void> pump(WidgetTester tester, _FakeCraftService service) async {
```
New:
```dart
/// Le impostazioni sul «disco» del mock: le legge il controller vero.
void _seedSettings(ExtendedAppSettings settings) =>
    SharedPreferences.setMockInitialValues({
      'extended_app_settings': jsonEncode(settings.toJson()),
    });

void main() {
  group('la pagina', () {
    // L'interruttore dell'agente legge le impostazioni: senza il mock
    // SharedPreferences non ha un canale nei test.
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> pump(WidgetTester tester, _FakeCraftService service) async {
```

(c) New tests at the end of «la pagina», lines 375–378. Old:
```dart
      expect(find.text('below'), findsOneWidget);
      expect(find.text('APP CREATIVE'), findsNothing);
    });
  });
```
New:
```dart
      expect(find.text('below'), findsOneWidget);
      expect(find.text('APP CREATIVE'), findsNothing);
    });

    Finder agentSwitch(String id) => find.byKey(ValueKey('craft-agent-$id'));

    List<McpServerConfig> servers(WidgetTester tester) =>
        ProviderScope.containerOf(
          tester.element(find.byType(CraftAppsScreen)),
        ).read(extendedSettingsProvider).mcpServers;

    testWidgets('«Usa con l\'agente» solo sulle app installate: acceso '
        'aggiunge il server della suite, spento lo toglie', (tester) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(agentSwitch('photocraft'), findsOneWidget);
      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.text('Usa con l\'agente'),
        ),
        findsOneWidget,
      );
      expect(agentSwitch('gridcraft'), findsNothing);
      expect(agentSwitch(craftLauncher.id), findsNothing);
      expect(tester.widget<Switch>(agentSwitch('photocraft')).value, isFalse);

      await tester.tap(agentSwitch('photocraft'));
      await tester.pumpAndSettle();

      expect(enabledCraftIds(servers(tester)), {'photocraft'});
      expect(servers(tester).single.trusted, isFalse);
      expect(tester.widget<Switch>(agentSwitch('photocraft')).value, isTrue);
      expect(find.byType(SnackBar), findsNothing);

      await tester.tap(agentSwitch('photocraft'));
      await tester.pumpAndSettle();

      expect(servers(tester), isEmpty);
      expect(tester.widget<Switch>(agentSwitch('photocraft')).value, isFalse);
    });

    testWidgets('un server dell\'utente con lo stesso nome: la SnackBar dice '
        'dove rinominarlo, e niente cambia', (tester) async {
      const mine = McpServerConfig(
        name: 'photocraft',
        command: 'npx',
        args: ['photo-mcp'],
      );
      _seedSettings(const ExtendedAppSettings(mcpServers: [mine]));
      await pump(tester, _FakeCraftService(installs: _photo));

      await tester.tap(agentSwitch('photocraft'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Esiste già un server MCP "photocraft" che non è della suite: '
          'rinominalo in Impostazioni → Server MCP.',
        ),
        findsOneWidget,
      );
      expect(servers(tester), [mine]);
      expect(tester.widget<Switch>(agentSwitch('photocraft')).value, isFalse);
    });

    testWidgets('un\'app tolta col server ancora acceso: l\'interruttore '
        'resta, acceso, per spegnerlo da qui', (tester) async {
      _seedSettings(
        ExtendedAppSettings(
          mcpServers: [
            craftMcpServer(craftAppById('gridcraft')!, const ['/w']),
          ],
        ),
      );
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(tester.widget<Switch>(agentSwitch('gridcraft')).value, isTrue);

      await tester.tap(agentSwitch('gridcraft'));
      await tester.pumpAndSettle();

      expect(servers(tester), isEmpty);
      expect(agentSwitch('gridcraft'), findsNothing);
    });

    testWidgets('sotto la griglia, la nota sul costo degli strumenti e su '
        'dove si decide la fiducia', (tester) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(
        find.text(
          'Ogni app accesa aggiunge i suoi strumenti a ogni richiesta '
          'dell\'agente: accendi solo quelle che usi. La fiducia si decide '
          'in Impostazioni → Server MCP.',
        ),
        findsOneWidget,
      );
    });
  });
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_mcp_controller_test.dart test/features/craft_apps/craft_apps_screen_test.dart
```
Expected:
- The controller test fails to load: it cannot read `lib/features/craft_apps/craft_mcp_controller.dart` and reports `Error: Undefined name 'setCraftAgentEnabled'` and `Undefined name 'craftMcpRootsSyncProvider'`.
- In the screen test, the 20 existing tests pass and the 4 new ones fail:
  - `Found 0 widgets with key [<'craft-agent-photocraft'>]` (the same for gridcraft)
  - `Found 0 widgets with text "Ogni app accesa aggiunge i suoi strumenti a …"`
- The run ends with `Some tests failed.`

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/craft_mcp_controller.dart`:

```dart
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai_assistant/mcp/mcp_server_config.dart';
import '../dashboard/controllers/projects_provider.dart'
    show effectiveProjectRoots;
import '../settings/providers/extended_settings_provider.dart';
import 'craft_mcp.dart';
import 'craft_suite.dart';

/// Accende o spegne il server MCP di un'app della suite («Usa con
/// l'agente») e salva la lista dei server nelle impostazioni.
///
/// Prende un `read` (`WidgetRef.read` dalla pagina, `ProviderContainer.read`
/// nei test), come `listCraftAppsForAgent`. Le radici sono quelle della
/// scansione dei progetti ([effectiveProjectRoots]); [home] c'è per i test,
/// di norma è la HOME vera.
///
/// Restituisce i conflitti: l'id di un'app che non si è potuta accendere
/// perché un server dell'utente porta già quel nome (e resta com'è). Un
/// server della suite spento in Impostazioni conta come spento: la pagina lo
/// mostra spento, e la prossima scrittura della suite lo toglie.
///
/// Lancia [ArgumentError] per un id che non è un'app della suite con un
/// server MCP (il launcher, un nome ignoto).
Future<List<String>> setCraftAgentEnabled(
  T Function<T>(ProviderListenable<T>) read,
  String appId,
  bool enabled, {
  String? home,
}) async {
  final app = craftAppById(appId);
  if (app == null || app.mcp == null) {
    throw ArgumentError.value(
      appId,
      'appId',
      'non è un\'app della suite con un server MCP',
    );
  }
  return _applyCraftServers(
    read,
    home: home ?? _home(),
    enabledIds: (current) {
      final ids = {...enabledCraftIds(current)};
      if (enabled) {
        ids.add(app.id);
      } else {
        ids.remove(app.id);
      }
      return ids;
    },
  );
}

/// Tiene i server della suite allineati alle radici dei progetti: quando
/// l'utente aggiunge o toglie una cartella, i `--filesystem` (e l'avviso
/// nelle descrizioni) dei server accesi si riscrivono. Senza, un'app accesa
/// prima continuerebbe a vedere solo le cartelle di allora, e un file
/// salvato nella nuova si perderebbe nel sandbox.
///
/// Vive finché qualcuno la guarda: la shell della dashboard, l'unico widget
/// vivo su tutte le schede. Le radici sono la HOME vera, come la scansione.
final craftMcpRootsSyncProvider = Provider<void>((ref) {
  ref.listen<List<String>>(
    extendedSettingsProvider.select((s) => s.projectRoots),
    (previous, next) {
      final current = ref.read(extendedSettingsProvider).mcpServers;
      if (!current.any(isCraftServer)) return;
      // Dopo la notifica, non dentro: un salvataggio durante l'avviso dello
      // stesso provider farebbe arrivare ai listener successivi lo stato
      // vecchio dopo quello nuovo.
      unawaited(
        Future.microtask(
          () => _applyCraftServers(
            ref.read,
            home: _home(),
            enabledIds: enabledCraftIds,
          ),
        ),
      );
    },
  );
});

String _home() => Platform.environment['HOME'] ?? Directory.current.path;

/// Riscrive le voci della suite per [enabledIds] (letti dalla lista attuale)
/// e salva, ma solo se la lista è cambiata: una lista nuova ma uguale
/// riavvierebbe il giro di connessione dei server per niente.
Future<List<String>> _applyCraftServers(
  T Function<T>(ProviderListenable<T>) read, {
  required String home,
  required Set<String> Function(List<McpServerConfig> current) enabledIds,
}) async {
  final settings = read(extendedSettingsProvider);
  final current = settings.mcpServers;
  final roots = effectiveProjectRoots(home: home, extra: settings.projectRoots);
  final result = withCraftServers(current, enabledIds(current), roots);
  if (!listEquals(result.servers, current)) {
    await read(
      extendedSettingsProvider.notifier,
    ).setSettings(settings.copyWith(mcpServers: result.servers));
  }
  return result.clashes;
}
```

Create `lib/features/craft_apps/widgets/craft_agent_switch.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/providers/extended_settings_provider.dart';
import '../craft_mcp.dart';
import '../craft_mcp_controller.dart';
import '../craft_suite.dart';

/// «Usa con l'agente»: accende il server MCP dell'app, così l'agente può
/// lavorarci dalla chat. Va nello spazio `extra` della scheda.
///
/// Lo stato è la lista dei server nelle impostazioni, non una copia: un
/// server spento in Impostazioni → Server MCP si vede spento anche qui.
class CraftAgentSwitch extends ConsumerStatefulWidget {
  const CraftAgentSwitch({super.key, required this.app});

  final CraftApp app;

  @override
  ConsumerState<CraftAgentSwitch> createState() => _CraftAgentSwitchState();
}

class _CraftAgentSwitchState extends ConsumerState<CraftAgentSwitch> {
  /// Spento mentre salva: due clic svelti non si accavallano sulla stessa
  /// lista.
  bool _saving = false;

  Future<void> _toggle(bool on) async {
    setState(() => _saving = true);
    // Preso prima dell'attesa: dopo, questo context può non esserci più.
    final messenger = ScaffoldMessenger.of(context);
    final List<String> clashes;
    try {
      clashes = await setCraftAgentEnabled(ref.read, widget.app.id, on);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (clashes.isEmpty) return;
    // Il server dell'utente resta com'è: rinominarlo è una scelta sua.
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Esiste già un server MCP "${clashes.first}" che non è della '
          'suite: rinominalo in Impostazioni → Server MCP.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers),
    );
    final on = enabledCraftIds(servers).contains(widget.app.id);
    // Una voce sola per il lettore di schermo: «Usa con l'agente,
    // interruttore, acceso», non un interruttore senza nome.
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Usa con l\'agente',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75),
                fontSize: 12.5,
              ),
            ),
          ),
          Switch(
            key: ValueKey('craft-agent-${widget.app.id}'),
            value: on,
            onChanged: _saving ? null : _toggle,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }
}
```

Modify `lib/features/craft_apps/craft_apps_screen.dart`:

(1) Imports, lines 6–10. Old:
```dart
import '../dashboard/widgets/hud/hud_theme.dart';
import 'craft_suite.dart';
import 'craft_suite_provider.dart';
import 'craft_suite_service.dart' show CraftLaunchResult;
import 'widgets/craft_app_card.dart';
```
New:
```dart
import '../dashboard/widgets/hud/hud_theme.dart';
import '../settings/providers/extended_settings_provider.dart';
import 'craft_mcp.dart';
import 'craft_suite.dart';
import 'craft_suite_provider.dart';
import 'craft_suite_service.dart' show CraftLaunchResult;
import 'widgets/craft_agent_switch.dart';
import 'widgets/craft_app_card.dart';
```

(2) Line 98. Old:
```dart
    final unavailable = ref.watch(craftSuiteServiceProvider).unavailableReason;
```
New:
```dart
    final unavailable = ref.watch(craftSuiteServiceProvider).unavailableReason;
    final agentIds = enabledCraftIds(
      ref.watch(extendedSettingsProvider.select((s) => s.mcpServers)),
    );
```

(3) Lines 140–141. Old:
```dart
                      else
                        _grid(suite, unavailable),
```
New:
```dart
                      else ...[
                        _grid(suite, unavailable, agentIds),
                        const SizedBox(height: 16),
                        _agentNote(),
                      ],
```

(4) Line 197. Old:
```dart
  Widget _grid(CraftSuiteState suite, String? unavailable) {
```
New:
```dart
  /// Detta una volta sotto le schede, non su ognuna: quanto costa ogni
  /// interruttore acceso, e dove si decide se l'agente agisce senza chiedere.
  Widget _agentNote() {
    return Text(
      'Ogni app accesa aggiunge i suoi strumenti a ogni richiesta '
      'dell\'agente: accendi solo quelle che usi. La fiducia si decide in '
      'Impostazioni → Server MCP.',
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.6),
        fontSize: 12,
        height: 1.45,
      ),
    );
  }

  Widget _grid(
    CraftSuiteState suite,
    String? unavailable,
    Set<String> agentIds,
  ) {
```

(5) Lines 236–238, the end of `CraftAppCard(…)`. Old:
```dart
                      ? () => _open(app)
                      : null,
                ),
```
New:
```dart
                      ? () => _open(app)
                      : null,
                  // Solo le app installate; e quella tolta col server ancora
                  // acceso, che altrimenti non si spegnerebbe più da qui.
                  extra: [
                    if (app.mcp != null &&
                        (suite.isInstalled(app) || agentIds.contains(app.id)))
                      CraftAgentSwitch(app: app),
                  ],
                ),
```

Modify `lib/features/dashboard/dashboard_screen.dart`:

(1) Line 35, the last import. Old:
```dart
import 'controllers/projects_provider.dart';
```
New:
```dart
import 'controllers/projects_provider.dart';
import '../craft_apps/craft_mcp_controller.dart';
```

(2) Eager-watch block. Task 4 adds `ref.watch(mcpConnectionProvider);` there, and this anchor uses that line whatever comment Task 4 puts above it. Old:
```dart
    ref.watch(mcpConnectionProvider);
```
New:
```dart
    ref.watch(mcpConnectionProvider);
    // I server delle app creative seguono le cartelle dei progetti: una
    // radice aggiunta in impostazioni riscrive i loro --filesystem.
    ref.watch(craftMcpRootsSyncProvider);
```

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter test test/features/craft_apps/craft_mcp_controller_test.dart test/features/craft_apps/craft_apps_screen_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps test/features/dashboard
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter analyze
```
Expected:
- First command: `+32: All tests passed!` (8 controller tests, 24 screen tests).
- Second command: all pass. `dashboard_agents_badge_test` pumps `DashboardScreen` with the new watch.
- Third command: `No issues found!`

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_mcp_controller.dart lib/features/craft_apps/widgets/craft_agent_switch.dart lib/features/craft_apps/craft_apps_screen.dart lib/features/dashboard/dashboard_screen.dart test/features/craft_apps/craft_mcp_controller_test.dart test/features/craft_apps/craft_apps_screen_test.dart && git commit -m "$(cat <<'EOF'
feat(craft_apps): «Usa con l'agente» switch adds a suite app's MCP server

Each installed app card on the creative-apps page gets a switch that
adds or removes the app's preset MCP server (setCraftAgentEnabled ->
withCraftServers), so the agent can work in an app without the user
writing flatpak argv by hand. The switch reads its state from the saved
server list, so a server turned off in Settings shows off here too. It
also stays on the card of an app that was uninstalled while its server
was on, so it can still be turned off from the page. A user server that
already has the app's name is left alone, and a SnackBar says where to
rename it. The list is saved only when it really changes, so the MCP
reconcile does not run for nothing.

craftMcpRootsSyncProvider, watched in the dashboard's eager-watch block
next to mcpConnectionProvider, rewrites the suite servers'
--filesystem grants and hint when the project roots change. Without it
an app would keep saving into folders the sandbox no longer shares. A
note under the grid explains that every enabled app adds tools to every
agent request, and that trust is decided in Settings.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

---

### Task 8: Gates, real-app check, merge

- [ ] **Step 1:** `cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter analyze && flutter test` — all green.
- [ ] **Step 2:** Real-app check on an isolated debug instance (XDG dirs in scratch, `FLATPAK_USER_DIR=$HOME/.local/share/flatpak`, no session bus): open «App creative», switch GridCraft «Usa con l'agente» on, open Settings → Server MCP and confirm «gridcraft · 5 di 21 strumenti» connected; switch trust on another server and confirm gridcraft is not restarted (same server pid).
- [ ] **Step 3:** No other BrainiacPlus session mid-merge → `merge --no-ff feat/craft-apps-mcp` into `main`; verify the merged tree equals the tested tree.
