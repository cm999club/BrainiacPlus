import 'package:material_ui/material_ui.dart';

import '../../../core/google/google_health.dart';
import '../../../core/google/google_remote_mcp.dart';
import '../../../core/google/google_workspace.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/colors.dart';
import '../../../core/widgets/logo_tile.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'google_providers.dart' show GoogleStep;

/// The pieces the Google page is drawn with: they only draw.

/// The state of the whole section in two words, for the page and for the
/// menu beside it: one rule. A check that found something wrong wins over
/// the files, which only know that a sign-in happened.
(String, Color) googleStatus(
  AppLocalizations t,
  GoogleStep step,
  GoogleHealth? health,
) => switch (step) {
  GoogleStep.noClient => (t.gglStatusTodo, Colors.white.withValues(alpha: 0.5)),
  GoogleStep.signIn => (t.gglStatusSignIn, HudTheme.amber),
  GoogleStep.ready when health?.access == GoogleAccess.expired => (
    t.gglStatusExpired,
    HudTheme.amber,
  ),
  GoogleStep.ready when health?.needsAttention ?? false => (
    t.gglStatusAttention,
    HudTheme.amber,
  ),
  GoogleStep.ready => (t.gglStatusReady, HudTheme.ok),
};

/// The quiet text of the page.
TextStyle googleMuted([double size = 12.5]) => TextStyle(
  color: Colors.white.withValues(alpha: 0.66),
  fontSize: size,
  height: 1.45,
);

const googleTitleStyle = TextStyle(
  color: Colors.white,
  fontSize: 15,
  fontWeight: FontWeight.w600,
  height: 1.3,
);

/// The page is written in night colours (white text, coral buttons). With
/// the system in the light theme the page behind turns violet: there it
/// brings its own dark panel, so it reads the same.
class GoogleNight extends StatelessWidget {
  const GoogleNight({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final night = AppTheme.darkTheme;
    return Theme(
      data: night.copyWith(
        // The label on a selected chip (violet) is white, not black.
        colorScheme: night.colorScheme.copyWith(
          onSecondaryContainer: Colors.white,
          onSecondary: Colors.white,
        ),
      ),
      child: Material(
        key: const ValueKey('google.panel'),
        type: light ? MaterialType.canvas : MaterialType.transparency,
        color: light ? AppColors.gradientDarkStart : null,
        borderRadius: light ? BorderRadius.circular(20) : null,
        child: Padding(
          padding: light ? const EdgeInsets.all(20) : EdgeInsets.zero,
          child: child,
        ),
      ),
    );
  }
}

/// A raised part of the page: title, one line under it, content.
class GooglePanel extends StatelessWidget {
  const GooglePanel({
    super.key,
    this.title,
    this.subtitle,
    this.trailing,
    required this.child,
  });

  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withValues(alpha: 0.045),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
    ),
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title case final title?) ...[
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: googleTitleStyle),
                  ),
                ),
                ?trailing,
              ],
            ),
            if (subtitle case final s?) ...[
              const SizedBox(height: 3),
              Text(s, style: googleMuted()),
            ],
            const SizedBox(height: 14),
          ],
          child,
        ],
      ),
    ),
  );
}

/// The state in two words, with its dot.
class GooglePill extends StatelessWidget {
  const GooglePill({super.key, required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: color.withValues(alpha: 0.35)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ),
      ],
    ),
  );
}

/// Something to know or to fix, with the action that fixes it.
class GoogleNotice extends StatelessWidget {
  const GoogleNotice({
    super.key,
    required this.tone,
    required this.title,
    this.body,
    this.actions = const [],
    this.busy = false,
  });

  final Color tone;
  final String title;
  final String? body;
  final List<Widget> actions;

  /// A wheel in place of the icon.
  final bool busy;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    decoration: BoxDecoration(
      color: tone.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: tone.withValues(alpha: 0.4)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox.square(
          dimension: 18,
          child: busy
              ? CircularProgressIndicator(strokeWidth: 2, color: tone)
              : Icon(AppIcons.info, size: 18, color: tone),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
              if (body case final b?)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: SelectableText(b, style: googleMuted()),
                ),
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(spacing: 8, runSpacing: 8, children: actions),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// «Accedi con Google» as Google asks for it
/// (developers.google.com/identity/branding-guidelines, read 2026-12-26):
/// the light button, #FFFFFF with a #747775 line and #1F1F1F text, the G in
/// its own colours, 12 px before it, 10 after it, 12 after the text.
class GoogleSignInButton extends StatelessWidget {
  const GoogleSignInButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  static const fill = Color(0xFFFFFFFF);
  static const line = Color(0xFF747775);
  static const ink = Color(0xFF1F1F1F);

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onPressed == null ? 0.45 : 1,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: fill,
        disabledBackgroundColor: fill,
        foregroundColor: ink,
        disabledForegroundColor: ink,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: line),
        ),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          height: 20 / 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LogoTile(
            asset: ServiceLogo.google.asset,
            label: ServiceLogo.google.label,
            size: 20,
            radius: BorderRadius.zero,
          ),
          const SizedBox(width: 10),
          Flexible(child: Text(label)),
        ],
      ),
    ),
  );
}

