import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/app_icons.dart';
import 'cosmic_backdrop.dart';

/// I poteri di BrainiacPlus, ognuno con una piccola scena dal vivo: li
/// mostrano il benvenuto del telefono e la prima tappa del computer.
/// Un potere dell'app: la scheda e la scena che lo mostra.
class _Power {
  final String id;
  final String title;
  final String blurb;
  final String scene;
  final IconData icon;
  final Color color;

  const _Power(
    this.id,
    this.title,
    this.blurb,
    this.scene,
    this.icon,
    this.color,
  );
}

const _powers = [
  _Power(
    'agent',
    'Lavora per te',
    'Le dai un compito, lo porta a termine',
    'Agente',
    AppIcons.agents,
    Neon.violet,
  ),
  _Power(
    'files',
    'Manda file',
    'Video, foto, PDF, MD: qualsiasi file',
    'File dal telefono',
    AppIcons.upload,
    Neon.orange,
  ),
  _Power(
    'voice',
    'Parlale',
    'Anche da un\'altra stanza',
    'Voce',
    AppIcons.mic,
    Neon.magenta,
  ),
  _Power(
    'create',
    'Crea progetti',
    'Video, marchi, foto, documenti',
    'Nuovo progetto',
    AppIcons.createFolder,
    Neon.blue,
  ),
  _Power(
    'apps',
    'Usa le app creative',
    'FilmCraft, PhotoCraft e le altre',
    'App creative',
    AppIcons.apps,
    Neon.coral,
  ),
  _Power(
    'auto',
    'Automatizza',
    'Ogni giorno, da sola',
    'Automazioni',
    AppIcons.schedule,
    Neon.violet,
  ),
];

/// «Cosa puoi fare»: la scena dal vivo del potere scelto e, sotto, le
/// schede dei poteri. [keyPrefix] dà le chiavi (`<prefisso>.power.<id>`,
/// `<prefisso>.scene`); [columns] le colonne delle schede.
class NeonPowersShowcase extends StatefulWidget {
  final String keyPrefix;
  final int columns;

  const NeonPowersShowcase({
    super.key,
    required this.keyPrefix,
    this.columns = 2,
  });

  @override
  State<NeonPowersShowcase> createState() => _NeonPowersShowcaseState();
}

class _NeonPowersShowcaseState extends State<NeonPowersShowcase> {
  var _picked = _powers.first;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NeonGlass(
          key: ValueKey('${widget.keyPrefix}.scene'),
          glow: _picked.color,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Neon.orange,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(color: Neon.orange, blurRadius: 10),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: NeonEyebrow(
                      context.l10n.npLive(context.l10n.npScene(_picked.id)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 156,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: KeyedSubtree(
                    key: ValueKey(_picked.id),
                    child: switch (_picked.id) {
                      'files' => const _FilesScene(),
                      'voice' => const _VoiceScene(),
                      final id => _ChatScene(
                        ask: context.l10n.npAsk(id),
                        answer: context.l10n.npReply(id),
                      ),
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: widget.columns,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 136,
          ),
          children: [
            for (final p in _powers)
              NeonChoiceTile(
                key: ValueKey('${widget.keyPrefix}.power.${p.id}'),
                icon: p.icon,
                title: context.l10n.npTitle(p.id),
                blurb: context.l10n.npBlurb(p.id),
                color: p.color,
                selected: p.id == _picked.id,
                onTap: () => setState(() => _picked = p),
              ),
          ],
        ),
      ],
    );
  }
}

/// Una scena che si ripete: un controller che gira se le animazioni sono
/// accese, fermo alla fine se no.
mixin _LoopScene<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T> {
  Duration get period;

  late final loop = AnimationController(vsync: this, duration: period);

  @override
  void dispose() {
    loop.dispose();
    super.dispose();
  }

  void syncLoop() {
    final motion = cosmicMotion(context);
    if (motion && !loop.isAnimating) loop.repeat();
    if (!motion && loop.isAnimating) loop.stop();
    if (!motion && loop.value != 1) loop.value = 1;
  }
}

