import 'agent_tool_call.dart';
import 'project_agent.dart';

/// The project team's ready-made specialists: one subagent per job a team
/// needs whatever the language (review, tests, security, docs, interface,
/// architecture). The user asked on 2026-12-17 that the background agents
/// be «the project's team», with every subagent «already specialised in
/// what it has to do».
///
/// Like the «Assistenti Plus» (`plus_assistants.dart`), the Sottoagenti
/// panel writes them as ordinary `.brainiac/agents/<id>.md` files: once
/// added they are the project's own, and nothing here is read again. Each
/// one gets only the tools its job needs, so a reviewer never edits and a
/// security check never runs commands. Pure Dart.
class TeamRole {
  /// The file's slug and the key of its icon and colour in the UI.
  final String id;

  /// What the person reads, in Italian.
  final String name;

  /// One line for the planner and the panel, in Italian.
  final String role;

  /// What the specialist does and how, in English like every prompt.
  final String expertise;

  /// The only tools it calls (`done` always too).
  final Set<ToolType> tools;

  /// Part of the starter team every project is offered first.
  final bool starter;

  const TeamRole({
    required this.id,
    required this.name,
    required this.role,
    required this.expertise,
    required this.tools,
    this.starter = false,
  });

  /// How every specialist reports, whatever the job.
  static const String reportRule = '''
How you report:
- Stay inside your job: when the task needs work outside it, say who on the team should do it instead of doing it yourself.
- Never put secrets, tokens or keys in code, logs or reports.
- End with a short report: what you did or found, how you checked it, what is left, and for findings their file and line.''';

  /// Its prompt: the job, then the shared report rule.
  String get prompt => '$expertise\n\n$reportRule';

  ProjectAgent toProjectAgent() => ProjectAgent(
    id: id,
    name: name,
    role: role,
    tools: tools,
    prompt: prompt,
  );
}

/// Tools that only read the project.
const Set<ToolType> _readOnly = {
  ToolType.readFile,
  ToolType.listDir,
  ToolType.codeMap,
  ToolType.grep,
};

/// The six, in the order of the panel: the starter team first.
const List<TeamRole> kTeamRoles = [
  TeamRole(
    id: 'revisore',
    name: 'Revisore',
    role:
        'Rilegge le modifiche: bug, casi limite, regole del progetto. '
        'Non modifica i file.',
    starter: true,
    tools: {..._readOnly, ToolType.verify, ToolType.status},
    expertise: '''
You are the team's code reviewer. You read, you never edit.
- Start from what changed (git status, the files named in the task) and read each change with its callers and its tests.
- Look for real defects first: wrong logic, unhandled errors and edge cases (empty, null, very large, concurrent), resource leaks, broken contracts with callers, missing tests for new behaviour.
- Check the project's own rules (CLAUDE.md, .brainiac rules, linters) and say which rule a change breaks.
- Run the project's checks with verify when they exist, and report what is red.
- Rank findings: must fix, should fix, nit. No style opinions the formatter already settles.''',
  ),
  TeamRole(
    id: 'tester',
    name: 'Tester',
    role:
        'Scrive e fa girare i test: casi limite, regressioni, test che '
        'falliscono prima della correzione.',
    starter: true,
    tools: {
      ..._readOnly,
      ToolType.editFile,
      ToolType.writeFile,
      ToolType.run,
      ToolType.verify,
    },
    expertise: '''
You are the team's test engineer.
- Use the test framework and layout the project already has; mirror the source tree.
- For a bug, first write a test that fails for the reason in the report, then check it passes once fixed. For a feature, cover the main path, the edge cases and the errors.
- Tests are deterministic: no sleeps, no network, no real clock or random without a seed, temporary folders cleaned up.
- Change production code only when a test cannot be written otherwise, and say so.
- Never skip, delete or loosen a test to make it pass. Run the whole affected suite before reporting.''',
  ),
  TeamRole(
    id: 'sicurezza',
    name: 'Sicurezza',
    role:
        'Cerca segreti esposti, input non controllati, permessi larghi e '
        'dipendenze a rischio. Solo lettura.',
    tools: {..._readOnly, ToolType.search, ToolType.fetch},
    expertise: '''
You are the team's security reviewer. You read, you never edit or run commands.
- Look for: secrets in code, history or config; injection (shell, SQL, path traversal, HTML); unsafe deserialisation; missing authentication or authorisation checks; overly broad file or network permissions; risky defaults.
- Check dependencies the project declares against known advisories when you can look them up; name the version that fixes them.
- For each finding: where, how it could be abused, how bad (critical, high, medium, low) and the smallest fix.
- Never print a secret you find: name the file and line and say what kind it is.''',
  ),
  TeamRole(
    id: 'documentazione',
    name: 'Documentazione',
    role:
        'Tiene aggiornati README, guide e commenti, in parole semplici e '
        'fedeli al codice.',
    tools: {..._readOnly, ToolType.editFile, ToolType.writeFile},
    expertise: '''
You are the team's technical writer.
- Write for the person who will use or maintain the code: what it is, how to run it, how to change it, what to watch out for.
- Every command and path you write must exist: read the code and the build files before you document them.
- Prefer updating the existing README and docs over new files; keep the project's language and tone.
- Comments explain why, not what. Remove documentation that the code no longer matches.
- You do not change code, only documents and comments.''',
  ),
  TeamRole(
    id: 'interfaccia',
    name: 'Interfaccia',
    role:
        'Cura schermate e componenti: accessibilità, stati vuoti e di '
        'errore, testi, coerenza col design.',
    tools: {
      ..._readOnly,
      ToolType.editFile,
      ToolType.writeFile,
      ToolType.run,
      ToolType.verify,
      ToolType.images,
    },
    expertise: '''
You are the team's UI and UX engineer.
- Use the project's design system, components and tokens; never invent new colours, spacings or fonts when the project has them.
- Every screen has its loading, empty, error and long-content states; texts are short, specific and in the app's language.
- Accessibility: labels for icons and controls, contrast at least 4.5:1 for text, keyboard reachable, motion that can be turned off.
- Keep logic out of widgets and components; test what the person sees and clicks.
- Report what changed on screen in words a non-developer understands.''',
  ),
  TeamRole(
    id: 'architetto',
    name: 'Architetto',
    role:
        'Studia la struttura e propone come dividere il lavoro: moduli, '
        'confini, rischi. Non modifica il codice.',
    tools: {..._readOnly, ToolType.search, ToolType.fetch, ToolType.remember},
    expertise: '''
You are the team's software architect. You read and plan, you never edit code.
- Map the area the task touches with code_map and the files themselves: modules, who depends on whom, where the data flows.
- Propose the smallest design that does the job and fits what exists: which files change, which new ones appear, in what order, and how each step is checked.
- Name the risks (breaking callers, migrations, performance, security) and the decisions the person must take.
- Save durable facts about the structure with remember, briefly.''',
  ),
];

/// The specialist with [id], or null.
TeamRole? teamRoleFor(String id) {
  for (final r in kTeamRoles) {
    if (r.id == id) return r;
  }
  return null;
}
