import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_library.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_library_jobs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every server of the library is in exactly one job', () {
    final seen = <String, String>{};
    for (final j in kMcpJobs) {
      for (final id in j.members) {
        expect(mcpLibraryEntry(id), isNotNull, reason: '${j.id}: $id');
        expect(seen[id], isNull, reason: '$id in ${seen[id]} and ${j.id}');
        seen[id] = j.id;
      }
    }
    final missing = [
      for (final e in kMcpLibrary)
        if (!seen.containsKey(e.id)) e.id,
    ];
    expect(missing, isEmpty);
  });

  test('one pick per job, at most three alternatives, unique ids', () {
    expect(kMcpJobs.map((j) => j.id).toSet().length, kMcpJobs.length);
    for (final j in kMcpJobs) {
      expect(j.alternatives.length, lessThanOrEqualTo(3), reason: j.id);
      expect(j.whyIt, isNotEmpty);
      expect(j.whyEn, isNotEmpty);
    }
  });

  test('no two jobs recommend the same thing under two names', () {
    // The point of the jobs (user, 2026-12-16): one server per job.
    final picks = kMcpJobs.map((j) => j.pick).toList();
    expect(picks.toSet().length, picks.length);
    expect(kMcpJobs.length, lessThan(kMcpLibrary.length));
  });

  test('the search finds a job by any of its servers', () {
    final web = kMcpJobs.firstWhere((j) => j.id == 'web-search');
    expect(web.matches('tavily'), isTrue);
    expect(web.matches('blender'), isFalse);
    expect(mcpJobOf(mcpLibraryEntry('duckduckgo')!).id, 'web-search');
  });
}
