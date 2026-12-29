/// The agent's tool `github`: status, publish and push of a project, on
/// GitHub (spec 2026-11-05 §4.3–4.7) and on the Git servers connected in
/// Connessioni (spec 2026-12-29-git-connections §7). A write goes only with
/// the person's yes, who sees the service, the account, the repository, who
/// can read it, the branch and the commits.
library;

import 'package:http/http.dart' as http;

import '../../../core/git_history/save_and_update.dart' show explainPushFailure;
import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/git_host_api.dart';
import '../../../core/git_hosts/publish_destination.dart';
import '../../../core/services/github/gh_client.dart' show GhAuth;
import '../../../core/services/github/gh_publisher.dart';
import '../../../core/services/github/project_repo.dart';
import '../../../core/services/process_runner.dart';
import '../models/agent_tool_call.dart';
import '../models/publish_ask.dart';

/// The Git servers the person connected, for the agent's tool: who the app
/// is there, how it reaches them, and the clock of the tokens' ends.
typedef GitHostsAccess = ({
  List<GitHostAccount> Function() accounts,
  http.Client Function() open,
  DateTime Function() now,
});

/// What the tool answers.
typedef PublishSaid = ({bool ok, String output});

/// Where the person fixes an account that is missing or over.
const _connections = 'Connessioni → Git';

String _visibilityWord(RepoVisibility v) => switch (v) {
  RepoVisibility.private => 'privato',
  RepoVisibility.internal => 'interno',
  RepoVisibility.public => 'pubblico',
};

PublishSaid _no(String why) => (ok: false, output: why);

class PublishTool {
  const PublishTool({required this.publisher, this.ghAuth, this.hosts});

  final GhPublisher publisher;

  /// Who `gh` is now; null when nobody can say.
  final Future<GhAuth> Function()? ghAuth;

  /// Null where only GitHub is offered.
  final GitHostsAccess? hosts;

  List<GitHostAccount> get _accounts => hosts?.accounts() ?? const [];

  /// Runs [call] on the project at [root]. [readOnly] says what it would do
  /// and stops; [confirm] asks the person, and null means there is nobody to
  /// ask.
  Future<PublishSaid> run(
    AgentToolCall call, {
    required String root,
    required bool readOnly,
    required ConfirmPublish? confirm,
  }) async {
    final action = call.action?.trim().toLowerCase() ?? '';
    if (!const {'status', 'publish', 'push'}.contains(action)) {
      return _no('github: action must be status, publish or push.');
    }
    GhAuth? auth;
    try {
      auth = await ghAuth?.call();
    } catch (_) {
      auth = null;
    }
    if (action == 'status') return _status(root, auth);

    final first = action == 'publish';
    final PublishPlace place;
    final OutgoingFacts facts;
    if (first) {
      final (chosen, refusal) = _placeFor(call.server, auth);
      if (refusal != null) return _no(refusal);
      place = chosen!;
      facts = await publisher.inspect(root, first: true);
    } else {
      facts = await publisher.inspect(root, first: false);
      place = facts.repo.hasOrigin
          ? placeOfRemote(facts.repo.remote, _accounts)
          : PublishPlace.github;
    }
    final prepared = place.isGithub
        ? await _onGithub(call, root, facts, auth, first: first)
        : await _onServer(call, root, facts, place, first: first);
    final job = prepared.job;
    if (job == null) return _no(prepared.refusal!);

    final ask = job.ask;
    if (readOnly) return (ok: true, output: 'PLAN: would ${ask.reason}');
    if (confirm == null) {
      return _no(
        'Not done: publishing needs a person to confirm it, and nobody can '
        'here. Say what is ready to publish instead.',
      );
    }
    if (!await confirm(ask)) {
      return _no(
        'The user declined: ${ask.reason} Do not retry it; say what is ready '
        'and leave it to them.',
      );
    }
    // Review of 7a8aa9c6, P3: the card waited, and gh and git push send
    // HEAD as it is when they run. A commit made meanwhile (another run,
    // the terminal) would leave unchecked and uncounted: read again, and go
    // only with what the person confirmed. The same for an `origin` that
    // now points elsewhere.
    final again = await publisher.inspect(root, first: first);
    if (again.refusal != null ||
        again.branch != facts.branch ||
        !_sameOrigin(again.repo, facts.repo) ||
        again.commits.map((c) => c.sha).join(' ') !=
            facts.commits.map((c) => c.sha).join(' ')) {
      return _no(
        'Il progetto è cambiato mentre la persona decideva (un commit, un '
        'branch o un remote nuovo): non è partito niente. Rileggi lo stato e '
        'chiedi di nuovo.',
      );
    }
    if (first) {
      final late = await publisher.firstPushRefusal(root, again);
      if (late != null) return _no(late);
    }
    try {
      return await job.go();
    } catch (e) {
      return _no('github $action failed: $e');
    }
  }

