import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../models/memory_doc.dart';
import '../../research/context_field.dart';
import '../../research/context_proposal.dart';
import '../../services/project_memory_service.dart';
import 'memory_views.dart';
import 'panel_chrome.dart';
import 'proposal_banner.dart';
import 'proposal_review_dialog.dart' show confirmReplaceDraft;
import 'unsaved_edits.dart';

/// How the memory is shown: fact by fact, or as the file it is.
enum MemoryView { notes, text }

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

  final MemoryView initialView;

  const ProjectMemoryPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectMemoryService(),
    this.dirty,
    this.onTidy,
    this.proposalsToken,
    this.initialView = MemoryView.notes,
  });

  @override
  State<ProjectMemoryPanel> createState() => _ProjectMemoryPanelState();
}

class _ProjectMemoryPanelState extends State<ProjectMemoryPanel>
    with ReportsUnsavedEdits<ProjectMemoryPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  late final TextEditingController _controller;
  late MemoryView _view = widget.initialView;

  /// A fact typed at the foot of the list and not added yet: it is an edit
  /// like any other, and «Salva» adds it.
  final _add = TextEditingController();

  /// The fact just taken away, and the text that brings it back.
  ({String name, String before})? _removed;

  bool _justSaved = false;

  /// What the memory said the last time the editor loaded or saved it. A
  /// failed save leaves it alone, so the edit stays unsaved.
  late String _saved;

  /// Whether the editor holds something the file does not. Focus and caret
  /// moves are not edits. «Salva», Ctrl+S and the guard that asks before the
  /// panel closes all read this.
  @override
  bool get hasUnsavedEdits =>
      _controller.text != _saved ||
      _pending != null ||
      _add.text.trim().isNotEmpty;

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
    _controller.addListener(_edited);
    _add.addListener(_edited);
  }

  void _edited() {
    final unsaved = hasUnsavedEdits;
    // The screen hears of the keystroke now, whether or not the panel
    // has to rebuild for it.
    reportUnsavedEdits(unsaved);
    if (unsaved == _shownUnsaved) return;
    setState(() {
      if (unsaved) _justSaved = false;
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _add.dispose();
    super.dispose();
  }

  /// Vero quando l'ultimo salvataggio non è riuscito.
  bool _saveFailed = false;

  /// The list writes the whole file back; the panel draws it again.
  void _write(String text, {({String name, String before})? removed}) {
    _controller.text = text;
    setState(() => _removed = removed);
  }

  void _addTyped() {
    if (_add.text.trim().isEmpty) return;
    final text = MemoryDoc.parse(_controller.text).adding(_add.text);
    _add.clear();
    _write(text);
  }

  void _revert() {
    _add.clear();
    _controller.text = _saved;
    setState(() {
      _pending = null;
      _saveFailed = false;
      _removed = null;
    });
  }

  void _save() {
    _addTyped();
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
    final t = context.l10n;
    final removed = _removed;
    return GlassPane(
      child: ProjectPanelSaveShortcut(
        enabled: _shownUnsaved,
        onSave: _save,
        child: ProjectPanelBody(
          top: [
            ProjectPanelHeader(
              icon: AppIcons.brain,
              title: t.memTitle,
              hint: t.memSubtitle,
              trailing: widget.onTidy == null
                  ? null
                  : GlassButton(
                      label: t.memTidy,
                      icon: AppIcons.propose,
                      busy: _tidying,
                      onPressed: _tidying ? null : _tidy,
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
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: GlassTabs<MemoryView>(
                selected: _view,
                onSelect: (v) => setState(() => _view = v),
                tabs: [
                  GlassTab(
                    MemoryView.notes,
                    t.memViewNotes,
                    AppIcons.list,
                    key: const ValueKey('memory.view.notes'),
                  ),
                  GlassTab(
                    MemoryView.text,
                    t.descViewText,
                    AppIcons.fileText,
                    key: const ValueKey('memory.view.text'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: ListenableBuilder(
                listenable: _controller,
                builder: (context, _) => MemoryBudget(text: _controller.text),
              ),
            ),
          ],
          content: _view == MemoryView.text
              ? const []
              : [
                  MemoryNotesView(
                    text: _controller.text,
                    onChanged: _write,
                    onRemoved: (note, after) => _write(
                      after,
                      removed: (name: note.text, before: _controller.text),
                    ),
                  ),
                ],
          fill: _view == MemoryView.notes
              ? null
              : TextField(
                  controller: _controller,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(fontSize: 13.5, height: 1.5),
                  decoration: InputDecoration(hintText: t.memHint),
                ),
          footer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (removed != null)
                GlassUndo(
                  text: t.panelRemoved(removed.name),
                  label: t.commonRestore,
                  onUndo: () => _write(removed.before),
                ),
              if (_view == MemoryView.notes)
                PanelAddField(
                  controller: _add,
                  hint: t.memAddHint,
                  addLabel: t.memAdd,
                  onAdd: _addTyped,
                  fieldKey: const ValueKey('memory.add.field'),
                  addKey: const ValueKey('memory.add.button'),
                ),
              ProjectPanelSaveBar(
                dirty: _shownUnsaved,
                justSaved: _justSaved,
                failedFile: _saveFailed ? '.brainiac/memory.md' : null,
                onSave: _save,
                onRevert: _revert,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
