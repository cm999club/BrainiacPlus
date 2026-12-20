import 'package:brainiac_plus/features/workspace3d/widgets/rooms_overview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('le card: più grandi che si può con tutte le stanze sullo schermo', () {
    // Una stanza sola prende tutta la larghezza che l'altezza le lascia.
    expect(overviewColumns(1, 1400, 1100), 1);
    expect(overviewColumns(1, 1400, 700), 2);
    // Quattro stanze in 1400 × 730: due righe da tre.
    expect(overviewColumns(4, 1400, 730), 3);
    expect(overviewColumns(2, 1400, 730), 2);
    // Tante stanze non ci stanno: quante ne entrano in larghezza, e si
    // scorre.
    expect(overviewColumns(24, 1400, 730), 5);
    expect(overviewColumns(24, 500, 730), 1);
    // Misure non ancora note non rompono niente.
    expect(overviewColumns(0, 1400, 730), 1);
    expect(overviewColumns(3, 0, 0), 1);
  });
}