  /// The question, with its facts and the same in words.
  static PublishAsk _ask(
    OutgoingFacts facts,
    PublishPlace place, {
    required bool first,
    required String? login,
    required RepoVisibility? visibility,
    required String command,
    String? newName,
  }) => PublishAsk(
    place: place,
    login: login,
    repo: first ? newName! : outgoingRepoName(facts),
    branch: facts.branch,
    commits: facts.commits.length,
    first: first,
    visibility: visibility,
    notes: outgoingNotes(facts),
    command: command,
    reason: describeOutgoing(
      facts,
      first: first,
      login: login,
      newName: newName,
      visibility: visibility,
      place: place,
    ),
  );

  static bool _sameOrigin(ProjectRepo a, ProjectRepo b) =>
      a.hasOrigin == b.hasOrigin &&
      a.remote?.host == b.remote?.host &&
      a.remote?.port == b.remote?.port &&
      a.remote?.path == b.remote?.path;

  // ── Where ────────────────────────────────────────────────────────────

  /// Where a new repository goes: the [wanted] service, or GitHub, or the
  /// one other account of who has no GitHub.
  (PublishPlace?, String?) _placeFor(String? wanted, GhAuth? auth) {
    final accounts = _accounts;
    final places = [
      for (final a in accounts) PublishPlace.host(a.server, a.kind),
    ];
    final said = wanted?.trim().toLowerCase() ?? '';
    if (said.isEmpty) {
      final noGithub = auth != null && !auth.loggedIn;
      if (!noGithub || places.isEmpty) return (PublishPlace.github, null);
      if (places.length == 1) return (places.single, null);
      return (null, 'Dove? Scrivi in "server" uno di: ${_names(places)}.');
    }
    if (said == 'github' || said == 'github.com') {
      return (PublishPlace.github, null);
    }
    final named = [
      for (final p in places)
        if (said == p.name.toLowerCase() ||
            said == placeLabel(p).toLowerCase() ||
            said == p.server!.label.toLowerCase() ||
            said == '${p.server!.base}'.toLowerCase())
          p,
    ];
    if (named.isNotEmpty) return (named.first, null);
    final gitlabs = [
      for (final p in places)
        if (p.kind == GitHostKind.gitlab) p,
    ];
    if (said == 'gitlab' && gitlabs.isNotEmpty) {
      return gitlabs.length == 1
          ? (gitlabs.single, null)
          : (null, 'Quale? Scrivi in "server" uno di: ${_names(gitlabs)}.');
    }
    return (
      null,
      'Nessun account su «${wanted!.trim()}»: la persona lo collega in '
          '$_connections. Collegati adesso: '
          '${_names([if (auth?.loggedIn ?? false) PublishPlace.github, ...places])}'
          '. Non chiedere token né URL.',
    );
  }

  static String _names(List<PublishPlace> places) =>
      places.isEmpty ? 'nessuno' : places.map(placeLabel).join(', ');

  // ── GitHub ───────────────────────────────────────────────────────────

