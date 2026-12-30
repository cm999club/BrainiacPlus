import 'package:brainiac_plus/core/project_recipes/name_from_idea.dart';
import 'package:brainiac_plus/core/project_recipes/slug.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('what the project is about, as a person would write it', () {
    const names = {
      'un reel su come faccio il pane in casa': 'Pane in casa',
      'un sito vetrina per il mio studio di tatuaggi': 'Studio di tatuaggi',
      'un sito animato per la mia torrefazione': 'Torrefazione',
      'Un sito per la mia pasticceria': 'Pasticceria',
      "un'app per il telefono che tiene i conti di casa": 'Conti di casa',
      'un bot Telegram che mi ricorda le bollette tre giorni prima': 'Bollette',
      'un bot telegram che prende le prenotazioni': 'Prenotazioni',
      'un bot che risponde ai clienti del bar': 'Clienti del bar',
      "un'app che calcola le tasse": 'Tasse',
      'a bot that sends birthday wishes': 'Birthday wishes',
      'un bot que avisa de las citas': 'Citas',
      'una locandina per la festa del quartiere': 'Festa del quartiere',
      'un logo per lo studio Lume': 'Studio Lume',
      'un preventivo per il tetto di casa': 'Tetto di casa',
      'A small game about space cats': 'Space cats',
      'cinque errori da evitare': 'Cinque errori',
      '2048 clone': '2048 clone',
    };
    for (final MapEntry(:key, :value) in names.entries) {
      expect(titleFromIdea(key), value, reason: key);
    }
  });

  test('two words with a stop or many others between them stand alone', () {
    expect(titleFromIdea('la pasticceria, menu e orari'), 'Pasticceria menu');
    expect(
      titleFromIdea('Un sito per la mia pasticceria, quella con il menu'),
      isNot(contains(',')),
    );
  });

  test('accents stay in the name and fold in its folder', () {
    expect(titleFromIdea('Il menù del caffè'), 'Menù del caffè');
    expect(slugifyProjectName('Menù del caffè'), 'menu_del_caffe');
  });

  test('nothing to name it after: null', () {
    for (final idea in ['', 'un sito per me', 'una app', 'un reel']) {
      expect(titleFromIdea(idea), isNull, reason: idea);
    }
  });
}
