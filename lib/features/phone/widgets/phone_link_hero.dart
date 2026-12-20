import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../phone_session_client.dart' show LinkRoute;

/// Lo stato del collegamento col computer, in cima alla Voce: connesso o no,
/// e il motivo quando non lo è. Solo presentazione: lo stato arriva da fuori,
/// così si prova senza la sessione.
class PhoneLinkHero extends StatefulWidget {
  /// Il computer risponde.
  final bool connected;

  /// Un tentativo è in corso.
  final bool connecting;

  /// Il nome del computer, se il collegamento lo sa.
  final String? computerName;

  /// Perché non è collegato, detto per una persona.
  final String? reason;

  /// Riprova adesso (solo quando non si sta già provando).
  final VoidCallback? onRetry;

  /// Per un telefono mai abbinato: inquadra il QR del computer. Dice anche
  /// la causa vera, che non è il computer spento.
  final VoidCallback? onScan;

  /// Per un telefono già abbinato che non arriva al computer: un QR nuovo
  /// (il computer ha cambiato indirizzo, o il suo invito è stato rifatto).
  /// Sta sotto al motivo, accanto a «Riprova», mai al suo posto.
  final VoidCallback? onRescan;

  /// La strada che sta provando (con [connecting]) o quella della sessione
  /// aperta (con [connected]).
  final LinkRoute? route;

  /// Le strade del giro, nell'ordine: diventano i passi sotto il titolo.
  final List<LinkRoute> routes;

  /// Quando riprova da solo: fra un giro e l'altro non è «non collegato»
  /// per sempre, è «riprovo tra poco».
  final DateTime? retryAt;

  /// Collegato, e sta ancora prendendo i dati del computer.
  final bool syncing;

  /// Collegato, e una lettura dei dati è in corso adesso.
  final bool refreshing;

  /// L'ora «adesso», sostituibile nei test.
  final DateTime Function() now;

  const PhoneLinkHero({
    super.key,
    required this.connected,
    this.connecting = false,
    this.computerName,
    this.reason,
    this.onRetry,
    this.onScan,
    this.onRescan,
    this.route,
    this.routes = const [],
    this.retryAt,
    this.syncing = false,
    this.refreshing = false,
    this.now = DateTime.now,
  });

  @override
  State<PhoneLinkHero> createState() => _PhoneLinkHeroState();
}

/// Il nome breve di una strada, per i passi e per «via …».
String linkRouteLabel(LinkRoute route, AppLocalizations t) => switch (route) {
  LinkRoute.home || LinkRoute.localName => t.plhChipHome,
  LinkRoute.tailnet => t.plhChipTailnet,
  LinkRoute.direct => t.plhChipDirect,
  LinkRoute.relay => t.plhChipRelay,
};

/// Che cosa sta provando, detto per una persona.
String linkRouteTrying(LinkRoute route, AppLocalizations t) => switch (route) {
  LinkRoute.home => t.plhTryHome,
  LinkRoute.localName => t.plhTryLocal,
  LinkRoute.tailnet => t.plhTryTailnet,
  LinkRoute.direct => t.plhTryDirect,
  LinkRoute.relay => t.plhTryRelay,
};

