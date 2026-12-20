// The machine strip's words (spec 2026-11-20-images-settings, «Layout»):
// what this machine is and what its GPU holds now, on one line, and a value
// that could not be read says so instead of a guess.
import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'machine_fixtures.dart';

void main() {
  group('machineLine', () {
    test('this machine with DS4 holding 22,2 GB', () {
      expect(
        machineLine(r9700, nowDs4At22, 1870 * gib),
        'Questa macchina: Ubuntu 26.04 · Radeon AI PRO R9700, 31,9 GB, '
        'ROCm 7.2 · libera adesso 8,9 GB (DS4 ne tiene 22,2) · RAM 121 GB · '
        'disco 1,8 TB liberi',
      );
    });

    test('a free GPU says what is free, and no holder', () {
      final line = machineLine(r9700, nowFree, 1870 * gib);
      expect(line, contains('libera adesso 31,3 GB'));
      expect(line, isNot(contains('(')));
    });

    test('nothing read: each value says so, never a guess', () {
      expect(
        machineLine(
          const MachineProfile(os: MachineOs.linux, accels: {Accel.cpu}),
          null,
          null,
        ),
        'Questa macchina: sistema non letto · nessuna scheda video · '
        'RAM non letta · disco: spazio non letto',
      );
    });

    // While the profile is still being read the card is not «nessuna»: that
    // would be a guess.
    test('no profile yet: the card is not read, not missing', () {
      expect(
        machineLine(null, null, null),
        'Questa macchina: sistema non letto · scheda video non letta · '
        'RAM non letta · disco: spazio non letto',
      );
    });

    test('the GPU of this moment unread: «libera adesso: non letta»', () {
      expect(
        machineLine(r9700, null, 1870 * gib),
        contains('ROCm 7.2 · libera adesso: non letta · RAM 121 GB'),
      );
    });

    test('a holder without bytes: who holds it, without a number', () {
      const now = GpuNow(
        totalBytes: 34208743424,
        usedBytes: 24652441190,
        holder: GpuHolder(kind: HolderKind.qwen, label: 'Qwen'),
      );
      expect(
        machineLine(r9700, now, 1870 * gib),
        contains('libera adesso 8,9 GB (la tiene Qwen)'),
      );
    });

    test('an iGPU: the shared memory it may use, no «libera adesso»', () {
      final line = machineLine(apuOnly, null, null);
      expect(line, contains('Radeon Graphics, fino a 16,0 GB condivisi'));
      expect(line, isNot(contains('libera adesso')));
    });

    test('an accelerator not read: the card and its memory only', () {
      expect(
        machineLine(
          const MachineProfile(
            os: MachineOs.linux,
            osLabel: 'Ubuntu 26.04',
            gpu: MachineGpu(
              maker: GpuMaker.amd,
              name: 'AMD Radeon AI PRO R9700',
              vramBytes: 34208743424,
            ),
            accels: {Accel.cpu},
            ramBytes: 130144546816,
          ),
          null,
          12 * gib,
        ),
        'Questa macchina: Ubuntu 26.04 · Radeon AI PRO R9700, 31,9 GB · '
        'libera adesso: non letta · RAM 121 GB · disco 12 GB liberi',
      );
    });
  });

  group('noGpuLine', () {
    test('no video card: readers on the CPU, no image making', () {
      expect(
        noGpuLine(noGpu),
        'Nessuna scheda video: i lettori girano sulla CPU, lenti; per creare '
        'immagini serve una GPU.',
      );
      expect(noGpuLine(apuOnly), isNull);
    });

    test('a usable GPU, or a profile not read yet: nothing to say', () {
      expect(noGpuLine(r9700), isNull);
      expect(noGpuLine(nvidia8), isNull);
      expect(noGpuLine(null), isNull);
    });
  });
}
