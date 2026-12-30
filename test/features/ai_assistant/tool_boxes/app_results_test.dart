import 'dart:convert';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/tool_outcome.dart';
import 'package:brainiac_plus/features/ai_assistant/tool_boxes/app_results.dart';
import 'package:flutter_test/flutter_test.dart';

ToolOutcome _said(
  ToolType tool,
  String output, {
  bool ok = true,
  String? target,
  String? server,
  String? name,
  Map<String, Object?> args = const {},
}) => ToolOutcome(
  tool: tool,
  ok: ok,
  output: output,
  target: target,
  server: server,
  name: name,
).withArgs(args);

AppResult? _wa(String output, [Map<String, Object?> args = const {}]) =>
    readAppResult(_said(ToolType.whatsapp, output, args: args));

AppResult? _ig(String output, [Map<String, Object?> args = const {}]) =>
    readAppResult(_said(ToolType.instagram, output, args: args));

AppResult? _sql(String output, {String server = 'supabase'}) => readAppResult(
  _said(ToolType.mcp, output, server: server, name: 'execute_sql'),
);

void main() {
  test('WhatsApp: programmato, bozza e messaggio inviato', () {
    final later =
        _wa('Confermato: il messaggio a Anna parte il 2026-12-28 09:00.', {
              'text': ' Buongiorno ',
            })!
            as WaOutgoing;
    expect(later.how, WaSent.scheduled);
    expect(later.at, DateTime(2026, 12, 28, 9));
    expect(later.text, 'Buongiorno');
    final draft =
        _wa('Bozza per Anna salvata nella pagina WhatsApp.')! as WaOutgoing;
    expect((draft.how, draft.name, draft.text), (WaSent.draft, 'Anna', null));
  });

  test('WhatsApp: in un gruppo si vede chi parla, un testo a capo resta '
      'nel suo messaggio', () {
    final talk =
        _wa(
              '<<<WHATSAPP: dati>>>\n'
              'Chat: Squadra (group)\n'
              '2026-12-27 10:00 Marco: ore 8: puntuali\n'
              'portate le divise\n'
              '2026-12-27 10:01 tu: ok\n'
              '<<<FINE WHATSAPP>>>',
            )!
            as WaConversation;
    expect(talk.group, isTrue);
    expect(talk.messages, hasLength(2));
    expect(talk.messages.first.author, 'Marco');
    expect(talk.messages.first.text, 'ore 8: puntuali\nportate le divise');
    expect((talk.messages.last.mine, talk.messages.last.author), (true, null));
  });

  test('WhatsApp: si apre solo la chat di una persona', () {
    Uri? link(String id) => WaChatLine(name: 'x', id: id).link;
    expect('${link('393331234567@c.us')}', 'https://wa.me/393331234567');
    expect(link('393331234567-1@g.us'), isNull);
    expect(link('123456789@lid'), isNull);
    expect(link('javascript:1'), isNull);
  });

  test('Instagram: il post uscito, col suo indirizzo o col profilo', () {
    final reel =
        _ig(
              'Pubblicato su @casa.di.prova: reel «il «mio» video.mp4».\n'
              'Link: https://www.instagram.com/reel/Prova1/',
              {
                'text': 'Ciao',
                'with': ['bottega_di_prova'],
              },
            )!
            as IgPublished;
    expect(
      (reel.account, reel.file, reel.story),
      ('casa.di.prova', 'il «mio» video.mp4', false),
    );
    expect('${reel.opens}', 'https://www.instagram.com/reel/Prova1/');
    expect((reel.text, reel.captionLost), ('Ciao', false));
    expect(reel.collaborators, ['bottega_di_prova']);

    final story =
        _ig('Pubblicato su @casa.di.prova: storia «a.mov».')! as IgPublished;
    expect((story.story, story.link, story.text), (true, null, null));
    expect('${story.opens}', 'https://www.instagram.com/casa.di.prova/');

    final lost =
        _ig(
              'Pubblicato su @casa.di.prova: reel «a.mp4».\n'
              'Link: javascript:alert(1)\n'
              'Instagram l\'ha pubblicato senza il testo: aggiungilo da lì.',
            )!
            as IgPublished;
    expect((lost.captionLost, lost.link), (true, null));
  });

  test('Instagram: gli ultimi post, anche quando non dice tutto', () {
    final last =
        _ig(
              '<<<INSTAGRAM: dati>>>\n'
              'Ultimi post di @casa.di.prova (le storie non ci sono):\n'
              '- reel · 2026-12-27 19:01 · mi piace 1284 · commenti 1 · '
              'https://www.instagram.com/reel/P1/ · «A · mi piace 9 · «B»»\n'
              '- post\n'
              'una riga che non è un post\n'
              '<<<FINE INSTAGRAM>>>',
            )!
            as IgPosts;
    expect(last.account, 'casa.di.prova');
    final [first, bare] = last.posts;
    expect((first.reel, first.likes, first.comments), (true, 1284, 1));
    expect(first.at, DateTime(2026, 12, 27, 19, 1));
    expect(first.text, 'A · mi piace 9 · «B»');
    expect('${first.link}', 'https://www.instagram.com/reel/P1/');
    expect(
      (bare.reel, bare.at, bare.likes, bare.link, bare.text),
      (false, null, null, null, null),
    );
  });

  test('Instagram: profili, controlli e rifiuti restano nel passo', () {
    expect(_ig('Profili collegati:\n- @casa.di.prova'), isNull);
    expect(_ig('a.mp4: 18 MB\nCome reel può uscire.'), isNull);
    expect(_ig('Nessun post su @casa.di.prova.'), isNull);
    expect(
      readAppResult(
        _said(ToolType.instagram, 'Pubblicato su @a: reel «b.mp4».', ok: false),
      ),
      isNull,
    );
  });

  test('lo stesso video su due profili sono due richieste diverse', () {
    Map<String, Object?> args(String account, {String action = 'publish'}) =>
        appToolArgs(
          AgentToolCall(
            tool: ToolType.instagram,
            action: action,
            path: 'a.mp4',
            content: 'Ciao',
            postJson: jsonEncode({
              'account': account,
              'collaborators': ['bottega_di_prova'],
            }),
          ),
        );
    expect(args('@casa.di.prova'), {
      'action': 'publish',
      'account': 'casa.di.prova',
      'kind': 'reel',
      'text': 'Ciao',
      'with': ['bottega_di_prova'],
    });
    expect(args('casa.di.prova'), isNot(args('bottega_di_prova')));
    expect(args('casa.di.prova', action: 'recent'), {
      'action': 'recent',
      'account': 'casa.di.prova',
    });
    // A call that was not understood has no box, and no arguments to keep.
    expect(
      appToolArgs(
        const AgentToolCall(tool: ToolType.instagram, action: 'delete'),
      ),
      isEmpty,
    );
  });

  test('un testo che non si capisce, o un errore, non ha box', () {
    expect(_wa('Non collegato.'), isNull);
    expect(_wa('<<<WHATSAPP>>>\nNessuna chat.\n<<<FINE WHATSAPP>>>'), isNull);
    expect(
      readAppResult(_said(ToolType.whatsapp, 'Inviato a X.', ok: false)),
      isNull,
    );
    expect(readAppResult(_said(ToolType.run, 'ciao')), isNull);
    expect(readAppResult(_said(ToolType.github, 'Niente da fare.')), isNull);
  });

  test('due chat lette nella stessa run sono due richieste diverse', () {
    Map<String, Object?> args(String who) => appToolArgs(
      AgentToolCall(tool: ToolType.whatsapp, action: 'read', query: who),
    );
    expect(args('Marco'), {'action': 'read', 'to': 'Marco'});
    expect(args('Marco'), isNot(args('Anna')));
  });

  test('database: le righe, anche fra i segni di Supabase', () {
    const json = '[{"nome":"A","n":1,"altro":{"x":1}},{"nome":null,"n":null}]';
    for (final text in [
      json,
      '{"result": ${jsonEncode('Dati:\n<untrusted-data-1a>\n$json\n'
      '</untrusted-data-1a>')}}',
      '{"rows": $json}',
    ]) {
      final r = _sql(text)! as DbRows;
      expect(r.columns, ['nome', 'n', 'altro']);
      expect(r.rows, [
        ['A', '1', '{"x":1}'],
        ['—', '—', '—'],
      ]);
      expect(r.numeric, {1});
      expect(r.label, 'Supabase');
    }
    expect(_sql('[]'), isNull);
    expect(_sql('errore: tabella mancante'), isNull);
    expect(_sql(json, server: 'altro-server'), isNull);
  });

  test('database: l\'elenco delle tabelle senza le loro colonne', () {
    final r =
        readAppResult(
              _said(
                ToolType.mcp,
                '{"tables":[{"name":"camere","rows":3,"columns":[1,2]}]}',
                server: 'mio-postgres',
                name: 'list_tables',
              ),
            )!
            as DbRows;
    expect(r.tables, isTrue);
    expect(r.columns, ['name', 'rows']);
    expect(r.label, 'mio-postgres');
  });

  test('web: solo pagine con un indirizzo vero', () {
    final r =
        readAppResult(
              _said(
                ToolType.search,
                '• Uno\n  https://www.example.org/a\n  Una riga\n'
                '• Due\n  javascript:alert(1)\n'
                '• Tre\n  https://nome:chiave@example.org/\n'
                '• Quattro\n  http://sport.example.com/b\n',
                target: 'prova',
              ),
            )!
            as WebHits;
    expect([for (final h in r.hits) h.title], ['Uno', 'Quattro']);
    expect(r.hits.first.site, 'example.org');
    expect(r.hits.first.about, 'Una riga');
    expect(r.query, 'prova');
  });

  test('GitHub: pubblicato e commit inviati', () {
    final born =
        readAppResult(
              _said(
                ToolType.github,
                'Pubblicato: esempio/rete7 (privato), branch main, 12 commit.',
              ),
            )!
            as PublishDone;
    expect(
      (born.published, born.visibility, born.commits),
      (true, RepoVisibility.private, 12),
    );
    expect('${born.link}', 'https://github.com/esempio/rete7');
    expect((born.where, born.service), ('GitHub', ServiceLogo.github));
  });

  test('online on another server: its name, its logo, its page', () {
    PublishDone read(String output) =>
        readAppResult(_said(ToolType.github, output))! as PublishDone;
    final lab = read(
      'Pubblicato su git.example.com (GitLab): studio/web/app (interno), '
      'branch menu/nuovo, 1 commit.\n'
      'Pagina: https://git.example.com/studio/web/app',
    );
    expect(
      (lab.where, lab.service, lab.repo, lab.branch, lab.visibility),
      (
        'git.example.com',
        ServiceLogo.gitlab,
        'studio/web/app',
        'menu/nuovo',
        RepoVisibility.internal,
      ),
    );
    expect('${lab.link}', 'https://git.example.com/studio/web/app');
    final sent = read('Push fatto su GitLab: a/b, branch main, 3 commit.');
    expect((sent.service, sent.published), (ServiceLogo.gitlab, false));
    // Never a github.com page for a repository that is elsewhere.
    expect(sent.link, isNull);
    final git = read('Push fatto su Codeberg: a/b, branch main, 3 commit.');
    expect((git.where, git.service), ('Codeberg', ServiceLogo.git));
  });
}
