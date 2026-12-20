import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/widgets/brainiac/brainiac_figure.dart';
import '../../../../core/widgets/brainiac/brainiac_lines.dart';
import '../../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../controllers/chat_overlay_request_provider.dart';
import '../../widgets/hud/ambient_ear.dart';
import '../../widgets/hud/heard_strip.dart';
import '../../widgets/hud/hud_theme.dart';
import '../../widgets/hud/jarvis_core.dart';
import '../../widgets/hud/jarvis_presence_provider.dart';
import '../../widgets/hud/jarvis_state.dart';
import '../../widgets/hud/wave_threads.dart';
import '../tile_frame.dart';

/// Il widget del protagonista: la sfera del crepuscolo su vetro, con i fili
/// d'onda che attraversano tutta la larghezza, e in testa l'umore e
/// l'orecchio che stavano nella vecchia riga di stato.
///
/// È l'unico widget della plancia che guarda il livello del microfono: un
/// tick del livello ridisegna il Core, non la plancia intorno.
class CoreTile extends ConsumerWidget {
  const CoreTile({super.key});

  /// Sotto questa larghezza del widget l'orecchio tiene la sola icona:
  /// l'etichetta cede prima che il titolo venga tagliato.
  static const double earLabelMinWidth = 420;

  /// Il punto dell'umore: è un punto, non un testo (indaco e viola come
  /// testo sul vetro non si leggono).
  static Color moodColor(JarvisMood mood) => switch (mood) {
    // Quiete = indaco, come da voce del brand: il corallo è la voce, non
    // lo stato di riposo.
    JarvisMood.idle => HudTheme.indigo,
    JarvisMood.thinking => HudTheme.violet,
    JarvisMood.alert => HudTheme.amber,
  };

  static String moodTitle(BuildContext context, JarvisMood mood) =>
      context.l10n.coreMood(mood.name, mood.name);

  /// Quanto tiene la riga di presenza sotto la sfera: 4 px d'aria, due
  /// righe da 13 px ad altezza 1,4 (scalate col testo), e 4 px perché un
  /// arrotondamento non morda la striscia di sotto.
  static double presenceHeight(TextScaler scaler) =>
      8 + 2 * scaler.scale(13) * 1.4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final presence = ref.watch(jarvisPresenceProvider);
    final powerSave = ref.watch(
      extendedSettingsProvider.select((s) => s.powerSaveEnabled),
    );
    // Brainiac gives the Core a face; off, the sphere is back.
    final face = ref.watch(
      extendedSettingsProvider.select((s) => s.brainiacGuideEnabled),
    );

    // Ferma il respiro ferma anche la reazione: a risparmio acceso il Core
    // non si ridisegna, e un livello che cambia senza ridisegno sarebbe una
    // promessa non mantenuta.
    final level = powerSave
        ? 0.0
        : ref.watch(ambientLevelProvider).valueOrNull ?? 0.0;

    // Sotto la sfera: la riga di presenza e, a orecchio aperto, la
    // striscia del sentito.
    final strip =
        ref.watch(ambientListeningProvider.select(HeardStrip.showsFor))
        ? HeardStrip.height
        : 0.0;
    final below = presenceHeight(MediaQuery.textScalerOf(context)) + strip;
    final listening =
        ref.watch(ambientListeningProvider) == AmbientState.engaged;

    return LayoutBuilder(
      builder: (context, tile) => TileFrame(
        title: moodTitle(context, presence.mood),
        leading: _MoodDot(color: moodColor(presence.mood)),
        // Un microfono aperto sta in prima fila, non in un menu: a widget
        // stretto resta la sola icona, sparire non è un'opzione.
        trailing: AmbientEar(compact: tile.maxWidth < earLabelMinWidth),
        child: LayoutBuilder(
          builder: (context, box) {
            // La sfera si misura dal widget: quel che resta dopo la riga di
            // presenza (due righe) e, a orecchio aperto, la striscia del
            // sentito, fra 48 e 240 px. Prima il bottone d'invio, poi la
            // sfera: è il bottone che serve.
            final size = min(
              box.maxWidth,
              box.maxHeight - below,
            ).clamp(48.0, 240.0);
            return Column(
              children: [
                SizedBox(
                  height: size,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // I fili passano dietro la sfera, da bordo a bordo.
                      Positioned.fill(
                        child: WaveThreads(level: level, frozen: powerSave),
                      ),
                      // Aprire il Core porta nella conversazione a tutto
                      // schermo.
                      Semantics(
                        button: true,
                        label: context.l10n.coreOpenFullChat,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => ref
                                .read(chatOverlayRequestProvider.notifier)
                                .state++,
                            child: face
                                ? BrainiacFigure(
                                    pose: brainiacPoseForMood(
                                      presence.mood.name,
                                    ),
                                    height: size,
                                    // She says the Core's line: every new
                                    // one lights her eyes, and after two
                                    // quiet minutes she curls up into the
                                    // logo until the next.
                                    mood: brainiacMoodOf(
                                      presence.mood.name,
                                      warming:
                                          presence.line ==
                                          context.l10n.jpSensors,
                                      listening: listening,
                                    ),
                                    level: level,
                                    utterance: presence.line,
                                    restAfter: const Duration(minutes: 2),
                                    motion: powerSave ? false : null,
                                  )
                                : JarvisCore(
                                    presence: presence,
                                    size: size,
                                    reduceMotion: powerSave,
                                    level: level,
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                // La frase onesta vive accanto al Core, non in un angolo.
                Text(
                  presence.line,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: Colors.white.withValues(alpha: 0.75),
                  ),
                ),
                // Cosa ha sentito, e il bottone per inviarlo, nell'altezza
                // tenuta da parte; lo scorrimento resta come rete, se il
                // testo ingrandito chiede più delle due righe previste.
                const Flexible(
                  child: SingleChildScrollView(child: HeardStrip()),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// L'umore del Core in un punto di 9 px.
class _MoodDot extends StatelessWidget {
  const _MoodDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 9,
    height: 9,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
