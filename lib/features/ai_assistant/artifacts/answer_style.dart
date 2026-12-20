/// Come il modello scrive per la chat: le regole di forma e quelle degli
/// artefatti, una copia sola per la conversazione e per l'Agente.
///
/// Prima la conversazione chiedeva «concise explanations» e blocchi di
/// codice Dart a ogni domanda, anche «dammi 3 notizie»: le risposte
/// arrivavano come un paragrafo solo, senza titoli né elenchi, e il lettore
/// Markdown della chat non aveva niente da disegnare.
library;

/// La forma di una risposta: la chat la legge come Markdown.
const kAnswerFormatRules = '''
FORMATTING — your reply is rendered as Markdown in a chat window:
- A short question gets a short answer: one to three sentences, no
  headings.
- A longer answer leads with the answer in one sentence, then gives it
  structure: `##` headings for sections, bullet or numbered lists for
  steps, options and items, a table when comparing things on the same
  attributes, **bold** for the few key terms the eye should catch.
- Code, commands, paths and JSON go in fenced blocks with a language
  (```bash, ```dart, ```json); names inline in `backticks`.
- Links as [title](https://…); when you used sources, cite them.
- Short paragraphs (2-4 sentences). No filler, do not restate the
  question. Answer in the user's language.
''';

/// Quando e come scrivere un artefatto (`chat_artifact.dart` lo legge).
const kArtifactRules = '''
ARTIFACTS — standalone content the chat shows as a card that opens in a
side panel, with copy and save:
- Make one ONLY when the user explicitly asks for it (an artifact, a
  document, a report, a page, an article, a long description, a script
  or file to keep), or when the content is something they will save or
  reuse and runs past ~30 lines. Never for a normal answer.
- Write it inside your reply exactly like this:
<artifact title="Short title" type="markdown">
# Title
...the full content...
</artifact>
- type: markdown (documents, reports, descriptions), html (one complete,
  self-contained page with inline CSS and JS), code (add
  language="python" or the right language), svg (an image).
- Write the WHOLE content, never "..." or "rest unchanged". To revise an
  artifact, write it again, complete, with the SAME title.
- Outside the tag add one or two sentences on what it is and what to do
  with it; do not repeat its content outside the tag.
''';

/// La riga in più per l'Agente: dove va un artefatto in una run.
const kArtifactAgentRule = '''
- In this mode, write an artifact in a plain reply with NO tool block
  (that reply ends the task), after the tool steps you needed. Your
  `done` summary is your final answer to the person: Markdown is fine
  there too.
''';
