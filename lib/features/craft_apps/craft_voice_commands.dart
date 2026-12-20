/// The ArtCraft apps and the project's Craft files by voice (P5 v2, Task 4;
/// P5 v1's matcher): «apri PhotoCraft», «apri il fotoritocco», «apri il
/// logo», «apri il logo in VectorCraft». Built as [VoiceAction]s: the shell
/// registers the apps, a project page its files.
library;

import '../../core/services/ambient_listening.dart' show normalizeForWake;
import '../voice/voice_actions.dart';
import 'craft_suite.dart';

/// Opens [app] (with [file]); returns '' when it opened, else why not.
typedef CraftVoiceLaunch =
    Future<String> Function(CraftApp app, {String? file});

const _verbs = ['apri', 'aprimi', 'lancia', 'avvia', 'fammi vedere'];
const _articles = ['', 'il ', 'lo ', 'la ', 'l ', 'i ', 'gli ', 'le '];

/// How speech may say [app]: «photocraft», «photo craft», «fotoritocco».
List<String> _appNames(CraftApp app) {
  final id = app.id;
  final split = id.endsWith('craft') && id.length > 'craft'.length
      ? '${id.substring(0, id.length - 'craft'.length)} craft'
      : id;
  final label = normalizeForWake(app.labelIt);
  return {id, split, for (final a in _articles) '$a$label'}.toList();
}

/// One action per app of [apps] (default: the twelve written here; the
/// shell passes the catalogue merged with the Launcher's). Never the
/// Launcher: it opens from its panel.
List<VoiceAction> craftAppVoiceActions({
  required CraftVoiceLaunch launch,
  List<CraftApp> apps = craftSuite,
}) => [
  for (final app in apps)
    if (app.kind == CraftAppKind.app)
      VoiceAction(
        id: 'craft.app.${app.id}',
        label: app.name,
        phrases: [
          for (final v in _verbs)
            for (final n in _appNames(app)) '$v $n',
        ],
        run: () async {
          final why = await launch(app);
          return why.isEmpty ? '${app.name}.' : why;
        },
      ),
];

String _stem(String path) {
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  return normalizeForWake(dot > 0 ? name.substring(0, dot) : name).trim();
}

String _name(String path) => path.split('/').last;

/// The project's Craft [files] by their name without extension, with or
/// without «in `app`». Two files with one name open nothing and say which.
List<VoiceAction> craftFileVoiceActions(
  List<({String path, CraftApp app})> files, {
  required CraftVoiceLaunch launch,
}) {
  final byStem = <String, List<({String path, CraftApp app})>>{};
  for (final f in files) {
    final stem = _stem(f.path);
    if (stem.isEmpty) continue;
    (byStem[stem] ??= []).add(f);
  }
  Future<String> open(({String path, CraftApp app}) f) async {
    final why = await launch(f.app, file: f.path);
    return why.isEmpty ? '${_name(f.path)} in ${f.app.name}.' : why;
  }

  final actions = <VoiceAction>[];
  for (final entry in byStem.entries) {
    final stem = entry.key;
    final same = entry.value;
    actions.add(
      VoiceAction(
        id: 'craft.file.$stem',
        label: stem,
        phrases: [
          for (final v in _verbs)
            for (final a in _articles) '$v $a$stem',
        ],
        run: () async => same.length == 1
            ? open(same.single)
            : 'Ce ne sono ${same.length}: '
                  '${same.take(3).map((f) => _name(f.path)).join(', ')}.',
      ),
    );
    for (final f in same) {
      actions.add(
        VoiceAction(
          id: 'craft.file.$stem.${f.app.id}',
          label: '${_name(f.path)} in ${f.app.name}',
          phrases: [
            for (final v in _verbs)
              for (final a in _articles)
                for (final n in _appNames(f.app))
                  for (final prep in const ['in', 'con']) '$v $a$stem $prep $n',
          ],
          run: () => open(f),
        ),
      );
    }
  }
  return actions;
}
