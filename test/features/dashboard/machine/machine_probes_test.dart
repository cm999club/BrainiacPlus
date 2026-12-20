import 'dart:io';

import 'package:brainiac_plus/features/dashboard/machine/disk_io_probe.dart';
import 'package:brainiac_plus/features/dashboard/machine/disk_security.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/dashboard/machine/process_risk.dart';
import 'package:brainiac_plus/features/dashboard/machine/swap_probe.dart';
import 'package:flutter_test/flutter_test.dart';

/// The fdinfo of a real amdgpu client on this machine (trimmed): note the
/// resident figure larger than the card itself.
const _gnomeShell = '''
pos:	0
flags:	0100002
drm-driver:	amdgpu
drm-client-id:	123
drm-pdev:	0000:03:00.0
drm-total-vram:	643144 KiB
drm-shared-vram:	251592 KiB
drm-resident-vram:	33822200 KiB
drm-total-gtt:	2 MiB
drm-memory-vram:	33822200 KiB
amd-requested-vram:	643144 KiB
''';

void main() {
  group('memoria video per processo', () {
    test('conta quello che il client ha allocato, non i buffer che vede: '
        'gnome-shell «teneva» 33,8 GB di una scheda da 32', () {
      final c = DrmClient.parse(_gnomeShell)!;
      expect(c.clientId, '123');
      expect(c.pdev, '0000:03:00.0');
      expect(c.vramKib, 643144);
      expect(c.gttKib, 2048);
    });

    test('un fd che non è della GPU non è un client', () {
      expect(DrmClient.parse('pos:\t0\nflags:\t0100000\n'), isNull);
    });

    test('lo stesso client aperto su più fd si conta una volta', () {
      const a = DrmClient(clientId: '7', pdev: 'p', vramKib: 100, gttKib: 1);
      const b = DrmClient(clientId: '8', pdev: 'p', vramKib: 50, gttKib: 0);
      final sums = sumClients([a, a, b]);
      expect(sums.single.vramKib, 150);
    });

    test('sull\'albero di /proc: processo, scheda per indirizzo PCI, più '
        'grande prima', () {
      final root = Directory.systemTemp.createTempSync('gpu_proc');
      addTearDown(() => root.deleteSync(recursive: true));
      final proc = Directory('${root.path}/proc')..createSync();
      final drm = Directory('${root.path}/drm')..createSync();
      // card1 → 0000:03:00.0
      Directory(
        '${root.path}/devices/0000:03:00.0',
      ).createSync(recursive: true);
      Directory('${drm.path}/card1').createSync();
      Link(
        '${drm.path}/card1/device',
      ).createSync('${root.path}/devices/0000:03:00.0');

      void process(int pid, String name, int vramKib) {
        final dir = Directory('${proc.path}/$pid')..createSync();
        File('${dir.path}/comm').writeAsStringSync('$name\n');
        File('${dir.path}/cmdline').writeAsStringSync('/usr/bin/$name\u0000-x');
        Directory('${dir.path}/fd').createSync();
        Directory('${dir.path}/fdinfo').createSync();
        Link('${dir.path}/fd/5').createSync('/dev/dri/renderD128');
        Link('${dir.path}/fd/6').createSync('/home/me/file.txt');
        File('${dir.path}/fdinfo/5').writeAsStringSync(
          'drm-client-id:\t$pid\ndrm-pdev:\t0000:03:00.0\n'
          'drm-total-vram:\t$vramKib KiB\n',
        );
        File('${dir.path}/fdinfo/6').writeAsStringSync('pos:\t0\n');
      }

      process(10, 'gnome-shell', 643144);
      process(20, 'llama-server', 23984980);

      final usage = GpuProcessProbe.scan(proc.path, drm.path);
      expect(usage.map((u) => u.name), ['llama-server', 'gnome-shell']);
      expect(usage.first.card, 'card1');
      expect(usage.first.vramBytes, 23984980 * 1024);
      expect(usage.first.command, '/usr/bin/llama-server -x');
    });
  });

  group('swap per processo', () {
    test('nome e VmSwap; un thread del kernel o niente in swap non conta', () {
      final u = parseSwapStatus(
        42,
        'Name:\tjava\nState:\tS\nVmSwap:\t  303104 kB\n',
      )!;
      expect(u.name, 'java');
      expect(u.swapKb, 303104);
      expect(parseSwapStatus(2, 'Name:\tkthreadd\n'), isNull);
      expect(parseSwapStatus(3, 'Name:\tbash\nVmSwap:\t0 kB\n'), isNull);
    });
  });

  group('I/O dei dischi', () {
    const before = '''
 259       0 nvme0n1 1000 0 2000 0 500 0 4000 0 0 10000 0 0 0 0 0 0 0
 259       1 nvme0n1p1 10 0 20 0 5 0 40 0 0 100 0 0 0 0 0 0 0
   7       0 loop0 1 0 2 0 0 0 0 0 0 0 0 0 0 0 0 0 0
''';
    const after = '''
 259       0 nvme0n1 1100 0 4048 0 600 0 6048 0 0 10500 0 0 0 0 0 0 0
''';

    test('solo i dischi interi: le partizioni ripetono il loro disco', () {
      expect(parseDiskstats(before).map((d) => d.device), ['nvme0n1']);
    });

    test('settori da 512 byte al secondo, e quanto è stato occupato', () {
      final rates = diskRates(
        parseDiskstats(before),
        parseDiskstats(after),
        const Duration(seconds: 2),
      );
      final r = rates.single;
      expect(r.readBytesPerSecond, 2048 * 512 / 2);
      expect(r.writeBytesPerSecond, 2048 * 512 / 2);
      expect(r.busyPercent, 25);
    });
  });

  group('segnali di rischio dei processi', () {
    test('eseguibile cancellato, cartella temporanea, nome da miner', () {
      expect(
        riskSignals(name: 'chrome', exe: '/opt/google/chrome/chrome (deleted)'),
        [RiskSignal.deletedExecutable],
      );
      expect(riskSignals(name: 'x', exe: '/dev/shm/x'), [
        RiskSignal.runsFromTemp,
      ]);
      expect(riskSignals(name: 'xmrig', exe: null), [RiskSignal.minerName]);
      expect(riskSignals(name: 'bash', exe: '/usr/bin/bash'), isEmpty);
    });

    test('la spiegazione innocente più probabile accompagna il segnale', () {
      expect(
        riskHint([RiskSignal.runsFromTemp], '/tmp/.mount_artcrX/launch'),
        contains('AppImage'),
      );
      expect(
        riskHint([RiskSignal.deletedExecutable], '/opt/x (deleted)'),
        contains('aggiornamento'),
      );
      expect(riskHint([RiskSignal.minerName], '/tmp/xmrig'), isNull);
    });

    test('trenta Chrome con lo stesso segnale sono una riga, e un miner '
        'viene prima di tutti', () {
      final grouped = groupRisks([
        for (var i = 0; i < 30; i++)
          ProcessRisk(
            pid: i,
            name: 'chrome',
            signals: const [RiskSignal.deletedExecutable],
          ),
        const ProcessRisk(
          pid: 99,
          name: 'xmrig',
          signals: [RiskSignal.minerName],
        ),
      ]);
      expect(grouped.map((g) => (g.name, g.count)), [
        ('xmrig', 1),
        ('chrome', 30),
      ]);
    });
  });

  group('sicurezza dei dischi', () {
    const lsblk = '''
{"blockdevices": [
  {"name":"nvme0n1","type":"disk","fstype":null,"mountpoint":null,
   "children":[
     {"name":"nvme0n1p1","type":"part","fstype":"vfat","mountpoint":"/boot/efi"},
     {"name":"nvme0n1p3","type":"part","fstype":"crypto_LUKS","mountpoint":null,
      "children":[
        {"name":"dm_crypt-0","type":"crypt","fstype":"LVM2_member","mountpoint":null,
         "children":[{"name":"ubuntu--vg-ubuntu--lv","type":"lvm","fstype":"ext4","mountpoint":"/"}]}
      ]}
   ]}
]}''';
    const mounts = '''
/dev/mapper/ubuntu--vg-ubuntu--lv / ext4 rw,relatime 0 0
/dev/nvme0n1p1 /boot/efi vfat rw,relatime 0 0
tmpfs /tmp tmpfs rw,nosuid,nodev 0 0
tmpfs /dev/shm tmpfs rw,nosuid,nodev,noexec 0 0
proc /proc proc rw 0 0
''';

    test('cifrato se sotto c\'è un device crypt, a qualunque profondità', () {
      final enc = encryptedMounts(lsblk);
      expect(enc['/'], isTrue);
      expect(enc['/boot/efi'], isFalse);
    });

    test('solo i mount che contano, con le loro opzioni', () {
      final m = mountSecurity(mounts, encryptedMounts(lsblk));
      expect(m.map((x) => x.mountPoint), [
        '/',
        '/boot/efi',
        '/tmp',
        '/dev/shm',
      ]);
      final tmp = m.firstWhere((x) => x.mountPoint == '/tmp');
      expect((tmp.nosuid, tmp.nodev, tmp.noexec), (true, true, false));
      expect(m.first.encrypted, isTrue);
    });

    test('un lsblk illeggibile non è un\'eccezione, è «non so»', () {
      expect(encryptedMounts('not json'), isEmpty);
    });
  });
}