/// Our own neutral sign for a Google product, on a small tile. Never the
/// product's icon, which is Google's trademark.
class GoogleGlyph extends StatelessWidget {
  const GoogleGlyph(this.icon, {super.key, this.lit = true});

  final IconData icon;
  final bool lit;

  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: lit
          ? HudTheme.violetSoft.withValues(alpha: 0.18)
          : Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(
      icon,
      size: 19,
      color: lit ? HudTheme.violetSoft : Colors.white.withValues(alpha: 0.55),
    ),
  );
}

IconData googleServiceIcon(GoogleService s) => switch (s) {
  GoogleService.gmail => AppIcons.googleMail,
  GoogleService.calendar => AppIcons.googleCalendar,
  GoogleService.drive => AppIcons.googleDrive,
  GoogleService.docs => AppIcons.googleDocs,
  GoogleService.sheets => AppIcons.googleSheets,
  GoogleService.slides => AppIcons.googleSlides,
  GoogleService.forms => AppIcons.googleForms,
  GoogleService.tasks => AppIcons.googleTasks,
  GoogleService.contacts => AppIcons.googleContacts,
  GoogleService.chat => AppIcons.googleChat,
  GoogleService.appscript => AppIcons.googleScript,
};

IconData googleRemoteIcon(GoogleRemoteService s) => switch (s) {
  GoogleRemoteService.colab => AppIcons.googleColab,
  GoogleRemoteService.maps => AppIcons.googleMaps,
  GoogleRemoteService.analytics => AppIcons.googleAnalytics,
  GoogleRemoteService.bigquery => AppIcons.googleBigQuery,
  GoogleRemoteService.cloudRun => AppIcons.googleCloudRun,
  GoogleRemoteService.cloudStorage => AppIcons.googleStorage,
  GoogleRemoteService.developerDocs => AppIcons.bookOpen,
};

/// What the agent does with [s], in a few words.
String googleServiceAbout(BuildContext context, GoogleService s) {
  final t = context.l10n;
  return switch (s) {
    GoogleService.gmail => t.gglAboutGmail,
    GoogleService.calendar => t.gglAboutCalendar,
    GoogleService.drive => t.gglAboutDrive,
    GoogleService.docs => t.gglAboutDocs,
    GoogleService.sheets => t.gglAboutSheets,
    GoogleService.slides => t.gglAboutSlides,
    GoogleService.forms => t.gglAboutForms,
    GoogleService.tasks => t.gglAboutTasks,
    GoogleService.contacts => t.gglAboutContacts,
    GoogleService.chat => t.gglAboutChat,
    GoogleService.appscript => t.gglAboutAppscript,
  };
}

/// One service of the suite: the whole tile turns it on and off.
class GoogleServiceTile extends StatelessWidget {
  const GoogleServiceTile({
    super.key,
    required this.service,
    required this.on,
    required this.onTap,
    this.state,
    this.stateColor,
  });

  final GoogleService service;
  final bool on;
  final VoidCallback onTap;

  /// What the last check found, when there is something to say.
  final String? state;
  final Color? stateColor;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(14);
    final about = googleServiceAbout(context, service);
    return Semantics(
      toggled: on,
      button: true,
      label: [service.label, about, ?state].join('. '),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: on
            ? HudTheme.violetSoft.withValues(alpha: 0.09)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: on
                ? HudTheme.violetSoft.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                GoogleGlyph(googleServiceIcon(service), lit: on),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        service.label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(about, style: googleMuted(11.5)),
                      if (state case final s?)
                        Text(
                          s,
                          style: TextStyle(
                            color: stateColor,
                            fontSize: 11.5,
                            height: 1.45,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  on ? AppIcons.checkCircle : AppIcons.add,
                  size: 18,
                  color: on
                      ? HudTheme.violetSoft
                      : Colors.white.withValues(alpha: 0.4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Equal tiles in as many columns as fit, every row as tall as its tallest.
class GoogleTileGrid extends StatelessWidget {
  const GoogleTileGrid({
    super.key,
    required this.children,
    this.minWidth = 220,
    this.gap = 10,
  });

  final List<Widget> children;
  final double minWidth;
  final double gap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final columns = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(
        1,
        4,
      );
      return Column(
        children: [
          for (var i = 0; i < children.length; i += columns) ...[
            if (i > 0) SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var c = 0; c < columns; c++) ...[
                    if (c > 0) SizedBox(width: gap),
                    Expanded(
                      child: i + c < children.length
                          ? children[i + c]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}
