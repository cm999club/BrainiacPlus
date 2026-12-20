import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../research/context_field.dart';
import '../../research/context_field_store.dart';
import '../../research/context_proposal.dart';
import '../../research/proposal_reload_token.dart';
import '../../services/project_description_service.dart';
import 'panel_chrome.dart';
import 'proposal_banner.dart';
import 'proposal_review_dialog.dart' show confirmReplaceDraft;
import 'research_button.dart';
import 'unsaved_edits.dart';

/// Editor for a project's description — what the project IS, in a few lines,
/// injected as the first block of every chat and agent run. Loads
/// `.brainiac/description.md`, or the manifest's description
/// (`pubspec.yaml` / `package.json`) until the user saves one of their own.
/// Frame-less: lives inside a docked or floating panel that supplies the
/// title bar.
class ProjectDescriptionPanel extends ConsumerStatefulWidget {
  final String projectPath;
  final ProjectDescriptionService service;

  /// Called after a save that reached the disk, so whoever shows the
  /// description elsewhere (the screen's subtitle) can refresh.
  final VoidCallback? onSaved;

  /// Told whether the panel holds edits the file does not have (see
  /// [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  const ProjectDescriptionPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectDescriptionService(),
    this.onSaved,
    this.dirty,
  });

  @override
  ConsumerState<ProjectDescriptionPanel> createState() =>
      _ProjectDescriptionPanelState();
}

