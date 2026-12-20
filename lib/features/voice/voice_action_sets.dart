/// The voice actions of the sections and of a project page (P5 v2, Task 3).
/// Pure: who builds them passes what to do; the shell and the project
/// screen register them in [voiceActionRegistryProvider] while they live.
library;

import 'voice_actions.dart';

/// A place the shell can go to.
enum VoiceSection {
  dashboard([
    'la dashboard',
    'dashboard',
    'la plancia',
    'casa',
    'i progetti',
    'progetti',
  ], 'Dashboard.'),
  terminal(['il terminale', 'terminale'], 'Terminale.'),
  automations(['le automazioni', 'automazioni'], 'Automazioni.'),
  files(['i file', 'il file manager', 'file'], 'File.'),
  settings(['le impostazioni', 'impostazioni'], 'Impostazioni.'),
  packages(['i pacchetti', 'pacchetti'], 'Pacchetti.'),
  craftApps(['le app creative', 'app creative', 'artcraft'], 'App creative.');

  const VoiceSection(this.names, this.said);
  final List<String> names;
  final String said;
}

const _goVerbs = [
  'apri',
  'vai a',
  'vai al',
  'vai alle',
  'vai ai',
  'vai alla',
  'mostra',
  'mostrami',
  'torna a',
  'torna alla',
  'torna al',
];

List<String> _phrasesFor(List<String> names) => [
  for (final verb in _goVerbs)
    for (final name in names) '$verb $name',
];

/// One action per section. [goTo] returns false when the jump did not
/// happen (a page with unsaved edits said no): then nothing is said.
///
/// A [shelved] section is not registered: matched, it would swallow the
/// sentence and say nothing.
List<VoiceAction> sectionVoiceActions({
  required Future<bool> Function(VoiceSection section) goTo,
  required bool Function(VoiceSection section) shelved,
}) => [
  for (final section in VoiceSection.values)
    if (!shelved(section))
      VoiceAction(
        id: 'section.${section.name}',
        label: section.said,
        phrases: _phrasesFor(section.names),
        run: () async => await goTo(section) ? section.said : '',
      ),
];

const _alreadyRunning =
    'È già in esecuzione: di\' «ferma» prima, se vuoi ripartire.';

/// A panel of the project page.
enum ProjectPanel {
  rules(['le regole', 'regole']),
  memory(['la memoria', 'memoria']),
  skills(['le skill', 'skill']),
  plan(['il piano', 'piano']),
  identity(['l identita', 'identita']),
  description(['la descrizione', 'descrizione']),
  settings(['le impostazioni del progetto']),
  craft([
    'le app creative',
    'le app creative del progetto',
    'app creative del progetto',
  ]),
  git(['git', 'il pannello git']),
  sourceMap(['la mappa del codice', 'mappa del codice', 'la mappa']),
  kit(['il kit', 'kit']);

  const ProjectPanel(this.names);
  final List<String> names;
}

/// The project page's own commands. A command the project has not got
/// ([buildCommand] / [testCommand] null) says why and runs nothing.
List<VoiceAction> projectVoiceActions({
  required String name,
  required bool Function() isRunning,
  required bool Function() canRun,
  required void Function() run,
  required String? buildCommand,
  required void Function() build,
  required String? testCommand,
  required void Function() test,
  required void Function() stop,
  required void Function(ProjectPanel panel) openPanel,
}) => [
  VoiceAction(
    id: 'project.run',
    label: 'Avvia $name',
    blocked: () => isRunning()
        ? _alreadyRunning
        : canRun()
        ? null
        : 'Questo progetto non si avvia da qui.',
    phrases: const [
      'avvia',
      'avvia il progetto',
      'lancia il progetto',
      'esegui il progetto',
      'fai partire il progetto',
    ],
    run: () async {
      run();
      return 'Avvio $name.';
    },
  ),
  VoiceAction(
    id: 'project.build',
    label: 'Compila $name',
    blocked: () => isRunning() ? _alreadyRunning : null,
    phrases: const ['compila', 'compila il progetto', 'fai la build'],
    run: () async {
      if (buildCommand == null) {
        return 'Questo progetto non si compila: non ha un comando di build.';
      }
      build();
      return 'Compilo $name.';
    },
  ),
  VoiceAction(
    id: 'project.test',
    label: 'Test di $name',
    blocked: () => isRunning() ? _alreadyRunning : null,
    phrases: const [
      'esegui i test',
      'lancia i test',
      'fai i test',
      'fai partire i test',
      'testa il progetto',
    ],
    run: () async {
      if (testCommand == null) {
        return 'Questo progetto non ha test da eseguire.';
      }
      test();
      return 'Test di $name.';
    },
  ),
  VoiceAction(
    id: 'project.stop',
    label: 'Fermare $name?',
    blocked: () => isRunning() ? null : 'Non c\'è niente in esecuzione.',
    phrases: const [
      'ferma',
      'ferma il progetto',
      'fermalo',
      'stoppa il progetto',
    ],
    needsClick: true,
    run: () async {
      stop();
      return 'Fermato.';
    },
  ),
  for (final panel in ProjectPanel.values)
    VoiceAction(
      id: 'project.panel.${panel.name}',
      label: panel.names.first,
      phrases: [
        for (final verb in const ['apri', 'mostra', 'mostrami'])
          for (final n in panel.names) '$verb $n',
      ],
      run: () async {
        openPanel(panel);
        return '';
      },
    ),
];
