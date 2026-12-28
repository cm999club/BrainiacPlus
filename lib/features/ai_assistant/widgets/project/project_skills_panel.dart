import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../providers/skill_catalog_provider.dart';
import '../../research/context_field.dart';
import '../../research/context_proposal.dart';
import '../../research/proposal_reload_token.dart';
import '../../research/research_controller.dart';
import '../../services/project_skills_service.dart';
import '../../services/skill_catalog.dart';
import '../../services/skill_frontmatter.dart';
import 'panel_chrome.dart';
import 'proposal_banner.dart';
import 'proposal_review_dialog.dart';
import 'research_button.dart';
import 'skill_library_dialog.dart';
import 'unsaved_edits.dart';

/// The project's reusable playbooks (`.brainiac/skills/<slug>.md`): list with
/// Use/Edit/Delete plus an inline editor. «Use» puts the skill in the chat
/// composer as a chip (removable before sending) via [composerSkillProvider].
/// A change proposed by research or the agent waits until the user accepts
/// or discards it: a ✦ on the skill it changes, a banner on top for a skill
/// that does not exist yet. Frame-less: lives inside a docked or floating
/// panel.
class ProjectSkillsPanel extends ConsumerStatefulWidget {
  final String projectPath;
  final ProjectSkillsService service;

  /// Called after the skills on disk changed through this panel — one saved,
  /// deleted, or a proposed one accepted — so whoever summarises the
  /// project's context elsewhere (the Kit card) can read it again.
  final VoidCallback? onSaved;

  /// Told whether the panel holds edits the file does not have (see
  /// [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  const ProjectSkillsPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectSkillsService(),
    this.onSaved,
    this.dirty,
  });

  @override
  ConsumerState<ProjectSkillsPanel> createState() => _ProjectSkillsPanelState();
}

