import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/local_services/local_services.dart'
    show loopbackPageAllows;
import '../../../core/supabase/io/supabase_cloud_machine.dart';
import '../../../core/supabase/io/supabase_machine.dart';
import '../../../core/supabase/supabase_cloud.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/webview/embedded_web_view.dart';
import '../../../core/widgets/page_nav.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';
import '../../connections/local_services/local_web_screen.dart'
    show localPageBrowserProvider;
import '../widgets/hud/hud_theme.dart';
import 'database_changes.dart';
import 'database_cloud_setup.dart';
import 'database_home.dart';
import 'database_tables.dart';
import 'project_database_provider.dart';
import 'supabase_look.dart';

/// Which database the page is on.
enum DbPlace { local, cloud }

/// The pages under the bar. The ones with a [path] are Supabase's own, at
/// that path of the project; the others are BrainiacPlus's.
enum DbPage {
  home(null, AppIcons.home),
  tables('/editor', AppIcons.database),
  sql('/sql/new', AppIcons.code),
  users('/auth/users', AppIcons.lock),
  files('/storage/files', AppIcons.folder),
  changes(null, AppIcons.gitBranch);

  const DbPage(this.path, this.icon);
  final String? path;
  final IconData icon;
}

/// Makes the web views of the page; null where the app draws none (macOS,
/// Windows): there Supabase's pages open in the browser. Tests hand in a
/// fake.
final databaseWebViewProvider = Provider<EmbeddedWebView Function()?>(
  (ref) => Platform.isLinux ? WebviewAllEmbeddedView.new : null,
);

/// Opens the database of the project at [projectPath].
Future<void> openProjectDatabase(
  BuildContext context,
  String projectPath, {
  DbPlace place = DbPlace.local,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        ProjectDatabaseScreen(projectPath: projectPath, place: place),
  ),
);

/// The database of a project (spec 2026-12-26-project-database-design):
/// Supabase itself inside the app, under a bar of BrainiacPlus that chooses
/// between this computer and the cloud and carries a change from the first
/// to the second.
class ProjectDatabaseScreen extends ConsumerStatefulWidget {
  const ProjectDatabaseScreen({
    super.key,
    required this.projectPath,
    this.place = DbPlace.local,
  });

  final String projectPath;
  final DbPlace place;

  @override
  ConsumerState<ProjectDatabaseScreen> createState() =>
      _ProjectDatabaseScreenState();
}

/// One of Supabase's pages in the app. [at] is what it was last asked to
/// open, so a page the person moved on inside is not taken back.
class _Web {
  _Web(this.view);
  final EmbeddedWebView view;
  Uri? at;
  String? problem;
}

class _ProjectDatabaseScreenState extends ConsumerState<ProjectDatabaseScreen> {
  late DbPlace _place = widget.place;
  DbPage _page = DbPage.home;

  /// The table whose rows are on screen, where Supabase's page is not.
  String? _table;

  /// One view per place: going back and forth does not lose either.
  final _webs = <DbPlace, _Web>{};

  /// The page of Supabase beside the cloud's setup.
  Uri _setupPage = kSupabaseTokensPage;

  String get _path => widget.projectPath;
  ProjectDatabaseController get _db =>
      ref.read(projectDatabaseProvider(_path).notifier);
  ProjectCloudController get _cloud =>
      ref.read(projectCloudProvider(_path).notifier);

  @override
  void initState() {
    super.initState();
    // Not during the build that mounts the page.
    Future.microtask(() {
      if (mounted) _lookAgain();
    });
  }

  void _lookAgain() {
    unawaited(_db.look());
    unawaited(_cloud.look());
  }

  void _go(DbPage page, {DbPlace? place}) => setState(() {
    _place = place ?? _place;
    _page = page;
    _table = null;
  });

