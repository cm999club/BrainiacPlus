import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_servers_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Registry implements McpRegistry {
  _Registry({this.counts = const {}, this.totals = const {}});

  final Map<String, int> counts;
  final Map<String, int> totals;

  @override
  Map<String, int> get toolCountByServer => counts;

  @override
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    for (final e in counts.entries)
      e.key: (shown: e.value, total: totals[e.key] ?? e.value),
  };

  @override
  Map<String, String> get failures => const {};

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const files = McpServerConfig(name: 'files', command: 'npx');
  const off = McpServerConfig(name: 'off', command: 'x', enabled: false);
  const pdf = McpServerConfig(
    name: 'pdf',
    command: 'x',
    allowedTools: ['a', 'b'],
  );

  group('mcpServerState', () {
    test('disabled is never asked about, whatever the connection', () {
      expect(
        mcpServerState(off, const AsyncError('boom', StackTrace.empty)).health,
        McpHealth.disabled,
      );
    });

    test('loading is connecting; a whole failure fails each server', () {
      expect(
        mcpServerState(files, const AsyncLoading()).health,
        McpHealth.connecting,
      );
      final failed = mcpServerState(
        files,
        const AsyncError('spawn failed', StackTrace.empty),
      );
      expect(failed.health, McpHealth.failed);
      expect(failed.reason, 'spawn failed');
    });

    test('connected, partial, none allowed, unknown', () {
      final r = AsyncData<McpRegistry>(
        _Registry(counts: {'files': 3, 'pdf': 0}, totals: {'pdf': 161}),
      );
      expect(
        mcpServerState(files, r),
        const McpServerState(McpHealth.connected, shown: 3, total: 3),
      );
      expect(mcpServerState(pdf, r).health, McpHealth.noneAllowed);
      expect(mcpServerState(pdf, r).needsAttention, isTrue);
      expect(
        mcpServerState(
          const McpServerConfig(name: 'new', command: 'x'),
          r,
        ).health,
        McpHealth.connecting,
      );
      final partial = AsyncData<McpRegistry>(
        _Registry(counts: {'pdf': 2}, totals: {'pdf': 161}),
      );
      expect(
        mcpServerState(pdf, partial),
        const McpServerState(McpHealth.allowed, shown: 2, total: 161),
      );
    });
  });

  test('mcpOverview counts servers, active, tools and the ones to check', () {
    final r = AsyncData<McpRegistry>(
      _Registry(counts: {'files': 3, 'pdf': 0}, totals: {'pdf': 9}),
    );
    expect(mcpOverview(const [files, off, pdf], r), (
      servers: 3,
      active: 2,
      tools: 3,
      attention: 1,
    ));
  });

  test('the filters', () {
    const failed = McpServerState(McpHealth.failed);
    const disabled = McpServerState(McpHealth.disabled);
    const ok = McpServerState(McpHealth.connected);
    expect(mcpFilterAdmits(McpFilter.attention, failed), isTrue);
    expect(mcpFilterAdmits(McpFilter.attention, ok), isFalse);
    expect(mcpFilterAdmits(McpFilter.active, disabled), isFalse);
    expect(mcpFilterAdmits(McpFilter.off, disabled), isTrue);
    expect(mcpFilterAdmits(McpFilter.all, disabled), isTrue);
  });

  group('McpServersEditor', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<ProviderContainer> seeded(List<McpServerConfig> servers) async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(ExtendedAppSettings(mcpServers: servers));
      return c;
    }

    List<String> names(ProviderContainer c) =>
        c.read(extendedSettingsProvider).mcpServers.map((s) => s.name).toList();

    test('replace keeps the place, a rename included', () async {
      final c = await seeded(const [files, off, pdf]);
      McpServersEditor(
        c.read,
      ).replace('off', const McpServerConfig(name: 'renamed', command: 'x'));
      expect(names(c), ['files', 'renamed', 'pdf']);
    });

    test('remove then undo puts each back in its place, keeping what '
        'changed meanwhile', () async {
      final c = await seeded(const [files, off, pdf]);
      final editor = McpServersEditor(c.read);
      editor.remove('files');
      editor.remove('pdf');
      expect(names(c), ['off']);
      editor.replace('off', off.copyWith(enabled: true));
      editor.undo();
      expect(names(c), ['files', 'off', 'pdf']);
      expect(c.read(extendedSettingsProvider).mcpServers[1].enabled, isTrue);
      expect(editor.pendingRemovals, isEmpty);
    });

    test('forgetRemovals ignores a SnackBar replaced by a newer one', () async {
      final c = await seeded(const [files, off]);
      final editor = McpServersEditor(c.read);
      editor.remove('files');
      final first = editor.removalGeneration;
      editor.remove('off');
      editor.forgetRemovals(first);
      expect(editor.pendingRemovals, hasLength(2));
      editor.forgetRemovals(editor.removalGeneration);
      expect(editor.pendingRemovals, isEmpty);
    });

    test('removing a name that is not there does nothing', () async {
      final c = await seeded(const [files]);
      expect(McpServersEditor(c.read).remove('ghost'), isNull);
      expect(names(c), ['files']);
    });
  });
}
