/// The filters for every text that leaves the core (spec
/// 2026-11-22-go-gateway-design, «Sicurezza»; review fixes G5 and round 3):
/// - [scrubSecretValues]: only the real secrets, for what the person wrote
///   and what frames it (typed text, system prompt, rules and project
///   context, the runner's context, the queue);
/// - [scrubOutgoing]: that, plus the `NOME=valore` line rule and the
///   `.env` values of 8 characters or more, for what the core reads or
///   composes (tool results, attachments, MCP answers and resources, what a
///   run records or exports, research, NotebookLM, the Obsidian export).
/// `OllamaService` runs [scrubSecretValues] once more on every message it
/// sends, the cloud bridge included: the last filter. Pure Dart: the stdio
/// MCP server imports it.
library;

import '../../../core/services/env_vault/age_cli.dart' show hideAgeSecretKeys;
import '../vault/vault_privacy.dart' show hideKnownSecretForms;
import 'cloud_key_scrubber.dart' show hideCloudKeyValues, hideCloudKeys;
import 'gateway_secret_scrubber.dart';
import 'project_file_io.dart' show gatewayKnownSecrets;

/// [text] with, hidden, every secret the app keeps: the gateway client
/// tokens and the bridge tokens on disk ([known] when given, else
/// [gatewayKnownSecrets]), the age secret key of the `.env` vault, the known
/// key forms (`sk-…`, `AIza…`, `ghp_…`, JWT, PEM private key: the same rule
/// as [scrubSecretValues], `hideKnownSecretForms`), and the cloud keys
/// (`NOME=…` lines, plus the values of the project's `.env` of 8 characters
/// or more, with [projectPath]).
///
/// Idempotent: a placeholder is never a secret, so scrubbing twice changes
/// nothing. Use it where text leaves; never on what the person reads in the
/// chat window.
String scrubOutgoing(
  String text, {
  String? projectPath,
  Iterable<String>? known,
}) {
  if (text.isEmpty) return text;
  return hideKnownSecretForms(
    scrubGatewaySecrets(
      hideCloudKeys(text, projectPath: projectPath),
      known: known ?? gatewayKnownSecrets(),
    ),
  );
}

/// What the person typed, the system prompt, the rules and the project
/// context, as the model may read them: only real secrets hidden. Code such
/// as `OPENAI_API_KEY = os.getenv(...)` and a dummy `.env` value like
/// `lm-studio` arrive whole.
///
/// Hidden: the gateway tokens (by shape and by [known] values), the age
/// secret keys, the known key shapes (`sk-…`, `AIza…`, `ghp_…`, JWT, PEM…)
/// and, with [projectPath], the `.env` values that look like a real key
/// (`looksLikeCloudKey`). Not the `NOME=…` line rule, not the 8-character
/// value rule, not the «looks random» pass (commit shas stay). Idempotent.
/// Tool results, attachments and recorders use [scrubOutgoing].
String scrubSecretValues(
  String text, {
  String? projectPath,
  Iterable<String>? known,
}) {
  if (text.isEmpty) return text;
  final values = projectPath == null
      ? text
      : hideCloudKeyValues(text, projectPath: projectPath);
  return hideKnownSecretForms(
    hideAgeSecretKeys(
      scrubGatewaySecrets(values, known: known ?? gatewayKnownSecrets()),
    ),
  );
}
