import 'package:material_ui/material_ui.dart';

import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/outcomes/outcome_card.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import 'phone_project_gallery.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Cosa vuoi creare?»: la galleria del computer in scaffali che scorrono di
/// lato, e sopra una riga dove scriverlo con parole proprie. Un tocco su una
/// scheda e si va avanti: non c'è altro da scegliere qui.
class PhonePickStep extends StatefulWidget {
  /// Null finché il computer non ha risposto.
  final PhoneGallery? gallery;

  /// Le parole già scritte, tornando indietro.
  final String words;

  final void Function(PhoneGalleryItem item, String words) onPick;

  const PhonePickStep({
    super.key,
    required this.gallery,
    required this.words,
    required this.onPick,
  });

  @override
  State<PhonePickStep> createState() => _PhonePickStepState();
}

class _PhonePickStepState extends State<PhonePickStep> {
  late final _words = TextEditingController(text: widget.words);

  /// Quante schede, al massimo, per le parole scritte.
  static const _maxMatches = 6;
  static const _cardWidth = 152.0;
  static const _side = 20.0;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  String get _said => _words.text.trim();

  /// Le schede a cui portano le parole, la migliore per prima. Nessuna: la
  /// pagina bianca, perché le parole portano sempre da qualche parte.
  List<PhoneGalleryItem> _matches(PhoneGallery gallery) {
    final ranked = rankOutcomes(
      _said,
      words: (o) => o.searchWordsIn(context.l10n),
    );
    return [for (final o in ranked) ?gallery.of(o)].take(_maxMatches).toList();
  }

  PhoneGalleryItem? _free(PhoneGallery gallery) =>
      gallery.items.where((i) => i.outcome.id == 'free').firstOrNull;

  void _pick(PhoneGalleryItem item) {
    FocusScope.of(context).unfocus();
    widget.onPick(item, _said);
  }

  void _go() {
    final gallery = widget.gallery;
    if (gallery == null || _said.isEmpty) return;
    final best = _matches(gallery).firstOrNull ?? _free(gallery);
    if (best != null) _pick(best);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final gallery = widget.gallery;
    return CustomScrollView(
      key: const ValueKey('phone.newProject.pick'),
      // Scorrere chiude la tastiera.
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(_side, 8, _side, 0),
          sliver: SliverToBoxAdapter(child: _head(t)),
        ),
        if (gallery == null)
          const SliverPadding(
            padding: EdgeInsets.all(48),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: CircularProgressIndicator(color: Neon.orange),
              ),
            ),
          )
        else if (_said.isNotEmpty)
          ..._found(t, gallery)
        else
          ..._shelves(t, gallery),
        const SliverToBoxAdapter(child: SizedBox(height: 28)),
      ],
    );
  }

  Widget _head(AppLocalizations t) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        header: true,
        child: Text(
          t.npiTitle,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 28,
            height: 1.12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      const SizedBox(height: 6),
      Text(
        t.npiLead,
        style: const TextStyle(color: Colors.white70, fontSize: 14.5),
      ),
      const SizedBox(height: 14),
      TextField(
        key: const ValueKey('phone.newProject.words'),
        controller: _words,
        textInputAction: TextInputAction.go,
        textCapitalization: TextCapitalization.sentences,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _go(),
        style: const TextStyle(color: Colors.white, fontSize: 16),
        cursorColor: Neon.orange,
        decoration: phoneFieldLook(hint: t.pnpWordsHint).copyWith(
          suffixIcon: _said.isEmpty
              ? null
              : IconButton(
                  key: const ValueKey('phone.newProject.go'),
                  tooltip: t.npoGo,
                  onPressed: _go,
                  icon: const Icon(AppIcons.arrowRight, color: Neon.orange),
                ),
        ),
      ),
    ],
  );

  List<Widget> _found(AppLocalizations t, PhoneGallery gallery) {
    final matches = _matches(gallery);
    final none = matches.isEmpty;
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(_side, 18, _side, 10),
        sliver: SliverToBoxAdapter(
          child: Text(
            none ? t.pnpNoMatch : t.npoMatches,
            key: ValueKey(
              none ? 'phone.newProject.noMatch' : 'phone.newProject.matches',
            ),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              height: 1.35,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: _side),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: OutcomeCard.heightOf(context),
          ),
          delegate: SliverChildListDelegate([
            for (final (i, item)
                in (none ? [?_free(gallery)] : matches).indexed)
              _card(item, lit: i == 0),
          ]),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(_side, 26, _side, 0),
        sliver: SliverToBoxAdapter(
          child: Text(
            t.npoRest,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      ..._shelves(t, gallery, but: matches),
    ];
  }

  List<Widget> _shelves(
    AppLocalizations t,
    PhoneGallery gallery, {
    List<PhoneGalleryItem> but = const [],
  }) {
    final shelves = [
      for (final g in OutcomeGroup.values)
        (
          group: g,
          items: [
            for (final i in gallery.items)
              if (i.outcome.group == g && !but.contains(i)) i,
          ],
        ),
    ].where((s) => s.items.isNotEmpty).toList();
    // Una volta sola, sopra il primo scaffale che chiede il permesso.
    final firstLocked = shelves
        .where((s) => s.items.every((i) => i.locked))
        .firstOrNull;
    return [
      for (final shelf in shelves)
        SliverToBoxAdapter(
          child: Column(
            key: ValueKey('phone.newProject.shelf.${shelf.group.name}'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(_side, 20, _side, 8),
                child: Semantics(
                  header: true,
                  child: NeonEyebrow(shelf.group.labelIn(t)),
                ),
              ),
              if (shelf == firstLocked)
                Padding(
                  padding: const EdgeInsets.fromLTRB(_side, 0, _side, 10),
                  child: Text(
                    t.pnpLockedShelf,
                    key: const ValueKey('phone.newProject.lockedNote'),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
              SizedBox(
                height: OutcomeCard.heightOf(context, dense: true),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: _side),
                  itemCount: shelf.items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, i) => SizedBox(
                    width: _cardWidth,
                    child: _card(shelf.items[i], dense: true),
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _card(PhoneGalleryItem item, {bool lit = false, bool dense = false}) {
    final card = OutcomeCard(
      key: ValueKey('phone.newProject.outcome.${item.outcome.id}'),
      outcome: item.outcome,
      lit: lit && !item.locked,
      dense: dense,
      onTap: () => _pick(item),
    );
    if (!item.locked) return card;
    return MergeSemantics(
      child: Semantics(
        hint: context.l10n.pnpLockedTitle,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Opacity(opacity: 0.6, child: card),
            const Positioned(
              top: 8,
              right: 8,
              child: ExcludeSemantics(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Neon.night,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(AppIcons.lock, size: 13, color: Neon.peach),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// I campi di «Nuovo progetto»: opachi, così le stelle non passano sotto le
/// parole.
InputDecoration phoneFieldLook({String? hint, String? label}) {
  OutlineInputBorder edge(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    hintText: hint,
    hintMaxLines: 3,
    hintStyle: const TextStyle(color: Colors.white60, fontSize: 15),
    labelText: label,
    labelStyle: const TextStyle(color: Neon.lilac),
    counterText: '',
    filled: true,
    fillColor: Color.alphaBlend(Neon.lilac.withValues(alpha: 0.13), Neon.night),
    contentPadding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
    enabledBorder: edge(Colors.white.withValues(alpha: 0.24)),
    focusedBorder: edge(Neon.orange, 1.5),
  );
}
