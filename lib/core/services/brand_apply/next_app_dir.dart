import 'project_probe.dart';

/// The folder of Next's App Router: the root `app/` when there is one (Next
/// then ignores `src/app`), else `src/app`, which is also where a project
/// that has neither yet gets it, as the recipe lays it out. Null for a Pages
/// Router project (`pages/` and no `app/`): the metadata files and the
/// `@theme` import belong to the App Router, and a new `src/app` there could
/// switch it on.
///
/// The one answer to «where is the App Router» for the Next generators (their
/// `brand.css` and icons go there) and for `identityBlock`, which names the
/// `brand.css` the agent should use: the two can never disagree.
String? nextAppDir(ProjectProbe probe) {
  bool has(String dir) => probe.isLink(dir) || probe.list(dir).isNotEmpty;
  if (has('app')) return 'app';
  if (has('src/app')) return 'src/app';
  if (has('pages') || has('src/pages')) return null;
  return 'src/app';
}

/// The folder of Next's Pages Router: the root `pages/` when there is one
/// (Next reads it before `src/pages`), else `src/pages`; null when the
/// project has neither.
String? nextPagesDir(ProjectProbe probe) {
  bool has(String dir) => probe.isLink(dir) || probe.list(dir).isNotEmpty;
  if (has('pages')) return 'pages';
  if (has('src/pages')) return 'src/pages';
  return null;
}
