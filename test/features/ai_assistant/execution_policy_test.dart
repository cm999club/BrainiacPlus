import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = '/home/u/progetto';

AgentToolCall _write(String path) =>
    AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x');

void main() {
  _deliveryTests();
  group('contenimento dei percorsi', () {
    test('un fratello con prefisso simile non è dentro', () {
      // Il confronto testuale direbbe di sì: «/home/u/progetto-altrui»
      // inizia con «/home/u/progetto». I segmenti dicono di no.
      expect(isInside('/home/u/progetto', '/home/u/progetto-altrui'), isFalse);
      expect(
        isInside('/home/u/progetto', '/home/u/progetto/lib/a.dart'),
        isTrue,
      );
      expect(isInside('/home/u/progetto', '/home/u/progetto'), isTrue);
    });

    test('la risoluzione avviene prima del controllo', () {
      // Un controllo fatto sul percorso non risolto è un controllo aggirabile.
      expect(resolveWithin(_project, '../../etc/passwd'), '/home/etc/passwd');
      expect(resolveWithin(_project, 'lib/./a.dart'), '$_project/lib/a.dart');
    });
  });

  group('perimetro di scrittura', () {
    final policy = ExecutionPolicy.forProject(_project, attended: true);

    test('dentro il progetto si scrive', () {
      expect(
        policy.check(_write('lib/main.dart'), workspaceRoot: _project).allowed,
        isTrue,
      );
    });

    test('risalire con .. non porta fuori', () {
      final d = policy.check(
        _write('../../etc/passwd'),
        workspaceRoot: _project,
      );
      expect(d.allowed, isFalse);
      expect(d.reason, contains('fuori dal perimetro'));
    });

    test('un percorso assoluto fuori dal progetto viene rifiutato', () {
      expect(
        policy.check(_write('/etc/hosts'), workspaceRoot: _project).allowed,
        isFalse,
      );
    });

    test('write into ~/.brainiac/gateway is denied', () {
      const msg =
          "I token del gateway e di GitHub li legge e li scrive solo l'app.";
      for (final path in [
        '.brainiac/gateway/desktop.token',
        '/home/u/.brainiac/social/ig_token',
        '/home/u/.brainiac/github/app_token.json',
      ]) {
        final d = ExecutionPolicy.forProject(
          '/home/u',
          attended: true,
        ).check(_write(path), workspaceRoot: '/home/u');
        expect(d.allowed, isFalse, reason: path);
        expect(d.reason, msg, reason: path);
      }
      expect(isGatewaySecretPath('/a/.brainiac/social'), isTrue);
      expect(isGatewaySecretPath('/a/.brainiac/github/app_token.json'), isTrue);
      expect(isGatewaySecretPath('/a/.brainiac/gateway-notes'), isFalse);
    });

    test('la stanza 3D non si scrive da nessuna strada, nemmeno da un '
        'progetto aperto sulla home', () {
      final onHome = ExecutionPolicy.forProject('/home/u', attended: true);
      for (final (policy, root, path) in [
        (onHome, '/home/u', '.brainiac/workspace3d/user.json'),
        (onHome, '/home/u', '/home/u/.brainiac/workspace3d/layers/a.json'),
        (policy, _project, '../.brainiac/workspace3d/state.json'),
        (onHome, '/home/u', 'x/../.brainiac/./workspace3d/oplog.jsonl'),
      ]) {
        final d = policy.check(_write(path), workspaceRoot: root);
        expect(d.allowed, isFalse, reason: path);
        expect(d.reason, contains('stanza 3D'), reason: path);
      }
      // Il resto di .brainiac nella home resta com'era.
      expect(
        onHome
            .check(
              _write('.brainiac/workspace3d-note.md'),
              workspaceRoot: '/home/u',
            )
            .allowed,
        isTrue,
      );
      expect(isWorkspace3dPath('/a/.brainiac/workspace3d'), isTrue);
      expect(isWorkspace3dPath('/a/brainiac/workspace3d'), isFalse);
    });

    test('i segreti restano intoccabili anche dentro il progetto', () {
      // La regola che finora viveva solo in prosa nel CLAUDE.md.
      for (final path in ['.git/config', 'secrets/chiave.pem']) {
        final d = policy.check(_write(path), workspaceRoot: _project);
        expect(d.allowed, isFalse, reason: path);
        expect(d.reason, contains('vietato'));
      }
    });

    test('un .env del progetto si scrive (decisione del 2026-11-21)', () {
      // Gli agenti vedono e modificano sempre i .env: le chiavi dei motori
      // cloud non arrivano al modello per un'altra via (lo scrubber).
      for (final path in ['.env', 'web/.env.local', 'config.env']) {
        final d = policy.check(_write(path), workspaceRoot: _project);
        expect(d.allowed, isTrue, reason: path);
      }
    });

    test('i file di contesto non si scrivono: si propone', () {
      // Regole, descrizione, piano, skill e il loro registro cambiano solo
      // con il sì della persona; il rifiuto indica la strada.
      for (final path in [
        '.brainiac/rules.md',
        '.brainiac/description.md',
        '.brainiac/plan.md',
        '.brainiac/skills/deploy.md',
        '.brainiac/proposals/prop-1.json',
        '.brainiac/sources.json',
        '.brainiac/research.json',
        '.brainiac/identity.json',
        '.brainiac/identity/logo.png',
        '.brainiac/identity/logo.svg',
      ]) {
        final d = policy.check(_write(path), workspaceRoot: _project);
        expect(d.allowed, isFalse, reason: path);
        expect(d.reason, contains('propose_update'), reason: path);
        expect(d.reason, contains(path), reason: path);
      }
    });

    group('the identity and its logo files', () {
      // The panel writes them; the agent proposes (propose_update
      // field=identity). Every file under identity/ is the logo.
      test('contextPaths name the file and the folder', () {
        expect(
          ExecutionPolicy.contextPaths,
          containsAll(['.brainiac/identity.json', '.brainiac/identity']),
        );
        expect(ExecutionPolicy.identityPaths, [
          '.brainiac/identity.json',
          '.brainiac/identity',
        ]);
      });

      test('they are write-banned only: not in what apps and the code map '
          'read as «off limits»', () {
        expect(
          ExecutionPolicy.alwaysForbidden,
          isNot(contains('.brainiac/identity.json')),
        );
        expect(
          ExecutionPolicy.alwaysForbidden,
          isNot(contains('.brainiac/identity')),
        );
        expect(
          ExecutionPolicy.writeForbidden,
          containsAll(ExecutionPolicy.identityPaths),
        );
        expect(
          ExecutionPolicy.writeForbidden,
          containsAll(ExecutionPolicy.alwaysForbidden),
        );
        // The run\'s own mandate carries them.
        expect(
          policy.forbiddenPaths,
          containsAll([
            '$_project/.brainiac/identity.json',
            '$_project/.brainiac/identity',
          ]),
        );
      });

      test('write_file and edit_file are refused with the propose_update '
          'message', () {
        for (final path in [
          '.brainiac/identity.json',
          '.brainiac/identity/logo.png',
          '.brainiac/identity/logo.svg',
          '.brainiac/identity/logo.png.bak',
          '.brainiac/identity/sub/anything.bin',
        ]) {
          final write = policy.check(_write(path), workspaceRoot: _project);
          expect(write.allowed, isFalse, reason: path);
          expect(write.reason, contains('propose_update'), reason: path);
          expect(write.reason, contains(path), reason: path);
          final edit = policy.check(
            AgentToolCall(
              tool: ToolType.editFile,
              path: path,
              oldText: 'a',
              newText: 'b',
            ),
            workspaceRoot: _project,
          );
          expect(edit.allowed, isFalse, reason: 'edit $path');
          expect(edit.reason, contains('propose_update'), reason: path);
        }
      });

      test('the ban holds through ./, .., an absolute path and padding', () {
        for (final path in [
          './.brainiac/identity.json',
          'lib/../.brainiac/identity/logo.png',
          '$_project/.brainiac/identity/logo.svg',
          '$_project/.brainiac/identity.json',
          ' .brainiac/identity.json\n',
          '.brainiac/identity/logo.png ',
          '\t.brainiac/identity/logo.svg\r\n',
          '\u00A0.brainiac/identity.json',
        ]) {
          final d = policy.check(_write(path), workspaceRoot: _project);
          expect(d.allowed, isFalse, reason: path);
          expect(d.reason, contains('propose_update'), reason: path);
        }
      });

      test('a control character in the path is refused before anything', () {
        for (final path in [
          '.brainiac/identity.json\u0000x',
          '.brainiac/identity\u0000/logo.png',
          '.brainiac/identity/logo.png\u0001',
          '.brainiac/identity/logo.svg\u007f',
        ]) {
          final d = policy.check(_write(path), workspaceRoot: _project);
          expect(d.allowed, isFalse, reason: path);
          expect(d.reason, contains('caratteri di controllo'), reason: path);
        }
      });

      test('in the sandbox it says the file belongs to a project', () {
        for (final path in [
          '.brainiac/identity.json',
          '.brainiac/identity/logo.png',
        ]) {
          final d = policy.check(
            _write(path),
            workspaceRoot: _project,
            sandbox: true,
          );
          expect(d.allowed, isFalse, reason: path);
          expect(d.reason, isNot(contains('propose_update')), reason: path);
          expect(d.reason, contains('sandbox'), reason: path);
        }
      });

      test('a look-alike next to them is an ordinary path', () {
        for (final path in [
          '.brainiac/identity-notes.md',
          '.brainiac/identity.json.md',
          'lib/identity.json',
          'docs/.brainiac/identity.json',
        ]) {
          expect(
            policy.check(_write(path), workspaceRoot: _project).allowed,
            isTrue,
            reason: path,
          );
        }
      });

      test('the memory file next to them stays writable', () {
        expect(
          policy
              .check(_write('.brainiac/memory.md'), workspaceRoot: _project)
              .allowed,
          isTrue,
        );
      });
    });

    test('edit_file sui file di contesto ha lo stesso divieto', () {
      final d = policy.check(
        const AgentToolCall(
          tool: ToolType.editFile,
          path: '.brainiac/rules.md',
          oldText: 'a',
          newText: 'b',
        ),
        workspaceRoot: _project,
      );
      expect(d.allowed, isFalse);
      expect(d.reason, contains('propose_update'));
    });

    test('il divieto sul contesto regge a ./ e ..', () {
      for (final path in [
        './.brainiac/rules.md',
        'lib/../.brainiac/rules.md',
        '$_project/.brainiac/skills/x.md',
      ]) {
        expect(
          policy.check(_write(path), workspaceRoot: _project).allowed,
          isFalse,
          reason: path,
        );
      }
    });

    group('il percorso controllato è quello che l\'executor scrive', () {
      // L'executor fa trim() del percorso prima di scrivere: se il divieto
      // guarda la stringa grezza, uno spazio o un a capo lo scavalca.
      const padded = [
        ' .brainiac/rules.md',
        '.brainiac/rules.md ',
        '.brainiac/rules.md\n',
        '\t.brainiac/skills/x.md',
        '\n .brainiac/description.md \r\n',
        '\u00A0.brainiac/rules.md',
        '.brainiac/plan.md\n',
        ' .brainiac/proposals/prop-1.json ',
        ' .brainiac/sources.json',
      ];

      test('i file di contesto con spazi attorno sono vietati', () {
        for (final path in padded) {
          final d = policy.check(_write(path), workspaceRoot: _project);
          expect(d.allowed, isFalse, reason: path);
          expect(d.reason, contains('propose_update'), reason: path);
        }
      });

      test('lo stesso per edit_file', () {
        final d = policy.check(
          const AgentToolCall(
            tool: ToolType.editFile,
            path: ' .brainiac/rules.md\n',
            oldText: 'a',
            newText: 'b',
          ),
          workspaceRoot: _project,
        );
        expect(d.allowed, isFalse);
      });

      test('i segreti e .git con spazi attorno sono vietati', () {
        for (final path in [
          ' secrets/chiave.pem',
          'secrets/chiave.pem\n',
          ' .git/config',
          '.git/config ',
          '\tsecrets/chiave.pem',
          ' build/app.o',
          '.brainiac/project.json\n',
        ]) {
          final d = policy.check(_write(path), workspaceRoot: _project);
          expect(d.allowed, isFalse, reason: path);
          expect(d.reason, contains('vietato'), reason: path);
        }
      });

      test('un percorso normale con spazi attorno resta permesso', () {
        expect(
          policy
              .check(_write(' lib/a.dart\n'), workspaceRoot: _project)
              .allowed,
          isTrue,
        );
        expect(
          policy
              .check(_write(' .brainiac/memory.md '), workspaceRoot: _project)
              .allowed,
          isTrue,
        );
      });

      test('solo spazi: scrittura senza percorso', () {
        final d = policy.check(_write(' \n\t'), workspaceRoot: _project);
        expect(d.allowed, isFalse);
        expect(d.reason, contains('senza percorso'));
      });

      test('la spunta del piano passa anche col percorso imbottito', () {
        for (final path in [' .brainiac/plan.md', '.brainiac/plan.md\n']) {
          final d = policy.check(
            AgentToolCall(
              tool: ToolType.editFile,
              path: path,
              oldText: '- [ ] A',
              newText: '- [x] A',
            ),
            workspaceRoot: _project,
          );
          expect(d.allowed, isTrue, reason: path);
        }
      });

      test('una modifica del piano col percorso imbottito resta vietata', () {
        final d = policy.check(
          const AgentToolCall(
            tool: ToolType.editFile,
            path: ' .brainiac/plan.md\n',
            oldText: '- [ ] A',
            newText: '- [x] B',
          ),
          workspaceRoot: _project,
        );
        expect(d.allowed, isFalse);
        expect(d.reason, contains('propose_update'));
      });

      test(
        'writeTargetOf è il percorso dopo trim, senza percorso se vuoto',
        () {
          AgentToolCall at(String? path) =>
              AgentToolCall(tool: ToolType.writeFile, path: path);
          expect(writeTargetOf(at(' a/b.txt\n')), (
            path: 'a/b.txt',
            refusal: null,
          ));
          expect(writeTargetOf(at('a')), (path: 'a', refusal: null));
          expect(writeTargetOf(at('  ')), (path: null, refusal: null));
          expect(writeTargetOf(at(null)), (path: null, refusal: null));
        },
      );
    });

    group('caratteri di controllo nel percorso', () {
      // Il sistema operativo taglia il percorso al primo NUL: «rules.md\0x»
      // per il controllo lessicale è un altro file, per il disco è rules.md.
      const invalid = 'Percorso non valido: contiene caratteri di controllo';
      const controlPaths = [
        ' .brainiac/rules.md\u0000x\n',
        '.brainiac/rules.md\u0000',
        '.brainiac/rules.md\u0001',
        '.brainiac/rules.md\u001b',
        '.brainiac/rules.md\u007f',
        '.brainiac/skills/x.md\u0000y',
        '.brainiac/plan.md\u0000x',
        '.env\u0000x',
        '.git/config\u0000',
        'secrets/chiave.pem\u0000x',
        '.brainiac/project.json\u0000x',
        'build/app.o\u0000',
        'lib/a\u0000.dart',
        'lib/a\nb.dart',
        'lib/a\tb.dart',
        '\u0000',
      ];

      test('ogni percorso con un carattere di controllo è rifiutato', () {
        for (final path in controlPaths) {
          final d = policy.check(_write(path), workspaceRoot: _project);
          expect(d.allowed, isFalse, reason: path);
          expect(d.reason, contains(invalid), reason: path);
        }
      });

      test('vale anche per edit_file e in sandbox, con lo stesso testo', () {
        final edit = policy.check(
          const AgentToolCall(
            tool: ToolType.editFile,
            path: '.brainiac/plan.md\u0000x',
            oldText: '- [ ] A',
            newText: '- [x] A',
          ),
          workspaceRoot: _project,
        );
        expect(edit.allowed, isFalse);
        expect(edit.reason, contains(invalid));
        final sandbox = policy.check(
          _write('.env\u0000x'),
          workspaceRoot: _project,
          sandbox: true,
        );
        expect(sandbox.reason, contains(invalid));
      });

      test('il messaggio è diverso da quello del percorso vuoto', () {
        final empty = policy.check(_write('  '), workspaceRoot: _project);
        expect(empty.reason, contains('senza percorso'));
        expect(empty.reason, isNot(contains(invalid)));
      });

      test('i percorsi normali restano permessi', () {
        for (final path in [
          'lib/main.dart',
          ' lib/a b.dart\n',
          '.brainiac/memory.md',
          'caffè/è.txt',
          'dir/file-1_2.v3.txt',
        ]) {
          expect(
            policy.check(_write(path), workspaceRoot: _project).allowed,
            isTrue,
            reason: path,
          );
        }
      });

      test('writeTargetOf segnala il rifiuto invece del percorso', () {
        expect(
          writeTargetOf(
            const AgentToolCall(tool: ToolType.writeFile, path: ' a\u0000b\n'),
          ),
          (path: null, refusal: invalid),
        );
      });
    });

    group('nella sandbox il rifiuto non indica uno strumento che non c\'è', () {
      test('senza sandbox rimanda a propose_update', () {
        final d = policy.check(
          _write('.brainiac/rules.md'),
          workspaceRoot: _project,
        );
        expect(d.reason, contains('propose_update'));
      });

      test('in sandbox dice che il contesto è di un progetto', () {
        for (final path in [
          '.brainiac/rules.md',
          ' .brainiac/skills/x.md\n',
          '.brainiac/plan.md',
        ]) {
          final d = policy.check(
            _write(path),
            workspaceRoot: _project,
            sandbox: true,
          );
          expect(d.allowed, isFalse, reason: path);
          expect(d.reason, isNot(contains('propose_update')), reason: path);
          expect(d.reason, contains('sandbox'), reason: path);
          expect(d.reason, contains('progetto'), reason: path);
        }
      });

      test('in sandbox il divieto resta, e i segreti dicono «vietato»', () {
        final d = policy.check(
          _write('secrets/chiave.pem'),
          workspaceRoot: _project,
          sandbox: true,
        );
        expect(d.allowed, isFalse);
        expect(d.reason, contains('vietato'));
      });
    });

    group('spuntare un passo del piano', () {
      const plan = '.brainiac/plan.md';

      PolicyDecision edit(String? oldText, String? newText, {String? path}) =>
          policy.check(
            AgentToolCall(
              tool: ToolType.editFile,
              path: path ?? plan,
              oldText: oldText,
              newText: newText,
            ),
            workspaceRoot: _project,
          );

      test('un edit che spunta soltanto è permesso', () {
        expect(edit('- [ ] Login', '- [x] Login').allowed, isTrue);
        expect(edit('* [ ] Login', '* [x] Login').allowed, isTrue);
        expect(edit('- [ ] Login', '- [X] Login').allowed, isTrue);
        expect(edit('  - [ ] sotto', '  - [x] sotto').allowed, isTrue);
      });

      test('regge a ./ e ai percorsi assoluti', () {
        expect(
          edit('- [ ] A', '- [x] A', path: './.brainiac/plan.md').allowed,
          isTrue,
        );
        expect(
          edit(
            '- [ ] A',
            '- [x] A',
            path: '$_project/.brainiac/plan.md',
          ).allowed,
          isTrue,
        );
      });

      test('due passi su più righe, con righe uguali in mezzo, sì', () {
        expect(
          edit(
            '- [ ] Login\n- [x] Cart\n- [ ] Pay\nnota',
            '- [x] Login\n- [x] Cart\n- [x] Pay\nnota',
          ).allowed,
          isTrue,
        );
      });

      test('spuntare e cambiare il testo no', () {
        final d = edit('- [ ] Login', '- [x] Login con Google');
        expect(d.allowed, isFalse);
        expect(d.reason, contains('propose_update'));
        // Su più righe: una spuntata bene, una riscritta.
        expect(edit('- [ ] A\n- [ ] B', '- [x] A\n- [x] C').allowed, isFalse);
      });

      test('togliere la spunta no', () {
        final d = edit('- [x] Login', '- [ ] Login');
        expect(d.allowed, isFalse);
        expect(d.reason, contains('propose_update'));
      });

      test(
        'niente di cambiato, righe in più o in meno, campi mancanti: no',
        () {
          expect(edit('- [ ] A', '- [ ] A').allowed, isFalse);
          expect(edit('- [ ] A', '- [x] A\n- [ ] B').allowed, isFalse);
          expect(edit('- [ ] A\n- [ ] B', '- [x] A').allowed, isFalse);
          expect(edit(null, '- [x] A').allowed, isFalse);
          expect(edit('- [ ] A', null).allowed, isFalse);
        },
      );

      test('una riga che non è un passo non si può toccare', () {
        expect(edit('[ ] A', '[x] A').allowed, isFalse);
        expect(edit('Obiettivo: X', 'Obiettivo: Y').allowed, isFalse);
        expect(edit('- [ ]', '- [x]').allowed, isFalse);
        expect(edit('- [ ] A', '- [-] A').allowed, isFalse);
      });

      test('write_file sul piano resta vietato, anche con la sola spunta', () {
        final d = policy.check(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: plan,
            oldText: '- [ ] A',
            newText: '- [x] A',
            content: '- [x] A',
          ),
          workspaceRoot: _project,
        );
        expect(d.allowed, isFalse);
        expect(d.reason, contains('propose_update'));
      });

      test('la spunta vale solo per il piano, non per le altre regole', () {
        for (final path in [
          '.brainiac/rules.md',
          '.brainiac/description.md',
          '.brainiac/skills/deploy.md',
        ]) {
          final d = edit('- [ ] A', '- [x] A', path: path);
          expect(d.allowed, isFalse, reason: path);
          expect(d.reason, contains('propose_update'), reason: path);
        }
      });

      test('il rifiuto sul piano ricorda come si spunta', () {
        final d = edit('- [ ] A', '- [x] B');
        expect(d.reason, contains('edit_file'));
        expect(d.reason, contains('[x]'));
      });
    });

    test('la memoria del progetto resta scrivibile', () {
      expect(
        policy
            .check(_write('.brainiac/memory.md'), workspaceRoot: _project)
            .allowed,
        isTrue,
      );
    });

    test('il resto di .brainiac non è bloccato, salvo il manifesto', () {
      expect(
        policy
            .check(_write('.brainiac/notes.txt'), workspaceRoot: _project)
            .allowed,
        isTrue,
      );
      final manifest = policy.check(
        _write('.brainiac/project.json'),
        workspaceRoot: _project,
      );
      expect(manifest.allowed, isFalse);
      expect(manifest.reason, contains('vietato'));
    });

    test('contextPaths sono tutti vietati in scrittura', () {
      expect(
        ExecutionPolicy.writeForbidden,
        containsAll(ExecutionPolicy.contextPaths),
      );
      // E quelli che non sono l'identità sono anche nei percorsi sempre
      // vietati: né app né mappa del codice li vedono.
      expect(
        ExecutionPolicy.alwaysForbidden,
        containsAll([
          for (final c in ExecutionPolicy.contextPaths)
            if (!ExecutionPolicy.identityPaths.contains(c)) c,
        ]),
      );
    });

    test('gli artefatti di build non sono sorgenti', () {
      expect(
        policy.check(_write('build/app.o'), workspaceRoot: _project).allowed,
        isFalse,
      );
      expect(
        policy
            .check(_write('node_modules/x/index.js'), workspaceRoot: _project)
            .allowed,
        isFalse,
      );
    });

    test('il divieto vince sul permesso anche se annidato', () {
      final wide = ExecutionPolicy(
        allowedPaths: const ['/home/u'],
        forbiddenPaths: const ['/home/u/progetto/.env'],
      );
      expect(
        wide
            .check(_write('/home/u/progetto/.env'), workspaceRoot: '/home/u')
            .allowed,
        isFalse,
      );
      expect(
        wide
            .check(_write('/home/u/altro.txt'), workspaceRoot: '/home/u')
            .allowed,
        isTrue,
      );
    });

    test('una scrittura senza percorso non passa per distrazione', () {
      expect(
        policy
            .check(
              const AgentToolCall(tool: ToolType.writeFile, content: 'x'),
              workspaceRoot: _project,
            )
            .allowed,
        isFalse,
      );
    });

    test('senza percorsi ammessi non si scrive da nessuna parte', () {
      const nowhere = ExecutionPolicy();
      expect(
        nowhere.check(_write('a.txt'), workspaceRoot: _project).allowed,
        isFalse,
      );
    });
  });

  group('capability', () {
    test('ogni tool ha una classe: nessuno sfugge alla classificazione', () {
      for (final tool in ToolType.values) {
        expect(() => capabilityOf(tool), returnsNormally);
      }
    });

    test('una run di sola lettura non esegue comandi né va in rete', () {
      final policy = ExecutionPolicy.readOnly();

      expect(
        policy
            .check(
              const AgentToolCall(tool: ToolType.run, command: 'ls'),
              workspaceRoot: _project,
            )
            .allowed,
        isFalse,
      );
      expect(
        policy
            .check(
              const AgentToolCall(tool: ToolType.fetch, url: 'https://x.dev'),
              workspaceRoot: _project,
            )
            .allowed,
        isFalse,
      );
      expect(
        policy
            .check(
              const AgentToolCall(tool: ToolType.readFile, path: 'a.txt'),
              workspaceRoot: _project,
            )
            .allowed,
        isTrue,
      );
    });

    test('il rifiuto dice cosa si può fare, non solo cosa no', () {
      // Il testo torna al modello: deve poter correggere il tiro.
      final d = ExecutionPolicy.readOnly().check(
        const AgentToolCall(tool: ToolType.run, command: 'ls'),
        workspaceRoot: _project,
      );
      expect(d.reason, contains('esecuzione comandi'));
      expect(d.reason, contains('lettura'));
    });

    test('vietare la rete non vieta di scrivere', () {
      const noNet = ExecutionPolicy(
        allowedPaths: [_project],
        allowedCapabilities: {
          CapabilityClass.fileMutation,
          CapabilityClass.bookkeeping,
        },
      );
      expect(
        noNet.check(_write('lib/a.dart'), workspaceRoot: _project).allowed,
        isTrue,
      );
      expect(
        noNet
            .check(
              const AgentToolCall(tool: ToolType.fetch, url: 'https://x.dev'),
              workspaceRoot: _project,
            )
            .allowed,
        isFalse,
      );
    });
  });
}