  Future<_Prepared> _onGithub(
    AgentToolCall call,
    String root,
    OutgoingFacts facts,
    GhAuth? auth, {
    required bool first,
  }) async {
    final login = auth?.activeLogin;
    // Over ssh a push goes with the person's key: `gh` has no part in it.
    if (auth != null && !auth.installed && !facts.repo.overSsh) {
      return _Prepared.no(
        'gh non è installato su questa macchina: non si pubblica.',
      );
    }
    if (first && auth == null) {
      return _Prepared.no(
        'Stato di gh non letto (timeout o rete): riprova più tardi.',
      );
    }
    if (first && login == null) {
      return _Prepared.no(
        'GitHub non è collegato: la persona accede da $_connections, o con '
        '`gh auth login` nel terminale. Non chiedere token né URL.',
      );
    }
    final name = (call.taskName ?? '').trim();
    final wanted = _visibility(call.visibility);
    if (first && wanted == RepoVisibility.internal) {
      return _Prepared.no(_noInternal(PublishPlace.github));
    }
    final refusal = first
        ? await publisher.publishRefusal(root, name, facts)
        : publisher.pushRefusal(facts);
    if (refusal != null) return _Prepared.no(refusal);

    final public = wanted == RepoVisibility.public;
    return _Prepared.job((
      ask: _ask(
        facts,
        PublishPlace.github,
        first: first,
        login: login,
        newName: name,
        visibility: first ? wanted : null,
        command: first
            ? 'gh repo create $name ${public ? '--public' : '--private'} '
                  '--source . --remote origin --push'
            : 'git push -u origin ${facts.branch}',
      ),
      go: () async {
        final r = first
            ? await publisher.publish(root, name, private: !public)
            : await publisher.push(root, facts.branch);
        if (!r.ok) {
          return _failed(first ? 'publish' : 'push', r, PublishPlace.github);
        }
        final after = await readProjectRepo(root, publisher.git);
        final where = after.repo ?? (first ? name : 'origin');
        return (
          ok: true,
          output: first
              ? 'Pubblicato: $where (${_visibilityWord(wanted)}), '
                    '${_sent(facts)}'
              : 'Push fatto: $where, ${_sent(facts)}',
        );
      },
    ));
  }

  // ── The other servers ────────────────────────────────────────────────

  Future<_Prepared> _onServer(
    AgentToolCall call,
    String root,
    OutgoingFacts facts,
    PublishPlace place, {
    required bool first,
  }) async {
    final account = _accountOn(place);
    final refusal = first
        ? await publisher.firstPushRefusal(root, facts)
        : publisher.pushRefusal(facts);
    if (refusal != null) return _Prepared.no(refusal);
    if (place.server == null) {
      return _Prepared.no(
        'Il remote origin non è un servizio in rete che l\'app riconosce: il '
        'push lo fa la persona dal terminale.',
      );
    }
    final d = await _read(place, facts.repo, facts.branch, account);
    if (!first) {
      if (!d.canPush) return _Prepared.no(_why(d));
      return _Prepared.job((
        ask: _ask(
          facts,
          place,
          first: false,
          login: d.overSsh ? null : d.login,
          visibility: d.visibility,
          command: 'git push -u origin ${facts.branch}',
        ),
        go: () async {
          final r = await publisher.push(root, facts.branch);
          return r.ok
              ? (
                  ok: true,
                  output: _done('Push fatto', place, d.repo ?? 'origin', [
                    _sent(facts),
                  ], page: d.page),
                )
              : _failed('push', r, place);
        },
      ));
    }

    if (d.state != DestinationState.noRepository) return _Prepared.no(_why(d));
    if (!d.canCreate) {
      return _Prepared.no(
        'Su ${place.name} questo accesso manda le versioni ma non crea '
        'repository: la persona lo crea sulla pagina di ${place.name} e lo '
        'collega da «Salva versione».',
      );
    }
    final typed = (call.taskName ?? '').trim();
    final cut = typed.lastIndexOf('/');
    final name = typed.substring(cut + 1);
    if (!isNewRepoName(place, name)) {
      return _Prepared.no(
        'Nome di repo non valido per ${place.name}: «$name». Solo lettere, '
        'cifre, «.», «_» e «-», e comincia e finisce con una lettera o una '
        'cifra.',
      );
    }
    final group = cut < 0 ? null : typed.substring(0, cut);
    final owner = group == null
        ? d.owners.where((o) => o.isPerson).firstOrNull ?? d.owners.first
        : d.owners
              .where((o) => o.path.toLowerCase() == group.toLowerCase())
              .firstOrNull;
    if (owner == null) {
      return _Prepared.no(
        'Su ${place.name} ${d.login} non può creare un repository in '
        '«$group». Può in: ${d.owners.take(12).map((o) => o.path).join(', ')}.',
      );
    }
    final wanted = _visibility(call.visibility);
    if (!visibilitiesOf(place).contains(wanted)) {
      return _Prepared.no(_noInternal(place));
    }
    final path = '${owner.path}/$name';
    return _Prepared.job((
      ask: _ask(
        facts,
        place,
        first: true,
        login: d.login,
        newName: path,
        visibility: wanted,
        command:
            'git remote add origin ${httpsRemote(place.server!, path)}\n'
            'git push -u origin ${facts.branch}',
      ),
      go: () => _create(root, facts, place, account!, owner, name, wanted),
    ));
  }