  /// Where [page] of [place] is; null when that side is not there.
  Uri? _address(DbPlace place, DbPage page) {
    final path = page.path;
    if (path == null) return null;
    switch (place) {
      case DbPlace.local:
        final s = ref.read(projectDatabaseProvider(_path)).state;
        return s is DbOn
            ? s.addresses.studio.replace(path: '/project/default$path')
            : null;
      case DbPlace.cloud:
        final s = ref.read(projectCloudProvider(_path)).state;
        return s is CloudOn ? s.project.page(path) : null;
    }
  }

  Future<void> _browser(Uri page) => ref.read(localPageBrowserProvider)(page);

  /// The view of [_place], on [url]; null where the app draws none.
  _Web? _webAt(Uri url) {
    final place = _place;
    final web = _webs[place] ?? _make(place);
    if (web != null && web.at != url) {
      web
        ..at = url
        ..problem = null;
      void trouble(String why) {
        if (mounted) setState(() => web.problem = why);
      }

      unawaited(
        web.view
            .open(
              url,
              allows: place == DbPlace.cloud
                  ? supabasePageAllows
                  : (u) => loopbackPageAllows(u, port: url.port),
              onLoaded: (_) {
                if (mounted) setState(() => web.problem = null);
                // Only the page of this computer: nothing of ours runs where
                // the person is signed in.
                if (place == DbPlace.local) unawaited(_darken(web.view));
              },
              onError: trouble,
            )
            .catchError((Object e) => trouble('$e')),
      );
    }
    return web;
  }

  /// Studio follows the system's light or dark; here it is dark as the page
  /// around it, unless the person chose in its own menu.
  static Future<void> _darken(EmbeddedWebView view) async {
    try {
      await view.callAsync('''
const now = localStorage.getItem('theme');
if (now === 'dark' || now === 'light') return;
localStorage.setItem('theme', 'dark');
window.dispatchEvent(
  new StorageEvent('storage', {key: 'theme', newValue: 'dark'}));
''', const {});
    } catch (_) {
      // It stays as it was.
    }
  }

