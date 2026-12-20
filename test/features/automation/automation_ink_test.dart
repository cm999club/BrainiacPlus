// L'aspetto comune delle automazioni (automation_ink.dart): i toni, la
// superficie delle schede, il pulsante secondario, le ore in monospace, il
// glifo di ogni stato e i chip dei tasti.
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/theme/run_tone_style.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Uno stato fatto a mano, con solo quello che conta per il glifo.
AutomationRunState _state(
  AutomationGroup group, {
  AutomationBlock? block,
  AutomationBlock? defect,
  LastRun? lastRun,
}) => AutomationRunState(
  block: block,
  defect: defect,
  nextRun: null,
  group: group,
  lastRun: lastRun,
  cron: '0 8 * * *',
  now: DateTime(2026, 11, 3, 7),
);

LastRun _last(AutomationRunOutcome outcome, {bool external = false}) =>
    LastRun(outcome: outcome, at: DateTime(2026, 11, 3, 3), external: external);

/// Il tema scuro dell'app com'è su Linux: densità compatta, niente spazio
/// per il dito. I temi dell'app si calcolano una volta, con la piattaforma
/// del primo test che li legge: qui si mette quella di Linux.
ThemeData _linuxDark() => AppTheme.darkTheme.copyWith(
  visualDensity: VisualDensity.compact,
  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// La superficie di una scheda sulla notte della pagina.
final _card = Color.alphaBlend(AutomationInk.card, HudTheme.background);

void main() {
  group('i toni', () {
    test('quelli delle pagine della macchina si prendono da lì', () {
      expect(AutomationInk.title, MachineText.primary);
      expect(AutomationInk.muted, MachineText.muted);
      expect(AutomationInk.hairline, MachineText.hairline);
      expect(AutomationInk.tabular, MachineText.tabular);
    });

    test('ogni tono del testo sta sopra 4,5:1 sulla superficie delle '
        'schede', () {
      for (final (name, ink) in [
        ('titolo', AutomationInk.title),
        ('corpo', AutomationInk.body),
        ('tenue', AutomationInk.muted),
        ('debole', AutomationInk.faint),
      ]) {
        expect(
          contrastRatio(Color.alphaBlend(ink, _card), _card),
          greaterThanOrEqualTo(wcagAaRatio),
          reason: name,
        );
      }
    });

    test('una superficie sola per le schede: il pannello della plancia al '
        '62 %', () {
      expect(AutomationInk.card, HudTheme.panel.withValues(alpha: 0.62));
    });
  });

  group('il pulsante secondario', () {
    testWidgets('parole bianche su un filo bianco; spento resta al 60 %, sul '
        'filo dei pannelli; il fuoco è l\'anello viola tenue', (tester) async {
      late ButtonStyle style;
      await tester.pumpWidget(
        MaterialApp(
          theme: _linuxDark(),
          home: Builder(
            builder: (context) {
              style = AutomationInk.secondary(context);
              return const SizedBox();
            },
          ),
        ),
      );

      Color? ink(Set<WidgetState> s) => style.foregroundColor!.resolve(s);
      BorderSide? side(Set<WidgetState> s) => style.side!.resolve(s);
      Color? veil(Set<WidgetState> s) => style.overlayColor!.resolve(s);

      expect(ink(const {}), AutomationInk.title);
      expect(style.iconColor!.resolve(const {}), AutomationInk.title);
      expect(ink(const {WidgetState.disabled}), AutomationInk.faint);
      expect(side(const {})!.color, AutomationInk.edge);
      expect(side(const {WidgetState.disabled})!.color, AutomationInk.hairline);
      expect(
        side(const {WidgetState.focused}),
        const BorderSide(color: HudTheme.violetSoft, width: 2),
      );
      expect(veil(const {}), isNull);
      // Il velo cresce dal puntatore alla pressione al fuoco.
      final alphas = [
        veil(const {WidgetState.hovered})!.a,
        veil(const {WidgetState.pressed})!.a,
        veil(const {WidgetState.focused})!.a,
      ];
      expect(alphas, [
        closeTo(0.08, 0.005),
        closeTo(0.14, 0.005),
        closeTo(0.20, 0.005),
      ]);
      expect(style.minimumSize!.resolve(const {}), const Size(40, 40));
      expect(style.visualDensity, VisualDensity.standard);
      expect(style.tapTargetSize, MaterialTapTargetSize.shrinkWrap);
      final shape = style.shape!.resolve(const {})! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(10));
      // La famiglia del tema, con la misura dell'area.
      final label = style.textStyle!.resolve(const {})!;
      expect(label.fontSize, 13);
      expect(label.fontWeight, FontWeight.w500);
    });

    testWidgets('alto 40 anche col tema compatto di Linux, che stringe i '
        'pulsanti di Material a 32', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _linuxDark(),
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton(
                      key: const ValueKey('secondario'),
                      onPressed: () {},
                      style: AutomationInk.secondary(context),
                      child: const Text('Esegui ora'),
                    ),
                    OutlinedButton(
                      key: const ValueKey('material'),
                      onPressed: () {},
                      child: const Text('Esegui ora'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('material'))).height,
        32,
        reason: 'il tema compatto, senza il secondario',
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('secondario'))).height,
        40,
      );
    });

    testWidgets('il glifo cresce col testo: 16 a 1×, 32 a 2×, una volta '
        'sola', (tester) async {
      // Prima restava a 16 accanto a parole alte 26 px.
      for (final (scale, glyph) in const [(1.0, 16.0), (2.0, 32.0)]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: _linuxDark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Center(
                child: Builder(
                  builder: (context) => OutlinedButton.icon(
                    key: const ValueKey('secondario'),
                    onPressed: () {},
                    style: AutomationInk.secondary(context),
                    icon: const Icon(AppIcons.play),
                    label: const Text('Esegui ora'),
                  ),
                ),
              ),
            ),
          ),
        );
        // Il pulsante passa al glifo la misura nuova con la transizione
        // del suo tema (200 ms): si guarda a transizione finita.
        await tester.pumpAndSettle();
        final style = tester
            .widget<ButtonStyleButton>(find.byKey(const ValueKey('secondario')))
            .style!;
        expect(style.iconSize!.resolve(const {}), glyph, reason: '×$scale');
        expect(
          tester.getSize(find.byIcon(AppIcons.play)),
          Size(glyph, glyph),
          reason: '×$scale',
        );
      }
    });

    test('le parole si leggono sulla scheda in ogni stato: anche spente, '
        'anche col velo', () {
      final probe = ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => AutomationInk.secondaryInk(s),
        ),
      );
      for (final states in const [
        <WidgetState>{},
        {WidgetState.hovered},
        {WidgetState.pressed},
        {WidgetState.focused},
        {WidgetState.disabled},
      ]) {
        final frame = AutomationInk.secondaryFrame(states);
        final floor = frame.color == null
            ? _card
            : Color.alphaBlend(frame.color!, _card);
        final ink = probe.foregroundColor!.resolve(states)!;
        expect(
          contrastRatio(Color.alphaBlend(ink, floor), floor),
          greaterThanOrEqualTo(wcagAaRatio),
          reason: '$states',
        );
      }
    });

    testWidgets('disegnato senza essere un pulsante: lo stesso filo, lo '
        'stesso velo e le stesse parole dello stile', (tester) async {
      late ButtonStyle style;
      await tester.pumpWidget(
        MaterialApp(
          theme: _linuxDark(),
          home: Builder(
            builder: (context) {
              style = AutomationInk.secondary(context);
              return const SizedBox();
            },
          ),
        ),
      );
      for (final states in const [
        <WidgetState>{},
        {WidgetState.hovered},
        {WidgetState.pressed},
        {WidgetState.focused},
        {WidgetState.disabled},
      ]) {
        final frame = AutomationInk.secondaryFrame(states);
        expect(
          frame.border,
          Border.fromBorderSide(style.side!.resolve(states)!),
          reason: '$states',
        );
        expect(
          frame.color,
          style.overlayColor!.resolve(states),
          reason: '$states',
        );
        expect(frame.borderRadius, BorderRadius.circular(10));
        expect(
          AutomationInk.secondaryInk(states),
          style.foregroundColor!.resolve(states),
          reason: '$states',
        );
      }
    });
  });

  group('i pulsanti delle domande', () {
    const ring = BorderSide(color: HudTheme.violetSoft, width: 2);

    Future<void> pumpButtons(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        theme: _linuxDark(),
        home: Scaffold(
          body: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  key: const ValueKey('rinuncia'),
                  onPressed: () {},
                  style: AutomationInk.dismiss(),
                  child: const Text('Annulla'),
                ),
                OutlinedButton(
                  key: const ValueKey('conferma'),
                  onPressed: () {},
                  style: AutomationInk.destructive(),
                  child: const Text('Elimina'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    testWidgets('chi rinuncia: parole al 75 %, angoli 10, alto 40 anche sul '
        'tema compatto, l\'anello e il velo dell\'area col fuoco', (
      tester,
    ) async {
      await pumpButtons(tester);
      final style = AutomationInk.dismiss();
      expect(style.foregroundColor!.resolve(const {}), AutomationInk.body);
      final shape = style.shape!.resolve(const {})! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(10));
      expect(style.side!.resolve(const {WidgetState.focused}), ring);
      expect(
        style.overlayColor!.resolve(const {WidgetState.focused})!.a,
        closeTo(0.20, 0.005),
      );
      expect(tester.getSize(find.byKey(const ValueKey('rinuncia'))).height, 40);
    });

    testWidgets('chi conferma un gesto che non si disfa: parole bianche, il '
        'rosso sul bordo e nel velo, mai sotto le parole', (tester) async {
      await pumpButtons(tester);
      final style = AutomationInk.destructive();
      for (final states in const [
        <WidgetState>{},
        {WidgetState.hovered},
        {WidgetState.pressed},
        {WidgetState.focused},
      ]) {
        expect(
          style.foregroundColor!.resolve(states),
          AutomationInk.title,
          reason: '$states',
        );
        final fill = style.backgroundColor?.resolve(states);
        expect(fill == null || fill.a == 0, isTrue, reason: '$states');
      }
      expect(
        style.side!.resolve(const {}),
        const BorderSide(color: HudTheme.danger, width: 1.5),
      );
      expect(style.side!.resolve(const {WidgetState.focused}), ring);
      // Il velo nel rosso del bordo; col fuoco quello bianco dell'area.
      final hover = style.overlayColor!.resolve(const {WidgetState.hovered})!;
      expect(hover.withValues(alpha: 1), HudTheme.danger);
      expect(hover.a, closeTo(0.08, 0.005));
      expect(
        style.overlayColor!.resolve(const {WidgetState.pressed})!.a,
        closeTo(0.10, 0.005),
      );
      expect(
        style.overlayColor!.resolve(const {WidgetState.focused}),
        Colors.white.withValues(alpha: 0.20),
      );
      final shape = style.shape!.resolve(const {})! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(10));
      expect(tester.getSize(find.byKey(const ValueKey('conferma'))).height, 40);
      // Le parole sulla notte delle domande.
      const night = HudTheme.background;
      expect(
        contrastRatio(Color.alphaBlend(AutomationInk.title, night), night),
        greaterThanOrEqualTo(wcagAaRatio),
      );
    });
  });

  group('il glifo di ogni stato', () {
    /// [look] com'è: il nome, il glifo e il tono.
    void expectLook(
      AutomationLook look,
      String name,
      IconData icon,
      Color? tone,
    ) {
      expect(look.name, name);
      expect(look.icon, icon, reason: name);
      expect(look.tone, tone, reason: name);
    }

    test('senza stato: il triangolo ambra, non si sa se partirà', () {
      expectLook(
        automationStateLook(null),
        'defect',
        AppIcons.triangleAlert,
        HudTheme.amber,
      );
    });

    test('al lavoro vince su tutto il resto: anche ferma, in pausa o da '
        'sistemare. In coda la clessidra, come nello storico', () {
      for (final state in [
        _state(AutomationGroup.active),
        _state(AutomationGroup.active, block: AutomationBlock.autonomy),
        _state(AutomationGroup.paused, block: AutomationBlock.paused),
        _state(AutomationGroup.needsFix, defect: AutomationBlock.noInstruction),
        // In coda, o appena partita, prima che il suo log ci sia.
        _state(
          AutomationGroup.active,
          lastRun: _last(AutomationRunOutcome.queued),
        ),
        _state(
          AutomationGroup.active,
          lastRun: _last(AutomationRunOutcome.completed),
        ),
      ]) {
        // Prima il cronometro: nello storico vuol dire una durata.
        expectLook(
          automationStateLook(state, busy: true),
          'queued',
          AppIcons.hourglass,
          HudTheme.violetSoft,
        );
      }
    });

    test('in corso: «working», la piastrella che gira', () {
      for (final state in [
        _state(
          AutomationGroup.active,
          lastRun: _last(AutomationRunOutcome.running),
        ),
        _state(
          AutomationGroup.paused,
          block: AutomationBlock.paused,
          lastRun: _last(AutomationRunOutcome.running),
        ),
      ]) {
        expectLook(
          automationStateLook(state, busy: true),
          'working',
          AppIcons.hourglass,
          HudTheme.violetSoft,
        );
      }
      // Senza [busy] conta il suo gruppo: la piastrella gira solo mentre il
      // compito è vivo, e lo dice chi la disegna.
      expect(
        automationStateLook(
          _state(
            AutomationGroup.active,
            lastRun: _last(AutomationRunOutcome.running),
          ),
        ).name,
        'scheduled',
      );
    });

    test(
      'ferma: il glifo dell\'accensione, ambra; lo stesso dell\'intestazione '
      'e del banner',
      () {
        expect(kStoppedLook.name, 'stopped');
        expect(kStoppedLook.icon, AppIcons.power);
        expect(kStoppedLook.tone, HudTheme.amber);
        for (final state in [
          _state(AutomationGroup.active, block: AutomationBlock.autonomy),
          _state(AutomationGroup.active, block: AutomationBlock.switchedOff),
          _state(AutomationGroup.active, block: AutomationBlock.featureOff),
          _state(AutomationGroup.manual, block: AutomationBlock.featureOff),
        ]) {
          expect(automationStopped(state), isTrue, reason: '$state');
          expect(automationStateLook(state), kStoppedLook);
        }
      },
    );

    test('ferma è solo chi partirebbe: a mano, in pausa o da sistemare no', () {
      expect(
        automationStopped(
          _state(AutomationGroup.manual, block: AutomationBlock.manualOnly),
        ),
        isFalse,
      );
      expect(
        automationStopped(
          _state(AutomationGroup.paused, block: AutomationBlock.featureOff),
        ),
        isFalse,
      );
      expect(
        automationStopped(
          _state(
            AutomationGroup.needsFix,
            block: AutomationBlock.autonomy,
            defect: AutomationBlock.noInstruction,
          ),
        ),
        isFalse,
      );
      expect(automationStopped(_state(AutomationGroup.active)), isFalse);
    });

    test('da sistemare, un difetto suo: il triangolo ambra, anche con '
        'un\'ultima fallita', () {
      for (final defect in [
        AutomationBlock.noInstruction,
        AutomationBlock.invalidSchedule,
      ]) {
        expectLook(
          automationStateLook(
            _state(
              AutomationGroup.needsFix,
              defect: defect,
              lastRun: _last(AutomationRunOutcome.failed),
            ),
          ),
          'defect',
          AppIcons.triangleAlert,
          HudTheme.amber,
        );
      }
    });

    test('da sistemare, bloccata dal controllo: il segno dello storico per '
        'chi chiede attenzione', () {
      final attention = RunToneStyle.of(RunTone.attention);
      expectLook(
        automationStateLook(
          _state(
            AutomationGroup.needsFix,
            lastRun: _last(AutomationRunOutcome.blocked),
          ),
        ),
        'blocked',
        attention.icon,
        attention.color,
      );
    });

    test('da sistemare, fallita da fuori: la spina staccata, senza tono', () {
      expectLook(
        automationStateLook(
          _state(
            AutomationGroup.needsFix,
            lastRun: _last(AutomationRunOutcome.failed, external: true),
          ),
        ),
        'external',
        RunToneStyle.of(RunTone.external).icon,
        null,
      );
      expect(RunToneStyle.of(RunTone.external).icon, AppIcons.unplug);
    });

    test('da sistemare, fallita: la croce rossa dello storico', () {
      // La stessa di `RunToneStyle`, che lo storico mette accanto alla
      // stessa esecuzione: prima qui era la croce cerchiata.
      final failed = RunToneStyle.of(RunTone.failed);
      expectLook(
        automationStateLook(
          _state(
            AutomationGroup.needsFix,
            lastRun: _last(AutomationRunOutcome.failed),
          ),
        ),
        'failed',
        failed.icon,
        failed.color,
      );
      expect(failed.icon, AppIcons.close);
      expect(failed.color, HudTheme.danger);
    });

    test('in pausa, a mano e pianificata', () {
      expectLook(
        automationStateLook(
          _state(
            AutomationGroup.paused,
            block: AutomationBlock.paused,
            defect: AutomationBlock.noInstruction,
          ),
        ),
        'paused',
        AppIcons.circlePause,
        HudTheme.indigo,
      );
      expectLook(
        automationStateLook(
          _state(AutomationGroup.manual, block: AutomationBlock.manualOnly),
        ),
        'manual',
        AppIcons.circlePlay,
        null,
      );
      expectLook(
        automationStateLook(_state(AutomationGroup.active)),
        'scheduled',
        AppIcons.scheduledWork,
        HudTheme.accent,
      );
    });
  });

  group('la piastrella dello stato', () {
    Future<void> pumpTile(WidgetTester tester, Widget tile) =>
        tester.pumpWidget(
          MaterialApp(
            theme: _linuxDark(),
            home: Scaffold(body: Center(child: tile)),
          ),
        );

    BoxDecoration boxOf(WidgetTester tester, String key) =>
        tester.widget<Container>(find.byKey(ValueKey(key))).decoration!
            as BoxDecoration;

    testWidgets('col tono: il glifo nel tono, su un fondo all\'8 % e un bordo '
        'al 28 %; 36 px, raggio 10, il glifo a metà', (tester) async {
      await pumpTile(
        tester,
        AutomationStateTile(look: automationStateLook(null)),
      );

      final tile = find.byKey(const ValueKey('auto.row.tile.defect'));
      expect(tester.getSize(tile), const Size(36, 36));
      final box = boxOf(tester, 'auto.row.tile.defect');
      expect(
        box.color,
        HudTheme.amber.withValues(alpha: AutomationInk.tileTint),
      );
      expect(
        (box.border! as Border).top.color,
        HudTheme.amber.withValues(alpha: 0.28),
      );
      expect(box.borderRadius, BorderRadius.circular(10));
      final glyph = tester.widget<Icon>(
        find.descendant(of: tile, matching: find.byType(Icon)),
      );
      expect(glyph.icon, AppIcons.triangleAlert);
      expect(glyph.size, 18);
      expect(glyph.color, HudTheme.amber);
      // Il glifo non si legge: le parole della riga dicono lo stato.
      expect(
        find.ancestor(of: tile, matching: find.byType(ExcludeSemantics)),
        findsWidgets,
      );
    });

    testWidgets('senza tono: fondo e bordo bianchi, il glifo tenue', (
      tester,
    ) async {
      await pumpTile(
        tester,
        const AutomationStateTile(
          look: (name: 'manual', icon: AppIcons.circlePlay, tone: null),
        ),
      );

      final box = boxOf(tester, 'auto.row.tile.manual');
      expect(box.color, Colors.white.withValues(alpha: 0.06));
      expect(
        (box.border! as Border).top.color,
        Colors.white.withValues(alpha: 0.12),
      );
      expect(
        tester.widget<Icon>(find.byIcon(AppIcons.circlePlay)).color,
        AutomationInk.muted,
      );
    });

    testWidgets('in corso gira lo spinner viola tenue; fermo, l\'anello a tre '
        'quarti dello storico', (tester) async {
      final working = automationStateLook(
        _state(
          AutomationGroup.active,
          lastRun: _last(AutomationRunOutcome.running),
        ),
        busy: true,
      );
      await pumpTile(tester, AutomationStateTile(look: working));
      expect(find.byKey(const ValueKey('auto.row.tile.working')), findsOne);
      final spinner = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.working.spinner')),
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(spinner.color, HudTheme.violetSoft);
      expect(spinner.strokeWidth, 2);
      expect(spinner.value, isNull);
      expect(
        tester.getSize(find.byKey(const ValueKey('auto.row.working.spinner'))),
        const Size(16, 16),
      );
      expect(
        find.byKey(const ValueKey('auto.row.working.still')),
        findsNothing,
      );

      await pumpTile(tester, AutomationStateTile(look: working, still: true));
      expect(
        find.byKey(const ValueKey('auto.row.working.spinner')),
        findsNothing,
      );
      // Prima, fermo, era il cronometro: nello storico vuol dire una durata.
      final still = find.byKey(const ValueKey('auto.row.working.still'));
      expect(tester.getSize(still), const Size(16, 16));
      final ring = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: still,
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(ring.value, 0.75);
      expect(ring.strokeWidth, 2);
      expect(ring.color, HudTheme.violetSoft);
      expect(find.byIcon(AppIcons.timer), findsNothing);
    });

    testWidgets('in coda la clessidra, che non gira mai: né col movimento né '
        'senza', (tester) async {
      final queued = automationStateLook(
        _state(AutomationGroup.active),
        busy: true,
      );
      for (final still in [false, true]) {
        await pumpTile(tester, AutomationStateTile(look: queued, still: still));
        final tile = find.byKey(const ValueKey('auto.row.tile.queued'));
        expect(tile, findsOneWidget, reason: 'still: $still');
        final glyph = tester.widget<Icon>(
          find.descendant(of: tile, matching: find.byType(Icon)),
        );
        expect(glyph.icon, AppIcons.hourglass);
        expect(glyph.color, HudTheme.violetSoft);
        expect(
          find.byType(CircularProgressIndicator),
          findsNothing,
          reason: 'still: $still',
        );
      }
    });

    testWidgets('cresce col testo fino a una volta e mezza: 36 a 1×, 54 da '
        '1,5× in su, il glifo sempre a metà', (tester) async {
      Future<void> pumpScaled(double scale, Widget tile) => tester.pumpWidget(
        MaterialApp(
          theme: _linuxDark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(body: Center(child: tile)),
        ),
      );

      for (final (scale, side) in const [
        (1.0, 36.0),
        (1.25, 45.0),
        (1.5, 54.0),
        (2.0, 54.0),
        (3.0, 54.0),
      ]) {
        await pumpScaled(scale, AutomationStateTile(look: kStoppedLook));
        final tile = find.byKey(const ValueKey('auto.row.tile.stopped'));
        expect(tester.getSize(tile), Size(side, side), reason: '×$scale');
        expect(
          tester.getSize(
            find.descendant(of: tile, matching: find.byIcon(AppIcons.power)),
          ),
          Size(side / 2, side / 2),
          reason: '×$scale',
        );
      }

      // Lo spinner e l'anello col glifo: metà meno 2.
      final working = automationStateLook(
        _state(
          AutomationGroup.active,
          lastRun: _last(AutomationRunOutcome.running),
        ),
        busy: true,
      );
      await pumpScaled(2, AutomationStateTile(look: working));
      expect(
        tester.getSize(find.byKey(const ValueKey('auto.row.working.spinner'))),
        const Size(25, 25),
      );
      await pumpScaled(2, AutomationStateTile(look: working, still: true));
      expect(
        tester.getSize(find.byKey(const ValueKey('auto.row.working.still'))),
        const Size(25, 25),
      );
    });

    testWidgets('un\'altra misura e un\'altra chiave, per chi la disegna '
        'altrove', (tester) async {
      await pumpTile(
        tester,
        AutomationStateTile(
          look: kStoppedLook,
          size: 28,
          keyPrefix: 'auto.prova.tile',
        ),
      );

      final tile = find.byKey(const ValueKey('auto.prova.tile.stopped'));
      expect(tester.getSize(tile), const Size(28, 28));
      final glyph = tester.widget<Icon>(
        find.descendant(of: tile, matching: find.byType(Icon)),
      );
      expect(glyph.size, 14);
      expect(glyph.icon, AppIcons.power);
    });
  });

  group('il chip dei tasti', () {
    testWidgets('monospace 12 a cifre tabellari, tenue, su un fondo bianco al '
        '6 % con raggio 6', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: _linuxDark(),
          home: const Scaffold(
            body: Center(
              child: AutomationKeyChip(
                'Ctrl+Invio',
                key: ValueKey('auto.prova.chip'),
              ),
            ),
          ),
        ),
      );

      final chip = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const ValueKey('auto.prova.chip')),
          matching: find.byType(Container),
        ),
      );
      final box = chip.decoration! as BoxDecoration;
      expect(box.color, Colors.white.withValues(alpha: 0.06));
      expect(box.borderRadius, BorderRadius.circular(6));
      expect(
        chip.padding,
        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      );
      final style = tester.widget<Text>(find.text('Ctrl+Invio')).style!;
      expect(style.fontFamily, 'monospace');
      expect(style.fontSize, 12);
      expect(style.fontFeatures, AutomationInk.tabular);
      expect(style.color, AutomationInk.muted);
    });

    test('i tasti si leggono sul menu e sulla scheda, col fondo del chip', () {
      for (final (name, floor) in [
        ('menu', HudTheme.panel),
        ('scheda', _card),
      ]) {
        final chip = Color.alphaBlend(
          Colors.white.withValues(alpha: 0.06),
          floor,
        );
        expect(
          contrastRatio(Color.alphaBlend(AutomationInk.muted, chip), chip),
          greaterThanOrEqualTo(wcagAaRatio),
          reason: name,
        );
      }
    });
  });

  group('le ore', () {
    test('in monospace a cifre tabellari, mezzo punto più piccole; il resto '
        'nel carattere della frase', () {
      const base = TextStyle(fontSize: 13);
      final span = timedSpan(
        'Ogni giorno alle 08:00 · prossima oggi alle 08:00',
        base,
      );
      final parts = span.children!.cast<TextSpan>();
      expect(parts.map((p) => p.text), [
        'Ogni giorno alle ',
        '08:00',
        ' · prossima oggi alle ',
        '08:00',
      ]);
      expect(parts[0].style, isNull);
      expect(parts[1].style?.fontFamily, 'monospace');
      expect(parts[1].style?.fontSize, 12.5);
      expect(parts[1].style?.fontFeatures, AutomationInk.tabular);
      expect(span.style, base);
      expect(
        span.toPlainText(),
        'Ogni giorno alle 08:00 · prossima oggi alle 08:00',
      );

      // Il chip dei modelli scrive a 12,5: le ore a 12.
      final chip = timedSpan(
        'Ogni venerdì alle 18:00',
        const TextStyle(fontSize: 12.5),
      );
      expect((chip.children!.last as TextSpan).style?.fontSize, 12);
    });

    test('senza ore il testo resta com\'è', () {
      final span = timedSpan('Solo a mano', const TextStyle(fontSize: 13));
      expect(span.toPlainText(), 'Solo a mano');
      expect(span.children!.single.style, isNull);
    });
  });

  group('i menu: la scelta di adesso e il fuoco', () {
    testWidgets('il tema dei menu toglie il velo del fuoco e abbassa la fascia '
        'della scelta di adesso all\'8 %', (tester) async {
      late ThemeData menu;
      await tester.pumpWidget(
        MaterialApp(
          home: Theme(
            data: AppTheme.darkTheme,
            child: Builder(
              builder: (context) => automationMenuTheme(
                context,
                child: Builder(
                  builder: (inner) {
                    menu = Theme.of(inner);
                    return const SizedBox();
                  },
                ),
              ),
            ),
          ),
        ),
      );

      expect(menu.focusColor.a, 0);
      // Prima era quella di Material, 0x40CCCCCC: un velo chiaro al 25 %.
      expect(menu.highlightColor.a, lessThanOrEqualTo(0.08 + 1e-6));
    });

    testWidgets('la voce col fuoco che è anche la scelta di adesso: l\'anello '
        'resta sopra 3:1 e le parole al 60 % sopra 4,5:1, anche sotto il '
        'puntatore', (tester) async {
      // «Su quale progetto» aperto dalla tastiera dà il fuoco proprio alla
      // scelta di adesso, che Material stende sulla sua fascia: al 25 %
      // l'anello scendeva a 2,8:1 e la cartella a 4:1.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: HudTheme.background,
            body: Builder(
              builder: (context) => automationMenuTheme(
                context,
                child: Builder(
                  builder: (anchor) => Center(
                    child: TextButton(
                      onPressed: () => showMenu<String>(
                        context: anchor,
                        position: const RelativeRect.fromLTRB(
                          200,
                          200,
                          200,
                          200,
                        ),
                        initialValue: 'b',
                        color: HudTheme.panel,
                        items: [
                          for (final value in const ['a', 'b', 'c'])
                            PopupMenuItem<String>(
                              value: value,
                              child: AutomationMenuItemFace(
                                key: ValueKey('face.$value'),
                                child: Text(value),
                              ),
                            ),
                        ],
                      ),
                      child: const Text('apri'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();

      final face = tester.element(find.byKey(const ValueKey('face.b')));
      Focus.maybeOf(face)!.requestFocus();
      await tester.pump();
      expect(Focus.of(face).hasFocus, isTrue);

      // Il fondo sotto la voce: il pannello del menu e, sopra, ogni fascia
      // che Material ci stende (quella della scelta di adesso).
      final bands = <Color>[];
      face.visitAncestorElements((element) {
        final widget = element.widget;
        if (widget is ColoredBox && widget.color.a > 0) bands.add(widget.color);
        return true;
      });
      expect(bands, isNotEmpty, reason: 'la scelta di adesso ha la sua fascia');
      var under = HudTheme.panel;
      for (final band in bands.reversed) {
        under = Color.alphaBlend(band, under);
      }
      final hover = Theme.of(face).hoverColor;
      for (final (name, floor) in [
        ('a riposo', under),
        ('sotto il puntatore', Color.alphaBlend(hover, under)),
      ]) {
        expect(
          contrastRatio(HudTheme.violetSoft, floor),
          greaterThanOrEqualTo(3.0),
          reason: 'l\'anello, $name',
        );
        expect(
          contrastRatio(
            Color.alphaBlend(Colors.white.withValues(alpha: 0.60), floor),
            floor,
          ),
          greaterThanOrEqualTo(wcagAaRatio),
          reason: 'le parole al 60 %, $name',
        );
      }
    });
  });
}
