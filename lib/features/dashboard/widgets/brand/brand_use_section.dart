import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/brand_hub/brand_assets.dart';
import '../../../../core/brand_hub/brand_zip.dart';
import '../../../../core/l10n/l10n.dart';
import '../../../../core/services/brand_apply/brand_generator.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../ai_assistant/services/project_identity_service.dart';
import 'brand_overview.dart';

/// Where the save dialog put the archive; null when the user cancels.
typedef BrandZipPick = Future<String?> Function(String fileName);

/// «Usa»: the brand written in the project's files, taken away as a ZIP, or
/// given to the agent to work with.
class BrandUseSection extends StatefulWidget {
  const BrandUseSection({
    super.key,
    required this.projectPath,
    required this.identity,
    required this.assets,
    required this.generators,
    required this.stale,
    required this.applied,
    required this.applying,
    required this.onApply,
    required this.onAsk,
    this.pickZip,
  });

  final String projectPath;
  final ProjectIdentity? identity;
  final BrandAssets assets;

  /// What the Kit can write in this project.
  final List<BrandGenerator> generators;

  /// The ids of those written with an identity that has changed since.
  final List<String> stale;
  final BrandApplied applied;
  final bool applying;
  final VoidCallback? onApply;

  /// Puts a request in the chat, for the user to send.
  final ValueChanged<String> onAsk;

  @visibleForTesting
  final BrandZipPick? pickZip;

  @override
  State<BrandUseSection> createState() => _BrandUseSectionState();
}

class _BrandUseSectionState extends State<BrandUseSection> {
  bool _exporting = false;
  String? _said;
  bool _failed = false;

  Future<void> _export() async {
    final identity = widget.identity;
    if (identity == null || _exporting) return;
    final t = context.l10n;
    setState(() {
      _exporting = true;
      _said = null;
    });
    String? said;
    var failed = false;
    try {
      final name = BrandZip.fileNameOf(identity.name);
      final path =
          await (widget.pickZip ??
              (n) => FilePicker.platform.saveFile(
                dialogTitle: t.bpZip,
                fileName: n,
              ))(name);
      if (path != null) {
        final zip = BrandZip.build(
          projectPath: widget.projectPath,
          assets: widget.assets,
          identity: identity.toJson(),
        );
        await File(path).writeAsBytes(zip.bytes, flush: true);
        said = zip.skipped.isEmpty
            ? t.bpZipDone(path)
            : t.bpZipSkipped(path, zip.skipped.length);
      }
    } catch (e) {
      failed = true;
      said = t.bhFailed('$e');
    }
    if (!mounted) return;
    setState(() {
      _exporting = false;
      _said = said;
      _failed = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final identity = widget.identity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassSection(
          key: const ValueKey('brand.use.apply'),
          title: t.bhApply,
          icon: AppIcons.sparkles,
          hint: brandAppliedLabel(t, widget.applied),
          tone: widget.applied == BrandApplied.stale ? KitTone.going : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final g in widget.generators)
                _GeneratorRow(
                  label: g.label,
                  mark: identity?.applied.containsKey(g.id) != true
                      ? GlassMark.todo
                      : widget.stale.contains(g.id)
                      ? GlassMark.warn
                      : GlassMark.done,
                ),
              if (widget.generators.isNotEmpty) const SizedBox(height: 6),
              Text(
                t.bpApplyHint,
                style: TextStyle(color: GlassInk.soft, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              GlassButton(
                key: const ValueKey('brand.use.apply.go'),
                label: t.bpReviewApply,
                icon: AppIcons.arrowRight,
                primary: widget.applied != BrandApplied.done,
                expand: true,
                onPressed: widget.applying ? null : widget.onApply,
              ),
            ],
          ),
        ),
        GlassSection(
          title: t.bpZip,
          icon: AppIcons.fileArchive,
          hint: t.bpZipHint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_said != null)
                GlassNotice(
                  key: const ValueKey('brand.zip.said'),
                  text: _said!,
                  icon: _failed ? AppIcons.warning : AppIcons.checkCircle,
                  color: _failed ? GlassInk.warn : GlassInk.done,
                  margin: const EdgeInsets.only(bottom: 12),
                ),
              GlassButton(
                key: const ValueKey('brand.zip'),
                label: t.bpZipGo,
                icon: AppIcons.download,
                busy: _exporting,
                expand: true,
                onPressed: identity == null ? null : _export,
              ),
            ],
          ),
        ),
        GlassSection(
          title: t.bpAsk,
          icon: AppIcons.agents,
          hint: t.bpAskHint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (id, label, prompt, icon) in [
                ('post', t.bpAskPost, t.bpAskPostPrompt, AppIcons.fileImage),
                ('page', t.bpAskPage, t.bpAskPagePrompt, AppIcons.typeWeb),
                ('review', t.bpAskReview, t.bpAskReviewPrompt, AppIcons.search),
              ])
                GlassTile(
                  key: ValueKey('brand.ask.$id'),
                  icon: icon,
                  title: label,
                  trailing: Icon(AppIcons.chevronRight, size: 18),
                  onTap: () => widget.onAsk(prompt),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// How the identity stands in the project's files, in words.
String brandAppliedLabel(AppLocalizations t, BrandApplied applied) =>
    switch (applied) {
      BrandApplied.never => t.bpAppliedNever,
      BrandApplied.stale => t.bpAppliedStale,
      BrandApplied.done => t.bpAppliedDone,
      BrandApplied.nothing => t.bpAppliedNothing,
    };

class _GeneratorRow extends StatelessWidget {
  const _GeneratorRow({required this.label, required this.mark});

  final String label;
  final GlassMark mark;

  @override
  Widget build(BuildContext context) {
    final (icon, color, state) = switch (mark) {
      GlassMark.done => (
        AppIcons.checkCircle,
        GlassInk.done,
        context.l10n.bpRowDone,
      ),
      GlassMark.warn => (
        AppIcons.refresh,
        GlassInk.warn,
        context.l10n.bpRowStale,
      ),
      _ => (AppIcons.circle, GlassInk.soft, context.l10n.bpRowTodo),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(label)),
          const SizedBox(width: 10),
          Text(state, style: TextStyle(color: color, fontSize: 12.5)),
        ],
      ),
    );
  }
}
