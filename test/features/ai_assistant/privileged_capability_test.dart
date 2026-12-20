import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/terminal/services/command_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('escalatesPrivilege', () {
    test('sudo, pkexec, doas, run0 e su in testa escalano', () {
      expect(escalatesPrivilege('sudo apt install htop'), isTrue);
      expect(escalatesPrivilege('pkexec apt update'), isTrue);
      expect(escalatesPrivilege('doas rm x'), isTrue);
      expect(escalatesPrivilege('su -c "id"'), isTrue);
    });

    test('anche col percorso assoluto, e dentro la segmentazione', () {
      expect(escalatesPrivilege('/usr/bin/sudo apt update'), isTrue);
      expect(escalatesPrivilege('ls; pkexec apt update'), isTrue);
      expect(escalatesPrivilege('echo ok && sudo systemctl restart x'), isTrue);
    });

    test('un wrapper o una variabile davanti non nasconde sudo', () {
      // La testa vera è dopo env, nice, timeout, nohup e VAR=valore: prima
      // il controllo guardava solo la prima parola.
      expect(escalatesPrivilege('FOO=1 sudo apt update'), isTrue);
      expect(escalatesPrivilege('env FOO=1 sudo apt update'), isTrue);
      expect(escalatesPrivilege('nice -n 5 sudo apt update'), isTrue);
      expect(escalatesPrivilege('timeout 5 sudo apt update'), isTrue);
      expect(escalatesPrivilege('nohup sudo apt update'), isTrue);
    });

    test('dentro bash -c un sudo escala', () {
      expect(escalatesPrivilege('bash -c "sudo apt update"'), isTrue);
      expect(escalatesPrivilege("sh -c 'pkexec apt update'"), isTrue);
    });

    test('un wrapper senza comando dopo resta un privilegio', () {
      // sudo -i e sudo -s aprono una shell root: prima di questo test il
      // controllo non li vedeva, perché _commandStart saltava sudo.
      expect(escalatesPrivilege('sudo -i'), isTrue);
      expect(escalatesPrivilege('sudo -s'), isTrue);
      expect(escalatesPrivilege('git --version && sudo -i'), isTrue);
    });

    test('env -S e --split-string portano un comando intero', () {
      expect(escalatesPrivilege('env -S "sudo apt update"'), isTrue);
      expect(escalatesPrivilege('env --split-string="sudo x"'), isTrue);
      expect(escalatesPrivilege('env -S"sudo x"'), isTrue);
    });

    test('bash -c con flag raggruppati (-lc, -ec) controlla il corpo', () {
      expect(escalatesPrivilege('bash -lc "sudo x"'), isTrue);
      expect(escalatesPrivilege("sh -ec 'pkexec x'"), isTrue);
    });

    test('una testa che è un\'espansione non si legge: è un privilegio', () {
      expect(escalatesPrivilege(r'$S apt install x'), isTrue);
      expect(escalatesPrivilege('`which sudo` apt install x'), isTrue);
    });

    test('eval e flock -c rileggono il testo come bash -c', () {
      expect(escalatesPrivilege("eval 'sudo id'"), isTrue);
      expect(escalatesPrivilege('eval sudo id'), isTrue);
      expect(escalatesPrivilege("flock /tmp/l -c 'sudo id'"), isTrue);
    });

    test('eval -- salta il -- iniziale', () {
      expect(escalatesPrivilege('eval -- sudo id'), isTrue);
      expect(escalatesPrivilege("eval -- 'sudo id'"), isTrue);
    });

    test('eval di una sostituzione è privilegio, per scelta', () {
      // Fail-closed: il testo che eval rilegge non si conosce prima.
      expect(escalatesPrivilege(r'eval "$(ssh-agent -s)"'), isTrue);
    });

    test('le opzioni di time che prendono un valore non nascondono sudo', () {
      expect(escalatesPrivilege('/usr/bin/time -o /dev/null sudo id'), isTrue);
      expect(escalatesPrivilege('time -f %e sudo id'), isTrue);
      expect(escalatesPrivilege('time -f %e make'), isFalse);
    });

    test('env -S dopo la testa è testo, non un comando', () {
      expect(escalatesPrivilege("echo env -S 'sudo id'"), isFalse);
    });

    test('un input patologico finisce presto, e fail-closed', () {
      // Ogni opzione lunga sconosciuta raddoppia le letture: senza tetto
      // queste 60 ripetizioni non finivano (oltre 2 min). Soglia larga: una
      // CI lenta non deve farlo fallire, il vecchio codice resta ben sopra.
      final command = List.filled(60, 'env --a --a A env').join(' ');
      final watch = Stopwatch()..start();
      final result = escalatesPrivilege(command);
      watch.stop();

      expect(result, isTrue);
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('bash -c -- prende il corpo dopo --', () {
      expect(escalatesPrivilege("bash -c -- 'sudo id'"), isTrue);
    });

    test('una testa che è un\'espansione fra virgolette è un privilegio', () {
      expect(escalatesPrivilege(r'S=sudo; "$S" id'), isTrue);
      expect(escalatesPrivilege(r'"$(printf sudo)" id'), isTrue);
    });

    test('una testa-espansione dopo un wrapper è un privilegio', () {
      expect(escalatesPrivilege(r'env $S id'), isTrue);
      expect(escalatesPrivilege(r'nice $S id'), isTrue);
      expect(escalatesPrivilege(r'nohup $S id'), isTrue);
      expect(escalatesPrivilege('nice `which sudo` id'), isTrue);
    });

    test('opzioni raggruppate o lunghe dei wrapper non nascondono sudo', () {
      // Il valore di un'opzione che il parser non conosce diventava la
      // testa giudicata, e sudo dopo passava.
      expect(escalatesPrivilege("env -iS 'sudo id'"), isTrue);
      expect(escalatesPrivilege('timeout -vk 1 5 sudo id'), isTrue);
      expect(escalatesPrivilege(r"printf 'id\n' | xargs -rn 1 sudo"), isTrue);
      expect(escalatesPrivilege('xargs --max-args 1 sudo'), isTrue);
      expect(escalatesPrivilege('flock --wait 5 /l sudo id'), isTrue);
      // L'espansione conta anche nelle letture spostate.
      expect(
        escalatesPrivilege(r'S=sudo; echo id | xargs --max-args 1 $S'),
        isTrue,
      );
      expect(escalatesPrivilege(r'xargs --max-args 1 "$S"'), isTrue);
    });

    test('il payload attaccato a -S si legge anche con un «=» dentro', () {
      // Il gruppo di opzioni corte scartava ogni parola con un «=»: il
      // payload spariva e sudo girava non visto.
      expect(escalatesPrivilege("env -S'FOO=1 sudo id'"), isTrue);
      expect(escalatesPrivilege("env -S'A=1 B=2 sudo -n true'"), isTrue);
      expect(escalatesPrivilege('env -S"FOO=1 sudo id"'), isTrue);
      expect(escalatesPrivilege(r'env -SFOO=1\ sudo\ id'), isTrue);
      expect(escalatesPrivilege("env -iS'FOO=1 sudo id'"), isTrue);
      expect(escalatesPrivilege("env -S'FOO=1 ls -la'"), isFalse);
    });

    test('-S fra virgolette o dopo una barra resta -S', () {
      // Bash toglie virgolette e barra prima che env legga l'opzione.
      expect(escalatesPrivilege("env '-S' 'sudo id'"), isTrue);
      expect(escalatesPrivilege(r"env \-S 'sudo id'"), isTrue);
      expect(escalatesPrivilege('env "-S" "sudo id"'), isTrue);
      expect(escalatesPrivilege("env -i '-S' 'sudo id'"), isTrue);
      expect(escalatesPrivilege('env "--split-string=sudo id"'), isTrue);
      expect(escalatesPrivilege("env '-Ssudo id'"), isTrue);
      // Lo stesso per le altre opzioni dei wrapper.
      expect(escalatesPrivilege('env "-i" sudo id'), isTrue);
      expect(escalatesPrivilege('nice "-n" 5 sudo id'), isTrue);
      expect(escalatesPrivilege("echo env '-S' 'sudo id'"), isFalse);
    });

    test('-S si cerca anche oltre un valore che la tabella non conosce', () {
      // La testa calcolata è «foo», ma env continua a leggere opzioni.
      expect(escalatesPrivilege("env -a foo -S 'sudo id'"), isTrue);
      expect(escalatesPrivilege("env --argv0 foo -S 'sudo id'"), isTrue);
      // E oltre un altro -S, il cui payload è a sua volta un'opzione.
      expect(escalatesPrivilege("env -iS -S'FOO=1 sudo id'"), isTrue);
      expect(escalatesPrivilege("env -iS foo -S 'sudo id'"), isTrue);
    });

    test('la parola dopo -iS è il comando, non un valore da scartare', () {
      expect(escalatesPrivilege("env -iS bash -c 'sudo id'"), isTrue);
      // Un payload vuoto lascia la testa alla parola dopo: si leggono tutte
      // e due.
      expect(escalatesPrivilege("env -iS '' sudo id"), isTrue);
      expect(escalatesPrivilege("env -iS bash -c 'echo hi'"), isFalse);
    });

    test('anche dopo un -S da solo la parola è il comando', () {
      // env esegue «PAROLA resto»: scartata come valore, la testa giudicata
      // era «-c» o la durata di timeout.
      expect(escalatesPrivilege("env -S bash -c 'sudo id'"), isTrue);
      expect(escalatesPrivilege('env -S timeout 5 sudo -i'), isTrue);
      expect(
        escalatesPrivilege("env --split-string bash -c 'sudo id'"),
        isTrue,
      );
      expect(escalatesPrivilege("env -S bash -c 'echo hi'"), isFalse);
      expect(escalatesPrivilege("env -S 'python3 -u' run.py"), isFalse);
    });

    test('il payload di -S continua nelle parole dopo', () {
      // env spezza il payload e ci attacca il resto: «bash -c» + 'sudo id'.
      expect(escalatesPrivilege("env -S'bash -c' 'sudo id'"), isTrue);
      expect(escalatesPrivilege("env -S 'bash -c' 'sudo id'"), isTrue);
      expect(escalatesPrivilege("env -iS 'bash -c' 'sudo id'"), isTrue);
      expect(escalatesPrivilege("env -S 'bash -c' 'echo hi'"), isFalse);
    });

    test('una lettera che env non ha non scarta la parola dopo', () {
      // «-rf» non è «-f FILE»: se -r prende «f» come valore, la parola dopo
      // è la testa.
      expect(escalatesPrivilege(r'env -rf $S id'), isTrue);
      expect(escalatesPrivilege('env -rf vars.env sudo id'), isTrue);
    });

    test('rileggere env -S costa lavoro contato', () {
      // Ogni lettura spostata rispezza il payload: il tetto conta anche la
      // sua lunghezza.
      final head = List.filled(60, 'env --a --a A env').join(' ');
      final payload = List.filled(50000, 'w').join(' ');
      final watch = Stopwatch()..start();
      final result = escalatesPrivilege("$head -S '$payload'");
      watch.stop();

      expect(result, isTrue);
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('un -S dopo il comando vero è un\'opzione di quel comando', () {
      // Cercato fino in fondo al segmento, il -S di curl, sort, ls o git log
      // passava per quello di env, e la parola dopo per un comando.
      for (final c in [
        r'env FOO=1 curl -sS "$URL"',
        r'env FOO=1 curl -S "$URL"',
        r'env -i PATH=/bin curl -fsS "$URL" -o out',
        r'nice env A=1 curl -sS "$URL"',
        r'env LC_ALL=C sort -S "$BUF" f',
        r'env TZ=UTC ls -lS $HOME',
        r'env A=1 git log -S "$needle"',
        r'env A=1 rsync -aS "$SRC" "$DST"',
        "env A=1 rg -S 'sudo'",
        "env A=1 grep -rS 'sudo id' .",
      ]) {
        expect(escalatesPrivilege(c), isFalse, reason: c);
      }
    });

    test('con una testa che non si legge -S si cerca fino in fondo', () {
      // La testa calcolata può non essere il comando: env continua a leggere
      // le sue opzioni.
      for (final c in [
        // Un'opzione corta che la tabella di env non conosce.
        "env -L foo -S 'sudo id'",
        "env --unknown x -S 'sudo id'",
        // Un'espansione o un glob possono sparire o diventare un'opzione.
        r"env x$Y -S 'sudo id'",
        r"env ''$X -S 'sudo id'",
        "env * -S 'sudo id'",
        // Il valore di un'opzione che è un'espansione può sparire: allora
        // il valore è «foo», e -S è ancora di env.
        r"env -u $X foo -S 'sudo id'",
        "env -C `pwd` foo -S 'sudo id'",
      ]) {
        expect(escalatesPrivilege(c), isTrue, reason: c);
      }
      // Un assegnamento non sparisce.
      expect(escalatesPrivilege(r'env FOO=$BAR curl -sS "$URL"'), isFalse);
    });

    test('-a e -f di env prendono un valore', () {
      expect(escalatesPrivilege('env -a foo sudo id'), isTrue);
      expect(escalatesPrivilege('env --argv0 foo sudo id'), isTrue);
      expect(escalatesPrivilege('env -f vars.env sudo id'), isTrue);
      expect(escalatesPrivilege(r'env -a foo ls $DIR'), isFalse);
    });

    test('il tetto conta il lavoro, non le letture', () {
      // Ogni lettura spostata rileggeva tutta la coda: 4096 letture per
      // 20 000 parole erano 4 s con env e 17 s con nice.
      final tail = List.filled(20000, 'w').join(' ');
      for (final wrapper in ['env', 'nice']) {
        final head = List.filled(60, '$wrapper --a --a A $wrapper').join(' ');
        final watch = Stopwatch()..start();
        final result = escalatesPrivilege('$head $tail');
        watch.stop();

        expect(result, isTrue, reason: wrapper);
        expect(
          watch.elapsed,
          lessThan(const Duration(seconds: 3)),
          reason: wrapper,
        );
      }
    });

    test('una catena lunga di letture spostate finisce, senza eccezioni', () {
      // Ogni lettura apre la successiva: il tetto ferma anche la profondità.
      final command = List.filled(20000, 'nice --a X').join(' ');

      expect(escalatesPrivilege(command), isTrue);
    });

    test('una riga con migliaia di comandi normali non tocca il tetto', () {
      // Il tetto copre le letture spostate, non i segmenti: prima il
      // segmento 4097 era un privilegio senza nessun wrapper.
      final many = List.filled(5000, 'echo 1');
      expect(escalatesPrivilege(many.join('; ')), isFalse);
      expect(escalatesPrivilege(many.join('\n')), isFalse);
      expect(
        escalatesPrivilege(List.filled(5000, 'grep x').join(' | ')),
        isFalse,
      );
      expect(escalatesPrivilege("bash -c '${many.join('; ')}'"), isFalse);
      expect(escalatesPrivilege('${many.join('; ')}; sudo id'), isTrue);
    });

    test('le opzioni lunghe senza valore dei wrapper non spostano niente', () {
      // Ognuna contava come sconosciuta, e l'argomento del comando vero
      // veniva giudicato come una testa.
      for (final c in [
        r'timeout --foreground 30 curl "$URL"',
        r'timeout --foreground 5 echo $HOME',
        r'timeout --verbose 10 pytest "$TESTS"',
        r'env --ignore-environment PATH=/bin ls $DIR',
        'env --ignore-environment man sudo',
        r'xargs --null rm "$x"',
        'xargs --null grep su',
        r'xargs --no-run-if-empty echo $HOME',
        r'flock --nonblock /tmp/l make $T',
        r'time --verbose make $T',
        r'setsid --fork ./server.sh $PORT',
      ]) {
        expect(escalatesPrivilege(c), isFalse, reason: c);
      }
      expect(escalatesPrivilege('timeout --foreground 5 sudo id'), isTrue);
      expect(escalatesPrivilege('env --ignore-environment sudo id'), isTrue);
    });

    test('le opzioni lunghe che la tabella non conosce restano chiuse', () {
      expect(escalatesPrivilege(r'xargs --max-args 1 $S'), isTrue);
      expect(escalatesPrivilege('flock --wait 5 f sudo id'), isTrue);
      expect(escalatesPrivilege('env --unknown x sudo id'), isTrue);
      // Un'abbreviazione non è la parola della tabella.
      expect(escalatesPrivilege('timeout --foregr x 5 sudo id'), isTrue);
    });

    test('i wrapper con comandi normali non escalano', () {
      expect(escalatesPrivilege('env FOO=1 ls'), isFalse);
      expect(escalatesPrivilege('timeout 5 ls'), isFalse);
      expect(escalatesPrivilege('echo sudo'), isFalse);
      expect(escalatesPrivilege('nice -n 5 make'), isFalse);
      expect(escalatesPrivilege('xargs -n1 echo'), isFalse);
      expect(escalatesPrivilege('timeout -k 1 5 make test'), isFalse);
      expect(escalatesPrivilege('flock /tmp/l -c "make"'), isFalse);
      expect(escalatesPrivilege("eval 'echo hi'"), isFalse);
    });

    test('il testo che nomina sudo non escala', () {
      expect(escalatesPrivilege('echo sudo -i'), isFalse);
      expect(escalatesPrivilege('bash -lc "echo hi"'), isFalse);
      expect(escalatesPrivilege('env FOO=1 ls -la'), isFalse);
    });

    test('nominare sudo non è usarlo', () {
      // La stessa distinzione di CommandGuard: la testa, non le parole.
      expect(escalatesPrivilege('echo "sudo apt install"'), isFalse);
      expect(escalatesPrivilege('grep sudo /etc/group'), isFalse);
      expect(escalatesPrivilege('flutter test'), isFalse);
      expect(escalatesPrivilege(''), isFalse);
    });
  });

  group('capabilityOfCall', () {
    test('run con escalation è azione privilegiata, run normale no', () {
      expect(
        capabilityOfCall(
          const AgentToolCall(
            tool: ToolType.run,
            command: 'pkexec apt install htop',
          ),
        ),
        CapabilityClass.privilegedAction,
      );
      expect(
        capabilityOfCall(
          const AgentToolCall(tool: ToolType.run, command: 'flutter test'),
        ),
        CapabilityClass.shellExecution,
      );
    });
  });

  group('la run non presidiata rifiuta il privilegio PRIMA di partire', () {
    late Directory ws;
    late List<String> ran;

    setUp(() {
      ws = Directory.systemTemp.createTempSync('priv');
      ran = [];
    });
    tearDown(() => ws.deleteSync(recursive: true));

    AgentToolExecutor executor({required bool attended}) => AgentToolExecutor(
      workspaceRoot: ws.path,
      policy: ExecutionPolicy.forProject(ws.path, attended: attended),
      runCommand: (cmd) async {
        ran.add(cmd);
        return const ProcessRunResult.ok('');
      },
    );

    const call = AgentToolCall(
      tool: ToolType.run,
      command: 'pkexec apt install htop',
    );

    test('attended: passa — il dialogo di polkit è la conferma', () async {
      final result = await executor(attended: true).execute(call);

      expect(result.ok, isTrue, reason: result.output);
      expect(ran, hasLength(1));
    });

    test('unattended: rifiutato dal perimetro, comando MAI eseguito', () async {
      // Il buco che questa classe chiude: prima una run in coda poteva
      // lanciare «pkexec apt install …» e il dialogo restava appeso — o
      // peggio, passava con un agente polkit permissivo.
      final result = await executor(attended: false).execute(call);

      expect(result.ok, isFalse);
      expect(result.output, contains('azione privilegiata'));
      expect(ran, isEmpty);
    });

    test('unattended: i comandi normali restano permessi', () async {
      final result = await executor(attended: false).execute(
        const AgentToolCall(tool: ToolType.run, command: 'flutter test'),
      );

      expect(result.ok, isTrue, reason: result.output);
    });

    test('unattended: anche schedule è rifiutato dal perimetro', () async {
      // Seconda serratura: il writer null già rifiutava; ora anche la
      // policy, con lo stesso messaggio di perimetro degli altri.
      final result = await executor(attended: false).execute(
        const AgentToolCall(
          tool: ToolType.schedule,
          taskName: 'x',
          instruction: 'fai',
          when: '0 8 * * *',
        ),
      );

      expect(result.ok, isFalse);
    });
  });
}