class _PhoneLinkHeroState extends State<PhoneLinkHero> {
  Timer? _tick;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTick();
  }

  @override
  void didUpdateWidget(PhoneLinkHero old) {
    super.didUpdateWidget(old);
    _syncTick();
  }

  /// Il conto alla rovescia scende da solo solo dove le animazioni girano:
  /// nei test e con «Rimuovi animazioni» il numero resta quello del disegno.
  void _syncTick() {
    final wants =
        widget.retryAt != null && !widget.connected && cosmicMotion(context);
    if (wants && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!wants) {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final t = context.l10n;
    final connected = w.connected;
    final connecting = w.connecting;
    final computerName = w.computerName;
    final reason = w.reason;
    final onScan = w.onScan;
    final onRetry = w.onRetry;
    final onRescan = w.onRescan;
    // Fra un giro e l'altro: ambra, «riprovo tra N s», non il rosso di un
    // collegamento perso per sempre.
    final waiting = !connected && !connecting && w.retryAt != null;
    final seconds = waiting
        ? (w.retryAt!.difference(w.now()).inMilliseconds / 1000).ceil()
        : 0;
    final viaRoute = connected && w.route != null
        ? linkRouteLabel(w.route!, t)
        : null;
    final (color, title, detail) = connected
        ? (
            HudTheme.ok,
            t.plhConnected,
            w.syncing
                ? t.plhSyncing
                : computerName == null
                ? (viaRoute == null ? t.plhSession : t.plhSessionVia(viaRoute))
                : viaRoute == null
                ? t.plhWith(computerName)
                : t.plhWithVia(computerName, viaRoute),
          )
        : connecting
        ? (
            HudTheme.amber,
            t.plhConnecting,
            w.route == null ? t.plhTrying : linkRouteTrying(w.route!, t),
          )
        : waiting
        ? (
            HudTheme.amber,
            t.plhNotYet,
            [
              ?reason,
              seconds > 0 ? t.plhRetryIn(seconds) : t.plhRetrySoon,
            ].join(' '),
          )
        : (
            HudTheme.danger,
            t.plhNotConnected,
            reason ?? (onScan != null ? t.plhScan : t.plhCheckOpen),
          );
    final scanAction = !connected && !connecting && onScan != null;
    final retryAction =
        !scanAction && !connected && !connecting && onRetry != null;
    final rescanAction =
        !scanAction && !connected && !connecting && onRescan != null;
    final motion = cosmicMotion(context);
    // Una barra che scorre mentre lavora: collegarsi e sincronizzare.
    final busy = connecting || (connected && w.syncing);
    final steps = !connected && w.routes.isNotEmpty
        ? _RouteSteps(
            routes: w.routes,
            current: connecting ? w.route : null,
            color: color,
          )
        : null;
    final textColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Il titolo e il motivo sono un annuncio solo, e il «Riprova» o il
        // «Inquadra il QR» restano pulsanti a sé.
        Semantics(
          liveRegion: true,
          label: '$title. $detail',
          excludeSemantics: true,
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: color,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                style: TextStyle(
                  color: hudMuted(context, 0.85),
                  fontSize: 13.5,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        if (steps != null) ...[const SizedBox(height: 10), steps],
        if (busy) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              key: const ValueKey('phone.link.hero.progress'),
              // Ferma dove le animazioni non girano: nei test una barra
              // infinita non lascerebbe mai finire i frame.
              value: motion ? null : 0.35,
              minHeight: 3,
              color: color,
              backgroundColor: color.withValues(alpha: 0.15),
            ),
          ),
        ],
        // Con l'azione sotto il testo, la colonna resta larga: a testo grande
        // il pulsante accanto la stringeva e spezzava le parole.
        if (scanAction) ...[
          const SizedBox(height: 12),
          NeonButton(
            key: const ValueKey('phone.link.hero.scan'),
            label: context.l10n.plhScanQr,
            icon: Icons.qr_code_scanner,
            onPressed: onScan,
          ),
        ],
        if (rescanAction) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('phone.link.hero.rescan'),
            onPressed: onRescan,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(64, 44),
              foregroundColor: Neon.peach,
              side: BorderSide(color: Neon.orange.withValues(alpha: 0.6)),
            ),
            icon: const Icon(Icons.qr_code_scanner, size: 18),
            label: Text(context.l10n.plhRescanQr),
          ),
        ],
      ],
    );
    return Padding(
      key: const ValueKey('phone.link.hero'),
      padding: const EdgeInsets.only(bottom: 14),
      // Vetro sopra le stelle, con l'alone del colore dello stato.
      child: NeonGlass(
        glow: color,
        border: color.withValues(alpha: 0.5),
        fill: 0.08,
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _Dot(color: color, pulsing: busy || waiting),
            ),
            const SizedBox(width: 12),
            Expanded(child: textColumn),
            if (connected && (w.refreshing || w.syncing))
              Padding(
                padding: const EdgeInsets.only(top: 2, left: 8),
                child: _SyncGlyph(color: color, spinning: motion),
              ),
            if (retryAction)
              TextButton(
                key: const ValueKey('phone.link.hero.retry'),
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  minimumSize: const Size(64, 48),
                  foregroundColor: color,
                ),
                child: Text(context.l10n.commonRetry),
              ),
          ],
        ),
      ),
    );
  }
}

/// Il punto di stato. Quando si sta collegando, respira piano: un segnale che
/// qualcosa sta succedendo, non un allarme.
class _Dot extends StatefulWidget {
  final Color color;
  final bool pulsing;

  const _Dot({required this.color, required this.pulsing});

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    lowerBound: 0.35,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Dot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  // Respira avanti e indietro finché lavora; prima faceva un giro solo.
  void _sync() {
    if (widget.pulsing && cosmicMotion(context)) {
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    } else {
      _breath.stop();
      _breath.value = 1;
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    final dot = Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 8),
        ],
      ),
    );
    if (!widget.pulsing) return dot;
    return FadeTransition(opacity: _breath, child: dot);
  }
}

/// I passi del giro: le strade che prova, quella di adesso accesa.
class _RouteSteps extends StatelessWidget {
  final List<LinkRoute> routes;
  final LinkRoute? current;
  final Color color;

  const _RouteSteps({required this.routes, this.current, required this.color});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    // Casa e nome di casa sono la stessa strada per chi legge.
    final labels = <String>[];
    for (final r in routes) {
      final l = linkRouteLabel(r, t);
      if (!labels.contains(l)) labels.add(l);
    }
    final now = current == null ? null : linkRouteLabel(current!, t);
    return Wrap(
      key: const ValueKey('phone.link.hero.steps'),
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final l in labels)
          Container(
            key: ValueKey('phone.link.hero.step.$l'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: l == now
                  ? color.withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: l == now
                    ? color.withValues(alpha: 0.8)
                    : Colors.white.withValues(alpha: 0.15),
              ),
            ),
            child: Text(
              l,
              style: TextStyle(
                color: l == now ? Colors.white : hudMuted(context, 0.75),
                fontSize: 12.5,
                fontWeight: l == now ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
      ],
    );
  }
}

/// Il segno della sincronizzazione: due frecce che girano mentre il
/// telefono prende i dati del computer.
class _SyncGlyph extends StatefulWidget {
  final Color color;
  final bool spinning;

  const _SyncGlyph({required this.color, required this.spinning});

  @override
  State<_SyncGlyph> createState() => _SyncGlyphState();
}

class _SyncGlyphState extends State<_SyncGlyph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.spinning) _turn.repeat();
  }

  @override
  void didUpdateWidget(_SyncGlyph old) {
    super.didUpdateWidget(old);
    if (widget.spinning && !_turn.isAnimating) _turn.repeat();
    if (!widget.spinning) _turn.stop();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    key: const ValueKey('phone.link.hero.sync'),
    label: context.l10n.plhRefreshing,
    child: RotationTransition(
      turns: _turn,
      child: Icon(Icons.sync, size: 20, color: widget.color),
    ),
  );
}
