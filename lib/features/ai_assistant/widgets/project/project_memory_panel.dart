import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../research/context_field.dart';
import '../../research/context_proposal.dart';
import '../../services/project_memory_service.dart';
import 'panel_chrome.dart';
import 'proposal_banner.dart';
import 'proposal_review_dialog.dart' show confirmReplaceDraft;
import 'unsaved_edits.dart';

/// Editor for a project's memory — long-lived notes injected into every chat
/// and agent run (rules say HOW, memory says WHAT we know). Saved to
/// `.brainiac/memory.md`. Frame-less: lives inside a docked or floating panel
/// that supplies the title bar. Mirror of ProjectRulesPanel.
class ProjectMemoryPanel extends StatefulWidget {
  final String projectPath;
  final ProjectMemoryService service;

  /// Told whether the panel holds edits the file does not have (see
  /// [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  /// «Riordina con un agente»: hands the memory to an agent in the queue,
  /// which proposes a tidied version ([memoryTidyPrompt]). Null: no button.
  final Future<void> Function()? onTidy;

  /// Changes when something may have left a proposal for this project (a
  /// task of the queue that ended): the banner reads the proposals again.
  final Object? proposalsToken;

  const ProjectMemoryPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectMemoryService(),
    this.dirty,
    this.onTidy,
    this.proposalsToken,
  });

  @override
  State<ProjectMemoryPanel> createState() => _ProjectMemoryPanelState();
}

class _ProjectMemoryPanelState extends State<ProjectMemoryPanel>
    with ReportsUnsavedEdits<ProjectMemoryPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  late final TextEditingController _controller;
  bool _justSaved = false;

  /// What the memory said the last time the editor loaded or saved it. A
  /// failed save leaves it alone, so the edit stays unsaved.
  late String _saved;

  /// Whether the editor holds something the file does not. Focus and caret
  /// moves are not edits. «Salva», Ctrl+S and the guard that asks before the
  /// panel closes all read this.
  @override
  bool get hasUnsavedEdits => _controller.text != _saved || _pending != null;

  /// The proposal whose text «Modifica» put in the editor; saving settles it.
  ContextProposal? _pending;

  /// Bumps when this panel removes a proposal itself: part of the banner's
  /// reload token.
  int _proposalsSettled = 0;

  /// An accepted proposal rewrote the file under unsaved text: the editor
  /// kept the draft, and says the file moved on.
  bool _draftKept = false;

  /// The tidy task is being handed to the queue.
  bool _tidying = false;

  /// What the last build showed, so the controller's notifications only
  /// rebuild the panel when «unsaved» actually changed.
  bool _shownUnsaved = false;

  @override
  void initState() {
    super.initState();
    _saved = widget.service.read(widget.projectPath);
    _controller = TextEditingController(text: _saved);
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

  /// Vero quando l'ultimo salvataggio non è riuscito.
  bool _saveFailed = false;

  void _save() {
    final ok = widget.service.save(widget.projectPath, _controller.text);
    if (ok) {
      _saved = _controller.text;
      final pending = _pending;
      if (pending != null) {
        const ProjectProposalsService().delete(widget.projectPath, pending.id);
        _proposalsSettled++;
      }
    }
    setState(() {
      // Se non è stato scritto, il testo è ancora da salvare: [_saved] non si
      // è mosso.
      _justSaved = ok;
      _saveFailed = !ok;
      if (ok) {
        _pending = null;
        _draftKept = false;
      }
    });
  }

  /// A proposal was accepted or discarded from the banner. An accept wrote
  /// the file: the editor shows it, unless it held a draft of the person's,
  /// which stays (unsaved).
  void _proposalChanged() {
    final now = widget.service.read(widget.projectPath);
    if (now == _saved) {
      setState(() {});
      return;
    }
    final keepDraft = _controller.text != _saved && _controller.text != now;
    _saved = now;
    if (keepDraft) {
      setState(() {
        _justSaved = false;
        _draftKept = true;
      });
      return;
    }
    _controller.text = now;
    setState(() {
      _justSaved = false;
      _saveFailed = false;
      _pending = null;
      _draftKept = false;
    });
  }

  /// «Modifica» in the review: the proposal's text goes in the editor.
  Future<void> _editProposal(ContextProposal p) async {
    if (_controller.text != _saved && !await confirmReplaceDraft(context)) {
      return;
    }
    if (!mounted) return;
    _controller.text = p.content;
    setState(() {
      _pending = p;
      _justSaved = false;
      _draftKept = false;
    });
  }

  Future<void> _tidy() async {
    final onTidy = widget.onTidy;
    if (onTidy == null) return;
    setState(() => _tidying = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    try {
      await onTidy();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(l10n.memTidyQueued),
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.memTidyFailed('$e'))),
      );
    } finally {
      if (mounted) setState(() => _tidying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _shownUnsaved = hasUnsavedEdits;
    reportUnsavedEdits(_shownUnsaved);
    if (!_shownUnsaved) _draftKept = false;
    return ProjectPanelSaveShortcut(
      enabled: _shownUnsaved,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectPanelHeader(
            icon: AppIcons.brain,
            title: context.l10n.memTitle,
            hint: context.l10n.memSubtitle,
            trailing: widget.onTidy == null
                ? null
                : TextButton.icon(
                    onPressed: _tidying ? null : _tidy,
                    icon: const Icon(AppIcons.propose, size: 15),
                    label: Text(context.l10n.memTidy),
                  ),
          ),
          ProposalBanner(
            projectPath: widget.projectPath,
            field: ContextField.memory,
            onChanged: _proposalChanged,
            reloadToken: (widget.proposalsToken, _proposalsSettled),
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
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(fontSize: 13, height: 1.4),
                decoration: InputDecoration(
                  hintText: context.l10n.memHint,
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
            failedFile: _saveFailed ? '.brainiac/memory.md' : null,
            onSave: _save,
          ),
        ],
      ),
    );
  }
}
