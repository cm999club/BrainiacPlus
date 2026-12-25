import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../phone_session_client.dart';
import 'phone_new_project_idea.dart';
import 'phone_new_project_making.dart';
import 'phone_new_project_pick.dart';
import 'phone_project_gallery.dart';
import 'phone_session_providers.dart';
import 'phone_uploads.dart';
import 'phone_welcome_screen.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Nuovo progetto» dal telefono: cosa vuoi creare, due domande, e il
/// computer lo crea nella prima cartella dei progetti. La stessa galleria del
/// computer; torna il progetto creato, o niente.
class PhoneNewProjectScreen extends ConsumerStatefulWidget {
  const PhoneNewProjectScreen({super.key});

  @override
  ConsumerState<PhoneNewProjectScreen> createState() =>
      _PhoneNewProjectScreenState();
}

enum _Step { pick, idea, making, made }

class _PhoneNewProjectScreenState extends ConsumerState<PhoneNewProjectScreen> {
  PhoneGallery? _gallery;

  /// Perché la galleria non c'è.
  String? _galleryError;

  /// Le parole scritte nella ricerca, e quello che la persona ha deciso.
  var _words = '';
  var _idea = const PhoneIdea();
  PhoneGalleryItem? _item;

  StreamSubscription<PhoneCreation>? _following;
  PhoneCreation? _creation;
  String? _error;
  var _asking = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadGallery);
  }

  @override
  void dispose() {
    // Il computer va avanti: il progetto si ritrova nell'elenco.
    _following?.cancel();
    super.dispose();
  }

  _Step get _step => switch (_creation) {
    PhoneCreationRunning() => _Step.making,
    PhoneCreationDone() => _Step.made,
    _ => _item == null ? _Step.pick : _Step.idea,
  };

  Future<void> _loadGallery() async {
    if (_galleryError != null) setState(() => _galleryError = null);
    try {
      final raw = await ref
          .read(phoneSessionClientProvider)
          .call('project.recipes');
      if (mounted) setState(() => _gallery = PhoneGallery.fromJson(raw));
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _galleryError = e.code == 'unknownMethod'
            ? context.l10n.pnpOldDesktop
            : e.reason;
      });
    }
  }

  void _pick(PhoneGalleryItem item, String words) {
    if (item.locked) {
      unawaited(_explainLock(item, words));
      return;
    }
    setState(() {
      // Le parole della ricerca sono già la descrizione, finché non se ne
      // scrive una.
      final said = _idea.description.trim();
      if (said.isEmpty || said == _words) {
        _idea = _idea.copyWith(description: words);
      }
      _words = words;
      _item = item;
      _error = null;
    });
  }

  /// Cosa manca per creare [item], e «Riprova» appena è acceso.
  Future<void> _explainLock(PhoneGalleryItem item, String words) async {
    final again = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Neon.deep,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _LockSheet(what: item.outcome.labelIn(context.l10n)),
    );
    if (again != true || !mounted) return;
    await _loadGallery();
    if (!mounted) return;
    final now = _gallery?.of(item.outcome);
    if (now == null || now.locked) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.pnpStillLocked)));
      return;
    }
    _pick(now, words);
  }

  void _create() {
    final item = _item;
    if (item == null || _creation is PhoneCreationRunning) return;
    FocusScope.of(context).unfocus();
    final request = _idea.request(
      item,
      proposed: phoneProposedName(context.l10n, item.outcome, _idea),
    );
    setState(() {
      _error = null;
      _creation = const PhoneCreationRunning();
    });
    _following?.cancel();
    _following = createOnComputer(
      ref.read(phoneSessionClientProvider),
      request,
    ).listen(_onCreation);
  }

  void _onCreation(PhoneCreation state) {
    if (!mounted) return;
    if (state is PhoneCreationDone && _idea.files.isNotEmpty) {
      ref
          .read(phoneUploadsProvider.notifier)
          .add(state.path, state.name, _idea.files);
    }
    setState(() {
      _creation = state;
      if (state is PhoneCreationFailed) {
        _error = state.reason ?? context.l10n.pnpLost;
      }
    });
  }

  /// La prima richiesta all'assistente: chat nuova del progetto, e ci si entra.
  Future<void> _ask(PhoneCreationDone made, String request) async {
    if (_asking) return;
    setState(() => _asking = true);
    final t = context.l10n;
    final client = ref.read(phoneSessionClientProvider);
    try {
      final chat = await client.call('chat.new', {'project': made.path});
      final id = chat['sessionId']?.toString() ?? '';
      if (id.isEmpty) throw PhoneApiException('refused', t.pscUnreachable);
      await client.call('chat.send', {
        'project': made.path,
        'sessionId': id,
        'text': request,
      });
      if (!mounted) return;
      _leave(made, chat: (id: id, title: chat['title']?.toString() ?? request));
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      setState(() => _asking = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.reason)));
    }
  }

  void _leave(PhoneCreationDone made, {({String id, String title})? chat}) =>
      Navigator.of(context).pop<PhoneCreatedProject>((
        path: made.path,
        name: made.name,
        chat: chat,
      ));

  void _back() {
    if (_step == _Step.idea) {
      setState(() {
        _item = null;
        _creation = null;
        _error = null;
      });
    } else if (_creation case final PhoneCreationDone made) {
      _leave(made);
    } else {
      Navigator.of(context).pop();
    }
  }

  void _showPowers() {
    Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => const PhoneWelcomeScreen(powersOnly: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = ref.watch(phoneLinkProvider.select((s) => s.connected));
    ref.listen(phoneLinkProvider.select((s) => s.connected), (was, up) {
      if (up && was != true && _gallery == null) _loadGallery();
    });
    final step = _step;
    return PopScope(
      canPop: step == _Step.pick || step == _Step.making,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: Neon.night,
        body: CosmicBackdrop(
          focus: Alignment(step == _Step.pick ? 0.6 : -0.6, -1),
          seed: 5,
          child: SafeArea(
            child: Column(
              children: [
                _topBar(step),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    switchInCurve: Curves.easeOutCubic,
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(
                          begin: const Offset(0.06, 0),
                          end: Offset.zero,
                        ).animate(a),
                        child: child,
                      ),
                    ),
                    child: KeyedSubtree(
                      key: ValueKey(step),
                      child: _body(step, connected),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(_Step step, bool connected) {
    switch (step) {
      case _Step.pick:
        if (_galleryError case final error?) return _noGallery(error);
        return PhonePickStep(gallery: _gallery, words: _words, onPick: _pick);
      case _Step.idea:
        return PhoneIdeaStep(
          item: _item!,
          detailed: _gallery!.detailed,
          idea: _idea,
          onChanged: (idea) => setState(() => _idea = idea),
          onCreate: connected ? _create : null,
          error: _error,
        );
      case _Step.making:
        return PhoneMakingStep(
          outcome: _item!.outcome,
          idea: _idea,
          name:
              _idea.name ??
              phoneProposedName(context.l10n, _item!.outcome, _idea),
          state: _creation! as PhoneCreationRunning,
        );
      case _Step.made:
        final made = _creation! as PhoneCreationDone;
        return PhoneMadeStep(
          outcome: _item!.outcome,
          made: made,
          asking: _asking,
          onAsk: (request) => unawaited(_ask(made, request)),
          onOpen: () => _leave(made),
        );
    }
  }

  Widget _noGallery(String error) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            error,
            key: const ValueKey('phone.newProject.error'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton(
            onPressed: _loadGallery,
            style: OutlinedButton.styleFrom(foregroundColor: Neon.peach),
            child: Text(context.l10n.commonRetry),
          ),
        ],
      ),
    ),
  );

  Widget _topBar(_Step step) {
    final t = context.l10n;
    final back = step == _Step.idea;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('phone.newProject.back'),
            tooltip: back ? t.pnpBack : t.commonClose,
            icon: Icon(
              back ? AppIcons.arrowBack : AppIcons.close,
              color: Colors.white,
            ),
            onPressed: _back,
          ),
          Expanded(
            child: Text(
              step == _Step.made ? t.pnpReady : t.npoNew,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75),
                fontSize: 13,
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('phone.newProject.powers'),
            tooltip: t.pnpWhatYouCanDo,
            icon: const Icon(AppIcons.sparkles, color: Neon.lilac),
            onPressed: _showPowers,
          ),
        ],
      ),
    );
  }
}

/// Perché una scheda ha il lucchetto, e come si apre.
class _LockSheet extends StatelessWidget {
  final String what;

  const _LockSheet({required this.what});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return SafeArea(
      child: SingleChildScrollView(
        key: const ValueKey('phone.newProject.lockSheet'),
        padding: const EdgeInsets.fromLTRB(24, 26, 24, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              child: Text(
                t.pnpLockedTitle,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              t.pnpLockedBody(what, t.spDevices, t.ldvCanRunAgent),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 22),
            NeonButton(
              key: const ValueKey('phone.newProject.lockRetry'),
              label: t.pnpLockedRetry,
              icon: AppIcons.check,
              onPressed: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: Neon.lilac,
                minimumSize: const Size.fromHeight(48),
              ),
              child: Text(t.commonClose),
            ),
          ],
        ),
      ),
    );
  }
}
