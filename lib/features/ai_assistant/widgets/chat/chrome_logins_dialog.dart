import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/webview/chrome_logins.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';

/// «Importa i login da Chrome» (spec 2026-12-06-chrome-logins-design): la
/// persona sceglie un profilo e i siti, e i cookie di quei siti passano
/// nella finestra di BrainiacPlus. Nessun sito è scelto all'apertura.
///
/// Risponde com'è andata, o null se la persona ha rinunciato.
Future<ChromeLoginsImport?> showChromeLoginsDialog(
  BuildContext context, {
  ChromeProfiles profiles = const ChromeProfiles(),
  ChromeCookieReader reader = const ChromeCookieReader(),
  BrowserLoginsChannel channel = const BrowserLoginsChannel(),
}) => showRoomDialog<ChromeLoginsImport>(
  context,
  builder: (_) => ChromeLoginsDialog(
    profiles: profiles.list(),
    reader: reader,
    channel: channel,
  ),
);

class ChromeLoginsDialog extends StatefulWidget {
  final List<ChromeProfile> profiles;
  final ChromeCookieReader reader;
  final BrowserLoginsChannel channel;

  const ChromeLoginsDialog({
    super.key,
    required this.profiles,
    required this.reader,
    required this.channel,
  });

  @override
  State<ChromeLoginsDialog> createState() => _ChromeLoginsDialogState();
}

class _ChromeLoginsDialogState extends State<ChromeLoginsDialog> {
  ChromeProfile? _profile;
  ChromeCookieJar? _jar;
  String? _error;
  bool _reading = false;
  bool _importing = false;
  final _chosen = <String>{};
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.profiles.isNotEmpty) _pick(widget.profiles.first);
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _pick(ChromeProfile profile) async {
    setState(() {
      _profile = profile;
      _jar = null;
      _error = null;
      _reading = true;
      _chosen.clear();
    });
    try {
      final jar = await widget.reader.read(profile);
      if (!mounted || _profile != profile) return;
      setState(() => _jar = jar);
    } on Object catch (e) {
      if (!mounted || _profile != profile) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted && _profile == profile) setState(() => _reading = false);
    }
  }

  Future<void> _import() async {
    final jar = _jar;
    if (jar == null || _chosen.isEmpty) return;
    setState(() => _importing = true);
    try {
      final result = await widget.channel.import(jar, {..._chosen});
      if (mounted) roomClose(context, result);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _importing = false;
          _error = '$e';
        });
      }
    }
  }

  static String _profileLabel(ChromeProfile p) => p.email == null
      ? '${p.name} · ${p.flavor.label}'
      : '${p.name} · ${p.email}';

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final query = _search.text.trim().toLowerCase();
    final sites = _jar?.sites() ?? const <ChromeLoginSite>[];
    final shown = [
      for (final s in sites)
        if (query.isEmpty || s.site.contains(query)) s,
    ];
    return RoomDialog(
      title: l.loginsTitle,
      subtitle: l.loginsSubtitle,
      icon: AppIcons.key,
      size: RoomDialogSize.wide,
      tight: true,
      maxHeight: 620,
      top: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.profiles.length > 1)
            roomChips([
              for (final p in widget.profiles)
                roomChoiceChip(
                  key: ValueKey(
                    'logins.profile.${p.flavor.name}.${p.directory}',
                  ),
                  label: _profileLabel(p),
                  selected: p == _profile,
                  onSelected: _importing ? null : (_) => _pick(p),
                ),
            ]),
          if (widget.profiles.length == 1)
            roomNote(
              l.loginsProfile(_profileLabel(widget.profiles.single)),
              key: const ValueKey('logins.profile'),
            ),
          roomNote(l.loginsWarning, color: HudTheme.amber),
          if (sites.length > 8)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextField(
                key: const ValueKey('logins.search'),
                controller: _search,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(AppIcons.search, size: 16),
                  hintText: l.loginsSearch,
                ),
              ),
            ),
        ],
      ),
      body: [
        if (widget.profiles.isEmpty)
          roomNote(l.loginsNoProfiles)
        else if (_reading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Row(
              children: [
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Text(l.loginsReading),
              ],
            ),
          )
        else if (_error != null)
          roomNote(
            _error!,
            key: const ValueKey('logins.error'),
            color: HudTheme.amber,
          )
        else if (sites.isEmpty)
          roomNote(l.loginsEmpty)
        else
          for (final s in shown)
            CheckboxListTile(
              key: ValueKey('logins.site.${s.site}'),
              dense: true,
              value: _chosen.contains(s.site),
              onChanged: _importing
                  ? null
                  : (on) => setState(() {
                      if (on ?? false) {
                        _chosen.add(s.site);
                      } else {
                        _chosen.remove(s.site);
                      }
                    }),
              title: Text(s.site, style: const TextStyle(color: Colors.white)),
              secondary: Text(
                l.loginsCookies(s.cookies),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: 12,
                ),
              ),
              controlAffinity: ListTileControlAffinity.leading,
            ),
      ],
      cancel: RoomAction(
        key: const ValueKey('logins.cancel'),
        label: l.loginsCancel,
        tone: RoomActionTone.plain,
        onPressed: _importing ? null : () => roomClose(context),
      ),
      primary: RoomAction(
        key: const ValueKey('logins.import'),
        label: l.loginsImport(_chosen.length),
        icon: AppIcons.download,
        onPressed: _chosen.isEmpty || _importing ? null : _import,
        why: _chosen.isEmpty ? l.loginsPickOne : null,
      ),
    );
  }
}