class _ChatScene extends StatefulWidget {
  final String ask;
  final String answer;

  const _ChatScene({required this.ask, required this.answer});

  @override
  State<_ChatScene> createState() => _ChatSceneState();
}

class _ChatSceneState extends State<_ChatScene>
    with SingleTickerProviderStateMixin, _LoopScene {
  @override
  Duration get period => const Duration(seconds: 4);

  @override
  Widget build(BuildContext context) {
    syncLoop();
    return AnimatedBuilder(
      animation: loop,
      builder: (context, _) {
        final typed = (loop.value / 0.6).clamp(0.0, 1.0);
        final shown = widget.answer.substring(
          0,
          (widget.answer.length * typed).round(),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: _Bubble(text: widget.ask, mine: true),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: _Bubble(text: shown.isEmpty ? '…' : '$shown▍'),
            ),
            const Spacer(),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: 0.1 + 0.85 * loop.value,
                minHeight: 6,
                color: Neon.orange,
                backgroundColor: Colors.white12,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final bool mine;

  const _Bubble({required this.text, this.mine = false});

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 260),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      gradient: mine ? Neon.buttonGradient : null,
      color: mine ? null : Colors.white.withValues(alpha: 0.1),
      borderRadius: BorderRadius.only(
        topLeft: const Radius.circular(14),
        topRight: const Radius.circular(14),
        bottomLeft: Radius.circular(mine ? 14 : 4),
        bottomRight: Radius.circular(mine ? 4 : 14),
      ),
    ),
    child: Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white, fontSize: 14),
    ),
  );
}

/// I tipi di file che galleggiano: si manda di tutto.
class _FilesScene extends StatefulWidget {
  const _FilesScene();

  @override
  State<_FilesScene> createState() => _FilesSceneState();
}

class _FilesSceneState extends State<_FilesScene>
    with SingleTickerProviderStateMixin, _LoopScene {
  @override
  Duration get period => const Duration(seconds: 3);

  static const _kinds = [
    ('MP4', '4,2 GB', Neon.orange),
    ('PDF', '3 MB', Neon.coral),
    ('MD', '12 KB', Neon.blue),
    ('JPG', '8 MB', Neon.magenta),
  ];

  @override
  Widget build(BuildContext context) {
    syncLoop();
    return Column(
      children: [
        AnimatedBuilder(
          animation: loop,
          builder: (context, _) => Row(
            children: [
              for (var i = 0; i < _kinds.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: Transform.translate(
                    offset: Offset(
                      0,
                      -4 * math.sin(2 * math.pi * (loop.value + i * 0.2)),
                    ),
                    child: Container(
                      height: 72,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: Colors.white.withValues(alpha: 0.08),
                        border: Border.all(color: _kinds[i].$3),
                        boxShadow: [
                          BoxShadow(
                            color: _kinds[i].$3.withValues(alpha: 0.4),
                            blurRadius: 14,
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _kinds[i].$1,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            _kinds[i].$2,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.75),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const Spacer(),
        Text(
          context.l10n.npAnyFile,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.75),
            fontSize: 13,
            height: 1.35,
          ),
        ),
      ],
    );
  }
}

/// L'onda della voce mentre la persona parla.
class _VoiceScene extends StatefulWidget {
  const _VoiceScene();

  @override
  State<_VoiceScene> createState() => _VoiceSceneState();
}

class _VoiceSceneState extends State<_VoiceScene>
    with SingleTickerProviderStateMixin, _LoopScene {
  @override
  Duration get period => const Duration(milliseconds: 1600);

  @override
  Widget build(BuildContext context) {
    syncLoop();
    return Column(
      children: [
        Expanded(
          child: AnimatedBuilder(
            animation: loop,
            builder: (context, _) => Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 26; i++)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    width: 4,
                    height:
                        10 +
                        48 *
                            (math.sin(
                              i * 0.7 + 2 * math.pi * loop.value,
                            )).abs(),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      gradient: const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Neon.magenta, Neon.violet],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Text(
          context.l10n.npAgenda,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.8),
            fontSize: 14,
          ),
        ),
      ],
    );
  }
}