class _ProjectSkillsPanelState extends ConsumerState<ProjectSkillsPanel>
    with ReportsUnsavedEdits<ProjectSkillsPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  late List<ProjectSkill> _skills;

  /// Every proposal waiting for a skill, newest first.
  late List<ContextProposal> _skillProposals;

  /// Non-null while the inline editor is open: the skill being edited, or a
  /// blank one for «New skill».
  ({String name, String content})? _editing;
  final _nameController = TextEditingController();
  final _contentController = TextEditingController();

  /// Fires when the editor's name or body changes.
  late final Listenable _editorChanges = Listenable.merge([
    _nameController,
    _contentController,
  ]);

  /// «Quando usarla»: the frontmatter's `when`, on a line of its own. The
  /// file's text stays the truth, this field only writes into it.
  final _whenController = TextEditingController();
  final _whenFocus = FocusNode();

  final _search = TextEditingController();

  /// Below this the whole list is seen at a glance.
  static const _worthSearching = 8;

  /// The skill just deleted: «Ripristina» writes its file again.
  ProjectSkill? _deleted;

  bool _nameRefused = false;

  /// Il nome andava bene ma il file non si è potuto scrivere: quale file,
  /// col nome com'era al momento del tentativo.
  String? _failedFile;

  @override
  void initState() {
    super.initState();
    _skills = widget.service.list(widget.projectPath);
    _skillProposals = _loadProposals();
    _editorChanges.addListener(_reportEdit);
    _contentController.addListener(_followWhen);
    _search.addListener(() => setState(() {}));
  }

  /// The text's `when`, changed by hand in the text itself.
  void _followWhen() {
    if (_whenFocus.hasFocus) return;
    final when = parseSkillFile(_contentController.text).meta.when ?? '';
    if (_whenController.text != when) _whenController.text = when;
  }

  @override
  void dispose() {
    _editorChanges.removeListener(_reportEdit);
    _nameController.dispose();
    _contentController.dispose();
    _whenController.dispose();
    _whenFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Whether the open editor holds a name or a body different from the ones it
  /// was opened with (a blank skill for «Nuova skill»). Focus and caret moves
  /// are not edits; a list with no editor has nothing unsaved. «Salva»,
  /// Ctrl+S and the guard that asks before the panel or the page closes all read this.
  @override
  bool get hasUnsavedEdits {
    final opened = _editing;
    if (opened == null) return false;
    return _nameController.text != opened.name ||
        _contentController.text != opened.content;
  }

  List<ContextProposal> _loadProposals() => const ProjectProposalsService()
      .forField(widget.projectPath, ContextField.skill);

  void _reload() => setState(() {
    _skills = widget.service.list(widget.projectPath);
    _skillProposals = _loadProposals();
  });

  /// [_reload] after the skills on disk changed here, and says so.
  void _changed() {
    _reload();
    widget.onSaved?.call();
  }

  /// The newest proposal waiting for [skill], if any. A skill is named by its
  /// file's slug, a proposal by whatever name its author gave.
  ContextProposal? _proposalFor(ProjectSkill skill) {
    for (final p in _skillProposals) {
      if (ProjectSkillsService.slugify(p.skill ?? '') == skill.name) return p;
    }
    return null;
  }

  /// One name per skill that does not exist yet and has a proposal waiting.
  List<String> _newSkillNames() {
    final existing = {for (final s in _skills) s.name};
    final names = <String, String>{}; // slug -> the name its author gave
    for (final p in _skillProposals) {
      final slug = ProjectSkillsService.slugify(p.skill ?? '');
      if (slug.isEmpty || existing.contains(slug)) continue;
      names.putIfAbsent(slug, () => p.skill!);
    }
    return names.values.toList();
  }

  Future<void> _review(ContextProposal p) async {
    final changed = await reviewProposal(
      context,
      projectPath: widget.projectPath,
      proposal: p,
    );
    if (changed && mounted) _changed();
  }

  /// Typing moves the editor's text without a `setState`: this is how the
  /// screen hears of it in the keystroke itself.
  void _reportEdit() {
    if (!_opening) reportUnsavedEdits(hasUnsavedEdits);
  }

  /// The controllers move before [_editing] does: not an edit, and not worth
  /// a flicker of «unsaved» for the screen.
  bool _opening = false;

  void _openEditor({ProjectSkill? skill}) {
    _opening = true;
    _nameController.text = skill?.name ?? '';
    _contentController.text = skill?.content ?? '';
    _opening = false;
    setState(() {
      _editing = (name: skill?.name ?? '', content: skill?.content ?? '');
      _nameRefused = false;
      _failedFile = null;
      _deleted = null;
    });
  }

  void _saveEditor() {
    final outcome = widget.service.save(
      widget.projectPath,
      _nameController.text,
      _contentController.text,
    );
    if (outcome == SkillSaveOutcome.nameRefused) {
      setState(() => _nameRefused = true);
      return;
    }
    if (outcome == SkillSaveOutcome.writeFailed) {
      // Non è il nome: dirglielo manderebbe a correggere la cosa sbagliata.
      final slug = ProjectSkillsService.slugify(_nameController.text);
      setState(() => _failedFile = '.brainiac/skills/$slug.md');
      return;
    }
    // Renaming writes a new slug: drop the old file so it doesn't linger.
    final before = _editing?.name ?? '';
    final after = ProjectSkillsService.slugify(_nameController.text);
    if (before.isNotEmpty && before != after) {
      widget.service.delete(widget.projectPath, before);
    }
    setState(() => _editing = null);
    _changed();
  }

  void _delete(ProjectSkill skill) {
    widget.service.delete(widget.projectPath, skill.name);
    _deleted = skill;
    _changed();
  }

  void _restore(ProjectSkill skill) {
    widget.service.save(widget.projectPath, skill.name, skill.content);
    _deleted = null;
    _changed();
  }

  Future<void> _library() async {
    final changed = await showSkillLibraryDialog(
      context,
      projectPath: widget.projectPath,
      service: widget.service,
    );
    if (changed && mounted) _changed();
  }

  /// «Usa»: the skill goes to the composer as a chip, its body without the
  /// frontmatter, sent when the person sends.
  void _use(ProjectSkill skill) {
    ref.read(composerSkillProvider.notifier).state = SkillEntry.fromProject(
      skill,
    );
  }

  @override
  Widget build(BuildContext context) {
    // A research, a chat run or a background task of this project that ends
    // can leave proposals: read them again, for the ✦ on a skill and (through
    // the same token) the banner of a new one.
    final proposalsToken = ref.watch(
      proposalReloadTokenProvider(widget.projectPath),
    );
    ref.listen(
      proposalReloadTokenProvider(widget.projectPath),
      (_, _) => _reload(),
    );
    // One line for whichever skill of this project is being researched, above
    // both the list and the editor.
    final researched = ref.watch(
      researchControllerProvider.select((s) => s.request),
    );
    return GlassPane(
      child: ListenableBuilder(
        listenable: _editorChanges,
        // Only the inline editor saves; the list has no «Salva».
        builder: (context, child) {
          // The keystroke and every setState have told the screen already; the
          // build is the net under them.
          final unsaved = hasUnsavedEdits;
          reportUnsavedEdits(unsaved);
          return ProjectPanelSaveShortcut(
            enabled: unsaved,
            onSave: _saveEditor,
            child: child!,
          );
        },
        child: ProjectPanelBody(
          // Each view starts from its top.
          key: ValueKey(_editing == null),
          top: [
            ProjectPanelHeader(
              icon: AppIcons.automation,
              title: context.l10n.skTitle,
              hint: context.l10n.skSubtitle,
            ),
            if (researched != null &&
                researched.projectPath == widget.projectPath &&
                researched.field == ContextField.skill)
              ResearchStatusLine(
                projectPath: widget.projectPath,
                field: ContextField.skill,
                skill: researched.skill,
              ),
            if (_editing == null)
              for (final name in _newSkillNames())
                ProposalBanner(
                  key: ValueKey(
                    'new-skill-${ProjectSkillsService.slugify(name)}',
                  ),
                  projectPath: widget.projectPath,
                  field: ContextField.skill,
                  skill: name,
                  label: context.l10n.skProposedNew(name),
                  onChanged: _changed,
                  reloadToken: proposalsToken,
                ),
            if (_editing != null) _editorFields(),
          ],
          content: _editing == null ? _list() : const [],
          fill: _editing == null ? null : _editorText(),
          footer: _editing == null ? _listBar() : _editorBar(),
        ),
      ),
    );
  }

  List<Widget> _list() {
    final t = context.l10n;
    if (_skills.isEmpty) {
      return [
        GlassEmpty(
          icon: AppIcons.automation,
          title: t.skEmptyTitle,
          text: t.skEmptyBody,
        ),
      ];
    }
    final searchable = _skills.length >= _worthSearching;
    final asked = searchable ? _search.text.trim().toLowerCase() : '';
    final shown = [
      for (final s in _skills)
        if ('${s.name} ${s.description} ${s.meta.when ?? ''}'
            .toLowerCase()
            .contains(asked))
          s,
    ];
    return [
      if (searchable)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: GlassSearch(
            controller: _search,
            hint: t.skSearch,
            clearLabel: t.panelClearSearch,
          ),
        ),
      if (shown.isEmpty) Text(t.panelNoMatch),
      for (final skill in shown) _tile(skill),
    ];
  }

  Widget _tile(ProjectSkill skill) {
    final t = context.l10n;
    final proposal = _proposalFor(skill);
    final description = skill.description;
    return GlassTile(
      key: ValueKey('skill-${skill.name}'),
      icon: AppIcons.automation,
      onTap: () => _openEditor(skill: skill),
      title: skill.name,
      subtitle: description.isEmpty ? null : description,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (skill.meta.when != null || skill.meta.userOnly)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (skill.meta.when case final moment?)
                    GlassPill(t.skWhenPill(moment)),
                  if (skill.meta.userOnly)
                    GlassPill(t.skOnlyYou, icon: AppIcons.lock),
                ],
              ),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GlassButton(
                key: ValueKey('skill-use-${skill.name}'),
                label: t.skUse,
                icon: AppIcons.play,
                tooltip: t.skUseHint,
                onPressed: () => _use(skill),
              ),
              if (proposal != null)
                GlassButton(
                  key: Key('skill-proposal-${skill.name}'),
                  label: t.skPending,
                  icon: AppIcons.propose,
                  tone: GlassInk.warn,
                  onPressed: () => _review(proposal),
                ),
              ResearchButton(
                key: Key('research-skill-${skill.name}'),
                projectPath: widget.projectPath,
                field: ContextField.skill,
                skill: skill.name,
                compact: true,
              ),
              IconButton(
                icon: const Icon(AppIcons.edit, size: 17),
                tooltip: t.commonEdit,
                onPressed: () => _openEditor(skill: skill),
              ),
              IconButton(
                icon: const Icon(AppIcons.delete, size: 17),
                tooltip: t.commonDelete,
                onPressed: () => _delete(skill),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _listBar() {
    final t = context.l10n;
    final deleted = _deleted;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (deleted != null)
          GlassUndo(
            text: t.panelRemoved(deleted.name),
            label: t.commonRestore,
            onUndo: () => _restore(deleted),
          ),
        GlassBar(
          actions: [
            GlassButton(
              key: const ValueKey('skills-open-library'),
              label: t.skLibraryOpen,
              icon: AppIcons.library,
              onPressed: _library,
            ),
            GlassButton(
              label: t.skNew,
              icon: AppIcons.add,
              primary: true,
              onPressed: _openEditor,
            ),
          ],
        ),
      ],
    );
  }

  Widget _editorFields() {
    final t = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _nameController,
            autofocus: _editing!.name.isEmpty,
            decoration: InputDecoration(
              labelText: t.envName,
              hintText: t.skNameHint,
              errorText: _nameRefused ? t.skBadName : null,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('skill-when'),
            controller: _whenController,
            focusNode: _whenFocus,
            onChanged: (v) => _contentController.text = withSkillMeta(
              _contentController.text,
              'when',
              v,
            ),
            decoration: InputDecoration(
              labelText: t.skWhen,
              hintText: t.skWhenHint,
            ),
          ),
          const SizedBox(height: 6),
          ListenableBuilder(
            listenable: _contentController,
            builder: (context, _) => SwitchListTile(
              key: const ValueKey('skill-only-you'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(t.skOnlyYouTitle),
              subtitle: Text(t.skOnlyYouHint),
              value: parseSkillFile(_contentController.text).meta.userOnly,
              onChanged: (on) => _contentController.text = withSkillMeta(
                _contentController.text,
                'user_only',
                on ? 'true' : '',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _editorText() => TextField(
    controller: _contentController,
    maxLines: null,
    expands: true,
    textAlignVertical: TextAlignVertical.top,
    style: const TextStyle(fontSize: 13.5, height: 1.5),
    decoration: InputDecoration(hintText: context.l10n.skBodyHint),
  );

  // The bar follows the fields: «Salva» is on once the name or the body
  // differs from what the editor opened with.
  Widget _editorBar() => ListenableBuilder(
    listenable: _editorChanges,
    builder: (context, _) => ProjectPanelSaveBar(
      dirty: hasUnsavedEdits,
      justSaved: false,
      failedFile: _failedFile,
      onSave: _saveEditor,
      // A Wrap of its own: in a narrow panel «Annulla» and the research
      // button break onto two lines instead of overflowing.
      leading: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          TextButton(
            onPressed: () => setState(() => _editing = null),
            child: Text(context.l10n.commonCancel),
          ),
          // Researched under the name typed so far, once it can be one.
          ResearchButton(
            projectPath: widget.projectPath,
            field: ContextField.skill,
            skill: _nameController.text.trim(),
            enabled: ProjectSkillsService.slugify(
              _nameController.text,
            ).isNotEmpty,
            disabledHint: context.l10n.skNameFirst,
          ),
        ],
      ),
    ),
  );
}
