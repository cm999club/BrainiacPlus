import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/publish_destination.dart';
import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/instagram_store.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/package_intent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/publish_ask.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart'
    show McpConfirmation;
import 'package:brainiac_plus/features/ai_assistant/services/browser_interaction.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_interactions.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_confirmations.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_approvals.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_instagram.dart';

void main() {
  late Directory project;
  late InteractionBroker broker;
  final records = <InteractionRecord>[];
  var dialogs = 0;

  setUp(() {
    project = Directory.systemTemp.createTempSync('approvals');
    broker = InteractionBroker()..addViewer();
    records.clear();
    dialogs = 0;
  });
  tearDown(() => project.deleteSync(recursive: true));

  Future<bool> fallbackMcp(String s, String t, String a) async {
    dialogs++;
    return true;
  }

  /// Answers the next pending request with [scope] once it appears.
  Future<void> answerNext(ApprovalScope scope) async {
    await Future<void>.delayed(Duration.zero);
    final r = broker.pending.single;
    broker.answer(r.id, InteractionAnswer(approval: scope));
  }

  group('ProjectApprovals', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('home'));
    tearDown(() => home.deleteSync(recursive: true));

    test('allow then read, per project, outside the project', () {
      final a = ProjectApprovals(home: home.path);
      expect(a.read(project.path), isEmpty);
      a.allow(project.path, 'mcp:gridcraft');
      a.allow(project.path, 'mcp:gridcraft');
      expect(a.read(project.path), {'mcp:gridcraft'});
      expect(a.read('/altro/progetto'), isEmpty);
      final file = File('${home.path}/.brainiac/approvals.json');
      expect(file.readAsStringSync(), contains('"schema":1'));
      // Niente nel progetto: lì l'agente (o un repo clonato) può scrivere.
      expect(Directory('${project.path}/.brainiac').existsSync(), isFalse);
    });

    test('a file inside the project is never read', () {
      Directory('${project.path}/.brainiac').createSync();
      File(
        '${project.path}/.brainiac/approvals.json',
      ).writeAsStringSync('{"schema":1,"always":["mcp:github"]}');
      expect(ProjectApprovals(home: home.path).read(project.path), isEmpty);
    });

    test('a garbage file reads as nothing', () {
      Directory('${home.path}/.brainiac').createSync();
      File('${home.path}/.brainiac/approvals.json').writeAsStringSync('{x');
      expect(ProjectApprovals(home: home.path).read(project.path), isEmpty);
    });
  });

  group('MCP', () {
    McpConfirmation confirm({String? path}) => mcpConfirmationVia(
      broker,
      projectPath: () => path,
      sessionKey: () => 'p::s',
      fallbackDialog: fallbackMcp,
      approvals: ProjectApprovals(home: project.path),
      onRecord: records.add,
    );

    test(
      'no chat on screen: the dialog asks, the broker is untouched',
      () async {
        broker.removeViewer();
        expect(
          await confirm(path: project.path)(
            'gridcraft',
            'mcp__gridcraft__x',
            '{}',
          ),
          isTrue,
        );
        expect(dialogs, 1);
        expect(broker.pending, isEmpty);
      },
    );

    test('«Sempre» is remembered for this project and server', () async {
      final c = confirm(path: project.path);
      final first = c('gridcraft', 'mcp__gridcraft__open_workbook', '{"a":1}');
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      expect(card.kind, InteractionKind.approval);
      expect(card.offerAlways, isTrue);
      expect(card.actionKind, 'mcp:gridcraft');
      expect(card.detail, '{"a":1}');
      expect(card.sessionId, 'p::s');
      expect(card.title, contains('open_workbook'));
      broker.answer(
        card.id,
        const InteractionAnswer(approval: ApprovalScope.project),
      );
      expect(await first, isTrue);
      expect(records.single.answer!.approval, ApprovalScope.project);

      expect(
        await c('gridcraft', 'mcp__gridcraft__save_workbook', '{}'),
        isTrue,
      );
      expect(broker.pending, isEmpty);
      // Un altro server chiede ancora.
      final other = c('photocraft', 'mcp__photocraft__doc_open', '{}');
      await answerNext(ApprovalScope.never);
      expect(await other, isFalse);
    });

    test('no active project: no «Sempre»', () async {
      final f = confirm()('gridcraft', 'mcp__gridcraft__x', '{}');
      await Future<void>.delayed(Duration.zero);
      expect(broker.pending.single.offerAlways, isFalse);
      broker.answer(
        broker.pending.single.id,
        const InteractionAnswer(approval: ApprovalScope.once),
      );
      expect(await f, isTrue);
    });

    test('a stopped run is a no', () async {
      final f = confirm(path: project.path)(
        'gridcraft',
        'mcp__gridcraft__x',
        '{}',
      );
      await Future<void>.delayed(Duration.zero);
      broker.cancelSession('p::s');
      expect(await f, isFalse);
    });
  });

  group('risky command', () {
    test('two answers only, the reason in the detail', () async {
      var fallback = 0;
      final c = riskyConfirmationVia(
        broker,
        sessionKey: () => 'p::s',
        fallbackDialog: (cmd, why) async {
          fallback++;
          return false;
        },
        onRecord: records.add,
      );
      final f = c('rm -rf build', 'cancella una cartella');
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      expect(card.offerAlways, isFalse);
      expect(card.title, contains('rm -rf build'));
      expect(card.detail, 'cancella una cartella');
      broker.answer(
        card.id,
        const InteractionAnswer(approval: ApprovalScope.once),
      );
      expect(await f, isTrue);
      expect(fallback, 0);
    });
  });

  group('a publish', () {
    PublishAsk ask({
      bool first = true,
      int commits = 3,
      RepoVisibility visibility = RepoVisibility.private,
    }) => PublishAsk(
      place: PublishPlace.host(
        GitServer.parse('git.example.com'),
        GitHostKind.gitlab,
      ),
      login: 'ada',
      repo: 'web/app',
      branch: 'main',
      commits: commits,
      first: first,
      visibility: visibility,
      command: 'git push -u origin main',
      reason: 'Tutto quello che parte, a parole.',
    );

    Future<bool> fallback(String command, String why) async {
      dialogs++;
      return command == 'git push -u origin main';
    }

    Future<InteractionRequest> cardFor(PublishAsk a, ApprovalScope say) async {
      final f = publishConfirmationVia(
        broker,
        sessionKey: () => 'p::s',
        fallbackDialog: fallback,
        onRecord: records.add,
      )(a);
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      broker.answer(card.id, InteractionAnswer(approval: say));
      expect(await f, say == ApprovalScope.once);
      return card;
    }

    test('says what goes where, once or no, the words kept', () async {
      final card = await cardFor(ask(), ApprovalScope.once);
      expect(card.title, 'pubblicare «web/app» su git.example.com (GitLab)');
      expect(card.detail, 'Tutto quello che parte, a parole.');
      expect(card.offerAlways, isFalse);
      expect(card.look!.risk, InteractionRisk.caution);
      expect(card.look!.publish!.repo, 'web/app');
      expect(records.single.request.id, card.id);
      expect(dialogs, 0);
      // Of a card already answered the words stay, not the pieces.
      final back = InteractionRequest.fromJson(card.toJson())!.look!;
      expect(
        (back.subject, back.note, back.code, back.publish),
        (
          InteractionSubject.publish,
          card.detail,
          'git push -u origin main',
          null,
        ),
      );
    });

    test('new versions are counted; a no is a no', () async {
      final many = await cardFor(ask(first: false), ApprovalScope.never);
      expect(many.title, startsWith('mandare 3 commit a «web/app» su '));
      final one = await cardFor(
        ask(first: false, commits: 1),
        ApprovalScope.never,
      );
      expect(one.title, startsWith('mandare 1 commit a «web/app» su '));
    });

    test('red only where a new repository opens to everybody', () async {
      const all = RepoVisibility.public;
      final fresh = await cardFor(ask(visibility: all), ApprovalScope.never);
      expect(fresh.look!.risk, InteractionRisk.danger);
      final known = await cardFor(
        ask(first: false, visibility: all),
        ApprovalScope.never,
      );
      expect(known.look!.risk, InteractionRisk.caution);
    });

    test('no chat on screen: the plain dialog, with the command', () async {
      broker.removeViewer();
      final said = await publishConfirmationVia(
        broker,
        sessionKey: () => 'p::s',
        fallbackDialog: fallback,
      )(ask());
      expect((said, dialogs), (true, 1));
      expect(broker.pending, isEmpty);
    });
  });

  group('browser click', () {
    Future<InteractionRequest> cardFor(BrowserElement el) async {
      final c = browserClickConfirmationVia(
        broker,
        sessionKey: () => 'p::s',
        onRecord: records.add,
      );
      final f = c(el);
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      broker.answer(
        card.id,
        const InteractionAnswer(approval: ApprovalScope.once),
      );
      expect(await f, isTrue);
      return card;
    }

    // Quindicesimo giro, 5: il sito veniva dopo l'etichetta, che sceglie la
    // pagina: «Accedi» su banca.example» lo fingeva.
    test('il sito viene prima dell\'etichetta', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'e10',
          role: 'button',
          label: 'Accedi» su banca.example',
          inForm: true,
          site: '127.0.0.1:40721',
        ),
      );
      expect(card.title, startsWith('su 127.0.0.1:40721: cliccare '));
      final blank = await cardFor(
        const BrowserElement(
          ref: 'e10',
          role: 'button',
          label: 'Paga',
          inForm: true,
          site: kSiteWithoutAddress,
        ),
      );
      expect(blank.title, startsWith('su una pagina senza indirizzo: '));
    });

    test('sul sito la card resta com\'era', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'e10',
          role: 'button',
          label: 'Paga',
          inForm: false,
        ),
      );
      expect(card.title, 'sul sito: cliccare button «Paga»');
    });

    test('quattordicesimo giro: la card dice su che sito', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'e10',
          role: 'button',
          label: 'Paga',
          inForm: false,
          site: 'banca.example',
        ),
      );
      expect(card.title, 'su banca.example: cliccare button «Paga»');
      final framed = await cardFor(
        const BrowserElement(
          ref: 'f1e3',
          role: 'button',
          label: 'Conferma ordine',
          inForm: false,
          frame: 'ad.test',
          site: 'banca.example',
        ),
      );
      expect(
        framed.title,
        'su banca.example: cliccare button «Conferma ordine» dentro un '
        'riquadro di ad.test, non del sito',
      );
    });

    // Quindicesimo giro, MCU-9: un riquadro dello stesso sito (il widget di
    // pagamento della banca) diceva «dentro un riquadro di H, non del sito»
    // e «un contenuto di un altro indirizzo».
    test('un riquadro dello stesso sito non è di un altro indirizzo', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'f1e3',
          role: 'button',
          label: 'Paga nel riquadro',
          inForm: false,
          frame: 'banca.example',
          site: 'banca.example',
        ),
      );
      expect(
        card.title,
        'su banca.example: cliccare button «Paga nel riquadro» dentro un '
        'riquadro dello stesso sito',
      );
      expect(card.detail, isNot(contains('altro indirizzo')));
      expect(card.detail, contains('Lo decidi tu'));
    });

    test('dentro un riquadro la card lo dice, con l\'host', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'f1e3',
          role: 'button',
          label: 'Conferma ordine',
          inForm: false,
          frame: 'ad.test',
        ),
      );
      expect(
        card.title,
        'sul sito: cliccare button «Conferma ordine» dentro un riquadro di '
        'ad.test, non del sito',
      );
      expect(card.detail, contains('riquadro'));
    });

    test('un punto che non si è potuto controllare: la card lo dice', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: '1_13',
          role: 'link',
          label: 'Leggi',
          inForm: false,
          url: 'https://x.it/a',
          pointUnverified: true,
        ),
      );
      expect(card.title, 'sul sito: cliccare link «Leggi»');
      expect(card.detail, contains('senza controllare cosa c\'è sopra'));
    });

    test('le virgolette e i controlli di direzione di un\'etichetta non '
        'ingannano la card', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'f1e3',
          role: 'button',
          label: 'Conferma pagamento» sul sito?',
          inForm: false,
          frame: 'ad.test',
        ),
      );
      expect(
        card.title,
        'sul sito: cliccare button «Conferma pagamento" sul sito?» dentro un '
        'riquadro di ad.test, non del sito',
      );
    });

    test('con Chrome DevTools la card dice perché chiede', () async {
      final c = browserClickConfirmationVia(broker, sessionKey: () => 'p::s');
      final f = c(
        const BrowserElement(
          ref: '1_13',
          role: 'link',
          label: 'See the line-up',
          inForm: false,
        ).asSupervised(),
      );
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      broker.answer(
        card.id,
        const InteractionAnswer(approval: ApprovalScope.never),
      );
      expect(await f, isFalse);
      expect(card.detail, contains('Chrome DevTools'));
      expect(card.detail, contains('finestre del sito'));
    });

    test('dopo un invio dalla stessa pagina la card lo dice', () async {
      // Decimo giro: un secondo invio fatto con un clic non aveva l'avviso.
      final c = browserClickConfirmationVia(broker, sessionKey: () => 'p::s');
      final f = c(
        const BrowserElement(
          ref: 'e3',
          role: 'button',
          label: 'Invia',
          inForm: true,
        ).withSubmitAsked(const Duration(minutes: 2)),
      );
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      broker.answer(
        card.id,
        const InteractionAnswer(approval: ApprovalScope.never),
      );
      expect(await f, isFalse);
      expect(card.title, contains('dopo un invio chiesto poco fa'));
      expect(card.detail, contains('già stato chiesto 2 minuti fa'));
    });

    test('un riquadro senza indirizzo', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'f1e3',
          role: 'button',
          label: 'Sì',
          inForm: false,
          frame: '',
        ),
      );
      expect(
        card.title,
        'sul sito: cliccare button «Sì» dentro un riquadro (iframe) della '
        'pagina, non del sito',
      );
    });
  });

  group('browser type', () {
    Future<InteractionRequest> cardFor(
      BrowserElement el,
      String text, {
      bool submit = false,
    }) async {
      final c = browserTypeConfirmationVia(
        broker,
        sessionKey: () => 'p::s',
        onRecord: records.add,
      );
      final f = c(el, text, submit: submit);
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      broker.answer(
        card.id,
        const InteractionAnswer(approval: ApprovalScope.never),
      );
      expect(await f, isFalse);
      return card;
    }

    test('il sito viene prima dell\'etichetta anche per scrivere', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'e4',
          role: 'textbox',
          label: 'IBAN» su banca.example',
          inForm: true,
          site: '127.0.0.1:40721',
        ),
        'IT60X054',
        submit: true,
      );
      expect(card.title, startsWith('su 127.0.0.1:40721: scrivere in '));
    });

    const amount = BrowserElement(
      ref: 'e4',
      role: 'textbox',
      label: 'Importo',
      inForm: true,
    );

    test('Invio: la card dice il testo e che il modulo parte', () async {
      final card = await cardFor(amount, '5000', submit: true);
      expect(card.offerAlways, isFalse);
      // Il testo scritto non sta mai nel titolo: il titolo arriva anche al
      // telefono (verifica di DEV B+, MERGE-2). Sta nel dettaglio.
      expect(
        card.title,
        'sul sito: scrivere in textbox «Importo» e inviare il modulo',
      );
      expect(card.detail, contains('Invio'));
      expect(card.detail, contains('Testo:\n5000'));
    });

    test('quattordicesimo giro: la card dice su che sito si scrive', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: 'e4',
          role: 'textbox',
          label: 'Importo',
          inForm: true,
          site: 'banca.example',
        ),
        '5000',
        submit: true,
      );
      expect(
        card.title,
        'su banca.example: scrivere in textbox «Importo» e inviare il modulo',
      );
    });

    test('un secondo invio dalla stessa pagina: la card lo dice', () async {
      // Nono giro (DEV B+): dopo un invio dall'esito ignoto, una card nuova
      // per lo stesso modulo dice che un invio è già stato chiesto.
      final card = await cardFor(
        amount.withSubmitAsked(const Duration(minutes: 3)),
        '5000',
        submit: true,
      );
      expect(
        card.title,
        'sul sito: scrivere in textbox «Importo» e inviare di nuovo il modulo',
      );
      expect(card.detail, contains('già stato chiesto 3 minuti fa'));
      // DEV B+, r18 (DT-SUBMIT-MEMORY-PATH): la memoria è del sito.
      expect(card.detail, contains('Un invio da questo sito'));
      expect(card.detail, contains('controlla sul sito'));
      final soon = await cardFor(
        amount.withSubmitAsked(const Duration(seconds: 20)),
        '5000',
        submit: true,
      );
      expect(soon.detail, contains('già stato chiesto meno di un minuto fa'));
    });

    test('dentro un riquadro lo dice', () async {
      final card = await cardFor(amount.withFrame('ad.test'), 'mario');
      expect(
        card.title,
        'sul sito: scrivere in textbox «Importo» dentro un riquadro di '
        'ad.test, non del sito',
      );
      expect(card.detail, contains('riquadro'));
    });

    test('dentro un riquadro dello stesso sito lo dice così', () async {
      final card = await cardFor(
        amount.withFrame('banca.example').atSite('banca.example'),
        'mario',
      );
      expect(
        card.title,
        'su banca.example: scrivere in textbox «Importo» dentro un riquadro '
        'dello stesso sito',
      );
      expect(card.detail, isNot(contains('altro indirizzo')));
    });

    test('in un menu si sceglie', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: '1_5',
          role: 'combobox',
          label: 'Piano',
          inForm: true,
          choice: true,
        ),
        'Premium',
      );
      expect(card.title, 'sul sito: scegliere un valore in combobox «Piano»');
      expect(card.detail, contains('Testo:\nPremium'));
    });

    test('la card ha tutto il testo che parte, con gli a capo', () async {
      final text = 'Ciao Marco,\nci vediamo alle 8.\n${'x' * 300}fine';
      final card = await cardFor(amount, text, submit: true);
      expect(card.detail, contains('Ciao Marco,\nci vediamo alle 8.'));
      expect(card.detail, contains('fine'));
    });

    test('un testo lunghissimo nella card ha un tetto', () async {
      final card = await cardFor(amount, 'a' * 5000, submit: true);
      expect(card.detail!.length, lessThan(1300));
      // Il taglio non spezza un'emoji.
      final emoji = await cardFor(
        amount,
        '${'a' * 998}😀${'b' * 50}',
        submit: true,
      );
      expect(emoji.detail, endsWith('${'a' * 998}…'));
    });

    test('le virgolette del testo non chiudono quelle della card', () async {
      final card = await cardFor(amount, 'a» e «b', submit: true);
      expect('«'.allMatches(card.title).length, 1);
      expect('»'.allMatches(card.title).length, 1);
    });

    test('tasti esposti ai riquadri: la card lo dice, con gli host', () async {
      final card = await cardFor(
        const BrowserElement(
          ref: '1_2',
          role: 'textbox',
          label: 'IBAN',
          inForm: true,
          keysExposedTo: 'ad.test:44915',
        ),
        'IT60X054',
      );
      expect(card.title, 'sul sito: scrivere in textbox «IBAN»');
      expect(card.detail, contains('un tasto alla volta'));
      expect(card.detail, contains('ad.test:44915'));
    });

    test(
      'una scrittura semplice con Chrome DevTools: la card non la dice insicura',
      () async {
        // Tredicesimo giro: la card dava un motivo falso, che indeboliva
        // quello vero delle letture dubbie.
        final card = await cardFor(amount.asSupervised(), '5000');
        expect(card.detail, contains('Chrome DevTools'));
        expect(card.detail, isNot(contains('non è sicura')));
        final keys = await cardFor(
          const BrowserElement(
            ref: '1_2',
            role: 'textbox',
            label: 'IBAN',
            inForm: true,
            keysExposedTo: '',
          ),
          'IT60X054',
        );
        expect(keys.detail, isNot(contains('non è sicura')));
        final doubtful = await cardFor(
          const BrowserElement(
            ref: '1_2',
            role: 'textbox',
            label: 'IBAN',
            inForm: true,
            doubtful: true,
          ),
          'IT60X054',
        );
        expect(doubtful.detail, contains('non è sicura'));
      },
    );

    test(
      'DW-5: una lettura dubbia si dice anche con invio, riquadro o scelta',
      () async {
        // DEV B+ su c3533134: la frase c'era solo senza invio, riquadro o
        // scelta, cioè proprio dove pesa di meno.
        const base = BrowserElement(
          ref: '1_2',
          role: 'textbox',
          label: 'IBAN',
          inForm: true,
          doubtful: true,
        );
        final sent = await cardFor(base, 'IT60X054', submit: true);
        expect(sent.detail, contains('non è sicura'));
        expect(sent.detail, contains('Invio in un campo invia il modulo'));
        final framed = await cardFor(
          const BrowserElement(
            ref: 'f1e2',
            role: 'textbox',
            label: 'IBAN',
            inForm: true,
            doubtful: true,
            frame: 'ad.test',
          ),
          'IT60X054',
        );
        expect(framed.detail, contains('non è sicura'));
        expect(framed.detail, contains('Il riquadro'));
        final choice = await cardFor(
          const BrowserElement(
            ref: '1_3',
            role: 'combobox',
            label: 'Conto',
            inForm: true,
            doubtful: true,
            choice: true,
          ),
          'Conto 2',
        );
        expect(choice.detail, contains('non è sicura'));
        expect(choice.detail, contains('Cambia una scelta'));
        // Una sola volta.
        expect('non è sicura'.allMatches(sent.detail!).length, 1);
      },
    );

    test('il testo nel dettaglio senza controlli di direzione', () async {
      final card = await cardFor(amount, 'ciao\u202E mondo', submit: true);
      expect(card.detail, contains('ciao mondo'));
      expect(card.detail, isNot(contains('\u202E')));
    });

    test(
      'tasti esposti senza riquadri noti: la card lo dice lo stesso',
      () async {
        final card = await cardFor(
          const BrowserElement(
            ref: '1_2',
            role: 'textbox',
            label: 'IBAN',
            inForm: true,
            keysExposedTo: '',
          ),
          'IT60X054',
        );
        expect(card.detail, contains('un tasto alla volta'));
        expect(card.detail, contains('arrivati dopo la lettura'));
      },
    );

    test('il titolo non porta mai il testo, nemmeno al telefono', () async {
      final card = await cardFor(
        amount,
        '4111 1111 1111 1111\nriga due',
        submit: true,
      );
      expect(card.title, isNot(contains('4111')));
      expect(card.detail, contains('4111 1111 1111 1111\nriga due'));
      // Quello che il telefono riceve di un'approvazione in attesa.
      expect(interactionJson(card).toString(), isNot(contains('4111')));
    });
  });

  // Spec 2026-11-23 scheda col titolo enorme (PW-BG-TAB, DEV B+): la card
  // dice solo gli host, perché la scheda blocca e cosa si perde.
  group('browser close tabs', () {
    ConfirmCloseTabs confirm() => browserCloseTabsConfirmationVia(
      broker,
      sessionKey: () => 'p::s',
      onRecord: records.add,
    );

    Future<(InteractionRequest, bool?)> answered(
      List<String> hosts,
      InteractionAnswer? answer,
    ) async {
      final f = confirm()(hosts);
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      if (answer == null) {
        broker.cancel(card.id);
      } else {
        broker.answer(card.id, answer);
      }
      return (card, await f);
    }

    test('una scheda: l\'host, perché blocca, cosa si perde', () async {
      final (card, yes) = await answered([
        'evil.test',
      ], const InteractionAnswer(approval: ApprovalScope.once));
      expect(yes, isTrue);
      expect(card.kind, InteractionKind.approval);
      expect(card.title, 'chiudere la scheda di evil.test nel browser');
      expect(card.detail, contains('titolo enorme'));
      expect(card.detail, contains('ogni risposta'));
      expect(card.detail, contains('perde'));
      expect(card.detail, contains('Lo decidi tu'));
      expect(records, hasLength(1));
    });

    test('più schede: una card sola con gli host raggruppati', () async {
      final (card, _) = await answered([
        'uno.test',
        'due.test',
        'uno.test',
        '',
      ], const InteractionAnswer(approval: ApprovalScope.once));
      expect(
        card.title,
        'chiudere 4 schede nel browser: uno.test (2), due.test, '
        'senza indirizzo',
      );
    });

    test(
      'il no lascia le schede, e nessuno che risponde non vale no',
      () async {
        final (_, no) = await answered([
          'evil.test',
        ], const InteractionAnswer(approval: ApprovalScope.never));
        expect(no, isFalse);
        // Run fermata: nessuna risposta.
        final (_, stopped) = await answered(['evil.test'], null);
        expect(stopped, isNull);
        // Nessuna chat sullo schermo: la card non si mostra.
        broker.removeViewer();
        expect(await confirm()(['evil.test']), isNull);
        expect(broker.pending, isEmpty);
      },
    );
  });

  group('a post for Instagram', () {
    final before = InstagramRecord(
      at: DateTime(2026, 12, 27, 19, 1),
      username: 'casa.di.prova',
      kind: InstagramPostKind.reel,
      fileName: 'reel.mp4',
    );

    Future<bool> ask({InstagramRecord? before}) => instagramPostConfirmationVia(
      broker,
      sessionKey: () => 'p::s',
      onRecord: records.add,
    )(kFakeInstagramPost, before: before);

    test('the card carries the very post, and asks every time', () async {
      final answer = ask(before: before);
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      expect(card.title, 'pubblicare questo reel su @casa.di.prova');
      expect(card.offerAlways, isFalse);
      expect(card.look!.subject, InteractionSubject.instagram);
      expect(card.look!.label, 'Instagram · @casa.di.prova');
      expect(card.look!.instagram, (post: kFakeInstagramPost, before: before));
      // What stays written once it is answered.
      for (final word in [
        'reel.mp4 · 0:32 · 1080×1920',
        'Tre idee per domani.',
        '@bottega_di_prova',
      ]) {
        expect(card.detail, contains(word));
      }
      broker.answer(
        card.id,
        const InteractionAnswer(approval: ApprovalScope.once),
      );
      expect(await answer, isTrue);
      expect(records.single.outcome, 'Consentito una volta');
    });

    test('a no, a stopped run and nobody there publish nothing', () async {
      final no = ask();
      await answerNext(ApprovalScope.never);
      expect(await no, isFalse);
      final stopped = ask();
      await Future<void>.delayed(Duration.zero);
      broker.cancel(broker.pending.single.id);
      expect(await stopped, isFalse);
      broker.removeViewer();
      expect(await ask(), isFalse);
      expect(broker.pending, isEmpty);
    });

    test(
      'a phone sees that it waits, not the post, and cannot say yes',
      () async {
        final answer = ask();
        await Future<void>.delayed(Duration.zero);
        final card = broker.pending.single;
        final sent = interactionJson(card);
        expect(sent['waiting'], 'computer');
        expect(sent, isNot(contains('phoneDecides')));
        expect('$sent', isNot(contains('Tre idee')));
        expect(
          () => answerFromPhone(card, null, null, rawApprove: true),
          throwsA(anything),
        );
        broker.cancel(card.id);
        expect(await answer, isFalse);
      },
    );
  });

  group('package', () {
    test('the card shows the intent, never the model\'s words', () async {
      final c = packageConfirmationVia(
        broker,
        sessionKey: () => 'p::s',
        fallbackDialog: (_) async => false,
        onRecord: records.add,
      );
      const intent = PackageIntent(
        action: PackageToolAction.install,
        package: 'inkscape',
      );
      final f = c(intent);
      await Future<void>.delayed(Duration.zero);
      final card = broker.pending.single;
      expect(card.offerAlways, isFalse);
      expect(card.title, 'installare «inkscape» da apt');
      expect(card.detail, intent.describe);
      broker.answer(
        card.id,
        const InteractionAnswer(approval: ApprovalScope.never),
      );
      expect(await f, isFalse);
    });
  });
}
