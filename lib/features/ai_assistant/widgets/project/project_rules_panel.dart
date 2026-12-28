import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/project_kind.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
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
  final _addFocus = FocusNode(debugLabel: 'rules.add');
  String? _addGroup;

  /// The rule just taken away, and the text that brings it back.
  ({String name, String before})? _removed;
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
    _addFocus.dispose();
    _controller.dispose();
    super.dispose();
  }

  /// Vero quando l'ultimo salvataggio non è riuscito: il disco è pieno, il
  /// progetto è in sola lettura, la cartella è sparita.
  bool _saveFailed = false;

  /// The rule in the field goes in the list.
  void _add() {
    final typed = _addController.text.trim();
    if (typed.isEmpty) return;
    final doc = RulesDoc.parse(_controller.text);
    doc.add(
      RuleItem(typed),
      group: doc.groupTitles.contains(_addGroup) ? _addGroup : null,
    );
    _addController.clear();
    _controller.text = doc.serialize();
    setState(() => _removed = null);
  }

  void _revert() {
    _addController.clear();
    _controller.text = _onDisk;
    setState(() {
      _pending = null;
      _saveFailed = false;
      _notice = null;
      _removed = null;
    });
  }

  void _save() {
    _add();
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: GlassTabs<RulesView>(
              selected: _view,
              onSelect: (v) => setState(() => _view = v),
              tabs: [
                for (final v in RulesView.values)
                  GlassTab(
                    v,
                    switch (v) {
                      RulesView.list => t.rlViewList,
                      RulesView.markdown => t.rlViewMarkdown,
                      RulesView.agent => t.rlViewAgent,
                    },
                    switch (v) {
                      RulesView.list => AppIcons.list,
                      RulesView.markdown => AppIcons.fileText,
                      RulesView.agent => AppIcons.brain,
                    },
                    key: ValueKey('rules.view.${v.name}'),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          GlassIconButton(
            key: const ValueKey('rules.packs'),
            icon: AppIcons.library,
            tooltip: t.rlPacksTitle,
            size: 50,
            onPressed: _openPacks,
          ),
        ],
      ),
    );
  }

  Widget _list() {
    final list = RulesListView(
      text: _controller.text,
      onChanged: (text) {
        _controller.text = text;
        setState(() {
          _notice = null;
          _removed = null;
        });
      },
      onOpenPacks: _openPacks,
      onRemoved: (rule, before) =>
          setState(() => _removed = (name: rule.text, before: before)),
      onAddTo: (group) {
        setState(() => _addGroup = group);
        _addFocus.requestFocus();
      },
    );
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth < 828
          ? list
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: list),
                const SizedBox(width: 14),
                SizedBox(
                  width: 320,
                  child: RulesAgentView(text: _controller.text, compact: true),
                ),
              ],
            ),
    );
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
    final groups = RulesDoc.parse(_controller.text).groupTitles;
    final removed = _removed;
    final adopted =
        _source != RulesSource.canonical && _source != RulesSource.none;
    return GlassPane(
      child: ProjectPanelSaveShortcut(
        enabled: _shownUnsaved,
        onSave: _save,
        child: ProjectPanelBody(
          top: [
            ProjectPanelHeader(
              icon: AppIcons.decisions,
              title: context.l10n.rulesTitle,
              hint: context.l10n.rulesSubtitle,
              trailing: ResearchHeaderTrailing(
                projectPath: widget.projectPath,
                field: ContextField.rules,
                // Only news: «rules.md» is where they always are.
                badge: adopted
                    ? GlassPill(_source.label, color: GlassInk.warn)
                    : null,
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
              GlassNotice(
                key: const ValueKey('rules.notice'),
                text: _notice!,
                icon: AppIcons.checkCircle,
                color: GlassInk.done,
              ),
          ],
          content: switch (_view) {
            RulesView.list => [_list()],
            RulesView.agent => [RulesAgentView(text: _controller.text)],
            RulesView.markdown => const [],
          },
          fill: _view != RulesView.markdown
              ? null
              : TextField(
                  controller: _controller,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(fontSize: 13.5, height: 1.5),
                  decoration: InputDecoration(hintText: context.l10n.rulesHint),
                ),
          footer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (removed != null)
                GlassUndo(
                  text: context.l10n.panelRemoved(removed.name),
                  label: context.l10n.commonRestore,
                  onUndo: () {
                    _controller.text = removed.before;
                    setState(() => _removed = null);
                  },
                ),
              if (_view == RulesView.list)
                RulesAddBar(
                  controller: _addController,
                  focusNode: _addFocus,
                  groups: groups,
                  group: groups.contains(_addGroup) ? _addGroup : null,
                  onGroup: (g) => setState(() => _addGroup = g),
                  onAdd: () {
                    _add();
                    _addFocus.requestFocus();
                  },
                ),
              ProjectPanelSaveBar(
                dirty: _shownUnsaved,
                justSaved: _justSaved,
                failedFile: _saveFailed ? '.brainiac/rules.md' : null,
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
