import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/project_kind.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../research/context_field.dart';
import '../../research/context_proposal.dart';
import '../../research/proposal_reload_token.dart';
import '../../services/project_rules_model.dart';
import '../../services/project_rules_service.dart';
import 'panel_chrome.dart';
import 'proposal_banner.dart';
import 'proposal_review_dialog.dart' show confirmReplaceDraft;
import 'research_button.dart';
import 'rule_packs_dialog.dart';
import 'rules_views.dart';
import 'unsaved_edits.dart';

/// Editor for a project's rules — user-authored instructions injected into
/// every chat and agent run. Loads the detected rules (`.brainiac/rules.md`,
/// or an adopted CLAUDE.md / AGENTS.md / .cursorrules), lets the user edit
/// them, and saves to the canonical `.brainiac/rules.md`. A change proposed
/// by research or the agent waits in a banner until the user accepts, edits
/// or discards it. Frame-less: lives inside a docked or floating panel that
/// supplies the title bar.
class ProjectRulesPanel extends ConsumerStatefulWidget {
  final String projectPath;
  final ProjectRulesService service;

  /// Called after the rules file changed on disk — a save, or a proposal
  /// accepted from the banner — so whoever summarises the rules elsewhere
  /// (the Kit card) can read them again.
  final VoidCallback? onSaved;

  /// Told whether the panel holds edits the file does not have (see
  /// [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  /// The view it opens on: the list, unless a test wants the Markdown.
  final RulesView initialView;

  const ProjectRulesPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectRulesService(),
    this.onSaved,
    this.dirty,
    this.initialView = RulesView.list,
  });

  @override
  ConsumerState<ProjectRulesPanel> createState() => _ProjectRulesPanelState();
}

