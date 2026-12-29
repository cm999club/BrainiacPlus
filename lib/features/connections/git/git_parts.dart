import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/git_host_api.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/services/service_logo.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../../core/widgets/heading_semantics.dart';
import '../../../core/widgets/service_mark.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import 'git_words.dart';

// The pieces the three tabs of «Git, GitHub e GitLab» share.

/// Opens a page in the browser.
void gitOpen(WidgetRef ref, Uri page) =>
    unawaited(ref.read(githubOpenUrlProvider)(page));

/// A field with its button beside it, or under it when there is no room.
class GitFieldRow extends StatelessWidget {
  const GitFieldRow({super.key, required this.field, required this.button});

  final Widget field;
  final Widget button;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) =>
        box.maxWidth < MediaQuery.textScalerOf(context).scale(430)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [field, const SizedBox(height: 10), button],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: field),
              const SizedBox(width: 10),
              button,
            ],
          ),
  );
}

/// Two fields on one line when there is room, one over the other otherwise.
class GitPair extends StatelessWidget {
  const GitPair(this.first, this.second, {super.key});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) =>
        box.maxWidth < MediaQuery.textScalerOf(context).scale(480)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, const SizedBox(height: 12), second],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              const SizedBox(width: 12),
              Expanded(child: second),
            ],
          ),
  );
}

/// What is known of an account, one line for each thing.
class GitFacts extends StatelessWidget {
  const GitFacts(this.rows, {super.key});

  final List<GitFact> rows;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
}

class GitFact extends StatelessWidget {
  const GitFact({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 14, color: GlassInk.soft),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(104),
          child: Text(
            label,
            style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(color: Colors.white, fontSize: 12.5),
          ),
        ),
      ],
    ),
  );
}

/// The name of who is connected, with the logo of the service and how the
/// link is doing.
class GitAccountHead extends StatelessWidget {
  const GitAccountHead({
    super.key,
    required this.logo,
    required this.title,
    this.titleKey,
    this.line,
    this.pill,
    this.actions = const [],
  });

  final ServiceLogo logo;
  final String title;
  final Key? titleKey;
  final String? line;
  final Widget? pill;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      ServiceMark(logos: [logo], size: 44),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                HeadingSemantics(
                  level: 3,
                  child: Text(
                    title,
                    key: titleKey,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ),
                ?pill,
              ],
            ),
            if (line case final line?)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  line,
                  style: TextStyle(
                    color: GlassInk.soft,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ),
          ],
        ),
      ),
      for (final a in actions) ...[const SizedBox(width: 6), a],
    ],
  );
}

/// What just happened, good or not, read aloud when it appears.
class GitSaid extends StatelessWidget {
  const GitSaid(
    this.text, {
    super.key,
    this.good = false,
    this.action,
    this.margin = const EdgeInsets.only(top: 12),
  });

  final String text;
  final bool good;
  final Widget? action;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: GlassNotice(
      text: text,
      icon: good ? AppIcons.checkCircle : AppIcons.warning,
      color: good ? GlassInk.done : GlassInk.warn,
      margin: margin,
      action: action,
    ),
  );
}

/// A small numbered step, so a form reads in order.
class GitStep extends StatelessWidget {
  const GitStep({
    super.key,
    required this.number,
    required this.title,
    required this.child,
    this.done = false,
    this.last = false,
  });

  final int number;
  final String title;
  final Widget child;
  final bool done;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final tone = done ? GlassInk.done : GlassInk.going;
    return Stack(
      children: [
        // The thread to the next step, as tall as this one turns out: no
        // intrinsic heights, the fields inside measure themselves.
        if (!last)
          Positioned(
            left: 13,
            top: 32,
            bottom: 4,
            child: Container(width: 1.5, color: tone.withValues(alpha: 0.35)),
          ),
        Positioned(
          left: 0,
          top: 0,
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tone.withValues(alpha: 0.18),
              shape: BoxShape.circle,
              border: Border.all(color: tone.withValues(alpha: 0.7)),
            ),
            child: done
                ? Icon(AppIcons.check, size: 15, color: tone)
                : Text(
                    '$number',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      color: tone,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
          ),
        ),
        Padding(
          padding: EdgeInsetsDirectional.only(
            start: 42,
            top: 4,
            bottom: last ? 0 : 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HeadingSemantics(
                level: 4,
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              child,
            ],
          ),
        ),
      ],
    );
  }
}

/// Words the person reads more than once: small and soft.
class GitHint extends StatelessWidget {
  const GitHint(this.text, {super.key, this.top = 0});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: top),
    child: Text(
      text,
      style: TextStyle(color: GlassInk.soft, fontSize: 12.5, height: 1.45),
    ),
  );
}

/// A command for the terminal, or a code to compare, with «Copia» beside it.
class GitCode extends StatefulWidget {
  const GitCode(this.text, {super.key});

  final String text;

  @override
  State<GitCode> createState() => _GitCodeState();
}

class _GitCodeState extends State<GitCode> {
  bool _copied = false;
  Timer? _back;

  @override
  void dispose() {
    _back?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _back?.cancel();
    _back = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
    decoration: BoxDecoration(
      color: const Color.fromRGBO(10, 5, 36, .55),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
    ),
    child: Row(
      children: [
        Expanded(
          child: SelectableText(
            widget.text,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.5,
              color: GlassInk.body,
            ),
          ),
        ),
        IconButton(
          onPressed: _copy,
          tooltip: _copied ? context.l10n.commonCopied : context.l10n.cnCopy,
          icon: Icon(
            _copied ? AppIcons.check : AppIcons.copy,
            size: 16,
            color: _copied ? GlassInk.done : null,
          ),
        ),
      ],
    ),
  );
}

/// The last projects the person worked on there, each a way to its page.
/// Nothing while [repos] is null: not asked yet, or no answer.
class GitRecent extends ConsumerWidget {
  const GitRecent(this.repos, {super.key, required this.title});

  final List<GitHostRepo>? repos;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repos = this.repos;
    if (repos == null) return const SizedBox.shrink();
    final t = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HeadingSemantics(
            level: 4,
            child: Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (repos.isEmpty) GitHint(t.gitcRecentNone),
          for (final r in repos)
            GlassTile(
              key: ValueKey('git.repo.${r.path}'),
              icon: switch (r.visibility) {
                RepoVisibility.private => AppIcons.lock,
                RepoVisibility.internal => AppIcons.people,
                RepoVisibility.public => AppIcons.globe,
              },
              title: r.path,
              subtitle: [
                gitVisibilityWord(t, r.visibility),
                if (r.archived) t.gitcArchived,
                if (r.lastActivity case final at?)
                  MaterialLocalizations.of(
                    context,
                  ).formatMediumDate(at.toLocal()),
              ].join(' · '),
              trailing: Icon(
                AppIcons.externalLink,
                size: 15,
                color: GlassInk.soft,
              ),
              margin: const EdgeInsets.only(bottom: 6),
              onTap: () => gitOpen(ref, r.page),
            ),
        ],
      ),
    );
  }
}
