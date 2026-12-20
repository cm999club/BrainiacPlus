import '../models/agent_response.dart';

class AgentResponseParser {
  AgentResponse parse(String response) {
    final content = response;
    String? codeSnippet;
    List<String>? files;

    final codeRegex = RegExp(r'```dart\n([\s\S]*?)```');
    final codeMatch = codeRegex.firstMatch(response);
    if (codeMatch != null) {
      // The snippet is still extracted for the safety pipeline; the reply
      // keeps its code where the model wrote it, rendered as a code block.
      // Replacing it with «[Code snippet attached]» moved the code out of
      // its context and under the message.
      codeSnippet = codeMatch.group(1)?.trim();
    }

    final fileRegex = RegExp(r'lib/[\w/]+\.dart');
    final fileMatches = fileRegex.allMatches(response);
    if (fileMatches.isNotEmpty) {
      files = fileMatches.map((m) => m.group(0)!).toList();
    }

    return AgentResponse(
      content: content,
      codeSnippet: codeSnippet,
      filesPaths: files,
    );
  }
}