class _ProjectRulesPanelState extends ConsumerState<ProjectRulesPanel>
    with ReportsUnsavedEdits<ProjectRulesPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  late final TextEditingController _controller;

  /// A rule typed in the list's field and not yet added: unsaved, and
  /// «Salva» adds it to [_addGroup].
  final _addController = TextEditingController();
  String? _addGroup;
  late RulesSource _source;
  bool _justSaved = false;
  late RulesView _view = widget.initialView;

  /// «N regole aggiunte. Salva per tenerle.» after a pack, until the next
  /// save or edit of the view.
  String? _notice;

  /// What the rules said the last time the editor loaded or saved them: a
  /// proposal accepted from the banner changes the file under the editor.
  /// A failed save leaves it alone, so the edit stays unsaved.
  late String _onDisk;

  /// Whether the editor holds something the file does not: the text differs
  /// from [_onDisk], or it came from a proposal's «Modifica» (which saving
  /// settles). Focus and caret moves are not edits. «Salva», Ctrl+S and the
  /// guard that asks before the panel or the page closes all read this.
  @override
  bool get hasUnsavedEdits =>
      _controller.text != _onDisk ||
      _pending != null ||
      _addController.text.trim().isNotEmpty;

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

  @override
  void initState() {
    super.initState();
    final rules = widget.service.resolve(widget.projectPath);
    _controller = TextEditingController(text: rules.content);
    _source = rules.source;
    _onDisk = rules.content;
    _controller.addListener(_textChanged);
    _addController.addListener(_textChanged);
  }

  void _textChanged() {
    final unsaved = hasUnsavedEdits;
    // The screen hears of the keystroke now, whether or not the panel
    // has to rebuild for it.
    reportUnsavedEdits(unsaved);
    // The list and the agent's view are drawn from the text: they follow
    // every change. The Markdown field draws itself.
    if (unsaved == _shownUnsaved && _view == RulesView.markdown) return;
    setState(() {
      if (unsaved) _justSaved = false;
    });
  }

  @override
  void dispose() {
    _addController.dispose();
    _controller.dispose();
    super.dispose();
  }

  /// Vero quando l'ultimo salvataggio non è riuscito: il disco è pieno, il
  /// progetto è in sola lettura, la cartella è sparita.
  bool _saveFailed = false;

  void _save() {
    final typed = _addController.text.trim();
    if (typed.isNotEmpty) {
      final doc = RulesDoc.parse(_controller.text)
        ..add(RuleItem(typed), group: _addGroup);
      _addController.clear();
      _controller.text = doc.serialize();
    }
    final ok = widget.service.save(widget.projectPath, _controller.text);
    if (ok) {
      _onDisk = _controller.text;
      final pending = _pending;
      if (pending != null) {
        const ProjectProposalsService().delete(widget.projectPath, pending.id);
        _proposalsSettled++;
      }
    }
    // Re-resolve so the badge reflects that we now own the canonical file.
    setState(() {
      _source = widget.service.resolve(widget.projectPath).source;
      // Le modifiche restano «da salvare» se non sono state salvate:
      // [_onDisk] non si è mosso.
      _justSaved = ok;
      _saveFailed = !ok;
      if (ok) _notice = null;
      if (ok) {
        _pending = null;
        _draftKept = false;
      }
    });
    if (ok) widget.onSaved?.call();
  }

  /// A proposal was accepted or discarded from the banner. A discard leaves
  /// the file as it was, and the editor with it. An accept wrote the file:
  /// the editor shows it, unless the user had typed something the file does
  /// not have — that draft is theirs, it stays (and stays unsaved).
  void _proposalChanged() {
    final rules = widget.service.resolve(widget.projectPath);
    if (rules.content == _onDisk) {
      setState(() {});
      return;
    }
    final keepDraft =
        _controller.text != _onDisk && _controller.text != rules.content;
    _onDisk = rules.content;
    if (keepDraft) {
      setState(() {
        _source = rules.source;
        _justSaved = false;
        _draftKept = true;
      });
      widget.onSaved?.call();
      return;
    }
    _controller.text = rules.content;
    setState(() {
      _source = rules.source;
      _justSaved = false;
      _saveFailed = false;
      _pending = null;
      _draftKept = false;
    });
    widget.onSaved?.call();
  }

  /// «Modifica» in the review: the proposal's text goes in the editor, to be
  /// changed and saved like any other edit. Unsaved text is not thrown away
  /// without asking.
  Future<void> _editProposal(ContextProposal p) async {
    if (_controller.text != _onDisk && !await confirmReplaceDraft(context)) {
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

  Future<void> _openPacks() async {
    final picked = await showRulePacksDialog(
      context,
      rulesText: _controller.text,
      kind: detectProjectKind(widget.projectPath),
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    final doc = RulesDoc.parse(_controller.text);
    final n = doc.addAll(picked);
    if (n == 0) return;
    _controller.text = doc.serialize();
    setState(() {
      _notice = context.l10n.rlPacksAdded(n);
      _view = RulesView.list;
    });
  }

  Widget _viewBar(BuildContext context) {
    final t = context.l10n;
    String label(RulesView v) => switch (v) {
      RulesView.list => t.rlViewList,
      RulesView.markdown => t.rlViewMarkdown,
      RulesView.agent => t.rlViewAgent,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final v in RulesView.values)
                  ChoiceChip(
                    key: ValueKey('rules.view.${v.name}'),
                    label: Text(label(v)),
                    selected: _view == v,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _view = v),
                  ),
              ],
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey('rules.packs'),
            onPressed: _openPacks,
            icon: const Icon(AppIcons.library, size: 15),
            label: Text(t.rlPacks),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    switch (_view) {
      case RulesView.agent:
        return RulesAgentView(text: _controller.text);
      case RulesView.list:
        final list = RulesListView(
          text: _controller.text,
          onChanged: (text) {
            _controller.text = text;
            if (_notice != null) setState(() => _notice = null);
          },
          onOpenPacks: _openPacks,
          addController: _addController,
          onAddGroup: (g) => _addGroup = g,
        );
        return LayoutBuilder(
          builder: (context, c) => c.maxWidth < 860
              ? list
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: list),
                    SizedBox(
                      width: 320,
                      child: RulesAgentView(
                        text: _controller.text,
                        compact: true,
                      ),
                    ),
                  ],
                ),
        );
      case RulesView.markdown:
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextField(
            controller: _controller,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(fontSize: 13, height: 1.4),
            decoration: InputDecoration(
              hintText: context.l10n.rulesHint,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              contentPadding: const EdgeInsets.all(10),
            ),
          ),
        );
    }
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
            icon: AppIcons.decisions,
            title: context.l10n.rulesTitle,
            hint: context.l10n.rulesSubtitle,
            trailing: ResearchHeaderTrailing(
              projectPath: widget.projectPath,
              field: ContextField.rules,
              badge: _sourceBadge(),
            ),
          ),
          ResearchStatusLine(
            projectPath: widget.projectPath,
            field: ContextField.rules,
          ),
          ProposalBanner(
            projectPath: widget.projectPath,
            field: ContextField.rules,
            onChanged: _proposalChanged,
            reloadToken: (proposalsToken, _proposalsSettled),
            onEdit: _editProposal,
          ),
          if (_draftKept) const ProposalDraftNotice(),
          _viewBar(context),
          if (_notice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                _notice!,
                key: const ValueKey('rules.notice'),
                style: const TextStyle(fontSize: 12, color: Color(0xFF4ADE80)),
              ),
            ),
          Expanded(child: _body()),
          ProjectPanelSaveBar(
            dirty: _shownUnsaved,
            justSaved: _justSaved,
            failedFile: _saveFailed ? '.brainiac/rules.md' : null,
            onSave: _save,
          ),
        ],
      ),
    );
  }

  Widget _sourceBadge() {
    final adopted =
        _source != RulesSource.canonical && _source != RulesSource.none;
    final color = adopted ? AppColors.systemOrange : AppColors.systemGray;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        _source.label,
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
