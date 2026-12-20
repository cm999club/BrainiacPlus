import 'package:brainiac_plus/core/project_recipes/name_from_idea.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the words that say what the project is about, two at most', () {
    expect(
      nameFromIdea(
        'Un sito per la mia pasticceria con il menu e le prenotazioni',
      ),
      'pasticceria_menu',
    );
    expect(
      nameFromIdea('un bot Telegram che mi ricorda le bollette'),
      'telegram_bollette',
    );
    expect(
      nameFromIdea("un'app per il telefono che tiene i conti di casa"),
      'conti_casa',
    );
    expect(
      nameFromIdea('un sito vetrina per il mio studio di tatuaggi'),
      'studio_tatuaggi',
    );
    expect(nameFromIdea('A small game about space cats'), 'space_cats');
  });

  test('accents fold, and the name is a valid folder', () {
    expect(nameFromIdea('Il menù del caffè'), 'menu_caffe');
    expect(nameFromIdea('2048 clone'), 'p_2048_clone');
  });

  test('nothing to name it after: null, the user writes it', () {
    expect(nameFromIdea(''), isNull);
    expect(nameFromIdea('un sito per me'), isNull);
    expect(nameFromIdea('una app'), isNull);
  });
}
