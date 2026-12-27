import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_update/app_update.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../widgets/phone_glass_section.dart';
import 'phone_update_provider.dart';

/// Apre «Aggiornamenti».
void openPhoneUpdate(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const PhoneUpdateScreen()));

/// Cosa sta facendo l'aggiornamento, in una riga.
String phoneUpdatePhaseText(AppLocalizations t, AppUpdateState s) {
  final version = s.release?.version ?? '';
  return switch (s.phase) {
    UpdatePhase.downloading when s.progress != null => t.clUpdDownloadingPct(
      version,
      (s.progress! * 100).floor(),
    ),
    UpdatePhase.downloading => t.clUpdDownloading(version),
    UpdatePhase.verifying => t.pupVerifying,
    UpdatePhase.installing => t.pupInstalling,
    _ => '',
  };
}

/// «Aggiornamenti» dell'APK dei tester: cosa c'è di nuovo, il permesso che
/// Android chiede una volta, e «Aggiorna».
class PhoneUpdateScreen extends ConsumerStatefulWidget {
  const PhoneUpdateScreen({super.key});

  @override
  ConsumerState<PhoneUpdateScreen> createState() => _PhoneUpdateScreenState();
}

class _PhoneUpdateScreenState extends ConsumerState<PhoneUpdateScreen>
    with WidgetsBindingObserver {
  /// Null finché Android non ha risposto.
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_readPermission());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref
            .read(phoneUpdateControllerProvider)
            .checkIfOlderThan(const Duration(minutes: 3)),
      );
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Di ritorno dalla pagina del permesso.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_readPermission());
  }

  Future<void> _readPermission() async {
    bool allowed;
    try {
      allowed = await ref.read(apkInstallerProvider).canInstall();
    } on PlatformException {
      allowed = false;
    } on MissingPluginException {
      allowed = false;
    }
    if (mounted) setState(() => _allowed = allowed);
  }

  Future<void> _authorize() async {
    try {
      await ref.read(apkInstallerProvider).openInstallSettings();
    } on PlatformException {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.pupSettingsFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final state = ref.watch(phoneUpdateStateProvider);
    final updates = ref.read(phoneUpdateControllerProvider);
    final version = updates.currentVersion;
    final release = state.offered ? state.release : null;
    final checking = state.lastCheck == UpdateCheck.checking;
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(child: Text(t.pupPageTitle)),
      ),
      body: CosmicBackdrop(
        child: SafeArea(
          top: false,
          child: ListView(
            key: const ValueKey('phone.update.list'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              if (release == null)
                _UpToDate(state: state, version: version)
              else ...[
                _Offer(
                  state: state,
                  release: release,
                  version: version,
                  onStop: updates.cancel,
                ),
                if (state.phase == UpdatePhase.failed && state.error != null)
                  _Failure(text: state.error!, page: release.page),
                if (!state.phase.busy) ...[
                  if (_allowed == false) const _PermissionStep(),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _allowed == false
                        ? NeonButton(
                            key: const ValueKey('phone.update.authorize'),
                            label: t.pupAuthorize,
                            icon: AppIcons.shieldCheck,
                            onPressed: _authorize,
                          )
                        : NeonButton(
                            key: const ValueKey('phone.update.apply'),
                            label: state.phase == UpdatePhase.failed
                                ? t.clUpdRetry
                                : t.pupUpdate,
                            icon: AppIcons.download,
                            onPressed: _allowed == null ? null : updates.apply,
                          ),
                  ),
                ],
                if (release.changes.isNotEmpty)
                  PhoneGlassSection(
                    key: const ValueKey('phone.update.changes'),
                    icon: AppIcons.sparkles,
                    title: t.pupChanges,
                    color: Neon.magenta,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final change in release.changes) _Change(change),
                      ],
                    ),
                  ),
              ],
              if (!state.phase.busy)
                Center(
                  child: TextButton.icon(
                    key: const ValueKey('phone.update.check'),
                    onPressed: checking ? null : updates.check,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white70,
                      minimumSize: const Size(0, 48),
                    ),
                    icon: const Icon(AppIcons.refresh, size: 17),
                    label: Text(checking ? t.updChecking : t.updCheckNow),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Text(
                  t.pupAbout,
                  textAlign: TextAlign.center,
                  style: _note(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

TextStyle _note(BuildContext context) =>
    TextStyle(color: hudMuted(context, 0.8), fontSize: 13, height: 1.4);

const _headline = TextStyle(
  color: Colors.white,
  fontSize: 20,
  height: 1.25,
  fontWeight: FontWeight.w700,
);

/// Nessuna versione nuova: quella che gira, e com'è andato il controllo.
class _UpToDate extends StatelessWidget {
  const _UpToDate({required this.state, required this.version});

  final AppUpdateState state;
  final String version;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final silent = state.lastCheck == UpdateCheck.unreachable;
    final done = state.lastCheck == UpdateCheck.done;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: NeonGlass(
        key: const ValueKey('phone.update.current'),
        padding: const EdgeInsets.fromLTRB(18, 26, 18, 24),
        child: Column(
          children: [
            NeonIconBadge(
              icon: silent
                  ? AppIcons.refresh
                  : done
                  ? AppIcons.checkCircle
                  : AppIcons.update,
              color: silent
                  ? HudTheme.amber
                  : done
                  ? HudTheme.ok
                  : Neon.violet,
              size: 56,
            ),
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Text(
                silent
                    ? t.updUnreachable
                    : done
                    ? t.pupUpToDate
                    : t.updChecking,
                textAlign: TextAlign.center,
                style: _headline,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              t.updCurrent(version),
              textAlign: TextAlign.center,
              style: _note(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// La versione nuova e, mentre lavora, a che punto è.
class _Offer extends StatelessWidget {
  const _Offer({
    required this.state,
    required this.release,
    required this.version,
    required this.onStop,
  });

  final AppUpdateState state;
  final AppRelease release;
  final String version;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final bytes = release.downloadBytes;
    final busy = state.phase.busy;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: NeonGlass(
        key: const ValueKey('phone.update.offer'),
        padding: const EdgeInsets.all(18),
        glow: Neon.magenta,
        border: Neon.magenta.withValues(alpha: 0.5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const NeonIconBadge(
                  icon: AppIcons.update,
                  color: Neon.magenta,
                  size: 44,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Il trattino che non va a capo: la versione resta intera.
                      Text(
                        t.clUpdTitle(release.version.replaceAll('-', '\u2011')),
                        style: _headline,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        [
                          t.updCurrent(version),
                          if (bytes != null)
                            t.pupSize('${(bytes / 1000000).ceil()}'),
                        ].join(' '),
                        style: _note(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (busy) ...[
              const SizedBox(height: 18),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: state.phase == UpdatePhase.downloading
                      ? state.progress
                      : null,
                  minHeight: 8,
                  color: Neon.magenta,
                  backgroundColor: Colors.white.withValues(alpha: 0.12),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      phoneUpdatePhaseText(t, state),
                      key: const ValueKey('phone.update.phase'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        height: 1.35,
                      ),
                    ),
                  ),
                  if (state.phase == UpdatePhase.downloading)
                    TextButton(
                      key: const ValueKey('phone.update.stop'),
                      onPressed: onStop,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        minimumSize: const Size(48, 48),
                      ),
                      child: Text(t.clUpdStop),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Il permesso d'installare, che Android chiede una volta per app.
class _PermissionStep extends StatelessWidget {
  const _PermissionStep();

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return PhoneGlassSection(
      key: const ValueKey('phone.update.permission'),
      icon: AppIcons.shieldCheck,
      title: t.pupPermissionTitle,
      color: Neon.blue,
      child: Text(t.pupPermissionBody, style: _note(context)),
    );
  }
}

/// Perché non è andata, e la release per farlo a mano.
class _Failure extends StatelessWidget {
  const _Failure({required this.text, required this.page});

  final String text;
  final Uri page;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return PhoneGlassSection(
      key: const ValueKey('phone.update.failure'),
      icon: AppIcons.shieldAlert,
      title: t.pupFailedTitle,
      color: HudTheme.amber,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: () =>
                  launchUrl(page, mode: LaunchMode.externalApplication),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 48),
              ),
              icon: const Icon(AppIcons.externalLink, size: 16),
              label: Text(t.clUpdGetIt),
            ),
          ),
        ],
      ),
    );
  }
}

class _Change extends StatelessWidget {
  const _Change(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 6, right: 10),
          child: PhoneStatusDot(color: Neon.magenta, size: 6),
        ),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}
