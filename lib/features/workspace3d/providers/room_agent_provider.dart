import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/feature_flags.dart';
import '../../ai_assistant/services/room_tool.dart';
import '../../dashboard/board/tile_registry.dart';
import '../agent/agent_ops.dart';
import '../agent/room_proposal.dart';
import '../data/workspace_store.dart';
import 'rooms_provider.dart';
import 'workspace_scene_provider.dart';

/// Le proposte dell'agente che aspettano nella stanza che si guarda.
class RoomProposalsController extends StateNotifier<List<RoomProposal>> {
  final WorkspaceStore _store;

  RoomProposalsController(this._store) : super(const []) {
    unawaited(reload());
  }

  /// Rilegge le proposte dal disco.
  Future<void> reload() async {
    List<RoomProposal> found;
    try {
      found = await _store.loadProposals();
    } catch (_) {
      found = const [];
    }
    if (mounted) state = List.unmodifiable(found);
  }

  /// Mette da parte [proposal].
  Future<void> add(RoomProposal proposal) async {
    await _store.saveProposal(proposal);
    await reload();
  }

  /// Butta la proposta [id]: accettata o rifiutata, non aspetta più.
  Future<void> remove(String id) async {
    await _store.deleteProposal(id);
    await reload();
  }
}

final roomProposalsProvider =
    StateNotifierProvider<RoomProposalsController, List<RoomProposal>>(
      (ref) => RoomProposalsController(ref.watch(roomStoreProvider)),
    );

/// Un id nuovo per una proposta: il momento, più un po' di caso.
String newProposalId(DateTime now, math.Random random) =>
    'p${now.millisecondsSinceEpoch.toRadixString(36)}'
    '${random.nextInt(1 << 20).toRadixString(36).padLeft(4, '0')}';

/// Il banco della stanza per lo strumento `workspace3d` dell'agente: legge
/// la stanza che si guarda e mette da parte proposte. Non scrive mai la
/// stanza: quello lo fa solo la persona, accettando.
class ProviderRoomDesk implements RoomDesk {
  final Ref _ref;
  final DateTime Function() _now;
  final math.Random _random;

  ProviderRoomDesk(this._ref, {DateTime Function()? now, math.Random? random})
    : _now = now ?? DateTime.now,
      _random = random ?? math.Random();

  @override
  Future<String> describe() async {
    await _ref.read(workspaceSceneProvider.notifier).ready;
    await _ref.read(roomProposalsProvider.notifier).reload();
    final view = _ref.read(workspaceSceneProvider);
    return describeRoomForAgent(
      view.scene,
      roomName: _ref.read(currentRoomProvider).name,
      tileTypes: {
        for (final t in widgetTypesOf(_ref.read(tileRegistryProvider).types))
          t.id,
      },
      pendingProposals: _ref.read(roomProposalsProvider).length,
      maxProposals: kMaxPendingProposals,
      editable: _ref.read(workspaceSceneProvider.notifier).agentEditable,
      assets: view.assetShapes,
    );
  }

  @override
  Future<({bool ok, String text})> propose({
    required String opsJson,
    required String rationale,
    required String model,
  }) async {
    final scene = _ref.read(workspaceSceneProvider.notifier);
    await scene.ready;
    final proposals = _ref.read(roomProposalsProvider.notifier);
    await proposals.reload();
    final view = _ref.read(workspaceSceneProvider);
    if (view.readOnly) {
      return (
        ok: false,
        text:
            'Refused: the room is read-only right now, nothing can be '
            'proposed. Tell the user.',
      );
    }
    if (_ref.read(roomProposalsProvider).length >= kMaxPendingProposals) {
      return (
        ok: false,
        text:
            'Refused: $kMaxPendingProposals proposals are already waiting '
            'for the user in the room. Ask them to accept or reject some '
            'first; do not propose again.',
      );
    }
    final read = parseAgentOps(
      opsJson,
      view.scene,
      editable: scene.agentEditable,
    );
    if (read.error case final why?) {
      return (ok: false, text: 'Not saved: $why');
    }
    final issues = scene.checkAgent(read.ops);
    if (issues.isNotEmpty) {
      return (
        ok: false,
        text:
            'Not saved, the room would refuse it:\n'
            '${issues.map((i) => '- $i').join('\n')}\n'
            'Fix the ops (call "describe" for the room as it is) and '
            'propose again.',
      );
    }
    final why = rationale.length > kMaxRationaleChars
        ? rationale.substring(0, kMaxRationaleChars)
        : rationale;
    final proposal = RoomProposal(
      id: newProposalId(_now(), _random),
      rationale: why.replaceAll(RegExp(r'\s+'), ' ').trim(),
      model: model,
      createdAt: _now(),
      ops: read.ops,
    );
    try {
      await proposals.add(proposal);
    } catch (e) {
      return (ok: false, text: 'Not saved: the proposal could not be written.');
    }
    return (
      ok: true,
      text:
          'Proposal saved (${read.ops.length} changes). Nothing changed '
          'yet: the user finds it in Workspace V.3D under «Proposte» and '
          'accepts or rejects it there. Tell them; do not propose the same '
          'thing again.',
    );
  }
}

/// Dà all'area AI il banco della stanza. Tenuto vivo dalla shell: lo
/// strumento c'è dal primo messaggio, anche senza aver aperto la stanza.
final roomDeskSyncProvider = Provider<void>((ref) {
  if (!kWorkspace3dEnabled) return;
  final desk = ProviderRoomDesk(ref);
  // Dopo la costruzione: un provider non ne cambia un altro mentre nasce.
  var alive = true;
  ref.onDispose(() => alive = false);
  Future.microtask(() {
    if (alive) ref.read(roomDeskProvider.notifier).state = desk;
  });
});
