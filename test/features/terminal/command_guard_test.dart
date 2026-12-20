import 'package:brainiac_plus/features/terminal/services/command_guard.dart';
import 'package:brainiac_plus/features/terminal/services/legacy_command_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final guard = CommandGuard();

  group('CommandGuard — dangerous commands', () {
    const dangerous = <String>[
      'rm -rf /',
      'rm -fr ~',
      'sudo rm -rf /var',
      'ls; rm -rf /home',
      'dd if=/dev/zero of=/dev/sda',
      'mkfs.ext4 /dev/sda1',
      'shutdown now',
      'reboot',
      'poweroff',
      'git push --force',
      'git push -f origin main',
      'chmod -R 777 /',
      ':(){ :|:& };:',
      'echo x > /dev/sda',
    ];

    for (final cmd in dangerous) {
      test('flags `$cmd`', () {
        final check = guard.assess(cmd);
        expect(check.isDangerous, isTrue, reason: cmd);
        expect(check.reason, isNotNull);
      });
    }
  });

  group('CommandGuard — safe commands', () {
    const safe = <String>[
      'ls -la',
      'git status',
      'git push',
      'echo hello',
      'rm file.txt',
      'grep -rf patterns.txt .',
      'cat /etc/hostname',
      'flutter test',
      '',
    ];

    for (final cmd in safe) {
      test('allows `$cmd`', () {
        expect(guard.assess(cmd).isDangerous, isFalse, reason: cmd);
      });
    }
  });

  group('i wrapper non nascondono il comando', () {
    final guard = CommandGuard();

    test('pkexec, doas e run0 si pelano come sudo', () {
      // Prima si toglieva solo ^sudo: questi passavano tutti come sicuri,
      // in terminale E nelle run dell'agente.
      expect(guard.assess('pkexec rm -rf /home/x').isDangerous, isTrue);
      expect(guard.assess('doas rm -rf /').isDangerous, isTrue);
      expect(guard.assess('run0 mkfs.ext4 /dev/sda').isDangerous, isTrue);
    });

    test('un percorso assoluto non è un travestimento', () {
      expect(
        guard.assess('pkexec /usr/bin/rm -rf /home/x').isDangerous,
        isTrue,
      );
      expect(guard.assess('/bin/rm -rf /tmp/x').isDangerous, isTrue);
    });

    test('i wrapper con opzioni e i wrapper annidati', () {
      expect(guard.assess('nice -n 10 rm -rf build').isDangerous, isTrue);
      expect(guard.assess('env FOO=1 mkfs.ext4 /dev/sda').isDangerous, isTrue);
      expect(guard.assess('sudo nice -n 5 rm -rf /').isDangerous, isTrue);
      expect(
        guard.assess('nohup dd if=/dev/zero of=/dev/sda').isDangerous,
        isTrue,
      );
    });

    test('il pelamento avviene dentro la segmentazione', () {
      expect(guard.assess('ls; pkexec mkfs.ext4 /dev/sda').isDangerous, isTrue);
      expect(guard.assess('echo ok && doas shutdown now').isDangerous, isTrue);
    });

    test('il pelamento non trasforma la guardia in un allarme continuo', () {
      // Il controllo che vale quanto i positivi: comandi normali, anche
      // wrappati, restano sicuri.
      expect(guard.assess('env FOO=1 flutter test').isDangerous, isFalse);
      expect(guard.assess('sudo apt install htop').isDangerous, isFalse);
      expect(guard.assess('nice -n 10 dart format .').isDangerous, isFalse);
      expect(guard.assess('pkexec apt update').isDangerous, isFalse);
      expect(guard.assess('time flutter build linux').isDangerous, isFalse);
    });
  });

  group('i bypass trovati dalla revisione avversariale', () {
    final guard = CommandGuard();

    test('il valore di un\'opzione non diventa la testa giudicata', () {
      // «sudo -u root rm -rf /» passava per sicuro: il pelamento scartava
      // «-u» ma «root» restava come prima parola, e root non è rm.
      expect(guard.assess('sudo -u root rm -rf /').isDangerous, isTrue);
      expect(guard.assess('doas -u root shutdown now').isDangerous, isTrue);
      expect(guard.assess('env -u PATH rm -rf /').isDangerous, isTrue);
      expect(
        guard.assess('sudo -u www-data mkfs.ext4 /dev/sda1').isDangerous,
        isTrue,
      );
    });

    test('un wrapper col percorso assoluto si pela lo stesso', () {
      expect(guard.assess('/usr/bin/sudo rm -rf /').isDangerous, isTrue);
      expect(guard.assess('/bin/env rm -rf /').isDangerous, isTrue);
      expect(guard.assess('/usr/bin/nice -n 10 rm -rf /').isDangerous, isTrue);
    });

    test('le virgolette negli assegnamenti di env non spezzano', () {
      // «env FOO="a b" rm -rf /» diventava cinque parole invece di quattro,
      // e la testa giudicata era «b"».
      expect(guard.assess('env FOO="a b" rm -rf /').isDangerous, isTrue);
      expect(
        guard.assess("env FOO='a b' mkfs.ext4 /dev/sda").isDangerous,
        isTrue,
      );
    });

    test('env -i non scarta il comando (opzione senza valore)', () {
      // -i prende un valore per stdbuf ma NON per env: la regola è per
      // wrapper, non globale.
      expect(guard.assess('env -i rm -rf /').isDangerous, isTrue);
    });

    test('env -iS non scarta il comando: la parola dopo è il comando', () {
      // Letto come gruppo, -iS si prendeva «rm» come valore e la testa
      // giudicata diventava «-rf».
      expect(guard.assess('FOO=1 env -iS rm -rf /').isDangerous, isTrue);
      expect(
        guard.assess('env -iS timeout 5 git push --force').isDangerous,
        isTrue,
      );
      // Solo un payload vuoto lascia la testa alla parola dopo.
      expect(guard.assess("FOO=1 env -iS '' rm -rf /").isDangerous, isTrue);
      expect(guard.assess('FOO=1 env -iS flutter test').isDangerous, isFalse);
    });

    test('la parola dopo -S si legge anche come valore scartato', () {
      // Con -iS l'env di uutils scarta la parola ed esegue il resto (provato:
      // `env -iS foo echo x` stampa x); GNU esegue «parola resto».
      expect(
        guard.assess('FOO=1 env -iS foo rm -rf /home').isDangerous,
        isTrue,
      );
      expect(
        guard.assess('FOO=1 env -iS foo mkfs.ext4 /dev/sda1').isDangerous,
        isTrue,
      );
      expect(guard.assess('env -iS foo git push --force').isDangerous, isTrue);
      expect(
        guard.assess("env -iS 'timeout 5' git push --force").isDangerous,
        isTrue,
      );
      // E dopo un -S da solo la parola è il comando.
      expect(guard.assess('FOO=1 env -S rm -rf /').isDangerous, isTrue);
      expect(
        guard.assess('FOO=1 env --split-string rm -rf /home').isDangerous,
        isTrue,
      );
      expect(guard.assess('FOO=1 env -S flutter test').isDangerous, isFalse);
    });

    test('il payload di env -S si spezza e continua nel resto', () {
      expect(guard.assess("FOO=1 env -S 'rm -rf /home'").isDangerous, isTrue);
      expect(
        guard.assess("FOO=1 env -S'timeout 5' rm -rf /home").isDangerous,
        isTrue,
      );
      expect(
        guard.assess("env -S 'nice -n 5' env -iS git push --force").isDangerous,
        isTrue,
      );
      expect(guard.assess("FOO=1 env -S 'ls -la' /home").isDangerous, isFalse);
    });

    test('-a e -f di env prendono un valore', () {
      expect(guard.assess('FOO=1 env -a foo rm -rf /home').isDangerous, isTrue);
      expect(
        guard.assess('FOO=1 env -f vars.env rm -rf /home').isDangerous,
        isTrue,
      );
    });

    test('--user=root col valore attaccato non consuma il comando', () {
      expect(
        guard.assess('pkexec --user=root rm -rf /home').isDangerous,
        isTrue,
      );
    });

    test('i sicuri con opzioni restano sicuri', () {
      expect(
        guard.assess('sudo -u postgres psql -c "select 1"').isDangerous,
        isFalse,
      );
      expect(guard.assess('env FOO="a b" flutter test').isDangerous, isFalse);
    });
  });

  group('git push: la forzatura non si traveste', () {
    final guard = CommandGuard();

    void flags(List<String> commands) {
      for (final cmd in commands) {
        final check = guard.assess(cmd);
        expect(check.isDangerous, isTrue, reason: cmd);
        expect(check.reason, isNotNull, reason: cmd);
      }
    }

    void allows(List<String> commands) {
      for (final cmd in commands) {
        expect(guard.assess(cmd).isDangerous, isFalse, reason: cmd);
      }
    }

    // Il motivo è quello che l'agente legge in «Blocked destructive
    // command (...)»: si fissa, non basta che ci sia.
    void flagsAs(String reason, List<String> commands) {
      for (final cmd in commands) {
        expect(guard.assess(cmd).reason, reason, reason: cmd);
      }
    }

    test('le varianti di --force', () {
      // La regola cercava «--force» o «-f» seguiti da spazio o fine riga:
      // «--force-with-lease» ha un trattino dopo, e passava.
      flags([
        'git push --force-with-lease',
        'git push --force-with-lease=main:abc123 origin main',
        'git push --force-with-lease --force-if-includes origin main',
      ]);
    });

    test('git accetta le opzioni lunghe abbreviate', () {
      // Provato su git 2.53: «--force-w» vale --force-with-lease,
      // «--mirr» --mirror, «--dele» --delete, «--pru» --prune.
      flags([
        'git push --force-w origin main',
        'git push --mirr backup',
        'git push --dele origin feature',
        'git push --pru origin refs/heads/*:refs/heads/*',
      ]);
    });

    test('le opzioni corte raggruppate', () {
      flags([
        'git push -fu origin main',
        'git push -uf origin main',
        'git push -qf',
      ]);
    });

    test('il + davanti al refspec forza', () {
      flags([
        'git push origin +main',
        'git push origin +HEAD:refs/heads/main',
        'git push -- origin +main',
      ]);
    });

    test('mirror, prune e delete riscrivono o cancellano il remoto', () {
      flags([
        'git push --mirror backup',
        'git push --prune origin refs/heads/*:refs/heads/*',
        'git push --delete origin feature',
        'git push -d origin feature',
        'git push origin :feature',
      ]);
    });

    test('le opzioni globali prima del sottocomando', () {
      // «git -C . push -f» non comincia con «git push».
      flags([
        'git -C . push -f',
        'git -c core.pager=cat push -f',
        'git --no-pager push --force',
        'git --git-dir .git push -f',
        'git --git-dir=.git --work-tree=. push -f',
        'git -C /tmp/x -c user.name=x push --force',
      ]);
    });

    test('il percorso, le virgolette e la barra non travestono git', () {
      flags([
        '/usr/bin/git push -f',
        'nice -n 5 /usr/bin/git push --force',
        '"git" push -f',
        r'\git push -f',
        'git push "--force"',
        "git push origin '+main'",
        'GIT_TRACE=1 git push -f',
      ]);
    });

    test('send-pack è push senza porcellana', () {
      flags(['git send-pack --force origin main']);
    });

    test('un alias in linea non nasconde la forzatura', () {
      flags([
        "git -c alias.yolo='push -f' yolo",
        'git -c alias.p=push p -f origin main',
        "git -c alias.p='!git push -f' p",
        "git -c alias.a=b -c alias.b='push --force' a",
        'git --config-env=alias.p=EVIL p',
      ]);
    });

    test('i tre casi provati sul git vero', () {
      // Provati su git 2.53 contro un remoto locale, tutti «forced update»:
      // un alias «!» eredita la -c del padre; un alias che ombreggia push è
      // ignorato e gira il push vero; l'autocorrezione esegue «psuh».
      flags([
        "git -c alias.p='!git q' -c alias.q='push -f' p",
        'git -c alias.push=status push -f',
        'git -c help.autocorrect=immediate psuh -f',
      ]);
    });

    test('la configurazione in linea che forza ogni push', () {
      flags([
        'git -c remote.origin.push=+refs/heads/*:refs/heads/* push',
        'git -c remote.origin.mirror=true push',
      ]);
    });

    test('la configurazione iniettata dall\'ambiente', () {
      flags([
        "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0='push -f' git p",
        "env GIT_CONFIG_PARAMETERS=\"'alias.p'='push -f'\" git p",
      ]);
    });

    test('scrivere un alias o un refspec che forza è già la forzatura', () {
      // Un alias salvato oggi rende «git pf» un force push domani, e da
      // lì la guardia non lo vede più.
      flags([
        "git config alias.pf 'push --force'",
        "git config --global alias.pf '!git push -f'",
        "git config set alias.pf 'push -f'",
        "git config remote.origin.push '+refs/heads/*:refs/heads/*'",
        'git config remote.origin.mirror true',
      ]);
    });

    test('i push normali restano sicuri', () {
      allows([
        'git push',
        'git push origin main',
        'git push -u origin main',
        'git push --set-upstream origin feature',
        'git push --tags',
        'git push --follow-tags',
        'git push origin feature:main',
        'git push origin :',
        'git push -o ci.skip origin main',
        'git push -o +x origin main',
        'git push --push-option=ci.skip origin main',
        'git push --no-force-with-lease origin main',
        'git -C /tmp/x push',
        '/usr/bin/git push origin main',
      ]);
    });

    test('i falsi allarmi trovati sul git vero restano sicuri', () {
      // Ognuno provato su git 2.53 contro un remoto locale: nessuno forza,
      // cancella o rispecchia un ref remoto, quindi l'agente non li blocca.
      allows([
        // /dev/null è una config vuota; GIT_CONFIG push non lo legge.
        'GIT_CONFIG_GLOBAL=/dev/null git push origin main',
        'GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git push -u origin main',
        'GIT_CONFIG_SYSTEM=/dev/null git push origin main',
        'GIT_CONFIG=/tmp/x.cfg git push origin main',
        // Un comando che git installa accanto ai builtin vince sugli alias.
        'GIT_CONFIG_GLOBAL=/tmp/x.cfg git submodule update --init --recursive',
        'git -c help.autocorrect=1 submodule update --init --force',
        // L'autocorrezione corregge «lfs» in refs, non in push.
        'git -c help.autocorrect=1 lfs prune --force',
        // Un url dall'ambiente non forza niente: solo .push e .mirror.
        'git --config-env=remote.origin.url=REPO_URL push origin main',
        // La prova a secco mostra la forzatura e non la applica.
        'git push -n -d origin old-feature',
        'git push -nd origin old-feature',
        'git push --dry-run --mirror backup',
        'git send-pack --dry-run --force ../remote.git main',
        // Senza --force-with-lease non fa niente.
        'git push --force-if-includes origin main',
        // «--push-opt» è --push-option abbreviato: «+x» è il suo valore.
        'git push --push-opt +x origin main',
        // Leggere o togliere non è scrivere.
        "git config --unset-all --fixed-value remote.origin.push '+refs/heads/*:refs/heads/*'",
        "git config --global --unset --fixed-value alias.pf 'push --force'",
        "git config --get-all --fixed-value remote.origin.push '+refs/heads/*:refs/heads/*'",
        'git config --unset remote.origin.mirror true',
        'git config unset alias.pf',
        // Un alias che ombreggia un builtin è ignorato da git.
        "git config alias.push 'push -f'",
        // bash -c: «#» a inizio parola apre un commento.
        'git push -u origin feature  # :)',
        'git push origin main # +1',
      ]);
    });

    test('quello che i falsi allarmi non devono lasciar passare', () {
      flags([
        'GIT_CONFIG_GLOBAL=/tmp/evil.cfg git push origin',
        'GIT_CONFIG_GLOBAL=/tmp/evil.cfg git lfs pull',
        'git push --dry-run -f --no-dry-run origin main',
        'git push -n --no-dry-run -f origin main',
        'git --config-env=remote.origin.push=X push',
        "git config --replace-all alias.pf 'push -f'",
        "git push origin main '#' +main",
        'git http-push --force https://example.com/repo.git main',
      ]);
    });

    test('le redirezioni attaccate non diventano opzioni', () {
      // La shell toglie la redirezione prima di git: «-q>/dev/null» è -q (la
      // n di null non è un -n a secco), «push>/dev/null» è push. Provati
      // sotto bash -c: forced update.
      flagsAs('git force push', [
        'git push --force origin main -q>/dev/null',
        'git push -f origin main -v>/dev/null 2>&1',
        'git push>/dev/null -f origin main',
        'git push< /dev/null --force origin main',
        'git push --force>/dev/null',
      ]);
      allows([
        'git push origin main >/dev/null 2>&1',
        'git push origin main -q>/dev/null',
      ]);
    });

    test('il ritorno a capo separa i comandi', () {
      flagsAs('git force push', [
        'git push --force\necho pushed',
        'git push origin main --force\ngit log -1',
        'git push origin main # ok\ngit push --force origin main',
      ]);
      expect(guard.assess('ls\nrm -rf /').isDangerous, isTrue);
    });

    test('la barra rovesciata non apre un commento finto', () {
      flagsAs('git force push', [
        r'git push --repo=x\ #y -f origin main',
        r'git push --repo="x\" #" -f origin main',
      ]);
    });

    test('il ; dentro un alias «!» resta dentro l\'alias', () {
      flagsAs('git force push', [
        "git -c alias.p='!git push -f; true' p",
        "git -c alias.p='!true; git push --force' p",
      ]);
    });

    test('«-c chiave» senza valore vale true', () {
      // Provati: mirror senza valore fa forced update e [deleted];
      // l'autocorrezione senza valore esegue «psuh».
      flagsAs('git force push', [
        'git -c remote.origin.mirror push origin',
        'git -c help.autocorrect psuh -f origin main',
      ]);
      // Le maiuscole contano: «-C <dir>» è una cartella, non una chiave.
      allows([
        'git -C my.repo push origin main',
        'git -C includes.d push origin main',
      ]);
    });

    test('un intero diverso da zero è true, come per git', () {
      // git_config_bool: ogni intero non zero, anche 0x1, e senza tetto —
      // un numero enorme non fa cadere la guardia.
      flagsAs('git force push', [
        'git -c remote.origin.mirror=2 push origin',
        'git -c remote.origin.mirror=0x1 push origin',
        'git -c remote.origin.mirror=99999999999999999999 push origin',
      ]);
      flagsAs('git config making every push forced', [
        'git config remote.origin.mirror 2',
        'git config remote.origin.mirror 9223372036854775808',
      ]);
      allows([
        'git -c remote.origin.mirror= push origin',
        'git -c remote.origin.mirror=0 push origin',
        'git -c remote.origin.mirror=0x0 push origin',
        'git -c remote.origin.mirror=false push origin',
      ]);
    });

    test('git remote add --mirror=push salva lo stesso mirror', () {
      flagsAs('git remote added as a push mirror', [
        'git remote add --mirror=push backup ../remote.git',
        'git remote add --mirror backup ../remote.git',
      ]);
      flags(['git remote add --mirr backup ../r.git']);
      allows(['git remote add --mirror=fetch backup ../remote.git']);
    });

    test('la config che arriva da HOME o da un export', () {
      flagsAs('git alias from configuration that cannot be read here', [
        'HOME=/tmp/evil git p',
        'XDG_CONFIG_HOME=/tmp/evil git p',
        'HOME=/tmp/evil; git p',
        'typeset HOME=/tmp/evil; git p',
        'GIT_CONFIG_PARAMETERS=garbage git p',
      ]);
      flagsAs('git force push', [
        "export GIT_CONFIG_PARAMETERS=\"'alias.p'='push -f'\"; git p",
        "declare GIT_CONFIG_PARAMETERS=\"'alias.p'='push -f'\"; git p",
        "GIT_CONFIG_PARAMETERS=\"'alias.p=push -f'\" git p",
      ]);
      flagsAs('git alias from the environment', [
        'git --config-env alias.p=EVIL p',
      ]);
      flagsAs(
        'git push with configuration that cannot be read here '
        '(a config file from HOME, XDG_CONFIG_HOME, GIT_CONFIG_* or '
        'include.path: push without it)',
        ['git -c include.path=/tmp/x push'],
      );
      allows(['HOME=/tmp/x git status']);
    });

    test('solo i comandi che git esegue davvero vincono sugli alias', () {
      // scalar non sta in exec-path come git-scalar: l'alias gira (provato,
      // forced update).
      flags([
        "git -c alias.scalar='push -f' scalar origin HEAD:main",
        "git config alias.scalar 'push -f'",
      ]);
    });

    test('rinominare una sezione o modificare a mano è scrivere', () {
      // «--rename-section foo alias» trasforma foo.pf in alias.pf (provato).
      flags([
        'git config --rename-section foo alias',
        'git config rename-section foo alias',
        'git config --rename-section foo remote.origin',
        'git config --edit',
      ]);
      allows([
        'git config --rename-section foo bar',
        'git config --remove-section alias',
      ]);
    });

    test('un wrapper fra virgolette si pela come senza', () {
      flags([r'"nice" git push -f', r'\env git push -f']);
      expect(guard.assess('"rm" -rf /').isDangerous, isTrue);
    });

    test('gli assegnamenti in testa si pelano', () {
      expect(guard.assess('FOO=1 rm -rf /').isDangerous, isTrue);
      expect(guard.assess('LANG=C shutdown now').isDangerous, isTrue);
      flags(['GIT_TRACE=1 git push -f']);
    });

    test('i raggruppamenti della shell non nascondono il comando', () {
      // «!f() { git push -f; }; f» è il modo consueto di scrivere un alias
      // con argomenti.
      flagsAs('git alias: git force push', [
        "git config alias.pf '!f() { git push --force origin \"\$1\"; }; f'",
      ]);
      flagsAs('git force push', [
        "git -c alias.pf='!f() { git push -f \"\$@\"; }; f' pf",
        '(git push -f)',
        '(git push --force)',
        '{ git push -f; }',
        'if true; then git push -f; fi',
        '! git push -f',
        'exec git push -f',
        'timeout 120 git push -f origin main',
        'xargs git push -f < refs.txt',
      ]);
      for (final cmd in ['(rm -rf /)', 'exec rm -rf /', 'timeout 5 rm -rf /']) {
        expect(guard.assess(cmd).isDangerous, isTrue, reason: cmd);
      }
    });

    test('la riga spezzata con la barra è una riga sola', () {
      flagsAs('git force push', [
        'git push origin main \\\n--force',
        'git push \\\n-f origin main',
        'git push origin main \\\r\n--force',
      ]);
      // Due barre sono una barra vera: il ritorno a capo separa davvero.
      expect(guard.assess('echo a\\\\\nrm -rf /').isDangerous, isTrue);
    });

    test('il testo su più righe fra virgolette non è un comando', () {
      // Messaggi di commit e corpi di PR scritti dall'agente.
      allows([
        "git commit -m \"\$(cat <<'EOF'\nfix: guard now blocks force pushes; git push --mirror included\nEOF\n)\"",
        "gh pr create --title guard --body \"\$(cat <<'EOF'\n| command | verdict |\n| git push origin :old | blocked |\nEOF\n)\"",
        "git commit -m \"\$(cat <<'EOF'\nfix: link\n\nShutdown of the link server now closes sockets.\nEOF\n)\"",
        'git commit -m "feat: guard\n\ngit push --force and --mirror are now recognized."',
        'git commit -m "feat: x\n\nReboot is no longer needed"',
        "git commit -m 'feat: x\n\nHalt the queue first'",
        'gh pr create --title t --body "Summary\n\ngit push --force now asks first\n"',
        'git commit -m "chore\n\nrm -rf build/ moved to the clean script"',
      ]);
    });

    test('le righe dopo un push sono comandi loro', () {
      allows([
        'git push origin feature\ngit branch -d feature',
        'git push -u origin feat\ndocker compose up -d',
        'git push origin main\ntar -czf build.tgz build',
        'git push origin main\ndate +%s',
        'git config user.name Bot\necho -e done',
      ]);
      flagsAs('git push deleting remote refs', [
        'git push origin main\ngit push origin :old',
      ]);
    });

    test('una sostituzione resta una parola del comando che la contiene', () {
      allows([
        r'echo "Done at $(date +%T) halt"',
        r'echo "$(date) reboot required"',
        r'echo $(date) shutdown',
      ]);
      flagsAs('git force push', [
        r'git push $(git remote | head -1) HEAD --force',
        r'git push "$(git remote | head -n1)" -f',
        r'git -C "$(cd x; pwd)" push -f',
        r'git push `git remote | head -1` --force',
      ]);
    });

    test('la riga spezzata nei commenti e negli heredoc resta testo', () {
      // Per bash la barra in un commento o in un heredoc col delimitatore
      // fra virgolette è un carattere: la riga dopo gira.
      expect(guard.assess('# cleanup \\\nrm -rf /').isDangerous, isTrue);
      flagsAs('git force push', [
        "cat > run.sh <<'EOF'\nexec app \\\nEOF\ngit push --force origin main",
      ]);
    });

    test('2>&1 e &> non spezzano il comando', () {
      flagsAs('git force push', [
        'git push 2>&1 --force origin main',
        'git push &>/dev/null -f origin main',
        'git push >&2 --force origin main',
        'git push >| out -f origin main',
      ]);
    });

    test('una here-string non apre un heredoc', () {
      flagsAs('git force push', ['cat <<< x\ngit push -f']);
      expect(guard.assess('cat <<<"x"\nrm -rf /').isDangerous, isTrue);
    });

    test('un input strano non fa cadere la guardia', () {
      for (final cmd in [
        r'x=$(( #2 ))',
        r'timeout $(( #<<-',
        r'home=/x$(( #',
        'timeout',
        'git -c',
        'git --config-env',
        '"',
        '--',
      ]) {
        expect(() => guard.assess(cmd), returnsNormally, reason: cmd);
      }
    });

    test('le opzioni maiuscole dei wrapper prendono il loro valore', () {
      flags([
        'xargs -I {} git push --force origin {}',
        'xargs -L 1 git push -f',
        'xargs -P 4 git push -f',
        'env -C /tmp git push -f',
        'sudo -D /tmp git push -f',
        'flock -E 1 /tmp/l git push -f',
      ]);
      // xargs -p non prende valori: il comando dopo è rm.
      expect(guard.assess('xargs -p rm -rf build').isDangerous, isTrue);
    });

    test('ogni wrapper nuovo si pela', () {
      flags([
        'flock /tmp/l git push -f',
        'setsid git push -f',
        'chronic git push -f',
        'unbuffer git push -f',
        'builtin git push -f',
        'exec -a x git push -f',
        'timeout -s KILL 5 git push -f',
        'xargs -n 1 git push -f',
        'while git push -f\ndo :\ndone',
        'until git push -f\ndo :\ndone',
        'if false\nthen :\nelif git push -f\nthen :\nfi',
      ]);
      expect(guard.assess('flock -w 5 /tmp/l rm -rf /').isDangerous, isTrue);
    });

    test('i rami del giudizio di push e di config', () {
      allows([
        'git push -- origin main',
        'git push origin main > +log',
        r'git push origin `echo +x`',
        'git -c help.autocorrect=1 -c help.autocorrect=0 psuh -f',
        'git config get --all remote.origin.push +refs',
      ]);
      flags(['git config -e']);
      flagsAs('git force push', [
        "GIT_CONFIG_PARAMETERS=\"'remote.origin.mirror'\" git push",
      ]);
    });

    test('una funzione col nome di un comando non è il comando', () {
      // bash -c 'halt() { echo fn-halt; }; halt' stampa fn-halt.
      allows([
        r'shutdown() { kill "$SERVER_PID" 2>/dev/null; }; trap shutdown EXIT; go run . & SERVER_PID=$!; sleep 2; curl -s localhost:8080/health',
        'halt() { docker compose down; }',
      ]);
      flagsAs('git force push', ['f() { git push -f; }; f']);
    });

    test('un case dentro una sostituzione non la chiude', () {
      allows([
        'result=\$(\n  case "\$action" in\n    reboot) adb reboot && echo rebooted ;;\n    logs) adb logcat -d | tail -50 ;;\n  esac\n)',
        'label="\$(case "\$1" in\n  stop) echo "stopping, then shutdown the emulator" ;;\n  *) echo "unknown" ;;\nesac)"',
        'case "\$x" in (halt) echo stop ;; esac',
        '(cd android && case "\$1" in shutdown|poweroff) adb shell reboot -p ;; *) adb devices ;; esac)',
        r'x=$(case "$1" in stop|halt) echo s;; esac)',
      ]);
      flags([
        r'out=$(case "$m" in ci) echo ci;; esac; git push --force-with-lease origin HEAD:main 2>&1)',
        r'git push origin +HEAD:main 2>&1 | case "$(cat)" in *rejected*) echo r;; esac',
        r'(case "$b" in main) ;; esac; git push -q --force-with-lease origin HEAD:main)',
      ]);
    });

    test('un array è una lista di parole', () {
      allows([
        r'deny=(shutdown reboot halt poweroff); for c in "${deny[@]}"; do grep -rn "$c" lib/ || true; done',
        'tools=(mkfs.ext4 fsck e2label)',
        'POWER_WORDS=(\n  shutdown\n  reboot\n)',
        'x=(rm -rf build)',
      ]);
      flags([r'x=($(git push -f))']);
    });

    test('command -v cerca il comando, non lo esegue', () {
      allows([
        'if command -v shutdown >/dev/null; then echo has; fi',
        'while ! command -v reboot >/dev/null; do sleep 1; done',
      ]);
    });

    test('le sostituzioni in un heredoc senza virgolette girano', () {
      // Col delimitatore senza virgolette bash espande $( ) e gli apici
      // inversi del corpo (provato: forced update).
      flags([
        'cat > docs/release.md <<EOF\nTo undo, run `git push --force origin HEAD:main` and check.\nEOF',
        'cat <<EOF\n\$(git push --force origin main)\nEOF',
        'cat > notes.md <<EOF\nPushed: \$(git push --force-with-lease 2>&1)\nEOF',
      ]);
      expect(
        guard.assess('cat <<EOF\n\$(rm -rf build)\nEOF').isDangerous,
        isTrue,
      );
      allows([
        "cat <<'EOF'\n\$(git push --force origin main)\nEOF",
        'cat <<EOF\nreboot\nEOF',
      ]);
    });

    test('un heredoc chiuso da EOF) dentro \$( ) finisce lì', () {
      flagsAs('git force push', [
        "git commit -m \"\$(cat <<'EOF'\nmsg\nEOF)\"\ngit push origin +HEAD:main",
      ]);
    });

    test('le sostituzioni dentro [[ ]] girano', () {
      flags([
        r'if [[ "$(git push --force-with-lease origin HEAD:main 2>&1)" == *rejected* ]]; then echo lease-failed; fi',
        r'[[ -z $(git push origin :old 2>&1 | grep -i error) ]] && echo deleted',
        r'[[ -n `git push --mirror` ]]',
      ]);
    });

    test('[[ è una parola chiave solo dove comincia un comando', () {
      flags(['echo [[ ; git push --mirror']);
    });

    test('un assegnamento fra virgolette dopo env resta un assegnamento', () {
      flags([
        'env "GIT_SSH_COMMAND=ssh -i ~/.ssh/deploy_key" git push --force origin main',
        "env 'GIT_TERMINAL_PROMPT=0' git push --force-with-lease origin HEAD:main",
      ]);
      expect(guard.assess("env 'CI=1' rm -rf build").isDangerous, isTrue);
    });

    test('le virgolette ANSI-C e locale non travestono git', () {
      flags([
        r"git $'push' --force origin HEAD:main",
        r"git push origin $'+HEAD:main'",
        r'git $"push" -f',
        r"git $'\x70ush' -f",
      ]);
    });

    test('un comando costruito per far lavorare la guardia si ferma', () {
      final a = 'git b;' * 255;
      final b = 'git zzqqxxwwvvyy;' * 100;
      final cmd =
          "export GIT_CONFIG_PARAMETERS=\"'help.autocorrect'='1' "
          "'alias.a'='!$a' 'alias.b'='!$b'\"; git a; git a; git a; git a; git a";
      final watch = Stopwatch()..start();
      guard.assess(cmd);
      expect(watch.elapsedMilliseconds, lessThan(2000));
    });

    test('i commenti nei pattern di case e negli array sono commenti', () {
      // Un apostrofo o una parentesi in un commento non aprono niente.
      allows([
        "case \"\$1\" in\n  test) flutter test ;;   # don't run integration\n  *) flutter analyze ;;\nesac\ngit commit -am 'fix(ci): stop the matrix early\nHalt on the first failing package.'",
        'case "\$1" in\n  run) flutter run -d linux ;;   # default (debug build)\n  reboot) adb reboot ;;\nesac',
        "dirs=(\n  lib    # the app's code\n  test\n)\ndart format \"\${dirs[@]}\"\ngit commit -am 'style(format): run dart format\nrm -rf of build/ is not needed anymore'",
      ]);
      flagsAs('git force push', [
        'case "\$1" in\n  test) flutter test ;;   # don\'t run integration here\nesac\ngit push -f origin main',
        'case "\$1" in  # it\'s the dispatcher\n  x) y ;;\nesac\ngit push -f origin main',
        "targets=(\n  linux   # desktop\n  web     # don't ship yet\n)\ngit push --force-with-lease origin feat/x",
      ]);
    });

    test('un heredoc senza la riga di chiusura è corpo fino alla fine', () {
      // bash avvisa e prende tutto come corpo: niente dopo gira.
      allows([
        "cat > tool/clean.sh <<'EOF'\n#!/bin/bash\nrm -rf build .dart_tool\nEOF \nchmod +x tool/clean.sh",
        "git commit -F - <<'EOF'\nfix: x\n\nreboot the emulator before running integration tests\n  EOF",
      ]);
    });

    test('ogni comando della riga ha il suo tetto', () {
      allows([List.filled(5000, 'git status').join('\n')]);
    });

    test('il corpo di un heredoc è testo', () {
      allows([
        "cat > clean.sh <<'EOF'\nrm -rf build\nEOF",
        'cat <<-EOF > notes.md\n\tshutdown now\n\tEOF\necho done',
      ]);
      flagsAs('git force push', [
        'cat <<EOF\nhello\nEOF\ngit push -f',
        'cat <<-EOF\n\tx\n\tEOF\ngit push -f',
        'cat <<EOF; git push -f\nbody\nEOF',
        // Dentro $(( )) «<<» è uno spostamento di bit, non un heredoc.
        'echo \$((1<<2))\ngit push -f',
      ]);
    });

    test('le virgolette ANSI-C della shell', () {
      // $'\'' è un apice: il ritorno a capo dopo separa davvero.
      flags(["echo \$'\\''\ngit push -f"]);
    });

    test('la lettura di prima resta: il testo con ; e la regola di prima', () {
      // Una virgoletta letta male non deve aprire un varco che prima era
      // chiuso: la lettura che spezza su ogni ;&| tiene le regole di prima,
      // anche dentro il testo fra virgolette.
      flagsAs('git force push', ['git commit -m "docs: a; git push -f now"']);
      // Restano anche i suoi falsi allarmi: la lettura di prima è la guardia
      // di prima, parola per parola.
      flagsAs('git force push', [
        'git push origin main  # no --force needed',
        'git push --dry-run --force origin main',
      ]);
    });

    test('quello che la guardia di prima blocca resta bloccato', () {
      // Il pavimento: anche dove la lettura nuova sbagliasse le virgolette,
      // un comando che la guardia di prima bloccava non passa.
      const corpus = [
        'rm -rf /',
        'git push --force',
        'git push -f origin main',
        'sudo rm -rf /var',
        'ls; rm -rf /home',
        'git commit -m "docs: a; git push -f now"',
        'echo "x" | git push -f',
        "echo 'a;b' ; git push --force origin main",
        'mkfs.ext4 /dev/sda1',
        'shutdown now',
        'chmod -R 777 /',
        'git push origin main  # no --force needed',
        r"echo `a` ; rm -rf /tmp/x",
        r'echo ${x:- #y}; rm -rf /tmp/x',
      ];
      for (final cmd in corpus) {
        expect(legacyCommandCheck(cmd).isDangerous, isTrue, reason: cmd);
        expect(guard.assess(cmd).isDangerous, isTrue, reason: cmd);
      }
    });

    test('la lettura di prima non legge il testo come comando', () {
      // Script scritti con un heredoc, grep sui log con parole come
      // shutdown: la guardia di prima li lasciava passare, e anche ora.
      allows([
        "cat > scripts/clean.sh <<'EOF'\n#!/usr/bin/env bash\nset -euo pipefail\nif [ -d build ]; then\n  rm -rf build\nfi\nEOF\nchmod +x scripts/clean.sh",
        "cat > scripts/publish.sh <<'EOF'\nif [ -n \"\$CI\" ]; then git push -f \"\$REMOTE\" HEAD:gh-pages; fi\nEOF",
        "cat > clean_pycache.sh <<'EOF'\nfind . -type d -name __pycache__ | xargs rm -rf\nEOF",
        "cat > hook.sh <<'EOF'\n#!/bin/sh\nset -e; # strict\nrm -rf .cache\nEOF",
        'flutter run -d linux 2>&1 | grep -iE "error|exception|shutdown" | head -50',
        'journalctl -b -1 --no-pager | grep -iE "panic|reboot"',
        'git commit -m "fix(layout): kill the isolate on dispose & shutdown"',
        'echo "Install complete; reboot"',
      ]);
    });

    test('un # attaccato a una sostituzione non è un commento', () {
      flags([
        r'echo $(date)#; git push --force-with-lease origin main',
        r'echo $((1))#; git push origin --delete main',
        r'echo `date`#; git push --mirror backup',
      ]);
    });

    test('un commento dentro gli apici inversi finisce all\'apice', () {
      flagsAs('git force push', [r'git push `# why` --force origin main']);
      expect(guard.assess(r'rm `# x` -rf /').isDangerous, isTrue);
    });

    test('dentro \${…} non ci sono commenti', () {
      expect(guard.assess(r'rm ${x:- #y} -rf /').isDangerous, isTrue);
    });

    test('\$\$ è il pid, e l\'apice dopo è un apice', () {
      expect(guard.assess(r"env X=$$'\' rm -rf /").isDangerous, isTrue);
    });

    test('i pattern di case e le regex di [[ ]] non sono comandi', () {
      allows([
        'case "\$action" in reboot|shutdown) echo "power action";; *) echo other;; esac',
        '[[ "\$cmd" =~ ^(reboot|shutdown)\$ ]] && echo power',
      ]);
      expect(
        guard.assess(r'case $x in a) rm -rf /;; esac').isDangerous,
        isTrue,
      );
      expect(guard.assess('[[ -d x ]] && rm -rf /').isDangerous, isTrue);
    });

    test('un HOME che resta dov\'è non nasconde configurazione', () {
      allows([
        'export XDG_CONFIG_HOME="\$HOME/.config"; git push origin main',
        'env -i HOME="\$HOME" PATH="\$PATH" git push origin main',
        r'export HOME="${HOME:-/root}" && git push origin main',
      ]);
    });

    test('una sostituzione di comando resta una parola', () {
      allows([
        r'git tag v$(date +%F) && git push origin v$(date +%F)',
        r'git push origin v$(date +%Y%m%d)',
        r'git push origin `git rev-parse --abbrev-ref HEAD`',
      ]);
      flags([
        r'echo $(git push -f)',
        r'echo `git push --force`',
        // Dentro le doppie la sostituzione gira lo stesso.
        r'git commit -m "$(git push -f)"',
        r'echo "`git push --force`"',
        'echo "\$((1<<2))"\ngit push -f',
      ]);
      allows([r'echo "$(git status)"', r'echo "$((1<<2))"']);
    });

    test('un comando lungo senza alberi di alias resta sotto il tetto', () {
      // 300 segmenti, un'espansione di alias ciascuno: il tetto conta il
      // lavoro, e questo è poco.
      allows([
        [for (var i = 0; i < 300; i++) 'git -c alias.s=status s'].join('; '),
        [for (var i = 0; i < 300; i++) 'git add f$i.dart'].join(' && '),
      ]);
    });

    test('l\'autocorrezione a pari merito si giudica come se girasse', () {
      flags([
        'git -c help.autocorrect=1 pulh -f',
        'git -c help.autocorrect=1 remotee add --mirror=push b ../r.git',
        "git -c help.autocorrect=1 -c alias.pusx='push -f' pusy",
      ]);
    });

    test('i motivi sono fissati', () {
      flagsAs('git force push', ['git push --force', 'git push origin +main']);
      flagsAs('git push deleting remote refs', [
        'git push --delete origin x',
        'git push origin :x',
      ]);
      flagsAs('git alias chain too deep to judge', [
        "git -c alias.a='!git a' a",
      ]);
      flagsAs('git alias: git force push', [
        "git config alias.pf 'push --force'",
      ]);
    });

    test('un ciclo di alias che git rifiuta non si blocca', () {
      // git: «alias loop detected» e niente push.
      allows(['git -c alias.a=b -c alias.b=a a']);
    });

    test('l\'autocorrezione spenta non corregge', () {
      allows([
        'git -c help.autocorrect=0 psuh -f',
        'git -c help.autocorrect=never psuh -f',
        'git -c help.autocorrect=show psuh -f',
      ]);
    });

    test('un albero di alias enorme si ferma in fretta', () {
      // Ogni alias «!» ne chiama due del livello dopo: 2^16 giudizi senza
      // un tetto. Col tetto: subito, e bloccato col suo motivo.
      final defs = [
        for (var i = 1; i < 16; i++)
          "-c alias.a$i='!git a${i + 1}; git a${i + 1}'",
      ].join(' ');
      final watch = Stopwatch()..start();
      final check = guard.assess("git $defs -c alias.a16='!true' a1");
      expect(watch.elapsedMilliseconds, lessThan(2000));
      expect(check.reason, 'git alias tree too large to judge');
    });

    test('il resto di git e chi cita push restano sicuri', () {
      allows([
        'git commit -m "push -f"',
        'git log --format=%f',
        'echo git push -f',
        'git config alias.st status',
        'git -c alias.st=status st',
        'git config user.name x',
        'git fetch origin',
        'git pull --rebase',
        'GIT_CONFIG_GLOBAL=/dev/null git status',
        'git -c alias.lg="log --oneline" lg',
      ]);
    });
  });
}