  _Web? _make(DbPlace place) {
    final make = ref.read(databaseWebViewProvider);
    return make == null ? null : _webs[place] = _Web(make());
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(projectDatabaseProvider(_path));
    final cloud = ref.watch(projectCloudProvider(_path));
    // Off, its page has nothing behind it.
    if (db.state is DbOff) _webs.remove(DbPlace.local);
    final cloudSide = _place == DbPlace.cloud;
    final web = _shownWeb(cloud.state);
    return PageEscapeScope(
      child: Theme(
        data: SupabaseLook.theme(Theme.of(context)),
        child: Scaffold(
          backgroundColor: SupabaseLook.page,
          appBar: _Bar(
            project: p.basename(_path),
            place: _place,
            onPlace: (x) => _go(_page, place: x),
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Tools(
                place: _place,
                page: _page,
                onPage: _go,
                db: db,
                cloud: cloud,
                onReload: () {
                  _lookAgain();
                  if (web case final w?) {
                    setState(() => w.problem = null);
                    unawaited(w.view.reload());
                  }
                },
                onStop: () => unawaited(_db.stop()),
                onBrowser: switch (_address(_place, _page)) {
                  null => null,
                  final u => () => unawaited(_browser(u)),
                },
              ),
              // The real database is never mistaken for the one to try on.
              if (cloudSide && cloud.state is CloudOn)
                const SizedBox(
                  height: 2,
                  child: ColoredBox(color: SupabaseLook.production),
                ),
              for (final side in [db, cloud]) ...[
                if (side.work case final w?) _Working(w),
                if (side.work == null && side.last != null) _Last(side.last!),
              ],
              Expanded(child: _body(context, web, cloud.state)),
            ],
          ),
        ),
      ),
    );
  }

  /// The web view the page shows now, already sent to its address.
  _Web? _shownWeb(CloudState? cloud) {
    if (_place == DbPlace.cloud &&
        _page != DbPage.changes &&
        (cloud is CloudSignedOut || cloud is CloudChoose)) {
      // Choosing among projects needs no page beside, until one is asked.
      if (cloud is CloudChoose && _setupPage == kSupabaseTokensPage) {
        return null;
      }
      return _webAt(_setupPage);
    }
    final at = _address(_place, _page);
    return at == null ? null : _webAt(at);
  }

  Widget _body(BuildContext context, _Web? shown, CloudState? cloud) {
    // A native view over the Flutter window: hidden while another route is
    // on top, or it would cover it (as the pages of the local services).
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    final views = Stack(
      fit: StackFit.expand,
      children: [
        for (final e in _webs.entries)
          Offstage(
            key: ValueKey('db.web.${e.key.name}'),
            offstage: !onTop || !identical(e.value, shown),
            child: e.value.view.view,
          ),
      ],
    );
    final native = _native(context, shown != null, cloud);
    return Column(
      children: [
        if (shown?.problem case final why?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: DbNotice(
              key: const ValueKey('db.web.problem'),
              color: HudTheme.danger,
              text: context.l10n.pdbPageTrouble(why),
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final beside = native == null
                  ? 0.0
                  : shown == null
                  ? box.maxWidth
                  : (box.maxWidth * 0.42).clamp(320.0, 420.0);
              return Stack(
                children: [
                  // Always in the tree: out of it, a page would start again.
                  Positioned.fill(
                    key: const ValueKey('db.webs'),
                    left: shown == null ? 0 : beside,
                    child: views,
                  ),
                  if (native != null)
                    Positioned(
                      key: const ValueKey('db.native'),
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: beside,
                      child: ColoredBox(
                        color: SupabaseLook.page,
                        child: native,
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// BrainiacPlus's own part of the page; null when Supabase's fills it.
  Widget? _native(BuildContext context, bool web, CloudState? cloud) {
    final t = context.l10n;
    Widget scroll(List<Widget> children) => Material(
      type: MaterialType.transparency,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 980),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
    final path = [
      DatabasePath(
        projectPath: _path,
        onLocal: () => _go(DbPage.home, place: DbPlace.local),
        onChanges: () => _go(DbPage.changes),
        onCloud: () => _go(DbPage.home, place: DbPlace.cloud),
      ),
      const SizedBox(height: 16),
    ];
    if (_page == DbPage.changes) {
      return scroll([...path, DatabaseChanges(projectPath: _path)]);
    }
    if (_place == DbPlace.cloud) {
      final setup = switch (cloud) {
        null => const LinearProgressIndicator(minHeight: 2),
        CloudNeeds(:final installId) => DatabaseNeeds(
          installId,
          onInstalled: _lookAgain,
        ),
        CloudSignedOut() => CloudSignIn(
          projectPath: _path,
          onTokensPage: web
              ? null
              : () => unawaited(_browser(kSupabaseTokensPage)),
        ),
        CloudTrouble(:final message) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DbNotice(
              color: HudTheme.amber,
              text: message,
              action: t.cnRecheck,
              onAction: _lookAgain,
            ),
            DatabaseAccount(projectPath: _path),
          ],
        ),
        CloudChoose(:final projects) => CloudChooser(
          projectPath: _path,
          projectName: p.basename(_path),
          projects: projects,
          onNew: () {
            if (ref.read(databaseWebViewProvider) == null) {
              unawaited(_browser(kSupabaseNewProjectPage));
            } else {
              setState(() => _setupPage = kSupabaseNewProjectPage);
            }
          },
        ),
        CloudOn() => null,
      };
      if (setup != null) return scroll([if (!web) ...path, setup]);
    }
    if (_page == DbPage.home) {
      return scroll([
        ...path,
        if (_place == DbPlace.local)
          _rowsOr(
            null,
            LocalDatabaseHome(projectPath: _path, onTable: _openTable),
          )
        else if (cloud is CloudOn)
          _rowsOr(
            cloud.project,
            CloudDatabaseHome(
              projectPath: _path,
              on: cloud,
              onTable: _openTable,
              onDashboard: () {
                if (ref.read(databaseWebViewProvider) == null) {
                  unawaited(_browser(cloud.project.page('')));
                } else {
                  _go(DbPage.tables);
                }
              },
            ),
          ),
      ]);
    }
    if (web) return null;
    // Supabase's page, where the app does not draw it or it is off.
    final at = _address(_place, _page);
    if (at == null) {
      return scroll([
        ...path,
        LocalDatabaseHome(projectPath: _path, onTable: _openTable),
      ]);
    }
    return scroll([
      DbNotice(
        key: const ValueKey('db.in-browser'),
        color: SupabaseLook.green,
        text: t.pdbInBrowser,
        action: t.lsOpenInBrowser,
        onAction: () => unawaited(_browser(at)),
      ),
    ]);
  }

  /// The rows of the table the person opened, or [home].
  Widget _rowsOr(CloudProject? cloud, Widget home) {
    final table = _table;
    return table == null
        ? home
        : DbCard(
            child: DatabaseRows(
              project: _path,
              table: table,
              cloud: cloud,
              onBack: () => setState(() => _table = null),
            ),
          );
  }

  void _openTable(String name) => setState(() => _table = name);
}

/// The window's title bar: Supabase, the project, and the switch between
/// this computer and the cloud.
class _Bar extends StatelessWidget implements PreferredSizeWidget {
  const _Bar({
    required this.project,
    required this.place,
    required this.onPlace,
  });

  final String project;
  final DbPlace place;
  final ValueChanged<DbPlace> onPlace;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: SupabaseLook.dark,
    child: AppTitleBar(
      child: AppBar(
        leading: const PageNavCluster(),
        leadingWidth: 144,
        titleSpacing: 8,
        title: PageTitle.inAppBar(
          child: Row(
            children: [
              const SupabaseWordmark(),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  project,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: SupabaseLook.muted,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          Center(
            child: _Switch(place: place, onPlace: onPlace),
          ),
          const SizedBox(width: 12),
        ],
        backgroundColor: SupabaseLook.dark,
        foregroundColor: SupabaseLook.light,
        elevation: 0,
      ),
    ),
  );
}

class _Switch extends StatelessWidget {
  const _Switch({required this.place, required this.onPlace});
  final DbPlace place;
  final ValueChanged<DbPlace> onPlace;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    Widget side(DbPlace x, String name, String hint, IconData icon) {
      final on = place == x;
      final color = x == DbPlace.local
          ? SupabaseLook.green
          : SupabaseLook.production;
      return Tooltip(
        message: hint,
        child: Semantics(
          selected: on,
          child: TextButton.icon(
            key: ValueKey('db.place.${x.name}'),
            onPressed: on ? () {} : () => onPlace(x),
            style: TextButton.styleFrom(
              foregroundColor: on ? color : SupabaseLook.muted,
              backgroundColor: on ? color.withValues(alpha: 0.14) : null,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              minimumSize: const Size(0, 32),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            icon: Icon(icon, size: 14),
            label: Text(name, style: const TextStyle(fontSize: 13)),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: SupabaseLook.page,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: SupabaseLook.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          side(DbPlace.local, t.pdbLocal, t.pdbLocalHint, AppIcons.home),
          side(DbPlace.cloud, t.pdbCloud, t.pdbCloudHint, AppIcons.cloud),
        ],
      ),
    );
  }
}

/// The pages and the tools of the side on screen.
class _Tools extends StatelessWidget {
  const _Tools({
    required this.place,
    required this.page,
    required this.onPage,
    required this.db,
    required this.cloud,
    required this.onReload,
    required this.onStop,
    required this.onBrowser,
  });

  final DbPlace place;
  final DbPage page;
  final ValueChanged<DbPage> onPage;
  final ProjectDatabase db;
  final ProjectCloud cloud;
  final VoidCallback onReload;
  final VoidCallback onStop;
  final VoidCallback? onBrowser;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final on = db.state is DbOn;
    final there = cloud.state;
    final pill = switch (place) {
      DbPlace.local => DbPill(
        on ? t.pdbOn : t.pdbOff,
        color: on ? SupabaseLook.green : SupabaseLook.muted,
      ),
      DbPlace.cloud =>
        there is CloudOn
            ? DbPill(
                '${t.pdbProduction} · ${there.project.name}',
                color: SupabaseLook.production,
                icon: AppIcons.warning,
              )
            : DbPill(t.pdbCloudNone, color: SupabaseLook.muted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: const BoxDecoration(
        color: SupabaseLook.dark,
        border: Border(bottom: BorderSide(color: SupabaseLook.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final x in DbPage.values)
                    _Tab(
                      x,
                      label: switch (x) {
                        DbPage.home => t.pdbTabHome,
                        DbPage.tables => t.pdbTabTables,
                        DbPage.sql => 'SQL',
                        DbPage.users => t.pdbTabUsers,
                        DbPage.files => t.pdbTabFiles,
                        DbPage.changes => t.pdbTabChanges,
                      },
                      on: x == page,
                      onTap: () => onPage(x),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: pill,
          ),
          const SizedBox(width: 6),
          if (place == DbPlace.local && on)
            IconButton(
              key: const ValueKey('db.stop'),
              tooltip: t.pdbTurnOff,
              onPressed: db.work != null ? null : onStop,
              icon: const Icon(AppIcons.power, size: 17),
            ),
          if (onBrowser != null)
            IconButton(
              key: const ValueKey('db.browser'),
              tooltip: t.lsOpenInBrowser,
              onPressed: onBrowser,
              icon: const Icon(AppIcons.externalLink, size: 17),
            ),
          IconButton(
            key: const ValueKey('db.recheck'),
            tooltip: t.cnRecheck,
            onPressed: onReload,
            icon: const Icon(AppIcons.refresh, size: 17),
          ),
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab(
    this.page, {
    required this.label,
    required this.on,
    required this.onTap,
  });

  final DbPage page;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 4),
    child: Semantics(
      selected: on,
      child: TextButton.icon(
        key: ValueKey('db.page.${page.name}'),
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: on ? SupabaseLook.light : SupabaseLook.muted,
          backgroundColor: on ? SupabaseLook.line : null,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: const Size(0, 34),
        ),
        icon: Icon(
          page.icon,
          size: 14,
          color: on ? SupabaseLook.green : SupabaseLook.muted,
        ),
        label: Text(label, style: const TextStyle(fontSize: 13)),
      ),
    ),
  );
}

class _Working extends StatelessWidget {
  const _Working(this.work);
  final DbWork work;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final text = switch (work) {
      DbWork.starting => t.pdbStarting,
      DbWork.stopping => t.pdbStopping,
      DbWork.applying => t.pdbApplying,
      DbWork.connecting => t.pdbConnecting,
      DbWork.signingIn => t.pdbSigningIn,
      DbWork.signingOut => t.pdbSigningOut,
      DbWork.choosing => t.pdbChoosing,
      DbWork.checking => t.pdbChecking,
      DbWork.publishing => t.pdbPublishing,
    };
    return Column(
      key: const ValueKey('db.working'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LinearProgressIndicator(minHeight: 2),
        _Said(text, color: SupabaseLook.light),
      ],
    );
  }
}

/// How the last thing ended.
class _Last extends StatelessWidget {
  const _Last(this.last);
  final DbOutcome last;

  @override
  Widget build(BuildContext context) => _Said(
    last.message,
    key: const ValueKey('db.last'),
    color: last.ok ? SupabaseLook.green : HudTheme.danger,
  );
}

class _Said extends StatelessWidget {
  const _Said(this.text, {super.key, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: SupabaseLook.dark,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Semantics(liveRegion: true, child: DbText(text, color: color)),
    ),
  );
}
