import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/config/app_version.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_registry.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/system_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter/services.dart' show appBuildName, appBuildNumber;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// `version:` di pubspec.yaml, le due metà attorno al `+`.
({String name, String number}) _pubspecVersion() {
  final line = File('pubspec.yaml').readAsLinesSync().firstWhere(
    (l) => l.startsWith('version:'),
    orElse: () => fail('pubspec.yaml non ha una riga «version:»'),
  );
  final match = RegExp(r'^version:\s*([^\s+#]+)\+([^\s#]+)').firstMatch(line);
  if (match == null) {
    fail('«$line» non è nella forma nome+numero che il ripiego si aspetta');
  }
  return (name: match.group(1)!, number: match.group(2)!);
}

/// Un server MCP che risponde all'handshake e tiene quello che ha ricevuto.
class _RecordingTransport implements McpTransport {
  final _out = StreamController<String>.broadcast();
  final _closed = Completer<void>();
  final List<Map<String, dynamic>> sent = [];

  @override
  Stream<String> get lines => _out.stream;

  @override
  Future<void> get closed => _closed.future;

  @override
  void send(String message) {
    final decoded = jsonDecode(message) as Map<String, dynamic>;
    sent.add(decoded);
    final id = decoded['id'];
    if (id is! int) return;
    scheduleMicrotask(() {
      final result = switch (decoded['method']) {
        'initialize' => {'protocolVersion': kMcpProtocolVersion},
        'tools/list' => {'tools': const <Object>[]},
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

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings() : super(_NullStorage()) {
    state = const ExtendedAppSettings();
  }
}

class _IdleAutostart extends LinuxAutostartController {
  _IdleAutostart() : super(LinuxDesktopIntegration(), isLinux: true);
}

void main() {
  final pubspec = _pubspecVersion();

  group('la fonte', () {
    test('sotto il tool di Flutter la versione è quella del pubspec', () {
      expect(kAppVersion, pubspec.name);
      expect(kAppBuildNumber, pubspec.number);
    });

    test('vale quanto appBuildName / appBuildNumber dell\'SDK: le define '
        'lette qui sono le stesse', () {
      // Se questo salta l'SDK ha cambiato da dove prende i due valori, e
      // app_version.dart sta leggendo define che nessuno riempie più.
      expect(
        appBuildName,
        isNotNull,
        reason: 'flutter test passa la versione del pubspec come define',
      );
      expect(kAppVersion, appBuildName);
      expect(kAppBuildNumber, appBuildNumber);
    });

    test('il ripiego (dart run, dart compile) dice la stessa versione: va '
        'aggiornato insieme a «version:»', () {
      expect(kAppVersionFallback, pubspec.name);
      expect(kAppBuildNumberFallback, pubspec.number);
    });
  });

  group('i tre posti che la dicono', () {
    test('/metrics: brainiacplus_build_info', () {
      expect(
        BrainiacMetrics().registry.render(),
        contains('brainiacplus_build_info{version="${pubspec.name}"} 1'),
      );
    });

    test('handshake MCP: clientInfo.version', () async {
      final transport = _RecordingTransport();
      final client = McpClient(
        config: const McpServerConfig(name: 'files', command: 'fake'),
        transport: transport,
      );
      addTearDown(transport.dispose);

      await client.connect();

      final initialize = transport.sent.firstWhere(
        (m) => m['method'] == 'initialize',
      );
      expect(initialize['params']['clientInfo'], {
        'name': 'BrainiacPlus',
        'version': pubspec.name,
      });
    });

    testWidgets('Impostazioni → Sistema: «Versione …»', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            extendedSettingsProvider.overrideWith((ref) => _FixedSettings()),
            linuxAutostartControllerProvider.overrideWith(
              (ref) => _IdleAutostart(),
            ),
            // La diagnostica della scheda, senza la macchina vera.
            hardwareInfoProvider.overrideWith(
              (ref) async => HardwareInfo(
                totalMemoryMB: 16384,
                cpuCores: 8,
                cpuModel: 'test-cpu',
                osName: 'linux',
                osVersion: 'test',
              ),
            ),
            stackProberProvider.overrideWithValue((_) async => false),
          ],
          child: const MaterialApp(home: Scaffold(body: SystemTab())),
        ),
      );
      await tester.pump();
      // «Informazioni sull'app», in fondo: la versione nell'etichetta e
      // nella sua riga, accanto alla build.
      final pill = find.text('v${pubspec.name} · beta');
      await tester.scrollUntilVisible(pill, 200);

      expect(pill, findsOneWidget);
      expect(find.text(pubspec.name), findsOneWidget);
      expect(find.text(pubspec.number), findsOneWidget);
    });
  });
}
