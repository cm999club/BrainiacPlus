import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/gateway/gateway_process.dart';
import 'package:brainiac_plus/core/local_services/local_services.dart';
import 'package:brainiac_plus/core/lophius/lophius.dart';
import 'package:brainiac_plus/core/n8n/n8n_client.dart';
import 'package:brainiac_plus/core/platform/system_install.dart';
import 'package:brainiac_plus/core/seo/seo_catalog.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mac_engine_section.dart';
import 'package:flutter_test/flutter_test.dart';

LocalService _of(String id) => localServiceById(id)!;

void main() {
  test('ids are used once, and each port once on each system', () {
    final ids = kLocalServices.map((s) => s.id).toList();
    expect(ids.toSet().length, ids.length);
    for (final os in [HostOs.linux, HostOs.macos, HostOs.windows]) {
      final ports = [
        for (final s in kLocalServices)
          if (s.shownOn(os)) s.port,
      ];
      expect(ports.toSet().length, ports.length, reason: os.name);
    }
  });

  test('ports agree with the constants the app uses', () {
    expect(_of('whatsapp').port, kWhatsappBaseUrl.port);
    expect(_of('n8n').port, kN8nBaseUrl.port);
    expect(_of('comfyui').port, Uri.parse(ComfyUiClient.defaultBaseUrl).port);
    expect(
      _of('searxng').port,
      Uri.parse(ExtendedAppSettings.defaultSearxng).port,
    );
    expect(_of('lophius').port, kLophiusPort);
    expect(_of('gateway').port, kGatewayPort);
    expect(_of('grafana').port, Uri.parse(grafanaBaseUrl).port);
    for (final t in kSeoTools.where((t) => t.kind == SeoToolKind.service)) {
      expect(_of('seo.${t.id.name}').port, t.port, reason: t.name);
    }
  });

  test('a page is only on the loopback', () {
    for (final s in kLocalServices.where((s) => s.hasPage)) {
      final url = s.pageUrl!;
      expect(url.scheme, 'http', reason: s.id);
      expect(kLoopbackHosts, contains(url.host), reason: s.id);
      expect(s.allowsInView('$url'), isTrue, reason: s.id);
    }
  });

  test('the view stays on its own port and host', () {
    final comfy = _of('comfyui');
    expect(comfy.allowsInView('http://127.0.0.1:8188/?template=x'), isTrue);
    expect(comfy.allowsInView('about:blank'), isTrue);
    expect(comfy.allowsInView('http://127.0.0.1:8189/'), isFalse);
    expect(comfy.allowsInView('https://127.0.0.1:8188/'), isFalse);
    expect(comfy.allowsInView('http://localhost:8188/'), isFalse);
    expect(comfy.allowsInView('http://192.168.1.5:8188/'), isFalse);
    expect(comfy.allowsInView('https://github.com/'), isFalse);
    expect(comfy.allowsInView('file:///etc/passwd'), isFalse);
    expect(comfy.allowsInView('javascript:alert(1)'), isFalse);
    expect(comfy.allowsInView('about:config'), isFalse);
  });

  test('Grafana may use localhost, which its root_url sends to', () {
    final g = _of('grafana');
    expect(g.allowsInView('http://localhost:3001/d/x'), isTrue);
    expect(g.allowsInView('http://127.0.0.1:3001/'), isTrue);
    expect(g.allowsInView('http://localhost:3002/'), isFalse);
  });

  test('a host outside the loopback never passes, even if listed', () {
    expect(
      loopbackPageAllows(
        'http://example.com:80/',
        port: 80,
        hosts: const {'example.com'},
      ),
      isFalse,
    );
  });

  test('APIs with no page have no page url', () {
    for (final id in [
      'ollama',
      'ds4',
      'lophius',
      'gateway',
      'device-link',
      'otlp',
    ]) {
      expect(_of(id).pageUrl, isNull, reason: id);
    }
  });

  test('the workstation container is shown, not driven', () {
    expect(_of('llamacpp-docker').ours, isFalse);
    expect(kLocalServices.where((s) => !s.ours).length, 1);
  });

  test('an unknown id is null', () {
    expect(localServiceById('nope'), isNull);
  });

  test('systemd units and ~/ai/scripts are Linux\'s; containers and the '
      'app\'s doors run on every desktop', () {
    for (final s in kLocalServices) {
      for (final os in [HostOs.linux, HostOs.macos, HostOs.windows]) {
        if (!s.shownOn(os)) {
          expect(s.runsOn(os), isFalse, reason: '${s.id} ${os.name}');
          continue;
        }
        final linuxOnly =
            s.runnerOn(os) == LocalServiceRunner.systemd ||
            s.runnerOn(os) == LocalServiceRunner.script;
        expect(
          s.runsOn(os),
          os == HostOs.linux || !linuxOnly,
          reason: '${s.id} ${os.name}',
        );
      }
    }
    expect(
      kLocalServices.firstWhere((s) => s.id == 'ds4').runsOn(HostOs.macos),
      isFalse,
    );
  });

  test('Ollama is a unit on Linux and the person\'s app elsewhere', () {
    final o = _of('ollama');
    expect(o.runnerOn(HostOs.linux), LocalServiceRunner.systemd);
    expect(o.runnerNameOn(HostOs.linux), 'ollama.service');
    for (final os in [HostOs.macos, HostOs.windows]) {
      expect(o.runsOn(os), isTrue, reason: os.name);
      expect(o.runnerOn(os), LocalServiceRunner.other);
      expect(o.runnerNameOn(os), 'Ollama');
    }
  });

  test('each system lists its own engines', () {
    expect(_of('mlx').shownOn(HostOs.macos), isTrue);
    expect(_of('mlx').shownOn(HostOs.windows), isFalse);
    expect(_of('mlx').shownOn(HostOs.linux), isFalse);
    expect(_of('llama-server').shownOn(HostOs.linux), isFalse);
    expect(_of('llama-server').shownOn(HostOs.macos), isTrue);
    expect(_of('lmstudio').shownOn(HostOs.windows), isTrue);
    expect(_of('llamacpp-docker').shownOn(HostOs.macos), isFalse);
  });

  test('every install id is a known recipe, with a way on each system '
      'that lists the service', () {
    for (final s in kLocalServices.where((s) => s.installId != null)) {
      expect(
        kInstallables.containsKey(s.installId),
        isTrue,
        reason: s.installId,
      );
      for (final os in [HostOs.linux, HostOs.macos, HostOs.windows]) {
        if (!s.runsOn(os)) continue;
        expect(
          installRecipeFor(s.installId!, os),
          isNotNull,
          reason: '${s.id} on ${os.name}',
        );
      }
    }
  });

  test('ports agree with the engines of the Mac and Windows section', () {
    expect(_of('llama-server').port, Uri.parse(kMacLlamaServerUrl).port);
    expect(_of('mlx').port, Uri.parse(kMacMlxServerUrl).port);
    expect(_of('lmstudio').port, Uri.parse(kLmStudioServerUrl).port);
  });
}
