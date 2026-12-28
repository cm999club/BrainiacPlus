import 'package:brainiac_plus/core/services/spoken_words.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final noise in [
    '[Musica]',
    ' [Musica] [Musica]\n',
    '[Applausi]',
    '[BLANK_AUDIO]',
    '(musica di sottofondo)',
    '*ride*',
    '♪ ♪',
    '[音乐]',
    '...',
    '',
    "Sottotitoli creati dalla comunità Amara.org",
    'Sottotitoli e revisione a cura di QTSS',
  ]) {
    test('«${noise.trim()}» is nobody speaking', () {
      expect(spokenWords(noise), isNull);
    });
  }

  test('what was said stays as it was said', () {
    for (final words in [
      'Crea un progetto per la musica',
      'Musica!',
      'Perché è così?',
      'Metti i sottotitoli al video',
      'Il totale (IVA inclusa) è 12',
      '打开项目',
    ]) {
      expect(spokenWords(words), words);
    }
  });

  test('a noise around the words goes, the words stay', () {
    expect(spokenWords('[Musica] apri la chat'), 'apri la chat');
    expect(spokenWords('♪ apri [tosse] la chat ♪'), 'apri la chat');
  });
}
