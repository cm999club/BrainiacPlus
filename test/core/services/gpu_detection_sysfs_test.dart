import 'dart:io';

import 'package:brainiac_plus/core/services/gpu_detection_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un albero DRM finto: le stesse voci che il driver amdgpu espone.
void _card(
  Directory root,
  String name, {
  required String driver,
  int? vramBytes,
  String? pciId,
}) {
  final device = Directory('${root.path}/$name/device')
    ..createSync(recursive: true);
  File('${device.path}/uevent').writeAsStringSync(
    ['DRIVER=$driver', if (pciId != null) 'PCI_ID=$pciId'].join('\n'),
  );
  if (vramBytes != null) {
    File('${device.path}/mem_info_vram_total').writeAsStringSync('$vramBytes');
  }
}

void main() {
  late Directory drm;

  setUp(() => drm = Directory.systemTemp.createTempSync('drm'));
  tearDown(() {
    if (drm.existsSync()) drm.deleteSync(recursive: true);
  });

  /// rocm-smi assente, come su ROCm 10 che l'ha rimosso.
  GpuDetectionService withoutRocmSmi() => GpuDetectionService(
    drmRoot: drm.path,
    runner: (exe, args) async =>
        ProcessResult(0, 127, '', 'command not found: $exe'),
  );

  test('REGRESSIONE: senza rocm-smi la scheda si trova comunque da sysfs — '
      'ROCm 10 lo ha rimosso, e prima la plancia avrebbe detto «nessuna '
      'GPU» con la scheda al suo posto', () async {
    _card(
      drm,
      'card1',
      driver: 'amdgpu',
      vramBytes: 34208743424,
      pciId: '1002:7551',
    );

    final gpu = await withoutRocmSmi().detect();

    expect(gpu.vendor, GpuVendor.amd);
    expect(gpu.memoryMB, 32624);
    expect(gpu.name, contains('1002:7551'));
  });

  test('fra due schede amdgpu vince la più capiente: la discreta, non '
      'l\'APU integrata', () async {
    _card(
      drm,
      'card1',
      driver: 'amdgpu',
      vramBytes: 34208743424,
      pciId: '1002:7551',
    );
    _card(
      drm,
      'card2',
      driver: 'amdgpu',
      vramBytes: 2147483648,
      pciId: '1002:13C0',
    );

    final gpu = await withoutRocmSmi().detect();

    expect(gpu.memoryMB, 32624);
    expect(gpu.name, contains('1002:7551'));
  });

  test('schede non amdgpu ignorate', () async {
    _card(drm, 'card0', driver: 'i915', vramBytes: 1073741824);

    expect((await withoutRocmSmi().detect()).vendor, GpuVendor.none);
  });

  test('una scheda senza VRAM leggibile non conta', () async {
    _card(drm, 'card1', driver: 'amdgpu', pciId: '1002:7551');

    expect((await withoutRocmSmi().detect()).vendor, GpuVendor.none);
  });

  test('senza nome commerciale il nome riporta il PCI id, non un nome '
      'inventato', () async {
    _card(
      drm,
      'card1',
      driver: 'amdgpu',
      vramBytes: 8589934592,
      pciId: '1002:ABCD',
    );

    expect((await withoutRocmSmi().detect()).name, 'AMD GPU (1002:ABCD)');
  });

  test('rocm-smi quando c\'è resta la sorgente preferita: ha il nome vero '
      'e la versione gfx, che sysfs non espone', () async {
    _card(
      drm,
      'card1',
      driver: 'amdgpu',
      vramBytes: 34208743424,
      pciId: '1002:7551',
    );
    final service = GpuDetectionService(
      drmRoot: drm.path,
      runner: (exe, args) async => ProcessResult(
        0,
        0,
        '{"card0": {"Card Series": "AMD Radeon AI PRO R9700", '
            '"VRAM Total Memory (B)": "34208743424", '
            '"GFX Version": "gfx1201"}}',
        '',
      ),
    );

    final gpu = await service.detect();

    expect(gpu.name, 'AMD Radeon AI PRO R9700');
    expect(gpu.gfxVersion, 'gfx1201');
  });

  test('radice DRM inesistente: nessuna GPU, nessuna eccezione', () async {
    final service = GpuDetectionService(
      drmRoot: '${drm.path}/non-esiste',
      runner: (exe, args) async => ProcessResult(0, 127, '', ''),
    );

    expect((await service.detect()).vendor, GpuVendor.none);
  });
}
