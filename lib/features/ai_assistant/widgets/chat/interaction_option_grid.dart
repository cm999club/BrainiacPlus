import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/brand.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/interaction.dart';

/// Le opzioni di una domanda con gruppi ([InteractionQuestion.groups])
/// come tessere: una sezione per gruppo, col suo colore, il suo segno e una
/// nota sola (le tessere non la ripetono), e in ogni tessera il segno
/// dell'opzione (un logo o l'avatar dell'account), il nome corto e una riga
/// sotto. Il numero in alto a destra è il tasto che la sceglie.
///
/// Solo disegno: la scelta la fa chi lo ospita ([onPick]).
class InteractionOptionGrid extends StatelessWidget {
  final InteractionQuestion question;

  /// Le etichette scelte.
  final List<String> picked;
  final bool enabled;
  final ValueChanged<String> onPick;

  /// Quanto è larga almeno una tessera: chi ne ha poche le vuole intere.
  final double tileWidth;

  const InteractionOptionGrid({
    super.key,
    required this.question,
    required this.picked,
    required this.enabled,
    required this.onPick,
    this.tileWidth = minTileWidth,
  });

  /// Una tessera non diventa più stretta di così: sotto, una colonna in
  /// meno.
  static const minTileWidth = 230.0;
  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) {
    final options = question.options;
    // Il numero di ogni opzione è la sua posizione nella domanda: lo stesso
    // tasto anche se i gruppi la spostano.
    final index = {for (var i = 0; i < options.length; i++) options[i]: i};
    final known = {for (final g in question.groups) g.id};
    final sections = <(InteractionOptionGroup?, List<InteractionOption>)>[
      for (final g in question.groups)
        (
          g,
          [
            for (final o in options)
              if (o.group == g.id) o,
          ],
        ),
      (
        null,
        [
          for (final o in options)
            if (!known.contains(o.group)) o,
        ],
      ),
    ].where((s) => s.$2.isNotEmpty).toList();

    return LayoutBuilder(
      builder: (context, box) {
        final columns = ((box.maxWidth + _gap) / (tileWidth + _gap))
            .floor()
            .clamp(1, 4);
        final width = (box.maxWidth - _gap * (columns - 1)) / columns;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (group, items) in sections) ...[
              if (group != null) _SectionHeader(group: group),
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 12),
                child: Wrap(
                  spacing: _gap,
                  runSpacing: _gap,
                  children: [
                    for (final o in items)
                      SizedBox(
                        width: width,
                        child: _OptionTile(
                          option: o,
                          number: index[o]! + 1,
                          tone: toneColor(
                            group?.tone ?? InteractionTone.violet,
                          ),
                          selected: picked.contains(o.label),
                          multiSelect: question.multiSelect,
                          enabled: enabled,
                          onTap: () => onPick(o.label),
                          tileKey: ValueKey(
                            'ask.option.${question.question}.${index[o]}',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  /// Il colore di un gruppo, dalla tavolozza del HUD.
  /// Il segno di un'opzione a [size]: l'avatar dell'account o il logo;
  /// null se non ne ha.
  static Widget? markOf(InteractionOption option, Color tone, double size) {
    if (option.person) return _Avatar(option: option, tone: tone, size: size);
    if (option.mark == null) return null;
    return _LogoMark(mark: option.mark, size: size);
  }

  static Color toneColor(InteractionTone tone) => switch (tone) {
    InteractionTone.violet => HudTheme.violetSoft,
    InteractionTone.amber => HudTheme.amber,
    InteractionTone.coral => HudTheme.accent,
  };
}

class _SectionHeader extends StatelessWidget {
  final InteractionOptionGroup group;

  const _SectionHeader({required this.group});

  /// Sotto questa larghezza la nota va sotto il nome.
  static const _inlineNote = 560.0;

  @override
  Widget build(BuildContext context) {
    final tone = InteractionOptionGrid.toneColor(group.tone);
    final name = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: tone,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(color: tone.withValues(alpha: 0.7), blurRadius: 8),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (group.mark case final mark?) ...[
          _LogoMark(mark: mark, size: 18),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            group.label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: tone,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.3,
            ),
          ),
        ),
      ],
    );
    final note = group.note == null
        ? null
        : Text(
            group.note!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 12,
            ),
          );
    return Semantics(
      header: true,
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= _inlineNote
            ? Row(
                children: [
                  Flexible(child: name),
                  if (note != null) ...[
                    const SizedBox(width: 10),
                    Expanded(child: note),
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  name,
                  if (note != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 16, top: 2),
                      child: note,
                    ),
                ],
              ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  final InteractionOption option;
  final int number;
  final Color tone;
  final bool selected;
  final bool multiSelect;
  final bool enabled;
  final VoidCallback onTap;
  final Key tileKey;

  const _OptionTile({
    required this.option,
    required this.number,
    required this.tone,
    required this.selected,
    required this.multiSelect,
    required this.enabled,
    required this.onTap,
    required this.tileKey,
  });

  @override
  Widget build(BuildContext context) {
    final title = option.title ?? option.label;
    final radius = BorderRadius.circular(13);
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: option.label,
      excludeSemantics: true,
      child: Tooltip(
        message: option.label,
        waitDuration: const Duration(milliseconds: 600),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: tileKey,
            borderRadius: radius,
            onTap: enabled ? onTap : null,
            hoverColor: tone.withValues(alpha: 0.10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: const EdgeInsets.fromLTRB(12, 13, 12, 13),
              decoration: BoxDecoration(
                borderRadius: radius,
                // Vetro: la luce sul bordo alto, il colore del gruppo in fondo.
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, .42, 1],
                  colors: [
                    Colors.white.withValues(alpha: selected ? 0.22 : 0.15),
                    Colors.white.withValues(alpha: 0.05),
                    tone.withValues(alpha: selected ? 0.34 : 0.13),
                  ],
                ),
                border: Border.all(
                  color: selected ? tone : tone.withValues(alpha: 0.32),
                  width: selected ? 1.6 : 1,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: tone.withValues(alpha: 0.35),
                          blurRadius: 14,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  _OptionMark(option: option, tone: tone),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(
                              alpha: enabled ? 1 : 0.7,
                            ),
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (option.subtitle ?? option.description case final d?)
                          Text(
                            d,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  _KeyBadge(
                    number: number,
                    tone: tone,
                    selected: selected,
                    multiSelect: multiSelect,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// In alto a destra: il tasto che sceglie la tessera, o la spunta quando è
/// scelta (anche col segno, non solo col colore).
class _KeyBadge extends StatelessWidget {
  final int number;
  final Color tone;
  final bool selected;
  final bool multiSelect;

  const _KeyBadge({
    required this.number,
    required this.tone,
    required this.selected,
    required this.multiSelect,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: selected ? tone : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(
        color: selected ? tone : Colors.white.withValues(alpha: 0.22),
      ),
    ),
    child: selected
        ? Icon(
            multiSelect ? Icons.check_box : Icons.done,
            size: 14,
            color: HudTheme.background,
          )
        : Text(
            number <= 9 ? '$number' : '',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 11,
            ),
          ),
  );
}

/// Il segno della tessera: l'avatar dell'account col distintivo del
/// programma nell'angolo, oppure il logo.
class _OptionMark extends StatelessWidget {
  final InteractionOption option;
  final Color tone;

  const _OptionMark({required this.option, required this.tone});

  static const size = 40.0;

  @override
  Widget build(BuildContext context) {
    if (!option.person) {
      return SizedBox.square(
        dimension: size,
        child: Center(
          child: _LogoMark(mark: option.mark, size: size),
        ),
      );
    }
    // Il distintivo doppio (Chrome + BrainiacPlus) è più largo: la tessera
    // gli fa posto, così non copre il testo accanto.
    final pair = option.mark == InteractionMark.brainiacChrome;
    return SizedBox(
      width: size + (pair ? 14 : 4),
      height: size + 4,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: _Avatar(option: option, tone: tone, size: size),
          ),
          if (option.mark case final mark?)
            Positioned(
              right: pair ? 0 : -4,
              bottom: -4,
              child: _Badge(mark: mark),
            ),
        ],
      ),
    );
  }
}

/// L'avatar di un account: l'immagine che Chrome tiene nel profilo se si
/// legge, altrimenti le iniziali sul colore del profilo.
class _Avatar extends StatelessWidget {
  final InteractionOption option;
  final Color tone;
  final double size;

  const _Avatar({required this.option, required this.tone, required this.size});

  @override
  Widget build(BuildContext context) {
    final initials = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: option.tint != null
            ? Color(option.tint!)
            : tone.withValues(alpha: 0.55),
      ),
      child: Text(
        initialsOf(option.title ?? option.label),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final path = option.image;
    final face = path == null
        ? initials
        : ClipOval(
            child: Image.file(
              File(path),
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => initials,
            ),
          );
    return Container(
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: tone.withValues(alpha: 0.8), width: 1.5),
      ),
      child: SizedBox.square(
        dimension: size - 3,
        child: FittedBox(child: face),
      ),
    );
  }
}

/// Fino a due iniziali: «Giuseppe» → «G», «codebase.it» → «C»,
/// «Mario Rossi» → «MR».
String initialsOf(String name) {
  final words = name
      .split(RegExp(r'[\s._@-]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return '?';
  final first = words.first.characters.first.toUpperCase();
  if (words.length == 1 || (name.contains('.') && !name.contains(' '))) {
    return first;
  }
  return first + words[1].characters.first.toUpperCase();
}

/// Il distintivo nell'angolo dell'avatar: un cerchio scuro con il logo (o
/// i due loghi accostati, per un Chrome di BrainiacPlus).
class _Badge extends StatelessWidget {
  final InteractionMark mark;

  const _Badge({required this.mark});

  @override
  Widget build(BuildContext context) {
    final pair = mark == InteractionMark.brainiacChrome;
    return Container(
      height: 20,
      padding: EdgeInsets.symmetric(horizontal: pair ? 3 : 2),
      decoration: BoxDecoration(
        color: HudTheme.background,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: pair
            ? const [
                _ChromeLogo(size: 14),
                SizedBox(width: 2),
                BrandMark(size: 14),
              ]
            : [_LogoMark(mark: mark, size: 14)],
      ),
    );
  }
}

/// Il logo di [mark] alto [size]: BrainiacPlus, Chrome, o Chrome con il
/// mark di BrainiacPlus sovrapposto in basso a destra.
class _LogoMark extends StatelessWidget {
  final InteractionMark? mark;
  final double size;

  const _LogoMark({required this.mark, required this.size});

  @override
  Widget build(BuildContext context) => switch (mark) {
    InteractionMark.brainiac => BrandMark(size: size),
    InteractionMark.chrome => _ChromeLogo(size: size * 0.86),
    InteractionMark.brainiacChrome => SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(left: 0, top: 0, child: _ChromeLogo(size: size * 0.74)),
          Positioned(
            right: -size * 0.08,
            bottom: -size * 0.04,
            child: Container(
              decoration: BoxDecoration(
                color: HudTheme.background.withValues(alpha: 0.9),
                shape: BoxShape.circle,
              ),
              padding: EdgeInsets.all(size * 0.03),
              child: BrandMark(size: size * 0.56),
            ),
          ),
        ],
      ),
    ),
    null => SizedBox.square(dimension: size),
  };
}

/// Il logo di Google Chrome, com'è (marchio di Google: solo per dire quale
/// programma è, mai ricolorato; `ServiceLogo.chrome`).
class _ChromeLogo extends StatelessWidget {
  final double size;

  const _ChromeLogo({required this.size});

  @override
  Widget build(BuildContext context) => Image.asset(
    ServiceLogo.chrome.asset,
    width: size,
    height: size,
    filterQuality: FilterQuality.medium,
    semanticLabel: ServiceLogo.chrome.label,
    errorBuilder: (_, _, _) => SizedBox.square(dimension: size),
  );
}
