import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_project_create.dart';
import 'package:brainiac_plus/features/phone/home/phone_status_models.dart';
import 'package:brainiac_plus/features/phone/projects/phone_project_gallery.dart';
import 'package:brainiac_plus/features/phone/projects/phone_project_hub.dart';
import 'package:brainiac_plus/features/phone/projects/phone_project_threads.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_bubbles.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/phone/projects/phone_brand_models.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_models.dart';
import 'package:brainiac_plus/features/phone/projects/phone_agent_access.dart';
import 'package:flutter_test/flutter_test.dart';

import 'projects/phone_session_fakes.dart';

/// Le fixture del protocollo di sessione sono condivise con Swift: qui il
/// telefono Android le legge come le leggerebbe l'app iPhone.
const _dir = 'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures';

Map<String, Object?> _read(String name) =>
    jsonDecode(File('$_dir/$name').readAsStringSync()) as Map<String, Object?>;

void main() {
  test('session_skills_list.json: nome e descrizione, senza corpo', () {
    final fixture = _read('session_skills_list.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final skills = [
      for (final s in result['skills'] as List) ?PhoneSkill.fromJson(s),
    ];
    final expected = (fixture['expect'] as Map<String, Object?>)['skills'];
    expect([
      for (final s in skills) {'name': s.name, 'description': s.description},
    ], expected);
  });

  test(
    'session_skills_get.json: il corpo per «Usa», con il segno di taglio',
    () {
      final fixture = _read('session_skills_get.json');
      final body = PhoneSkillBody.fromJson(
        (fixture['message'] as Map<String, Object?>)['result'],
      )!;
      final expected = fixture['expect'] as Map<String, Object?>;
      expect(body.name, expected['name']);
      expect(body.content, expected['content']);
      expect(body.truncated, expected['truncated']);
    },
  );

  test('session_browser_view.json: la pagina del computer', () {
    final fixture = _read('session_browser_view.json');
    final view = PhoneBrowserView.fromJson(
      (fixture['message'] as Map)['result'] as Map<String, Object?>,
    )!;
    final e = fixture['expect'] as Map;
    expect(view.jpeg, hasLength(e['bytes'] as int));
    expect((view.width, view.height), (1280, 720));
    expect(view.site, e['site']);
    expect(view.secure, e['secure']);
    expect(view.field, e['field']);
  });

  test('session_interactions_list.json: domande che si rispondono, '
      'approvazioni solo lette', () {
    final fixture = _read('session_interactions_list.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final items = [
      for (final raw in result['interactions'] as List)
        PhoneInteraction.fromJson(raw)!,
    ];
    final expected = [
      for (final e in fixture['expect'] as List) e as Map<String, Object?>,
    ];
    expect(items, hasLength(expected.length));
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final e = expected[i];
      expect(it.id, e['id']);
      expect(it.isApproval, e['isApproval']);
      expect(it.answerable, e['answerable']);
      expect(it.project, e['project']);
      expect(it.sessionId, e['sessionId']);
      expect(it.questions, hasLength(e['questions'] as int));
      expect(it.handoff?.site, e['handoffSite']);
      expect([
        for (final q in it.questions)
          for (final o in q.options) o.label,
      ], e['options']);
      final best = [
        for (final q in it.questions)
          for (final o in q.options)
            if (o.recommended) o,
      ].firstOrNull;
      expect(best?.label, e['recommended']);
      expect(best?.preview, e['preview']);
      expect(it.canSkip, e['canSkip'] ?? false);
    }
  });

  test('session_project_identity.json: identità in sola lettura, senza byte '
      'del logo', () {
    final fixture = _read('session_project_identity.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final identity = phoneBrandIdentity(result['identity'])!;
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(identity.name, expected['name']);
    expect(identity.tagline, expected['tagline']);
    expect(identity.primary.hex, expected['primary']);
    expect(identity.logo != null, expected['hasLogo']);
    expect(identity.fonts.display, expected['fontDisplay']);
    expect(identity.fonts.body, expected['fontBody']);
  });

  PhoneBrandData brand() => PhoneBrandData.fromJson(
    (_read('session_project_brand.json')['message']
            as Map<String, Object?>)['result']
        as Map<String, Object?>,
  );

  test('session_project_brand.json: il brand, la versione e i file', () {
    final e =
        _read('session_project_brand.json')['expect'] as Map<String, Object?>;
    final b = brand();
    expect(b.identity!.name, e['name']);
    expect(b.rev, e['rev']);
    expect(b.canEdit, e['canEdit']);
    expect(b.applied, e['applied']);
    expect(b.logos.files.singleWhere((f) => f.main).path, e['mainLogo']);
    expect(b.logos.count, e['logos']);
    expect(b.graphics.count, e['graphics']);
    expect(b.graphics.files, hasLength(e['graphicsHere'] as int));
  });

  test(
    'session_project_brand_set.json: parte solo quello che si è cambiato',
    () {
      final fixture = _read('session_project_brand_set.json');
      final edit = fixture['edit'] as Map<String, Object?>;
      final params = fixture['params'] as Map<String, Object?>;
      final before = brand().identity!;
      final fonts = edit['fonts'] as Map<String, Object?>;
      final now = before.copyWith(
        name: edit['name'] as String,
        tagline: edit['tagline'] as String,
        primary: BrandColor(edit['primary'] as String),
        secondary: null,
        accent: null,
        schemes: ColorSchemes.dark,
        background: SchemePair(
          light: before.background.light,
          dark: BrandColor(edit['backgroundDark'] as String),
        ),
        fonts: IdentityFonts(
          display: fonts['display'] as String?,
          body: fonts['body'] as String?,
          mono: fonts['mono'] as String?,
        ),
      );
      expect(phoneBrandChanges(before, now), params['set']);
      expect(phoneBrandChanges(before, before), isEmpty);
      expect(phoneBrandMerged(before, params['set'] as Map), now);
    },
  );

  test('session_project_overview.json: il riepilogo dell\'Hub, percorsi '
      'relativi', () {
    final fixture = _read('session_project_overview.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    final o = PhoneHubOverview.fromJson(result);
    expect([for (final a in o.apps) a.name], expected['apps']);
    expect([for (final f in o.folders) f.name], expected['folders']);
    expect([for (final r in o.recent) r.path], expected['recent']);
    expect(o.recent.every((r) => !r.path.startsWith('/')), isTrue);
    expect(o.gitChanges, expected['gitChanges']);
    expect(o.canRunAgent, expected['canRunAgent']);
  });

  test('session_project_files.json: il percorso è la cartella più il nome', () {
    final fixture = _read('session_project_files.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    final entries = [
      for (final e in result['entries'] as List)
        ?PhoneHubEntry.fromJson(e, dir: result['dir'] as String),
    ];
    expect([
      for (final e in entries)
        if (e.isDir) e.path,
    ], expected['folders']);
    expect([
      for (final e in entries)
        if (!e.isDir) e.path,
    ], expected['files']);
  });

  test('session_threads_list.json e session_threads_get.json: i lavori del '
      'progetto e i loro giri', () {
    final list = _read('session_threads_list.json');
    final rows =
        ((list['message'] as Map<String, Object?>)['result'] as Map)['threads']
            as List;
    final threads = [for (final t in rows) ?PhoneThread.fromJson(t)];
    final expected = list['expect'] as Map<String, Object?>;
    expect([for (final t in threads) t.id], expected['ids']);
    expect([for (final t in threads) t.state.name], expected['states']);
    expect([for (final t in threads) t.canAccept], expected['canAccept']);

    final get = _read('session_threads_get.json');
    final thread = PhoneThread.fromJson(
      ((get['message'] as Map<String, Object?>)['result'] as Map)['thread'],
    )!;
    final wanted = get['expect'] as Map<String, Object?>;
    expect(thread.goal, wanted['goal']);
    expect([for (final r in thread.roundList) r.number], wanted['rounds']);
    expect([for (final r in thread.roundList) r.summary], wanted['summaries']);
  });

  test('session_project_logo.json: PNG in base64, con la sua proporzione', () {
    final fixture = _read('session_project_logo.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    // Il lettore vero del telefono: quello che l'avatar e l'identità usano.
    final bytes = phoneLogoBytes(result);
    expect(bytes, isNotNull);
    expect(bytes!.length, expected['byteCount']);
    expect(bytes.take(4).toList(), [0x89, 0x50, 0x4E, 0x47]);
  });

  group('creare un progetto', () {
    test('session_project_recipes.json: è la galleria che manda il '
        'computer', () {
      final fixture = _read('session_project_recipes.json');
      final result =
          (fixture['message'] as Map<String, Object?>)['result']
              as Map<String, Object?>;
      // Passato dal JSON, come arriva al telefono.
      final sent =
          jsonDecode(jsonEncode(phoneProjectRecipesJson()))
              as Map<String, Object?>;
      expect(result['canRunAgent'], sent['canRunAgent']);
      expect(result['groups'], sent['groups']);
      final of = {for (final o in sent['outcomes'] as List) o['id']: o};
      for (final o in result['outcomes'] as List) {
        expect(o, of[o['id']], reason: 'aggiorna la fixture: ${o['id']}');
      }

      final gallery = PhoneGallery.fromJson(result);
      final expected = fixture['expect'] as Map<String, Object?>;
      expect([
        for (final i in gallery.items) i.outcome.id,
      ], expected['outcomes']);
      expect([
        for (final i in gallery.items)
          if (i.locked) i.outcome.id,
      ], expected['locked']);
    });

    test('session_project_creation.json: il computer la legge, e il telefono '
        'la segue coi parametri che il computer aspetta', () async {
      final fixture = _read('session_project_creation.json');
      final ask = readPhoneProjectCreate(
        fixture['create'] as Map<String, Object?>,
      );
      expect(ask.outcome?.id, 'reel');
      expect(ask.name, isNotEmpty);
      expect(ask.autoName, isTrue);
      expect(ask.choices['length'], '60s');

      final asked = <Map<String, Object?>>[];
      final client = FakeSessionClient();
      client.handlers['project.create'] = (_) async =>
          fixture['begun'] as Map<String, Object?>;
      client.handlers['project.creation'] = (params) async {
        asked.add(params);
        return (fixture['answers'] as Map<String, Object?>)['done']
            as Map<String, Object?>;
      };
      final seen = await createOnComputer(client, const {}).toList();
      expect(asked, [fixture['follow']]);
      expect((seen.last as PhoneCreationDone).name, 'come-faccio-il-pane');
    });

    test('l\'app iPhone ha un disegno per ogni cosa della galleria', () {
      final swift = File(
        'mobile/brainiacplus_ios/Sources/BrainiacLink/ProjectCreation.swift',
      ).readAsStringSync();
      final drawn = {
        for (final m in RegExp(
          r'^        "([a-z0-9-]+)": "',
          multiLine: true,
        ).allMatches(swift))
          m.group(1),
      };
      expect(drawn, {for (final o in projectOutcomes) o.id});
    });
  });

  test('session_chat_rename.json: il titolo salvato dal PC', () {
    final fixture = _read('session_chat_rename.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(phoneChatTitle(result), expected['title']);
    expect(result['sessionId'], expected['sessionId']);
  });

  test('session_event_busy.json: l\'evento che rilegge l\'elenco chat', () {
    final fixture = _read('session_event_busy.json');
    final message = fixture['message'] as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(message['event'], expected['event']);
    expect(phoneBusyEvent(message['data'] as Map), expected['running']);
  });

  test('session_chat_send_follow.json: la scrittura dice di seguire il PC', () {
    final fixture = _read('session_chat_send_follow.json');
    final params =
        (fixture['message'] as Map<String, Object?>)['params']
            as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(
      (fixture['message'] as Map<String, Object?>)['method'],
      expected['method'],
    );
    expect(params['follow'], expected['follow']);
  });

  test('session_chat_not_active.json: il PC ha cambiato chat, il messaggio '
      'non parte', () {
    final fixture = _read('session_chat_not_active.json');
    final message = fixture['message'] as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(message['ok'], isFalse);
    expect(message['error'], expected['error']);
    expect(message['reason'], contains('non è partito'));
  });

  test('session_chat_stop.json: stopped dice cosa si è fermato', () {
    final fixture = _read('session_chat_stop.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(phoneStoppedWhat(result), expected['stopped']);
    final variants = [
      for (final v in fixture['variants'] as List) v as Map<String, Object?>,
    ];
    expect([
      for (final v in variants) phoneStoppedWhat(v),
    ], expected['variants']);
  });

  test('session_chats_list_preview.json: anteprima e running per chat', () {
    final fixture = _read('session_chats_list_preview.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final rows = [
      for (final s in result['sessions'] as List) PhoneChat.fromJson(s)!,
    ];
    final expected = [
      for (final e in fixture['expect'] as List) e as Map<String, Object?>,
    ];
    for (var i = 0; i < rows.length; i++) {
      expect(rows[i].id, expected[i]['id']);
      expect(rows[i].preview, expected[i]['preview']);
      expect(rows[i].running, expected[i]['running']);
    }
  });

  test(
    'session_status.json: la Home legge stato, agenti, servizi, macchina, errori',
    () {
      final fixture = _read('session_status.json');
      final result =
          (fixture['message'] as Map<String, Object?>)['result']
              as Map<String, Object?>;
      final status = PhoneStatus.fromJson(result)!;
      final expected = fixture['expect'] as Map<String, Object?>;
      expect(status.core.busy, expected['busy']);
      expect(status.agents, hasLength(expected['agents'] as int));
      expect(status.agents.single.status, expected['agentStatus']);
      expect(
        status.agents.single.subagents,
        hasLength(expected['subagents'] as int),
      );
      expect(status.services, hasLength(expected['services'] as int));
      expect(status.internet.name, expected['internet']);
      expect(status.cpu, expected['cpu']);
      expect(status.memory, expected['memory']);
      expect(status.disk, expected['disk']);
      expect(status.errors, hasLength(expected['errors'] as int));
      expect(status.errors.single.where, expected['errorWhere']);
      expect(status.engine?.busy, expected['engineBusy']);
      expect(status.engine?.model, expected['engineModel']);
      expect(status.engine?.tokensPerSecond, expected['engineTokensPerSecond']);
    },
  );

  test('session_chat_read.json: i messaggi dal più vecchio, con more', () {
    final fixture = _read('session_chat_read.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final messages = [
      for (final m in result['messages'] as List) ?PhoneMessage.fromJson(m),
    ];
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(result['more'], expected['more']);
    final rows = [
      for (final e in expected['messages'] as List) e as Map<String, Object?>,
    ];
    expect([for (final m in messages) m.id], [for (final r in rows) r['id']]);
    for (var i = 0; i < rows.length; i++) {
      expect(messages[i].isUser, rows[i]['isUser'], reason: messages[i].id);
      expect(messages[i].isError, rows[i]['error'], reason: messages[i].id);
      expect(messages[i].run, rows[i]['run'], reason: messages[i].id);
      expect(messages[i].ms, rows[i]['ms'], reason: messages[i].id);
      expect(
        messages[i].interaction == null,
        rows[i]['answers'] == null,
        reason: messages[i].id,
      );
    }
    final said = messages
        .firstWhere((m) => m.interaction != null)
        .interaction!
        .answer!;
    expect(said.choices['Quali lingue?'], ['IT', 'EN']);
    expect(said.texts, {'Quale tema?': 'ma scuro'});
    // Una run è una risposta sola: le stesse voci le compone l'iPhone.
    expect([
      for (final e in phoneChatEntries(messages))
        if (e.turn case final turn?)
          {
            'id': e.id,
            'answer': turn.answer,
            'running': turn.running,
            'tools': [
              for (final o in turn.outcomes)
                {'target': o.target, 'ok': o.ok, 'output': o.output},
            ],
          },
    ], expected['turns']);
  });

  test('session_event_chat_message.json: il messaggio spinto dal PC', () {
    final fixture = _read('session_event_chat_message.json');
    final message = fixture['message'] as Map<String, Object?>;
    final data = message['data'] as Map<String, Object?>;
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(message['event'], 'chat.message');
    expect(data['project'], expected['project']);
    expect(data['sessionId'], expected['sessionId']);
    final m = PhoneMessage.fromJson(data['message'])!;
    expect(m.id, expected['messageId']);
    expect(m.isUser, expected['isUser']);
    final done = fixture['done'] as Map<String, Object?>;
    expect(done['event'], 'chat.done');
    expect((done['data'] as Map)['sessionId'], expected['sessionId']);
  });

  test('session_agent_access.json: se da qui l\'agente lavora', () {
    final fixture = _read('session_agent_access.json');
    final state = PhoneAccessState.fromJson(
      (fixture['message'] as Map<String, Object?>)['result']
          as Map<String, Object?>,
    );
    expect({
      'allowed': state.allowed,
      'mode': state.mode,
      'asking': state.asking,
      'refused': state.refused,
      'works': state.works,
    }, fixture['expect']);
    expect((fixture['event'] as Map)['event'], 'agent.access');
  });

  test('session_focus_get.json: la chat che il PC mostra', () {
    final fixture = _read('session_focus_get.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    expect(result, fixture['expect']);
  });

  test('session_interactions_phone_decides.json: l\'invio WhatsApp si '
      'decide anche dal telefono', () {
    final fixture = _read('session_interactions_phone_decides.json');
    final result =
        (fixture['message'] as Map<String, Object?>)['result']
            as Map<String, Object?>;
    final item = PhoneInteraction.fromJson(
      (result['interactions'] as List).single,
    )!;
    final expected = fixture['expect'] as Map<String, Object?>;
    expect(item.id, expected['id']);
    expect(item.isApproval, expected['isApproval']);
    expect(item.phoneDecides, expected['phoneDecides']);
    expect(item.detail, expected['detail']);
    final answer = fixture['answer'] as Map<String, Object?>;
    expect(answer['method'], 'interaction.answer');
    expect((answer['params'] as Map)['approve'], isTrue);
  });
}
