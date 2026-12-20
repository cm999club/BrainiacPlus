import 'package:brainiac_plus/features/ai_assistant/controllers/agent_renames_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The renames of subagents the «Sottoagenti» panel made, kept in memory
/// for whoever follows them (the office of Workspace V.3D, O7).
void main() {
  const path = '/ws/rete7';

  late ProviderContainer c;
  setUp(() => c = ProviderContainer());
  tearDown(() => c.dispose());

  AgentRenames notifier() => c.read(agentRenamesProvider.notifier);
  List<AgentRename> renames() => c.read(agentRenamesProvider);

  test('starts empty', () => expect(renames(), isEmpty));

  test('a→b then b→c is one rename a→c, with the last name', () {
    notifier().record(const AgentRename(path, 'a', 'b', 'B'));
    notifier().record(const AgentRename(path, 'b', 'c', 'C'));
    expect(renames(), [const AgentRename(path, 'a', 'c', 'C')]);
  });

  test('a→b then b→a gives the starting name back: nothing pending', () {
    notifier().record(const AgentRename(path, 'a', 'b', 'B'));
    notifier().record(const AgentRename(path, 'b', 'a', 'A'));
    expect(renames(), isEmpty);
  });

  test('a chain in another project is not joined', () {
    notifier().record(const AgentRename(path, 'a', 'b', 'B'));
    notifier().record(const AgentRename('/ws/altro', 'b', 'c', 'C'));
    expect(renames(), [
      const AgentRename(path, 'a', 'b', 'B'),
      const AgentRename('/ws/altro', 'b', 'c', 'C'),
    ]);
  });

  test('a rename to the same id is not a rename', () {
    notifier().record(const AgentRename(path, 'a', 'a', 'A'));
    expect(renames(), isEmpty);
  });

  test('the 17th rename drops the oldest', () {
    for (var i = 0; i < 17; i++) {
      notifier().record(AgentRename(path, 'da$i', 'a$i', 'A$i'));
    }
    expect(renames(), hasLength(AgentRenames.maxEntries));
    expect(renames().first, const AgentRename(path, 'da1', 'a1', 'A1'));
    expect(renames().last, const AgentRename(path, 'da16', 'a16', 'A16'));
  });

  test('dismiss removes that rename only', () {
    notifier().record(const AgentRename(path, 'a', 'b', 'B'));
    notifier().record(const AgentRename(path, 'x', 'y', 'Y'));
    notifier().dismiss(const AgentRename(path, 'a', 'b', 'B'));
    expect(renames(), [const AgentRename(path, 'x', 'y', 'Y')]);
  });

  test('equality is by value', () {
    expect(
      const AgentRename(path, 'a', 'b', 'B'),
      const AgentRename(path, 'a', 'b', 'B'),
    );
    expect(
      const AgentRename(path, 'a', 'b', 'B').hashCode,
      const AgentRename(path, 'a', 'b', 'B').hashCode,
    );
    expect(
      const AgentRename(path, 'a', 'b', 'B'),
      isNot(const AgentRename(path, 'a', 'b', 'Bi')),
    );
  });

  test('the old name rides along, and a chain keeps the first one', () {
    notifier().record(
      const AgentRename(path, 'a', 'b', 'B', fromName: 'Ricerca web'),
    );
    notifier().record(const AgentRename(path, 'b', 'c', 'C', fromName: 'B'));
    expect(renames(), [
      const AgentRename(path, 'a', 'c', 'C', fromName: 'Ricerca web'),
    ]);
    expect(renames().single.fromLabel, 'Ricerca web');
    expect(const AgentRename(path, 'x', 'y', 'Y').fromLabel, 'x');
    expect(
      const AgentRename(path, 'x', 'y', 'Y', fromName: '  ').fromLabel,
      'x',
    );
  });

  test('forget drops the renames to a deleted id, in that project only', () {
    notifier().record(const AgentRename(path, 'a', 'b', 'B'));
    notifier().record(const AgentRename(path, 'x', 'y', 'Y'));
    notifier().record(const AgentRename('/ws/altro', 'a', 'b', 'B'));
    notifier().forget(path, 'b');
    expect(renames(), [
      const AgentRename(path, 'x', 'y', 'Y'),
      const AgentRename('/ws/altro', 'a', 'b', 'B'),
    ]);
  });
}
