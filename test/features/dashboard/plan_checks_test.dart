import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/plan_checks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Everything fine unless a test says otherwise.
  String? reason({
    bool hasName = true,
    bool planBuilt = true,
    bool toolsPending = false,
    bool toolsFailed = false,
    List<ToolCheck> unusableTools = const [],
    bool nameCheckPending = false,
    bool folderExists = false,
    String folder = 'bollette',
    bool needsPort = false,
    int? port,
  }) => createBlockedReason(
    hasName: hasName,
    planBuilt: planBuilt,
    toolsPending: toolsPending,
    toolsFailed: toolsFailed,
    unusableTools: unusableTools,
    nameCheckPending: nameCheckPending,
    folderExists: folderExists,
    folder: folder,
    needsPort: needsPort,
    port: port,
  );

  const cargoMissing = ToolCheck('cargo', ToolState.missing, need: '1.85');
  const uvMissing = ToolCheck('uv', ToolState.missing);
  const pythonMissing = ToolCheck('python3', ToolState.missing);

  test('nothing in the way: no reason', () {
    expect(reason(), isNull);
    expect(reason(needsPort: true, port: 5101), isNull);
  });

  test('each reason, with its own words', () {
    expect(reason(planBuilt: false), 'Sto preparando il piano…');
    expect(
      reason(unusableTools: [cargoMissing]),
      'Manca cargo: installalo o scegli un altro stack',
    );
    expect(reason(nameCheckPending: true), 'Controllo il nome…');
    expect(
      reason(folderExists: true, folder: 'bollette'),
      'Esiste già una cartella bollette',
    );
    expect(reason(needsPort: true, port: null), 'Serve una porta libera');
  });

  test('a port is only asked of a recipe that serves', () {
    expect(reason(needsPort: false, port: null), isNull);
  });

  test('the first failing condition wins, in the order of the wizard', () {
    // Everything wrong at once, then fixed one at a time from the top.
    String? all({
      bool planBuilt = false,
      List<ToolCheck> tools = const [cargoMissing],
      bool nameCheckPending = true,
      bool folderExists = true,
      int? port,
    }) => reason(
      planBuilt: planBuilt,
      unusableTools: tools,
      nameCheckPending: nameCheckPending,
      folderExists: folderExists,
      needsPort: true,
      port: port,
    );

    expect(all(), 'Sto preparando il piano…');
    expect(all(planBuilt: true), startsWith('Manca cargo'));
    expect(all(planBuilt: true, tools: const []), 'Controllo il nome…');
    expect(
      all(planBuilt: true, tools: const [], nameCheckPending: false),
      startsWith('Esiste già una cartella'),
    );
    expect(
      all(
        planBuilt: true,
        tools: const [],
        nameCheckPending: false,
        folderExists: false,
      ),
      'Serve una porta libera',
    );
    expect(
      all(
        planBuilt: true,
        tools: const [],
        nameCheckPending: false,
        folderExists: false,
        port: 5101,
      ),
      isNull,
    );
  });

  test('no name yet is its own reason, ahead of «preparo il piano»', () {
    // Without a name there is no plan to wait for: say what to do instead.
    expect(
      reason(hasName: false, planBuilt: false),
      'Scrivi il nome del progetto',
    );
  });

  test('several missing tools are all named, in the plural', () {
    expect(
      reason(unusableTools: [uvMissing, pythonMissing]),
      'Mancano uv e python3: installali o scegli un altro stack',
    );
    expect(
      reason(
        unusableTools: [
          uvMissing,
          pythonMissing,
          const ToolCheck('git', ToolState.missing),
        ],
      ),
      'Mancano uv, python3 e git: installali o scegli un altro stack',
    );
  });

  test('a tool that is too old is not «missing»', () {
    const old = ToolCheck(
      'cargo',
      ToolState.tooOld,
      found: '1.75',
      need: '1.85',
    );
    expect(
      reason(unusableTools: [old]),
      'cargo 1.75 è troppo vecchio (serve 1.85): aggiornalo o scegli un '
      'altro stack',
    );
    // Without a readable version it still says what is needed.
    const unknown = ToolCheck('cargo', ToolState.tooOld, need: '1.85');
    expect(
      reason(unusableTools: [unknown]),
      'cargo è troppo vecchio (serve 1.85): aggiornalo o scegli un altro '
      'stack',
    );
    // Missing comes first: it is the bigger problem.
    expect(
      reason(unusableTools: [old, uvMissing]),
      'Manca uv: installalo o scegli un altro stack',
    );
  });

  test('a probe still running, or one that failed, is not «tools missing»', () {
    expect(reason(toolsPending: true), 'Controllo gli strumenti…');
    expect(reason(toolsFailed: true), 'Non riesco a controllare gli strumenti');
    // They sit where the tools do: after the plan, before the name.
    expect(
      reason(planBuilt: false, toolsPending: true),
      'Sto preparando il piano…',
    );
    expect(
      reason(toolsFailed: true, nameCheckPending: true),
      'Non riesco a controllare gli strumenti',
    );
  });
}
