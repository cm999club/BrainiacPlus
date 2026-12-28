import 'google_remote_mcp.dart';
import 'google_workspace.dart';

/// A Google product and its official icon, for the Google page and the boxes
/// in chat (the user's request of 2026-12-26: «le icone ed i colori ufficiali
/// delle app Google»).
///
/// The files come from Google's own servers, taken on 2026-12-26, and are
/// kept byte for byte: never redrawn, tinted, dimmed or cropped. They are
/// trademarks of Google LLC, outside this project's licence (`NOTICE`).
///
/// - [gmail], [calendar], [drive], [docs], [sheets], [slides], [forms],
///   [tasks], [chat]:
///   `https://www.gstatic.com/images/branding/productlogos/<name>_2026/v2/web-64dp/logo_<name>_2026_color_2x_web_64dp.png`,
///   the addresses `developers.google.com/workspace/products` shows.
/// - [contacts]: the same address with `contacts_2026/v1`.
/// - [maps]: the same with `maps_2025/v1`.
/// - [notebook]: the same with `gemini_notebook/v2` and
///   `logo_gemini_notebook_color_2x_web_64dp.png`, taken on 2026-12-28.
/// - [appsScript], [analytics], [developers]:
///   `https://fonts.gstatic.com/s/i/productlogos/<name>/<v6 or v7>/web-64dp/…`
///   with `apps_script`, `google_analytics` and `google_developers`.
/// - [colab]: `https://colab.research.google.com/img/colab_favicon_256px.png`.
/// - [bigQuery], [cloudRun], [cloudStorage]: the PNGs of
///   `https://services.google.com/fh/files/misc/core-products-icons.zip`,
///   linked by `cloud.google.com/icons`.
///
/// Google's rules (`partnermarketinghub.withgoogle.com`, «Product
/// co-branding» and «How to show Google's brand»): a product icon only next
/// to the product's name, to show compatibility or an action in the
/// interface; our own brand stays more prominent; no Google colours in our
/// own interface; a legal line. So the only Google colours here are inside
/// the icons.
enum GoogleProduct {
  gmail('gmail'),
  calendar('calendar'),
  drive('drive'),
  docs('docs'),
  sheets('sheets'),
  slides('slides'),
  forms('forms'),
  tasks('tasks'),
  contacts('contacts'),
  chat('chat'),
  notebook('gemini_notebook'),
  appsScript('appscript'),
  colab('colab'),
  maps('maps'),
  analytics('analytics'),
  bigQuery('bigquery'),
  cloudRun('cloud_run'),
  cloudStorage('cloud_storage'),
  developers('developers');

  const GoogleProduct(this._file);
  final String _file;

  String get asset => 'assets/images/google_apps/$_file.png';

  static GoogleProduct ofService(GoogleService s) => switch (s) {
    GoogleService.gmail => gmail,
    GoogleService.calendar => calendar,
    GoogleService.drive => drive,
    GoogleService.docs => docs,
    GoogleService.sheets => sheets,
    GoogleService.slides => slides,
    GoogleService.forms => forms,
    GoogleService.tasks => tasks,
    GoogleService.contacts => contacts,
    GoogleService.chat => chat,
    GoogleService.appscript => appsScript,
  };

  static GoogleProduct ofRemote(GoogleRemoteService s) => switch (s) {
    GoogleRemoteService.notebook => notebook,
    GoogleRemoteService.colab => colab,
    GoogleRemoteService.maps => maps,
    GoogleRemoteService.analytics => analytics,
    GoogleRemoteService.bigquery => bigQuery,
    GoogleRemoteService.cloudRun => cloudRun,
    GoogleRemoteService.cloudStorage => cloudStorage,
    GoogleRemoteService.developerDocs => developers,
  };
}

/// The current Google G, the one with blended colours, which Google asks to
/// use in place of the older one:
/// `https://www.gstatic.com/images/branding/googleg_gradient/2x/googleg_gradient_standard_64dp.png`,
/// taken on 2026-12-26, unchanged.
const kGoogleG = 'assets/images/google_apps/google_g.png';