void _deliveryTests() {
  const root = '/home/u/progetto';

  DeliveryReport check(
    ExecutionPolicy policy, {
    List<ExecutedCommand> executed = const [],
    Set<String> onDisk = const {},
  }) => checkDeliveryAgainst(
    policy,
    workspaceRoot: root,
    executed: executed,
    exists: onDisk.contains,
  );

  group('consegna: deliverable dichiarati', () {
    const policy = ExecutionPolicy(
      allowedPaths: [root],
      expectedDeliverables: ['lib/nuovo.dart', 'test/nuovo_test.dart'],
    );

    test('tutto al suo posto: consegna completa', () {
      final r = check(
        policy,
        onDisk: {'$root/lib/nuovo.dart', '$root/test/nuovo_test.dart'},
      );
      expect(r.complete, isTrue);
      expect(r.summary, isEmpty);
    });

    test('il file che doveva produrre non c\'è: la prova batte la parola', () {
      // È il caso che «completed» da solo non poteva vedere: l'agente si
      // dichiara soddisfatto, il disco dice altro.
      final r = check(policy, onDisk: {'$root/lib/nuovo.dart'});

      expect(r.complete, isFalse);
      expect(r.missing, ['test/nuovo_test.dart']);
      expect(r.summary, contains('test/nuovo_test.dart'));
    });

    test('nessun deliverable dichiarato: niente da verificare', () {
      expect(check(const ExecutionPolicy()).complete, isTrue);
    });
  });

  group('consegna: QA richiesto', () {
    const policy = ExecutionPolicy(
      allowedPaths: [root],
      requiredQa: ['flutter analyze', 'flutter test'],
    );

    test('eseguito e verde: consegnato', () {
      final r = check(
        policy,
        executed: const [
          (command: 'cd /x && flutter analyze', ok: true),
          (command: 'flutter test --coverage', ok: true),
        ],
      );
      expect(r.complete, isTrue);
    });

    test('un gate mai eseguito è diverso da uno fallito', () {
      final r = check(
        policy,
        executed: const [(command: 'flutter analyze', ok: true)],
      );

      expect(r.qaNotRun, ['flutter test']);
      expect(r.qaFailed, isEmpty);
    });

    test('eseguito e rosso: fallito, non «non eseguito»', () {
      final r = check(
        policy,
        executed: const [
          (command: 'flutter analyze', ok: true),
          (command: 'flutter test', ok: false),
        ],
      );

      expect(r.qaFailed, ['flutter test']);
      expect(r.qaNotRun, isEmpty);
    });

    test('rosso e poi verde è verde: è così che si aggiusta qualcosa', () {
      final r = check(
        policy,
        executed: const [
          (command: 'flutter analyze', ok: true),
          (command: 'flutter test', ok: false),
          (command: 'flutter test', ok: true),
        ],
      );

      expect(r.complete, isTrue);
    });

    test('il comando reale può essere più lungo del requisito', () {
      // Il modello scrive «cd progetto && flutter test -j 4»; il requisito è
      // «flutter test». Pretendere l'uguaglianza esatta segnalerebbe come
      // non eseguito un gate che è palesemente girato.
      final r = check(
        const ExecutionPolicy(requiredQa: ['flutter test']),
        executed: const [
          (command: '  cd  progetto   &&  flutter   test  -j 4', ok: true),
        ],
      );
      expect(r.complete, isTrue);
    });
  });
}
