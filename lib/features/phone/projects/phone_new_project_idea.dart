import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/project_recipes/name_from_idea.dart';
import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/outcomes/outcome_card.dart';
import '../../../core/widgets/outcomes/outcome_choices.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import 'phone_new_project_pick.dart' show phoneFieldLook;
import 'phone_project_gallery.dart';
import 'phone_uploads.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il nome che l'app propone per [idea]: dalle parole della persona, o quello
/// che si sta creando.
String phoneProposedName(
  AppLocalizations t,
  ProjectOutcome outcome,
  PhoneIdea idea,
) => titleFromIdea(idea.description) ?? outcome.labelIn(t);

/// Di cosa parla, in che formato, col materiale che c'è già: tutto ha già
/// una risposta, e «Crea» sta sempre sotto il pollice.
class PhoneIdeaStep extends ConsumerStatefulWidget {
  final PhoneGalleryItem item;

  /// Il computer capisce la descrizione e le scelte ([PhoneGallery.detailed]).
  final bool detailed;
  final PhoneIdea idea;
  final ValueChanged<PhoneIdea> onChanged;

  /// Null finché il computer non è collegato.
  final VoidCallback? onCreate;

  /// Perché l'ultima volta non è andata.
  final String? error;

  const PhoneIdeaStep({
    super.key,
    required this.item,
    required this.detailed,
    required this.idea,
    required this.onChanged,
    required this.onCreate,
    this.error,
  });

  @override
  ConsumerState<PhoneIdeaStep> createState() => _PhoneIdeaStepState();
}

class _PhoneIdeaStepState extends ConsumerState<PhoneIdeaStep> {
  late final _about = TextEditingController(text: widget.idea.description);
  final _name = TextEditingController();
  final _nameFocus = FocusNode();

