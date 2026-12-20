import 'dart:io';

import 'package:brainiac_plus/features/dashboard/machine/kernel_probe.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_snapshot_builders.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parsePressure reads avg10 of some and full', () {
    final p = parsePressure(
      'some avg10=1.23 avg60=0.80 avg300=0.40 total=123456\n'
      'full avg10=0.50 avg60=0.00 avg300=0.00 total=0\n',
    )!;
    expect(p.some, 1.23);
    expect(p.full, 0.5);
    expect(
      parsePressure('some avg10=2.00 avg60=1 avg300=1 total=1')!.full,
      isNull,
    );
    expect(parsePressure('niente'), isNull);
  });

  test('kernelOriginOf tells distro, mainline and rc apart', () {
    expect(kernelOriginOf('7.0.0-48-generic'), KernelOrigin.distro);
    expect(kernelOriginOf('7.4.0-070400-generic'), KernelOrigin.mainline);
    expect(kernelOriginOf('7.4.0-070400rc6-generic'), KernelOrigin.rc);
    expect(kernelOriginOf('7.4.0-rc6'), KernelOrigin.rc);
    expect(kernelOriginOf('6.18.44-fc-v1422'), KernelOrigin.distro);
  });

  test('KernelProbe reads release, PSI and sched_ext from the given roots', () {
    final root = Directory.systemTemp.createTempSync('bp-kernel');
    addTearDown(() => root.deleteSync(recursive: true));
    final proc = '${root.path}/proc';
    final sys = '${root.path}/sys';
    Directory('$proc/sys/kernel').createSync(recursive: true);
    Directory('$proc/pressure').createSync(recursive: true);
    Directory('$sys/kernel/sched_ext/root').createSync(recursive: true);
    File(
      '$proc/sys/kernel/osrelease',
    ).writeAsStringSync('7.4.0-070400rc6-generic\n');
    File(
      '$proc/pressure/cpu',
    ).writeAsStringSync('some avg10=3.00 avg60=0 avg300=0 total=1\n');
    File('$proc/pressure/memory').writeAsStringSync(
      'some avg10=0.00 avg60=0 avg300=0 total=0\n'
      'full avg10=0.00 avg60=0 avg300=0 total=0\n',
    );
    File('$sys/kernel/sched_ext/state').writeAsStringSync('enabled\n');
    File('$sys/kernel/sched_ext/root/ops').writeAsStringSync('lavd\n');

    final k = KernelProbe(procRoot: proc, sysRoot: sys).readSync();
    expect(k.release, '7.4.0-070400rc6-generic');
    expect(k.origin, KernelOrigin.rc);
    expect(k.cpu!.some, 3);
    expect(k.memory!.full, 0);
    expect(k.io, isNull);
    expect(k.schedExt, 'lavd');

    File('$sys/kernel/sched_ext/state').writeAsStringSync('disabled\n');
    expect(KernelProbe(procRoot: proc, sysRoot: sys).readSync().schedExt, '');
    expect(
      KernelProbe(
        procRoot: proc,
        sysRoot: '${root.path}/none',
      ).readSync().schedExt,
      isNull,
    );
  });

  test('the snapshot says a test kernel gets no security updates', () {
    final lines = kernelLines(
      const KernelFacts(
        release: '7.4.0-070400rc6-generic',
        cpu: Pressure(some: 1.5),
        schedExt: '',
      ),
    );
    expect(lines.first, contains('senza aggiornamenti di sicurezza'));
    expect(lines, contains(startsWith('Attesa della CPU: 1,5 %')));
    expect(lines.last, contains('EEVDF'));
  });
}
