import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/guide/room_guide.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_views.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/edit_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  RoomMoment moment({
    bool loading = false,
    ReadOnlyReason? readOnly,
    int objects = 0,
    int stations = 0,
    String? selected,
    bool selectedIsStation = false,
    String? card,
    int picked = 0,
  }) => (
    loading: loading,
    readOnly: readOnly,
    objects: objects,
    stations: stations,
    selected: selected,
    selectedIsStation: selectedIsStation,
    card: card,
    picked: picked,
  );

  group('roomHint', () {
    test('ogni combinazione dà due frasi non vuote, la corta entro 70 '
        'caratteri', () {
      const longName =
          'Un agente con un nome lunghissimo che non finisce più davvero';
      for (final loading in [false, true]) {
        for (final readOnly in [null, ...ReadOnlyReason.values]) {
          for (final objects in [0, 1]) {
            for (final stations in [0, 1]) {
              for (final selected in [null, 'Cubo 2', longName]) {
                for (final isStation in [false, true]) {
                  for (final card in [null, 'Revisore', longName]) {
                    final m = moment(
                      loading: loading,
                      readOnly: readOnly,
                      objects: objects,
                      stations: stations,
                      selected: selected,
                      selectedIsStation: isStation,
                      card: card,
                    );
                    final h = roomHint(m);
                    expect(h.short.trim(), isNotEmpty, reason: '$m');
                    expect(h.full.trim(), isNotEmpty, reason: '$m');
                    expect(
                      h.short.length,
                      lessThanOrEqualTo(70),
                      reason: '$m → «${h.short}»',
                    );
                  }
                }
              }
            }
          }
        }
      }
    });

    test('le frasi di ogni stato', () {
      expect(roomHint(moment(loading: true)).full, 'Carico la stanza…');
      expect(
        roomHint(moment(readOnly: ReadOnlyReason.newerSchema)).full,
        readOnlyWords(ReadOnlyReason.newerSchema),
      );
      expect(
        roomHint(moment()).full,
        'Stanza vuota: metti una postazione o un oggetto dal Catalogo',
      );
      expect(
        roomHint(moment(objects: 2, stations: 1)).full,
        'Tocca un agente per la sua Scheda · tocca un oggetto per spostarlo · '
        '$kPickMoreWords',
      );
      expect(
        roomHint(moment(objects: 2)).full,
        'Tocca un oggetto per sceglierlo, trascinalo per spostarlo · '
        '$kPickMoreWords',
      );
      expect(
        roomHint(moment(objects: 2, selected: 'Cubo 2')).full,
        '«Cubo 2» scelto: trascinalo, o Maiusc e le frecce · Fatto per '
        'lasciarlo',
      );
      expect(
        roomHint(moment(objects: 2, stations: 1, card: 'Revisore')).full,
        'Scheda di «Revisore» aperta · Esc la chiude',
      );
    });

    test('caricare vince su tutto, poi la sola lettura, poi la Scheda, poi '
        'la scelta', () {
      final all = moment(
        loading: true,
        readOnly: ReadOnlyReason.symlink,
        objects: 1,
        stations: 1,
        selected: 'Cubo',
        card: 'Revisore',
      );
      expect(roomHint(all).full, 'Carico la stanza…');
      expect(
        roomHint(
          moment(
            readOnly: ReadOnlyReason.symlink,
            objects: 1,
            selected: 'Cubo',
            card: 'Revisore',
          ),
        ).full,
        readOnlyWords(ReadOnlyReason.symlink),
      );
      expect(
        roomHint(moment(objects: 1, selected: 'Cubo', card: 'Revisore')).full,
        contains('Scheda di «Revisore»'),
      );
    });

    test('più oggetti scelti: cosa fare col gruppo, mai «trascinalo»; senza '
        'scelta il suggerimento intero dice come sceglierne più d\'uno', () {
      for (final n in [2, 12]) {
        final h = roomHint(moment(objects: 20, picked: n));
        expect(h.short, startsWith('$n oggetti scelti'));
        expect(h.short.length, lessThanOrEqualTo(70));
        expect(h.full, contains('«Duplica ($n)»'));
        expect(h.full, contains('«Salva come arredo…»'));
        expect(h.full, isNot(contains('trascina')));
      }
      for (final stations in [0, 1]) {
        final h = roomHint(moment(objects: 3, stations: stations));
        expect(h.full, contains('Maiusc+clic'));
        expect(h.full, contains('«Aggiungi alla scelta»'));
      }
    });

    test('una postazione scelta si sposta al femminile, col suo agente', () {
      final h = roomHint(
        moment(
          objects: 1,
          stations: 1,
          selected: 'Revisore',
          selectedIsStation: true,
        ),
      );
      expect(h.full, contains('«Revisore»'));
      expect(h.full, contains('trascinala'));
    });

    test('una modifica sconosciuta: la sua causa, le sue parole', () {
      expect(
        readOnlyWords(ReadOnlyReason.newerOp),
        'La stanza contiene modifiche fatte da una versione più nuova di '
        'BrainiacPlus. Qui la mostro vuota e non salvo niente, così non si '
        'perde nulla: aggiorna l\'app per rivederla.',
      );
      expect(ReadOnlyReason.values, hasLength(5));
      // La precedenza: symlink, newerSchema, newerOp, unmovable, unreadable.
      expect(ReadOnlyReason.values, [
        ReadOnlyReason.symlink,
        ReadOnlyReason.newerSchema,
        ReadOnlyReason.newerOp,
        ReadOnlyReason.unmovable,
        ReadOnlyReason.unreadable,
      ]);
    });

    test('ogni causa della sola lettura ha le sue parole', () {
      final words = {for (final r in ReadOnlyReason.values) readOnlyWords(r)};
      expect(words, hasLength(ReadOnlyReason.values.length));
      for (final w in words) {
        expect(w, isNotEmpty);
      }
    });
  });

  test('withNames: gli id fra caporali diventano i nomi', () {
    expect(
      withNames('«cubo-2»: si compenetra con «postazione»', {
        'cubo-2': 'Cubo 2',
        'postazione': 'Revisore',
      }),
      '«Cubo 2»: si compenetra con «Revisore»',
    );
    // Un id senza nome resta com'è.
    expect(withNames('«fantasma» non c\'è', {}), '«fantasma» non c\'è');
  });

  group('undoWords', () {
    final cube = SceneEntity(
      id: 'cubo-2',
      name: 'Cubo 2',
      components: const [
        Placement(pos: Vec3(1, 0.25, 1)),
        Shape(),
      ],
    );

    test('per ognuno dei quattro tipi di op', () {
      expect(
        undoWords(
          const SetComponent('cubo-2', Placement(pos: Vec3(2, 0.25, 1))),
          'Cubo 2',
        ),
        'Annullato lo spostamento di «Cubo 2».',
      );
      expect(
        undoWords(AddEntity(cube), 'Cubo 2'),
        'Annullata l\'aggiunta di «Cubo 2».',
      );
      expect(
        undoWords(const RemoveEntity('cubo-2'), 'Cubo 2'),
        'Annullato: «Cubo 2» è di nuovo nella stanza.',
      );
      expect(
        undoWords(
          const RemoveComponent('cubo-2', DataBinding.kindName),
          'Cubo 2',
        ),
        'Annullato lo scollegamento di «Cubo 2».',
      );
    });

    test('ogni frase finisce col punto e nomina l\'oggetto', () {
      final ops = <SceneOp>[
        AddEntity(cube),
        const RemoveEntity('cubo-2'),
        const SetComponent('cubo-2', Placement()),
        const SetComponent('cubo-2', Finish(token: HudToken.violet)),
        const SetComponent('cubo-2', Label3d('Libri')),
        const SetComponent(
          'cubo-2',
          DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.emissive,
          ),
        ),
        const RemoveComponent('cubo-2', Label3d.kindName),
        const RemoveComponent('cubo-2', Finish.kindName),
      ];
      for (final op in ops) {
        final w = undoWords(op, 'Cubo 2');
        expect(w, contains('«Cubo 2»'), reason: '$op');
        expect(w, endsWith('.'), reason: '$op');
        final what = undoWhat(op, 'Cubo 2');
        expect(what, contains('«Cubo 2»'), reason: '$op');
      }
      expect(
        undoWhat(const SetComponent('cubo-2', Placement()), 'Cubo 2'),
        'spostamento di «Cubo 2»',
      );
    });

    test('un AddEntity su un oggetto che c\'era già è un nome nuovo', () {
      final renamed = SceneEntity(
        id: 'cubo-2',
        name: 'Libri',
        components: cube.components.values,
      );
      expect(
        undoWhat(AddEntity(renamed), 'Libri', was: 'Cubo 2'),
        'nome nuovo di «Libri»',
      );
      expect(
        undoWords(AddEntity(renamed), 'Libri', was: 'Cubo 2'),
        'Annullato il nome nuovo: si chiama di nuovo «Cubo 2».',
      );
      // Senza nome di prima resta un'aggiunta.
      expect(
        undoWords(AddEntity(renamed), 'Libri'),
        'Annullata l\'aggiunta di «Libri».',
      );
    });

    test('un lotto si annulla in un passo, con la sua etichetta', () {
      final two = GroupOp('Duplica 2 oggetti', [
        AddEntity(cube),
        const RemoveEntity('altro'),
      ]);
      expect(
        undoWords(two, ''),
        'Annullato in un passo: «Duplica 2 oggetti» (2 modifiche).',
      );
      expect(undoWhat(two, ''), '«Duplica 2 oggetti» in un passo, 2 modifiche');
      final one = GroupOp('Svuota la stanza', [const RemoveEntity('a')]);
      expect(
        undoWords(one, ''),
        'Annullato in un passo: «Svuota la stanza» (1 modifica).',
      );
    });

    test('rename: un nome nuovo, col nome di prima', () {
      expect(
        undoWords(const RenameEntity('cubo', 'Faro'), 'Faro', was: 'Cubo'),
        'Annullato il nome nuovo: si chiama di nuovo «Cubo».',
      );
      expect(
        undoWhat(const RenameEntity('cubo', 'Faro'), 'Faro', was: 'Cubo'),
        'nome nuovo di «Faro»',
      );
      // Senza il nome di prima dice comunque cosa annulla.
      expect(
        undoWords(const RenameEntity('cubo', 'Faro'), 'Faro'),
        'Annullato il nome nuovo di «Faro».',
      );
    });
  });

  test('«Disponi l\'ufficio…»: la domanda e chi resta fuori', () {
    expect(arrangeQuestion(4, 'rete7'), 'Mettere 4 postazioni per «rete7»?');
    expect(arrangeQuestion(1, 'rete7'), 'Mettere 1 postazione per «rete7»?');
    // Il pulsante e la frase per Orca allo stesso numero della domanda.
    expect(arrangeConfirmWord(1), 'Metti la postazione');
    expect(arrangeConfirmWord(4), 'Metti le postazioni');
    expect(kDecisionKeysWords, 'Invio mette, Esc annulla.');
    expect(arrangeSeenWords(1), 'La vedi in trasparenza.');
    expect(arrangeSeenWords(4), 'Le vedi in trasparenza.');
    expect(
      arrangeLeftWords(seated: 0, unreadable: 0, overCap: 0, noSpot: 0),
      isNull,
    );
    expect(
      arrangeLeftWords(seated: 1, unreadable: 2, overCap: 3, noSpot: 1),
      'Restano fuori: 1 ha già una postazione, 2 non si leggono, 3 oltre il '
      'tetto di 12 postazioni, 1 senza un posto libero.',
    );
  });

  test('un esito che si spegne dopo 6 secondi', () {
    expect(kStatusFade, const Duration(seconds: 6));
  });

  testWidgets('la barra di «Disponi l\'ufficio…» con una postazione dice '
      '«Metti la postazione»', (tester) async {
    Widget bar(int n) => MaterialApp(
      home: Scaffold(
        body: ArrangeBar(
          question: arrangeQuestion(n, 'x'),
          count: n,
          onConfirm: () {},
          onCancel: () {},
        ),
      ),
    );
    await tester.pumpWidget(bar(1));
    expect(find.text('Metti la postazione'), findsOneWidget);
    await tester.pumpWidget(bar(3));
    expect(find.text('Metti le postazioni'), findsOneWidget);
  });

  // Task 8 (O2-follow): le parole delle viste salvate, da una tabella sola.
  test('le viste raggiunte, la postazione, la stanza senza postazioni', () {
    expect(viewReachedWords(RoomView.entrance), 'Vista: ingresso.');
    expect(viewReachedWords(RoomView.overhead), 'Vista: dall\'alto.');
    expect(viewReachedWords(RoomView.core), 'Vista: il Core.');
    expect(stationReachedWords('Gameplay'), 'Vista: postazione di Gameplay.');
    expect(stationViewItemWords('Gameplay'), 'Postazione di Gameplay');
    expect(kNoStationsWords, 'Nessuna postazione nella stanza.');
    expect(kViewKeysWords, contains('1 Ingresso'));
    expect(kViewKeysWords, contains('4 la postazione successiva'));
  });

  test('le parole dei dialoghi: una tabella sola', () {
    expect(kRoomCancel, 'Annulla');
    expect(kMyCatalog, '«Il mio catalogo»');
    expect(undoHint(), 'Ctrl+Z la riporta com\'era.');
    expect(undoHint(plural: true), 'Ctrl+Z li rimette.');
    expect(dialogOpenWords('Avvisi'), 'Avvisi. Esc chiude.');
    expect(
      dialogOpenWords('Svuotare la stanza?'),
      'Svuotare la stanza? Esc chiude.',
    );
    expect(chosenWords('viola'), 'Scelto: viola.');
    expect(chosenWords('Si illumina.'), 'Scelto: Si illumina.');
  });

  test('le conferme: una domanda, cosa succede e fin dove si rimedia', () {
    expect(kClearRoomQuestion, 'Svuotare la stanza?');
    expect(
      clearRoomBody(3),
      'Tolgo 3 oggetti; le postazioni restano. Ctrl+Z li rimette tutti, '
      'finché non chiudi la stanza.',
    );
    expect(clearRoomBody(1), startsWith('Tolgo 1 oggetto;'));
    expect(stopQuestion('Revisore'), 'Fermare «Revisore»?');
    expect(
      stopBody('Rifai il menu', writes: true),
      endsWith(
        'I file già scritti restano: «Rimetti i file» li riporta com\'erano.',
      ),
    );
    expect(
      stopBody('Leggi', writes: false),
      endsWith('Indaga soltanto: non ha scritto file.'),
    );
    expect(stoppedWords('Revisore'), 'Fermo «Revisore».');
    expect(kRestoreQuestion, 'Rimettere i file com\'erano?');
    expect(restoredWords(1), 'Rimesso 1 file com\'era.');
    expect(restoredWords(3), 'Rimessi 3 file com\'erano.');
    expect(
      restorePartialWords(2, 14, 'lib/a.dart', fileErrorWords(13)),
      'Rimessi 2 file su 14: «lib/a.dart» non si scrive (non hai il '
      'permesso).',
    );
    expect(fileErrorWords(28), 'il disco è pieno');
    expect(fileErrorWords(null), 'errore del disco');
    expect(moreFilesWords(4), 'e altri 4');
    expect(kLetGoQuestion, 'Lasciare stare il compito?');
    expect(letGoBody('Fisica'), endsWith('resta solo «Riprova», da capo.'));
    expect(
      letGoBody('Fisica', lost: 'scritto'),
      endsWith('La risposta che hai scritto va persa.'),
    );
    // «Annulla» vuol dire solo «chiudi senza fare niente».
    for (final words in [
      clearRoomBody(2),
      stopBody('x', writes: true),
      restoreBody(2),
      letGoBody('x', lost: 'scelto'),
    ]) {
      expect(words, isNot(contains('Annull')));
    }
  });
}
