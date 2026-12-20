import 'package:brainiac_plus/features/dashboard/controllers/storage_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un mount come lo consegna `df`: le taglie sono stringhe («200G»), le
/// percentuali interi.
MountPoint _mount(String path, int percent, {int sizeGB = 100}) => MountPoint(
  device: '/dev/fake',
  fsType: 'ext4',
  size: '${sizeGB}G',
  used: '${(sizeGB * percent / 100).round()}G',
  available: '${(sizeGB * (100 - percent) / 100).round()}G',
  percentage: percent,
  mountPoint: path,
);

void main() {
  group('StorageOverview — il disco messo peggio, non la media', () {
    test('un mount pieno non si nasconde dietro uno vuoto', () {
      // Il difetto: la media di percentuali. Una root al 97% e un disco
      // grande vuoto facevano «49%» — cioè il numero che nasconde proprio
      // il problema per cui si guarda questa schermata.
      final overview = StorageOverview.fromMountPoints([
        _mount('/', 97, sizeGB: 200),
        _mount('/mnt/archivio', 2, sizeGB: 4000),
      ]);

      expect(overview.worstPercentage, 97);
      expect(overview.worstMount, '/');
      // I totali restano somme vere: quelle sì che si sommano.
      expect(overview.totalGB, 4200);
    });

    test('con un solo disco il peggiore è quello', () {
      final overview = StorageOverview.fromMountPoints([_mount('/', 61)]);
      expect(overview.worstPercentage, 61);
      expect(overview.worstMount, '/');
    });

    test('nessun disco montato non inventa una percentuale', () {
      final overview = StorageOverview.fromMountPoints([]);
      expect(overview.worstPercentage, 0);
      expect(overview.worstMount, isNull);
      expect(overview.totalGB, 0);
    });
  });
}