  Future<PublishSaid> _create(
    String root,
    OutgoingFacts facts,
    PublishPlace place,
    GitHostAccount account,
    GitHostOwner owner,
    String name,
    RepoVisibility visibility,
  ) async {
    final GitHostRepo made;
    try {
      made = await askHost(
        account,
        (api) => api.create(owner: owner, name: name, visibility: visibility),
        open: hosts!.open,
      );
    } on GitHostException catch (e) {
      return _no(
        e.problem == GitHostProblem.taken
            ? 'Su ${place.name} c\'è già «${owner.path}/$name»: scegli un '
                  'altro nome, o la persona collega quello da «Salva '
                  'versione».'
            : 'Repository non creato su ${place.name}: ${_problem(e)}',
      );
    }
    final connected = await publisher.connectTo(
      root,
      httpsRemote(place.server!, made.path),
    );
    if (!connected.ok) {
      return _no(
        'Repository creato su ${place.name}: ${made.path}, ma il progetto non '
        'è collegato: ${_firstLine(connected.stderr)}',
      );
    }
    final r = await publisher.push(root, facts.branch);
    if (!r.ok) {
      return _no(
        'Repository creato su ${place.name}: ${made.path}, ma le versioni non '
        'sono arrivate (si riprova con action "push"). '
        '${explainPushFailure(r.stderr, place: place)}',
      );
    }
    return (
      ok: true,
      output: _done(
        'Pubblicato',
        place,
        made.path,
        [
          // What the server made, not what was asked: a group can forbid it.
          _sent(facts),
        ],
        visibility: made.visibility,
        page: made.page,
      ),
    );
  }

  GitHostAccount? _accountOn(PublishPlace place) =>
      _accounts.where((a) => a.server == place.server).firstOrNull;

  Future<PublishDestination> _read(
    PublishPlace place,
    ProjectRepo repo,
    String? branch,
    GitHostAccount? account,
  ) => readHostDestination(
    place,
    origin: repo.remote,
    branch: branch,
    account: account,
    now: (hosts?.now ?? DateTime.now)(),
    open: hosts?.open ?? http.Client.new,
  );

  // ── Status ───────────────────────────────────────────────────────────

  Future<PublishSaid> _status(String root, GhAuth? auth) async {
    final repo = await readProjectRepo(root, publisher.git);
    final facts = await publisher.inspect(root, first: !repo.hasOrigin);
    final accounts = _accounts;
    final place = repo.hasOrigin ? placeOfRemote(repo.remote, accounts) : null;
    final elsewhere = place != null && !place.isGithub;
    final now = (hosts?.now ?? DateTime.now)();
    final login = auth?.activeLogin;
    final github = accounts.isEmpty ? 'Account' : 'Account GitHub';
    return (
      ok: true,
      output: [
        if (auth == null)
          '$github: non si sa.'
        else if (!auth.installed)
          'gh non è installato.'
        else if (login == null)
          'gh non è collegato: la persona accede da $_connections, o con '
              '`gh auth login`.'
        else
          '$github: $login.',
        for (final a in accounts)
          'Account ${placeLabel(PublishPlace.host(a.server, a.kind))}: '
              '${a.username}'
              '${a.expiredAt(now) ? ', token scaduto (si rinnova in $_connections)' : ''}.',
        if (repo.repo != null)
          'Repo: ${repo.repo}.'
        else if (elsewhere && place.server != null)
          ..._online(
            await _read(
              place,
              repo,
              facts.refusal == null ? facts.branch : null,
              _accountOn(place),
            ),
          )
        else if (repo.hasOrigin)
          'Remote origin: non è un servizio in rete che l\'app riconosce.'
        else if (repo.isGitRoot)
          'Nessun remote origin: action "publish" per crearlo.'
        else
          'Non è la radice di un repository git.',
        if (facts.refusal == null) ...[
          'Branch: ${facts.branch}.',
          repo.hasOrigin
              ? 'Commit da pushare: ${facts.commits.length}.'
              : 'Commit: ${facts.commits.length}.',
        ],
      ].join('\n'),
    );
  }

  static List<String> _online(PublishDestination d) => [
    'Repo su ${placeLabel(d.place)}: ${_shown(d.repo)}'
        '${d.visibility == null ? '' : ' (${_visibilityWord(d.visibility!)})'}.',
    if (!d.canPush) _why(d),
    if (d.request case final r?)
      'C\'è già una ${d.place.requestName} aperta da questo branch: '
          'n. ${r.number}.',
  ];

  // ── Words ────────────────────────────────────────────────────────────

