import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/instagram/instagram_api.dart';
import '../../../core/instagram/instagram_key.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/theme/app_icons.dart';
import '../../ai_assistant/controllers/ai_chat_controller.dart'
    show runSandboxProvider;
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import '../google/google_parts.dart';
import '../google/google_setup.dart' show googleQuietButton;
import 'instagram_progress.dart' show kInstagramInvites, kInstagramMetaApps;
import 'instagram_providers.dart';
import 'instagram_words.dart';

/// Whether the commands the agent runs are closed where the key's folder
/// does not exist: Linux with bubblewrap. On macOS and Windows they never
/// are, and the page says so before it takes a key.
final instagramCommandsClosedProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  if (ref.watch(hostOsProvider) != HostOs.linux) return false;
  return await ref.watch(runSandboxProvider)?.available() ?? false;
});

/// The way in: the three things to do on Meta, what the key can do and who
/// could read it, then the key itself, from the clipboard. The text pasted
/// is never drawn, and each wrong one says what it is.
class InstagramSetup extends ConsumerStatefulWidget {
  const InstagramSetup({
    super.key,
    required this.onDone,
    this.changing = false,
    this.onCancel,
  });

  final VoidCallback onDone;

  /// A key is already there, and its limits were read then.
  final bool changing;
  final VoidCallback? onCancel;

  @override
  ConsumerState<InstagramSetup> createState() => _InstagramSetupState();
}

class _InstagramSetupState extends ConsumerState<InstagramSetup> {
  late bool _understood = widget.changing;

  /// The key another program keeps on this computer, looked for once.
  late final String? _found = widget.changing
      ? null
      : ref.read(instagramStoreProvider).readKeyElsewhere();
  late bool _steps = _found == null;
  bool _busy = false;

  /// What the last try found, in words.
  ({String title, String? how})? _wrong;

  void _open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));

  Future<void> _paste() async {
    final t = context.l10n;
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (!mounted) return;
    final read = readInstagramKey(text);
    if (instagramKeyWords(t, read.kind) case final wrong?) {
      return setState(() => _wrong = wrong);
    }
    await _use(read.key);
  }

  Future<void> _use(String key) async {
    final t = context.l10n;
    setState(() {
      _busy = true;
      _wrong = null;
    });
    ({String title, String? how})? wrong;
    try {
      final profiles = await ref
          .read(instagramLinkProvider.notifier)
          .connect(key);
      if (profiles.isEmpty) {
        wrong = (title: t.igNoProfiles, how: t.igNoProfilesHow);
      }
    } on InstagramException catch (e) {
      wrong = instagramProblemWords(t, e.problem, detail: e.detail);
    } on FileSystemException catch (e) {
      wrong = (title: t.igSaveFailed, how: e.message);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _wrong = wrong;
    });
    if (wrong == null) widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_found != null) ...[
          GoogleNotice(
            key: const ValueKey('instagram.found'),
            tone: HudTheme.violetSoft,
            title: t.igFoundTitle,
            body: t.igFoundBody,
            actions: [
              if (!_steps)
                OutlinedButton(
                  key: const ValueKey('instagram.steps.show'),
                  onPressed: () => setState(() => _steps = true),
                  style: googleQuietButton,
                  child: Text(t.igNewKey),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (_steps) ...[_onMeta(), const SizedBox(height: 16)],
        _keyPanel(),
      ],
    );
  }

  // ── On Meta ────────────────────────────────────────────────────────────

  Widget _onMeta() {
    final t = context.l10n;
    return GooglePanel(
      title: t.igStepsTitle,
      subtitle: t.igStepsWhy,
      child: Column(
        children: [
          _todo(1, t.igStep1, t.igStep1How, t.igStep1Open, kInstagramMetaApps),
          _todo(2, t.igStep2, t.igStep2How, t.igStep2Open, kInstagramInvites),
          _todo(3, t.igStep3, t.igStep3How, null, null),
        ],
      ),
    );
  }

  Widget _todo(int n, String title, String how, String? open, Uri? url) {
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(how, style: googleMuted()),
      ],
    );
    final button = url == null || open == null
        ? null
        : OutlinedButton.icon(
            key: ValueKey('instagram.step.$n'),
            onPressed: () => _open(url),
            style: googleQuietButton,
            icon: const Icon(AppIcons.externalLink, size: 14),
            label: Text(open),
          );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: HudTheme.violet,
            ),
            child: Text(
              '$n',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => box.maxWidth < 480 || button == null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        words,
                        if (button != null) ...[
                          const SizedBox(height: 8),
                          button,
                        ],
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: words),
                        const SizedBox(width: 18),
                        button,
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  // ── The key ────────────────────────────────────────────────────────────

  Widget _keyPanel() {
    final t = context.l10n;
    final closed = ref.watch(instagramCommandsClosedProvider).valueOrNull;
    final ready = _understood && !_busy;
    final paste = ready ? () => unawaited(_paste()) : null;
    return GooglePanel(
      title: t.igLimitsTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.igLimitsPower, style: googleMuted(13)),
          if (closed != null) ...[
            const SizedBox(height: 8),
            Text(
              closed ? t.igLimitsClosed : t.igLimitsOpen,
              key: ValueKey('instagram.limits.${closed ? 'closed' : 'open'}'),
              style: googleMuted(13),
            ),
          ],
          const SizedBox(height: 12),
          if (_understood)
            Row(
              children: [
                const Icon(AppIcons.checkCircle, size: 17, color: HudTheme.ok),
                const SizedBox(width: 8),
                Text(
                  t.engineUnderstood,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ],
            )
          else
            OutlinedButton(
              key: const ValueKey('instagram.understood'),
              // Only once there is the whole text to understand.
              onPressed: closed == null
                  ? null
                  : () => setState(() => _understood = true),
              style: googleQuietButton,
              child: Text(t.engineUnderstood),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Divider(
              height: 1,
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          Tooltip(
            message: _understood ? '' : t.igPasteFirst,
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_found case final found?) ...[
                  FilledButton.icon(
                    key: const ValueKey('instagram.found.use'),
                    onPressed: ready ? () => unawaited(_use(found)) : null,
                    icon: const Icon(AppIcons.key, size: 15),
                    label: Text(t.igFoundGo),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('instagram.paste'),
                    onPressed: paste,
                    style: googleQuietButton,
                    icon: const Icon(AppIcons.paste, size: 15),
                    label: Text(t.igPaste),
                  ),
                ] else
                  FilledButton.icon(
                    key: const ValueKey('instagram.paste'),
                    onPressed: paste,
                    icon: const Icon(AppIcons.paste, size: 15),
                    label: Text(t.igPaste),
                  ),
                if (widget.onCancel case final cancel?)
                  TextButton(
                    key: const ValueKey('instagram.setup.cancel'),
                    onPressed: cancel,
                    child: Text(
                      t.commonCancel,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _understood ? t.igPasteHint : t.igPasteFirst,
            style: googleMuted(12),
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            GoogleNotice(
              key: const ValueKey('instagram.asking'),
              tone: HudTheme.violetSoft,
              title: t.igAsking,
              busy: true,
            ),
          ] else if (_wrong case final wrong?) ...[
            const SizedBox(height: 12),
            GoogleNotice(
              key: const ValueKey('instagram.wrong'),
              tone: HudTheme.danger,
              title: wrong.title,
              body: wrong.how,
            ),
          ],
        ],
      ),
    );
  }
}