class _ProjectDescriptionPanelState
    extends ConsumerState<ProjectDescriptionPanel>
    with ReportsUnsavedEdits<ProjectDescriptionPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  late final TextEditingController _controller;
  late bool _fromManifest;
  bool _justSaved = false;

  /// What the description said the last time the editor loaded or saved it:
  /// a proposal accepted from the banner changes the file under the editor.
  /// A failed save leaves it alone, so the edit stays unsaved.
  late String _onDisk;

  /// Whether the editor holds something the file does not: the text differs
  /// from [_onDisk], or it came from a proposal's «Modifica» (which saving
  /// settles). Focus and caret moves are not edits. «Salva», Ctrl+S and the
  /// guard that asks before the panel or the page closes all read this.
  @override
  bool get hasUnsavedEdits => _controller.text != _onDisk || _pending != null;

  /// What the last build showed, so the controller's notifications only
  /// rebuild the panel when «unsaved» actually changed.
  bool _shownUnsaved = false;

  /// The proposal whose text «Modifica» put in the editor. It goes away once
  /// the edited text is saved.
  ContextProposal? _pending;

  /// Bumps when this panel itself removes a proposal from disk (saving the
  /// edited text settles it): part of the banner's reload token, since the
  /// banner no longer reads the folder on every rebuild.
  int _proposalsSettled = 0;

  /// An accepted proposal rewrote the file while the editor held unsaved
  /// text: the editor kept it, and says the file moved on — while it holds
  /// text the file does not have.
  bool _draftKept = false;

  /// True when the last save failed: disk full, read-only project, folder
  /// gone.
  bool _saveFailed = false;

  @override
  void initState() {
    super.initState();
    final description = widget.service.resolve(widget.projectPath);
    _controller = TextEditingController(text: description.text);
    _fromManifest = description.fromManifest;
    _onDisk = description.text;
    _controller.addListener(() {
      final unsaved = hasUnsavedEdits;
      // The screen hears of the keystroke now, whether or not the panel
      // has to rebuild for it.
      reportUnsavedEdits(unsaved);
      if (unsaved == _shownUnsaved) return;
      setState(() {
        if (unsaved) _justSaved = false;
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final ok = widget.service.save(widget.projectPath, _controller.text);
    if (ok) {
      _onDisk = _controller.text;
      final pending = _pending;
      if (pending != null) {
        const ProjectProposalsService().delete(widget.projectPath, pending.id);
        _proposalsSettled++;
      }
    }
    setState(() {
      // Once saved, the canonical file is ours: the manifest badge goes.
      if (ok) _fromManifest = false;
      // Unsaved edits stay «to save» when the write failed: [_onDisk] did not
      // move.
      _justSaved = ok;
      _saveFailed = !ok;
      if (ok) {
        _pending = null;
        _draftKept = false;
      }
    });
    if (ok) widget.onSaved?.call();
  }

  /// A proposal was accepted or discarded from the banner. A discard leaves
  /// the file as it was, and the editor with it. An accept wrote the file
  /// (and whoever shows the description elsewhere is told): the editor shows
  /// it, unless the user had typed something the file does not have — that
  /// draft is theirs, it stays (and stays unsaved).
  void _proposalChanged() {
    final description = widget.service.resolve(widget.projectPath);
    if (description.text == _onDisk &&
        description.fromManifest == _fromManifest) {
      setState(() {});
      return;
    }
    final keepDraft =
        _controller.text != _onDisk && _controller.text != description.text;
    _onDisk = description.text;
    if (keepDraft) {
      setState(() {
        _fromManifest = description.fromManifest;
        _justSaved = false;
        _draftKept = true;
      });
      widget.onSaved?.call();
      return;
    }
    _controller.text = description.text;
    setState(() {
      _fromManifest = description.fromManifest;
      _justSaved = false;
      _saveFailed = false;
      _pending = null;
      _draftKept = false;
    });
    widget.onSaved?.call();
  }

  /// «Modifica» in the review: the proposal's text — cut at the length the
  /// description allows — goes in the editor, to be changed and saved like
  /// any other edit. Unsaved text is not thrown away without asking.
  Future<void> _editProposal(ContextProposal p) async {
    if (_controller.text != _onDisk && !await confirmReplaceDraft(context)) {
      return;
    }
    if (!mounted) return;
    _controller.text = const ContextFieldStore().textToWrite(
      ContextField.description,
      p.content,
    );
    setState(() {
      _pending = p;
      _justSaved = false;
      _draftKept = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // A research that ends, a chat run that ends and a background task of
    // this project that ends can all leave a proposal: their shared token
    // is the banner's reload token, so it reads the proposals again then
    // and not on every rebuild of the panel. It must not be re-keyed
    // instead: a review open behind the research would lose its banner,
    // and with it the news that the file changed.
    final proposalsToken = ref.watch(
      proposalReloadTokenProvider(widget.projectPath),
    );
    _shownUnsaved = hasUnsavedEdits;
    reportUnsavedEdits(_shownUnsaved);
    // Typed to what the file says, the kept draft is gone, and so is the
    // notice: a new edit is one against the file as it is.
    if (!_shownUnsaved) _draftKept = false;
    return ProjectPanelSaveShortcut(
      enabled: _shownUnsaved,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectPanelHeader(
            icon: AppIcons.fileText,
            title: context.l10n.descTitle,
            hint: context.l10n.descSubtitle,
            trailing: ResearchHeaderTrailing(
              projectPath: widget.projectPath,
              field: ContextField.description,
              badge: _fromManifest ? _manifestBadge() : null,
            ),
          ),
          ResearchStatusLine(
            projectPath: widget.projectPath,
            field: ContextField.description,
          ),
          ProposalBanner(
            projectPath: widget.projectPath,
            field: ContextField.description,
            onChanged: _proposalChanged,
            reloadToken: (proposalsToken, _proposalsSettled),
            onEdit: _editProposal,
          ),
          if (_draftKept) const ProposalDraftNotice(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextField(
                controller: _controller,
                maxLines: null,
                expands: true,
                maxLength: ProjectDescriptionService.maxChars,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(fontSize: 13, height: 1.4),
                decoration: InputDecoration(
                  hintText: context.l10n.descHint,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  contentPadding: const EdgeInsets.all(10),
                ),
              ),
            ),
          ),
          ProjectPanelSaveBar(
            dirty: _shownUnsaved,
            justSaved: _justSaved,
            failedFile: _saveFailed ? '.brainiac/description.md' : null,
            onSave: _save,
          ),
        ],
      ),
    );
  }

  Widget _manifestBadge() {
    const color = AppColors.systemOrange;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        context.l10n.descFromManifest,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