  static RepoVisibility _visibility(String? said) =>
      switch (said?.trim().toLowerCase()) {
        'public' => RepoVisibility.public,
        'internal' => RepoVisibility.internal,
        _ => RepoVisibility.private,
      };

  static String _noInternal(PublishPlace place) =>
      'Su ${place.name} non esiste «internal»: è dei GitLab di un\'azienda. '
      'Scegli private o public.';

  /// Why [d] cannot be used, and who can change that.
  static String _why(PublishDestination d) {
    final name = d.place.name;
    return switch (d.state) {
      DestinationState.notEncrypted =>
        'L\'indirizzo di origin comincia con http://: token e versioni '
            'viaggerebbero in chiaro. La persona lo cambia in https:// o ssh.',
      DestinationState.signedOut || DestinationState.elsewhere =>
        'Nessun account su $name: la persona lo collega in $_connections. '
            'Non chiedere token né URL.',
      DestinationState.tokenOver =>
        '$name non accetta più il token: la persona lo rinnova in '
            '$_connections.',
      DestinationState.notFound =>
        '$name non mostra ${_shown(d.repo)} a ${d.login}: o non c\'è più, o '
            'quell\'account non ci entra.',
      DestinationState.readOnly =>
        'Su $name ${d.login} può leggere ${_shown(d.repo)}, non scriverci.',
      DestinationState.archived =>
        '${_shown(d.repo)} su $name è archiviato: si legge soltanto.',
      DestinationState.unreachable =>
        '$name non risponde adesso: riprova più tardi.',
      _ => 'Da qui non si pubblica su $name.',
    };
  }

  static String _problem(GitHostException e) => switch (e.problem) {
    GitHostProblem.network ||
    GitHostProblem.temporary => 'il server non risponde.',
    GitHostProblem.certificate =>
      'il certificato del server non è riconosciuto da questo computer.',
    GitHostProblem.unauthorized =>
      'il token non vale più, la persona lo rinnova in $_connections.',
    GitHostProblem.scope ||
    GitHostProblem.forbidden => 'questo account non può farlo lì.',
    GitHostProblem.tooManyCalls =>
      'troppe richieste, il server chiede di aspettare.',
    _ => e.detail.isEmpty ? 'risposta inattesa del server.' : e.detail,
  };

  /// A repository's path, or a word for one that is not made like a path:
  /// the text of `origin` comes from the project, not from the person.
  static String _shown(String? path) =>
      path != null && isRepoPath(path) ? path : 'il repository di origin';

  static String _sent(OutgoingFacts f) {
    final n = f.commits.length;
    return 'branch ${f.branch}, ${n == 1 ? '1 commit' : '$n commit'}.';
  }

  /// `Pubblicato su gitlab.acme.it (GitLab): group/app (privato), branch …`,
  /// and the repository's page when the server said it. The box of the chat
  /// reads this line back (`tool_boxes/app_results.dart`).
  static String _done(
    String verb,
    PublishPlace place,
    String repo,
    List<String> rest, {
    RepoVisibility? visibility,
    Uri? page,
  }) => [
    [
      '$verb su ${placeLabel(place)}: ${isRepoPath(repo) ? repo : 'origin'}'
          '${visibility == null ? '' : ' (${_visibilityWord(visibility)})'}',
      ...rest,
    ].join(', '),
    if (page != null) 'Pagina: $page',
  ].join('\n');

  static PublishSaid _failed(
    String action,
    ProcessRunResult r,
    PublishPlace place,
  ) => _no(
    'github $action failed (exit ${r.exitCode}): '
    '${action == 'push' ? explainPushFailure(_clean(r.stderr), place: place) : _firstLine(r.stderr)}',
  );

  static String _clean(String text) =>
      text.replaceAll(RegExp(r'https://[^@\s]+@'), 'https://');

  /// The first line of [text] with something in it, at most 200 characters:
  /// never the whole output, which may carry a URL with credentials.
  static String _firstLine(String text) {
    final line = _clean(
      text
          .split('\n')
          .map((l) => l.trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => ''),
    );
    return line.length > 200 ? line.substring(0, 200) : line;
  }
}

/// A publish or a push that can go, once the person says yes.
typedef _Job = ({PublishAsk ask, Future<PublishSaid> Function() go});

class _Prepared {
  const _Prepared.job(_Job this.job) : refusal = null;
  const _Prepared.no(String this.refusal) : job = null;
  final _Job? job;
  final String? refusal;
}