  ProjectOutcome get _outcome => widget.item.outcome;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_name.text.isEmpty) _name.text = _shownName(widget.idea);
  }

  @override
  void didUpdateWidget(PhoneIdeaStep old) {
    super.didUpdateWidget(old);
    // Il nome proposto segue quello che si scrive, finché non lo si tocca.
    final shown = _shownName(widget.idea);
    if (widget.idea.name == null && !_nameFocus.hasFocus) {
      if (_name.text != shown) _name.text = shown;
    }
  }

  @override
  void dispose() {
    _about.dispose();
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  String _shownName(PhoneIdea idea) =>
      idea.name ?? phoneProposedName(context.l10n, _outcome, idea);

  void _change(PhoneIdea Function(PhoneIdea) to) =>
      widget.onChanged(to(widget.idea));

  Future<void> _addFiles() async {
    final List<PhonePickedFile> picked;
    try {
      picked = await ref.read(phoneFilePickerProvider)();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.pupCantOpen)));
      return;
    }
    if (picked.isEmpty || !mounted) return;
    final had = {for (final f in widget.idea.files) f.path};
    _change(
      (i) => i.copyWith(
        files: [
          ...i.files,
          for (final f in picked)
            if (had.add(f.path)) f,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      children: [
        Expanded(
          child: ListView(
            key: const ValueKey('phone.newProject.idea'),
            // Scorrere chiude la tastiera.
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            children: [
              _head(t),
              const SizedBox(height: 20),
              if (widget.detailed) ...[
                _label(_outcome.creative ? t.npoAbout : t.npoAboutApp),
                _aboutField(t),
                const SizedBox(height: 16),
                if (_outcome.choices.isNotEmpty) ...[
                  OutcomeChoicesField(
                    outcome: _outcome,
                    picked: widget.idea.choices,
                    onPick: (choice, option) => _change(
                      (i) =>
                          i.copyWith(choices: {...i.choices, choice: option}),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ] else ...[
                _note(t.pnpOldNote),
                const SizedBox(height: 16),
              ],
              _label(t.npoMaterials),
              _materials(t),
              const SizedBox(height: 20),
              _label(t.pnpName),
              _nameField(),
              if (!_outcome.creative) _startSwitch(t),
            ],
          ),
        ),
        _createBar(t),
      ],
    );
  }

  Widget _head(AppLocalizations t) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: OutcomeStage(
          outcome: _outcome,
          height: 132,
          padding: const EdgeInsets.all(12),
          aspect: _outcome.aspectOf(widget.idea.choices),
          title: _shownName(widget.idea),
        ),
      ),
      const SizedBox(height: 14),
      Semantics(
        header: true,
        child: Text(
          _outcome.labelIn(t),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            height: 1.15,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      const SizedBox(height: 4),
      Text(
        _outcome.blurbIn(t),
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 14,
          height: 1.35,
        ),
      ),
    ],
  );

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _note(String text) => Text(
    text,
    style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.35),
  );

  Widget _aboutField(AppLocalizations t) {
    final example = _outcome.hintIn(t);
    return TextField(
      key: const ValueKey('phone.newProject.about'),
      controller: _about,
      minLines: 3,
      maxLines: 8,
      maxLength: phoneProjectAboutLimit,
      textCapitalization: TextCapitalization.sentences,
      onChanged: (text) => _change((i) => i.copyWith(description: text)),
      style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.35),
      cursorColor: Neon.orange,
      decoration: phoneFieldLook(
        hint: example.isEmpty ? null : t.npoExample(example),
      ),
    );
  }

  Widget _materials(AppLocalizations t) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.idea.files.isEmpty) _note(t.pnpMaterialsHint),
      for (final f in widget.idea.files)
        Row(
          key: ValueKey('phone.newProject.file.${f.name}'),
          children: [
            const Icon(AppIcons.file, size: 16, color: Neon.lilac),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                f.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              phoneBytesLabel(f.size),
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
            IconButton(
              tooltip: t.npoRemoveFile(f.name),
              icon: const Icon(AppIcons.close, size: 16, color: Colors.white70),
              onPressed: () => _change(
                (i) => i.copyWith(
                  files: [
                    for (final other in i.files)
                      if (other.path != f.path) other,
                  ],
                ),
              ),
            ),
          ],
        ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        key: const ValueKey('phone.newProject.addFiles'),
        onPressed: () => unawaited(_addFiles()),
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(48),
          side: BorderSide(color: Neon.lilac.withValues(alpha: 0.45)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        icon: const Icon(AppIcons.upload, size: 18, color: Neon.lilac),
        label: Text(t.npoAddFiles),
      ),
    ],
  );

  Widget _nameField() => TextField(
    key: const ValueKey('phone.newProject.name'),
    controller: _name,
    focusNode: _nameFocus,
    maxLength: phoneProjectNameLimit,
    textInputAction: TextInputAction.done,
    textCapitalization: TextCapitalization.sentences,
    // Svuotato, torna quello proposto.
    onChanged: (text) => _change(
      (i) => i.copyWith(name: () => text.trim().isEmpty ? null : text),
    ),
    style: const TextStyle(color: Colors.white, fontSize: 16),
    cursorColor: Neon.orange,
    decoration: phoneFieldLook(hint: _shownName(widget.idea)),
  );

  Widget _startSwitch(AppLocalizations t) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: MergeSemantics(
      child: SwitchListTile(
        key: const ValueKey('phone.newProject.start'),
        contentPadding: EdgeInsets.zero,
        value: widget.idea.start,
        onChanged: (on) => _change((i) => i.copyWith(start: on)),
        title: Text(
          t.npoStart,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          t.pnpStartHint,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 13,
            height: 1.35,
          ),
        ),
      ),
    ),
  );

  Widget _createBar(AppLocalizations t) => DecoratedBox(
    decoration: BoxDecoration(
      color: Neon.night,
      border: Border(
        top: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.error case final error?)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                error,
                key: const ValueKey('phone.newProject.error'),
                style: const TextStyle(
                  color: Neon.peach,
                  fontSize: 14,
                  height: 1.35,
                ),
              ),
            ),
          NeonButton(
            key: const ValueKey('phone.newProject.create'),
            label: t.pnpCreate,
            icon: AppIcons.sparkles,
            onPressed: widget.onCreate,
          ),
        ],
      ),
    ),
  );
}
