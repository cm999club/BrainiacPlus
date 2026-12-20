# Engine service logos: final design plan (2026-11-20)

> Il piano approvato dall'utente il 2026-11-20 (pomeriggio), com'era, in
> inglese: decisioni, idee scartate col perché, cambi in ordine. Com'è
> stato costruito, e le correzioni della revisione della sera (la testata
> misura la pillola su cui si ferma, con 6 px dopo il segno e 4 prima
> della pillola; il cervello sulle righe del modello di card e tappe):
> `docs/superpowers/specs/2026-11-20-engine-service-logos-design.md`.

## Decisions
- Where the app names an engine alone, EngineMark draws the official logo of that engine's service. This covers four places: the tile header (24 px), the engine card (40), the route hops (20) and the reserve-engine menu (16). The logos are: Ollama, the llama (the GitHub avatar). DS4, the DwarfStar symbol. Qwen, unchanged: Qwen's logo, with the huihui-ai badge from 24 px. Personalizzato, Claude, ChatGPT and Google, in that order, drawn as one mark.
  - Why: These are the user's words of 2026-11-20 (afternoon). They replace this morning's rule ('an engine shows the logo of the model it runs') in these places only.
- A model keeps its maker's logo (ModelMark) wherever its name is written. That includes «motore · modello»: the agent chips, the agent menu items and the «Come risponde» rows, which look exactly as they do today. It also includes the rows the engine mark used to stand for: the tile's «Modello» and «In memoria» rows (13 px, in the icon slot, keeping today's icon when the maker is unknown), the engine card's model line (14 px) and the hops' model lines (14 px).
  - Why: The user's standing rule (official model logos wherever a model is named) still holds. Without this, Mistral on Ollama or GLM on DS4 would lose their logo in the tiles, the card and the hops. The rule stays single even where the card's 52 px model menu shows the logo again.
- The services get their own registry: enum ServiceLogo in lib/core/services/service_logo.dart, not entries in ModelMaker. ChatGPT and Google point at the existing model_logos/openai.webp and google.webp.
  - Why: ModelMaker means 'who made a model' and feeds modelBrandOf. A service is not a model's maker, and cloud model names must keep no logo. Reusing the two files keeps one source per image.
- Which logo an engine gets is decided in one place: a Dart-pure function engineLogo(engine, {qwenGguf}) that returns a sealed EngineLogo, either ServiceLogos(List<ServiceLogo>) or ModelBrandLogo(ModelBrand). engineBrand is deleted.
  - Why: The switch is exhaustive, so whoever adds a LocalAiBackend has to choose its logo. The rule can be unit-tested without widgets. EngineMark was engineBrand's only caller.
- EngineMark drops its `model` and `fallback` parameters and gains `static double widthOf(LocalAiBackend engine, {required double size})`.
  - Why: A service logo needs no model and is always drawn. Removing `model` makes the compiler list every call site. The tile header needs the mark's real width to measure the name's room.
- Personalizzato's three logos overlap as one mark (ServiceMark). Each logo is a full-size tile; each starts 62 % of a tile after the one before, so it covers 38 % of it, and Claude is painted on top. Instead of a coloured ring, a transparent cut of 6 % of the size (between 1 and 2.5 px) runs around the tile above. The mark is readable from 20 px, and the app draws it only at 20, 24 and 40 px.
  - Why: Every logo keeps its full height, and the whole mark is 53.76 px wide at 24, which still fits the 1280 px header next to a status pill. The cut shows whatever surface is underneath in both themes. The badge's HudTheme.panel ring draws a dark outline on the light theme's tiles.
- DwarfStar's margin is set in the asset itself. Only the viewBox of dwarfstar.svg changes, to '-31.5 -106 524 524'; the paths are untouched. The centre stays at 230.5,156, and the symbol becomes 73–75 % of the tile's width, with about 12.5 % margin on each side, like the avatars. It is drawn black on the white tile and never tinted.
  - Why: In the prepared file the symbol spans 87 % of the width, so the flames touch the tile edge. Fixing it in the file lets LogoTile treat the SVG like a raster avatar, and the fallback initial stays full size. A trademark is not recoloured.
- Every logo is drawn on one tile widget, LogoTile (lib/core/widgets/logo_tile.dart), moved unchanged out of ModelLogo. It keeps the opaque white rounded tile and the initial-letter fallback. Raster files go through Image.asset; '.svg' files go through SvgPicture.asset with excludeFromSemantics: true, no placeholder and no colorFilter.
  - Why: SVG support lives in one place. Without excludeFromSemantics, vector_graphics wraps the picture in Semantics(image: true), which merges into the tile's button node (checked in vector_graphics-1.3.1). ModelLogo's existing tests show the move changed nothing.
- The tile layout the user saw stays: radio, one header row, the status pill, and the rule that the logo steps aside when it would cut the name. _logoFitsInHeader now measures with the mark's real width, EngineMark.widthOf(engine, 24) + 8, instead of a hard-coded 32.
  - Why: The layout lens's identity block redesigns all four tiles and causes a large test churn. The measured rule already keeps names whole. With the 53.76 px trio, the hard-coded 32 would put the trio beside a cut «Personalizzato».
- Personalizzato's header keeps the height of a header with a pill. When no pill is shown, the header row ends with a zero-width box as tall as the pill, measured with a TextPainter.
  - Why: Its rows started 2–4 px higher than the other tiles' rows, and moved once the first probe answered. The box is zero wide, so the name and the trio keep their room. An invisible StatusPill would also take the pill's width.
- The tiles and the «Come funziona» box sit on the settings glass: HudTheme.panel at SettingsCard.panelAlphaOf (0.5 dark, 0.8 light). The chosen tile adds coral at 8 % on top. The intro line takes SettingsGroupHeader.descriptionColorOf. The «non installato» tag's text is amber lightened 20 % toward white. This applies to both themes.
  - Why: On the light theme's violet gradient, the tiles' text measured 2.6–3.3:1 and the coral border 1.5:1. On the glass, the text is at least 5:1 and the border 3.4:1. The amber tag reaches only 4.3:1 unless it is lightened (then 5.0:1). The dark theme moves by 6 or less per channel, and the tiles become the same material as the cards.
- New intro copy: «Quattro motori: tre server su questa macchina e uno all'indirizzo che scrivi. Il motore decide dove vive il modello e quanto va veloce; la GPU ne regge uno grande per volta.»
  - Why: With Claude, ChatGPT and Google on Personalizzato, «quattro server su questa macchina» reads as false. Personalizzato accepts any address.
- The trio is illustrative and decorative. It gets no tooltip, no new copy is added, and EngineProfile._custom keeps 'Un server compatibile con OpenAI, all'indirizzo che scrivi'. The registry doc and the spec say so.
  - Why: The app sends no API key (OllamaService has no Authorization header). The logos mean 'services that speak this API', not 'connected to them', and the engine's name is always in the text next to them.
- pubspec.yaml declares assets/images/engine_logos/. This is an asset line, not a dependency. The three files are committed, and a test loads and decodes each one.
  - Why: Flutter asset folders are not recursive. If the folder is not declared, the app and the tests show only the fallback initials, and nothing reports it.
- Scope: the engine marks on the Motore tab, plus the polish of the tiles listed here. Six things stay out: the chat's engine dots, the sidebar engine row, the stop and unload glyphs, the word «Scarica», the stop dialog's copy, and keeping tile and card in step during a start or stop.
  - Why: The user said «qui nei motori». Each item left out is its own responsibility (one PR each, per the project rules); they are reported as follow-ups.

## Tile sketch

```
Motore tab, 1280 px window: four tiles of 299 px.
Every tile sits on the settings glass: HudTheme.panel at 0.5 (dark) or 0.8 (light).
The chosen tile adds coral at 8 % and a 1.5 px coral border.

  Quattro motori: tre server su questa macchina e uno all'indirizzo che scrivi. Il motore
  decide dove vive il modello e quanto va veloce; la GPU ne regge uno grande per volta.
  (descriptionColorOf: white in light, white 60 % in dark)

+----------------------------------------------+
| o [llama] Ollama                 (* Acceso)  |  radio 16 . 8 . mark 24 . 8 . name 14.5 w600 . 6 . pill
| Il servizio Ollama: tiene i modelli e li     |  SettingsText.detail, up to 2 lines
| carica quando servono                        |
| [M] Modello       bartowski/Mistral-Small... |  13 px maker logo in the icon slot (brain if unknown)
|                   [non installato]           |  amber tag, text amber lightened 20 %
| [=] Dove vive     In VRAM quando serve, ...  |
| [#] Architettura  Motore llama.cpp (ggml) .. |
| [~] Velocita'     Non misurata: Ollama ...   |
| [o] Avvio         Sempre acceso; carica ...  |
| [g] GPU           Quanto il modello (...)    |
| [Q] In memoria    qwen3:32b . 20 GB          |  13 px maker logo (memory icon if unknown)
+----------------------------------------------+

Header of each tile. Marks are 24 px and never scale with the text.
A mark steps aside when it would cost the name a line or its end
(measured with EngineMark.widthOf + 8):
  o [llama]              Ollama            (* Acceso)
  @ [DwarfStar]          DwarfStar (DS4)   (. Spento)   black symbol on the white tile, 12.5 % margin
  o [Qwen+h]             Qwen (llama.cpp)  (* Acceso)   unchanged: huihui-ai badge from 24 px
  o [Cl][GPT][G]         Personalizzato    |box|        no pill: a zero-width box as tall as the pill

Personalizzato's mark at 24 px:
three white tiles (radius 5.28), each 14.88 px after the one before,
with a 1.44 px cut around the tile above; 53.76 px in all
(89.6 px at 40 in the engine card, 44.8 px at 20 in the hops):

  x = 0         14.88        29.76        53.76
      [ Claude  ]                                  painted last, whole
               :[ ChatGPT ]                        ':' = the cut, where the surface shows through
                            :[ Google  ]

Engine card header:   [DwarfStar 40] DwarfStar (DS4)                      (* Acceso)
                                     [whale 14] deepseek-v4-flash
                                     http://127.0.0.1:8000
Route hop:            (1) PRINCIPALE [Cl][GPT][G] 20  Personalizzato      (- )
                          [Qwen 14] qwen3:32b
```

## Rejected (do not build)
- Layout lens F1: an identity block with an always-visible 36 px logo, the pill under the name, and _logoFitsInHeader deleted: It redesigns all four tiles (each about 21 px taller) and rewrites the header tests. The measured header already shows every logo at the user's window width.
- Layout F2: column breakpoints that scale with the text size: It is a separate responsive change that lengthens the page for large-text users. It is not needed once the header measures the mark's real width.
- Layout F3: a coral corner check instead of the radio, and new tile Semantics without a label: The radio is the established single-choice cue, and the glass surface already brings the coral to 3:1 or better. The Semantics change (and inMutuallyExclusiveGroup) is a pre-existing accessibility item for its own PR.
- Layout F5 (b–d): one-line descriptions with shorter EngineProfile.server copy, a hairline, and «Indirizzo» moved last: These are copy and order changes unrelated to the logos, and the server line feeds the tile's Semantics label. The zero-width box alone fixes the drift the logos cause.
- Layout F5 (a): an invisible StatusPill (Visibility with maintainSize) to equalise header heights: It also keeps the pill's width, about 72 px, so Personalizzato's trio would hide in most four-column widths. A zero-width box of the pill's height does the job.
- Layout F7: a custom hover and a 2 px white keyboard-focus ring on each tile: The settings focus veil is used across the whole app, and a ring only on the tiles would diverge from every other settings row.
- Layout F8: the trio as a triangle cluster in a 36 px slot, or a 2×2 grid with a «…» cell: In the 24 px header each cell would be about 11 px, which is unreadable. A «…» cell suggests an action that does not exist.
- The trio side by side without overlap (3 × 16 px, or 3 × 24 px with gaps): At 16 px, Personalizzato's logos would be smaller than the other tiles' 24 px. At 24 px with gaps the mark is 80 px wide, which hides the trio at 1280 whenever a pill is shown.
- Overlap separated by a HudTheme.panel ring (the huihui badge pattern), or an overlap step of 0.75: A fixed ring colour draws a dark outline on any surface that is not the panel. A 0.75 step makes the mark 60 px wide, which hides the trio at 1280 whenever Personalizzato is in use.
- DwarfStar's margin as code (a Padding of 4–12 %, or an inset field on ServiceLogo): The widened viewBox gives the same 12.5 % margin with no extra setting, and keeps the fallback initial full size.
- Tinting DwarfStar's black symbol to match the theme (colorFilter): A trademark is not recoloured, and black on the white tile reads in both themes.
- Service entries in ModelMaker, or teaching modelBrandOf the names claude, gemini and gpt: ModelMaker records who made a model. On Ollama, a model named claude-… is a renamed local model and must keep no logo.
- Keeping engineBrand (renamed runningModelBrand), or adding a second engine widget beside EngineMark (the a11y lens's call-site split): ModelMark(model) gives identical pixels at the «motore · modello» sites, with Qwen's alias as the fallback for a blank model. One widget per meaning, and dropping `model` lets the compiler find every call site.
- A tooltip or alt text on the trio («Claude, ChatGPT, Google»): Logos are decorative and stay out of tooltips (morning spec). A tooltip would add a hover and semantics target, and would promise services the app does not connect to.
- Polish D1: AppIcons.circleStop for «Ferma …» and for unloading a model: The same square also appears in the engine card, the route, LocalServerControls (Rizzo Flow too) and «Modelli di Ollama». Changing only the tile would split one action into two glyphs; it belongs in one follow-up PR.
- Polish D5: «Scarica X da Ollama» → «Togli X dalla memoria», without the download icon: The machine pages and the log digest also use «Scarica» for unloading. The wording belongs in one vocabulary PR together with D1.
- Polish D3: the stop dialog says the chat moves to the reserve: For the sentence to be true, the dialog needs the engine card's failover logic (reserve up, its model installed). That is a change of its own.
- Polish D4: tile and card share start/stop state (activity providers held by the tile's «Ferma Qwen», a DS4 activity provider, enginesLive invalidated): It fixes state and a race, not the UI. It is reported as found work for its own PR.
- Polish D6: «non installato» as an icon, plus a «Vai ai modelli di Ollama» jump: It touches AIServicesTab's scrolling and adds a GlobalKey, so it is a separate change.
- Polish D8 (1, 3): a 16 px fallback trio, and logos shown all-or-none across a row: A 16 px trio mixes logo sizes in one row, and below 20 px the ChatGPT knot smudges. All-or-none would let one tile's «Controllo…» hide its neighbours' logos.
- Polish D10: the «Come funziona» text capped at 720 px: In wide windows it leaves half of the full-width box empty, and it is not tied to the logos.
- Making the hop's eyebrow Flexible for the trio (a11y lens): Checked: the hop header does not overflow at 2,0 in realistic widths (900 px leaves the title over 350 px). The new 2,0 test guards it.
- The chat's engine dots and the sidebar engine row switching to service logos: They are outside «qui nei motori», and there the model is what the chat answers with. It is asked as an open question.
- An isVector getter on ServiceLogo, and a 14 px icon slot for every row (layout F6): LogoTile decides by file extension. At 13 px every row's label column stays where it is.

## Changes, in order

### Change 1: Write the spec and the plan before building

Files: docs/superpowers/specs/2026-11-20-engine-service-logos-design.md, docs/superpowers/plans/2026-11-20-engine-service-logos.md, docs/superpowers/specs/2026-11-20-model-logos-everywhere-design.md

#### What

1. New spec, in Italian like the morning one, with these sections:
- «Perché»: the user's request, verbatim.
- «Decisioni»: the decisions of this plan, in short.
- «Il registro»: a table with columns voce / etichetta / file / fonte / data:
  - ollama · Ollama · engine_logos/ollama.png · https://github.com/ollama.png?size=200, 200×200, kept as it came · 2026-11-20
  - dwarfStar · DwarfStar · engine_logos/dwarfstar.svg · github.com/antirez/ds4 logo.svg at commit cb51034 (2026-07-20; the README credits Salvatore Sanfilippo and Ben Gnomino). The wordmark group «logotipo» is removed and the viewBox set to -31.5 -106 524 524; the paths are unchanged.
  - claude · Claude · engine_logos/claude.png · the claude.ai apple-touch-icon, 180×180 · 2026-11-20
  - chatGpt · ChatGPT · model_logos/openai.webp, the same file as ModelMaker.openai
  - google · Google · model_logos/google.webp, the same file as ModelMaker.google
- «Il segno di Personalizzato»: a geometry table (size → step / cut / width of three):
  - 14 → 8.68 / 1.0 / 31.36
  - 16 → 9.92 / 1.0 / 35.84
  - 20 → 12.4 / 1.2 / 44.8
  - 24 → 14.88 / 1.44 / 53.76
  - 40 → 24.8 / 2.4 / 89.6
  Explain the transparent cut, say the mark is readable from 20 px, and say it is illustrative: the app sends no API key.
- «Dove e quanto grande»:
  - Engine marks: tile 24, engine card 40, hops 20, reserve menu 16.
  - Model marks added: «Modello» and «In memoria» 13, the card's model line 14, the hops' model lines 14.
  - Unchanged: «Chi risponde» 14, agents 16, «Come risponde» 14, the chat.
- «La testata»: the measurement uses the real width. With Personalizzato in use and its pill, the trio steps aside in four columns below windows of about 1275 px, and the card below shows the 40 px trio. The zero-width box keeps the header's height.
- «Tema chiaro»: the glass, with the contrast numbers.
- «Test».
- «Non obiettivi»: the chat's engine dots and the sidebar engine row, the stop and unload glyphs, «Scarica», Personalizzato's copy, and tile/card sync during start and stop.

2. The plan file lists the ordered changes of this document.

3. In the morning spec, add the line «Superato il 2026-11-20 (pomeriggio): vedi 2026-11-20-engine-service-logos-design.md» in five places:
- under the decision at lines 24–26;
- under the non-goal «i loghi dei motori» (line 33);
- under the section «Motori senza un modello accanto» (140–156);
- under the table rows for the engine card (164), the tiles (165) and «Instradamento» (168).

4. Leave docs/superpowers/plans/2026-11-20-model-logos-everywhere.md untouched: it records what was built.

#### Tests (write first)

No tests: these are documents. Gate: read both files back and check that the spec names every file, size and colour token this plan uses.

### Change 2: Bundle the engine logos and register them, with one engine-to-logo rule

Files: pubspec.yaml, assets/images/engine_logos/ollama.png, assets/images/engine_logos/dwarfstar.svg, assets/images/engine_logos/claude.png, lib/core/services/service_logo.dart, test/core/services/service_logo_test.dart

#### What

1. pubspec.yaml: add `    - assets/images/engine_logos/` right after `    - assets/images/model_logos/` (line 116).

2. Commit the three files with git add. Leave graphify-out/ and handoff/ alone.

3. dwarfstar.svg: change only `viewBox="10.5 -64 440 440"` to `viewBox="-31.5 -106 524 524"`.

4. New Dart-pure file lib/core/services/service_logo.dart. It imports local_ai_presets.dart, model_brand.dart, model_maker.dart and qwen_model.dart.

`enum ServiceLogo { ollama('Ollama', 'assets/images/engine_logos/ollama.png'), dwarfStar('DwarfStar', 'assets/images/engine_logos/dwarfstar.svg'), claude('Claude', 'assets/images/engine_logos/claude.png'), chatGpt('ChatGPT', 'assets/images/model_logos/openai.webp'), google('Google', 'assets/images/model_logos/google.webp'); const ServiceLogo(this.label, this.asset); final String label; final String asset; }`
- `label` is the service's name as the service writes it; it is also the fallback initial.
- `asset` is the bundled file declared in pubspec.yaml.

Write the enum's doc in model_maker.dart's style:
- Quote the user's request of 2026-11-20 (pomeriggio).
- For each logo: its source URL or commit, its size and date, and 'kept as it came'. For DwarfStar, say the wordmark was removed and the canvas squared to 524 around the symbol, with the paths unchanged.
- ChatGPT uses OpenAI's knot and Google uses the G: the same files as ModelMaker.openai and ModelMaker.google.
- The three logos for Personalizzato are examples of services that speak OpenAI's API, as the user asked. The app sends no key, so they illustrate; they do not connect.
- The logos are their owners' trademarks, used only to say which service it is, and never recoloured.
- Asset folders are not recursive.

The decision, in the same file:
- `sealed class EngineLogo { const EngineLogo(); }`
- `final class ServiceLogos extends EngineLogo { const ServiceLogos(this.logos); final List<ServiceLogo> logos; }`
- `final class ModelBrandLogo extends EngineLogo { const ModelBrandLogo(this.brand); final ModelBrand brand; }`
- `EngineLogo engineLogo(LocalAiBackend engine, {QwenModel? qwenGguf}) => switch (engine) { LocalAiBackend.ollama => const ServiceLogos([ServiceLogo.ollama]), LocalAiBackend.ds4 => const ServiceLogos([ServiceLogo.dwarfStar]), LocalAiBackend.llamacpp => ModelBrandLogo(ModelBrand(ModelMaker.qwen, remaker: qwenGguf?.badge)), LocalAiBackend.custom => const ServiceLogos([ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google]) };`
- Comment the llamacpp branch: 'the user kept Qwen's logo («per Qwen va bene così»)'.
- Comment the custom branch: 'in the order the user named them'.

No isVector getter. engineBrand stays until change 6.

Commit message: feat, with the why (the user's request) and the logos' sources.

#### Tests (write first)

Write first, in the new file test/core/services/service_logo_test.dart:

1. testWidgets 'every service logo is declared, loads and is square'. Inside t.runAsync:
- Load the manifest with `AssetManifest.loadFromAssetBundle(rootBundle)`.
- For each ServiceLogo: `expect(manifest.listAssets(), contains(logo.asset), reason: 'declare assets/images/engine_logos/ in pubspec.yaml')`.
- For a '.svg' asset: `info = await vg.loadPicture(SvgAssetLoader(logo.asset), null)`, then `expect(info.size, const Size(524, 524))`, then `info.picture.dispose()`. Both names come from package:flutter_svg/flutter_svg.dart.
- Otherwise: rootBundle.load → ui.instantiateImageCodec → getNextFrame. Expect width == height (reason: logo.name) and width >= 80 (40 px at DPR 2).

2. test 'ChatGPT and Google are the files of ModelMaker.openai and ModelMaker.google': the asset strings are equal.

3. test 'every service logo is shown by some engine': the set of all ServiceLogos.logos over LocalAiBackend.values equals ServiceLogo.values.toSet().

4. group 'engineLogo':
- 'Ollama and DS4 show their service, whatever model they run': `isA<ServiceLogos>().having((s) => s.logos, 'logos', [ServiceLogo.ollama])`, and the same with [ServiceLogo.dwarfStar].
- 'Personalizzato shows Claude, ChatGPT and Google, in that order'.
- 'Qwen keeps Qwen's logo, with huihui-ai on the abliterated GGUF': QwenModel.abliterated gives a ModelBrandLogo whose brand == ModelBrand(ModelMaker.qwen, remaker: ModelMaker.huihui). QwenModel.normale and null give ModelBrand(ModelMaker.qwen).
- 'the GGUF changes nothing but Qwen': ollama, ds4 and custom with qwenGguf: QwenModel.abliterated give the same ServiceLogos as without it.

### Change 3: LogoTile: one white tile for raster and SVG logos, moved out of ModelLogo

Files: lib/core/widgets/logo_tile.dart, lib/core/widgets/model_logo.dart, test/core/widgets/logo_tile_test.dart

#### What

New lib/core/widgets/logo_tile.dart, importing material_ui and flutter_svg:
`class LogoTile extends StatelessWidget { const LogoTile({super.key, required this.asset, required this.label, required this.size, this.radius}); final String asset; final String label; final double size; final BorderRadius? radius; }`

build returns `ClipRRect(borderRadius: radius ?? BorderRadius.circular(size * 0.22), child: ColoredBox(color: Colors.white, child: image))`. The image is:
- Raster files, exactly as ModelLogo draws them today: `Image.asset(asset, width: size, height: size, fit: BoxFit.cover, cacheWidth: (size * (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1)).round(), excludeFromSemantics: true, errorBuilder: (_, _, _) => _Initial(label, size))`.
- When `asset.endsWith('.svg')`: `SvgPicture.asset(asset, width: size, height: size, fit: BoxFit.contain, excludeFromSemantics: true, errorBuilder: (_, _, _) => _Initial(label, size))`.
  - No colorFilter: never tinted, since black on the white tile reads in both themes.
  - No placeholderBuilder: VectorGraphic's own SizedBox(size, size) shows the white tile while it loads, so nothing moves.
  - Keep the default RenderingStrategy.picture.

Move `_Initial(String label, double size)` here unchanged: ExcludeSemantics › Container(size × size, HudTheme.violet) › the first letter, uppercased, white, w700, at size × 0.45. Keep the comment about the opaque white tile (huihui-ai, review of 2026-11-20).

In model_logo.dart, ModelLogo._image becomes `LogoTile(asset: maker.asset, label: maker.label, size: size, radius: radius)`. ModelLogo's API, its badge and the HudTheme.panel ring do not change.

flutter_svg ^2.4.0 is already a dependency and imports only flutter/widgets, so no MaterialUiCompatibilityBridge is needed.

#### Tests (write first)

Write first, in the new file test/core/widgets/logo_tile_test.dart. The host is Directionality + Center, as in model_logo_test.

1. 'a vector logo is drawn by flutter_svg on the white tile, and decodes in a test': pump `LogoTile(asset: ServiceLogo.dwarfStar.asset, label: 'DwarfStar', size: 40)`, then pumpAndSettle. Expect:
- one SvgPicture of Size(40, 40);
- a FittedBox under it (VectorGraphic builds it only once the picture has loaded);
- a ColoredBox(Colors.white) ancestor;
- `t.widget<SvgPicture>(find.byType(SvgPicture)).excludeFromSemantics` is true;
- find.text('D') finds nothing.
If the picture is not there after pumpAndSettle, pump inside t.runAsync with a 50 ms delay, as model_logo_test does.

2. 'a vector logo that does not load shows the initial': wrap in a DefaultAssetBundle whose CachingAssetBundle fails for keys under 'assets/images/engine_logos/'. find.text('D') finds one widget.

3. 'a raster logo is one Image of its asset, at the size asked, on the white tile': ServiceLogo.ollama at 24 gives one Image whose AssetImage (under ResizeImage) is the asset, of Size(24, 24), with a white ColoredBox ancestor.

4. 'decorative: nothing a screen reader reads, and no image node': with ensureSemantics, for both SVG and raster:
- `find.bySemanticsLabel(RegExp(r'\S'))` finds nothing;
- `find.semantics.byPredicate((n) => n.getSemanticsData().flagsCollection.isImage)` finds nothing.
Use flagsCollection: hasFlag is deprecated, and analyze treats infos as fatal.

Model_logo_test.dart must pass without edits: the 200×200 decode, the badge, the white tile, the initial 'U', decorative.

### Change 4: ServiceMark: one or more service logos as one mark, overlapping with a transparent cut

Files: lib/core/widgets/service_mark.dart, test/core/widgets/service_mark_test.dart, test/support/find_service_mark.dart

#### What

New lib/core/widgets/service_mark.dart:
`class ServiceMark extends StatelessWidget { const ServiceMark({super.key, required this.logos, this.size = 16, this.gap = 0}); final List<ServiceLogo> logos; final double size; final double gap; static double stepOf(double size) => size * 0.62; static double cutOf(double size) => math.min(2.5, math.max(1.0, size * 0.06)); static double widthOf(int count, double size) => count <= 0 ? 0 : size + (count - 1) * stepOf(size); }`

build:
- Empty logos → SizedBox.shrink().
- Otherwise: `ExcludeSemantics(child: SizedBox(width: widthOf(n, size), height: size, child: Stack(children: [ for i from n - 1 down to 0: PositionedDirectional(start: i * stepOf(size), top: 0, width: size, height: size, child: tile(i)) ])))`. Listing the last logo first paints logos[0] on top.
- Wrap in `Padding(padding: EdgeInsetsDirectional.only(end: gap))` when gap > 0.
- tile(0) = `LogoTile(asset: logos[0].asset, label: logos[0].label, size: size)`.
- tile(i > 0) = `ClipPath(clipper: _Cut(above: Rect.fromLTWH(rtl ? step : -step, 0, size, size), radius: size * 0.22, cut: cutOf(size)), child: LogoTile(...))`, with `rtl = Directionality.of(context) == TextDirection.rtl`.

`_Cut extends CustomClipper<Path>`:
- getClip = `Path()..fillType = PathFillType.evenOdd..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)))..addRRect(RRect.fromRectAndRadius(above.inflate(cut), Radius.circular(radius + cut)))`.
- shouldReclip compares the three fields.

The fixed SizedBox gives exact intrinsic sizes inside the tiles' IntrinsicHeight, so no LayoutBuilder anywhere.

Doc: several services shown as one mark, the first whole on top, the rest cut around the one above so the surface shows through; readable from 20 px (below that, ChatGPT's knot becomes a smudge); decorative, because the engine's name is in the text next to it.

New test/support/find_service_mark.dart: `Finder findServiceMark(List<ServiceLogo> logos, {double? size})` = `find.byWidgetPredicate((w) => w is ServiceMark && listEquals(w.logos, logos) && (size == null || w.size == size), description: 'ServiceMark(<names joined by +>, <size> px)')`, in the style of findModelLogo.

#### Tests (write first)

Write first, in the new file test/core/widgets/service_mark_test.dart:

1. 'one logo is one tile of the size asked, plus its gap': ServiceMark(logos: [ollama], size: 24, gap: 8) has getSize == Size(32, 24), one LogoTile and no ClipPath.

2. 'three overlap by 38 %, the first on top, in the order given': for [claude, chatGpt, google] at 24:
- the mark is Size(53.76, 24) (moreOrLessEquals);
- each LogoTile's left edge minus the mark's left is 0 / 14.88 / 29.76 for claude / chatGpt / google;
- the LogoTile assets in tree order are [google, chatGpt, claude].

3. 'a tile under another is cut around it, so the surface shows through': take the clipper of the ClipPath above the ChatGPT LogoTile and call getClip(Size(24, 24)):
- contains(Offset(8, 12)) is false;
- contains(Offset(10.2, 12)) is false;
- contains(Offset(12, 12)) and contains(Offset(20, 12)) are true;
- there is no ClipPath between the Claude LogoTile and the Stack.

4. 'widthOf and cutOf at every size the app uses':
- widthOf(3, s) for 14 / 16 / 20 / 24 / 40 is 31.36 / 35.84 / 44.8 / 53.76 / 89.6;
- widthOf(1, s) == s and widthOf(0, 24) == 0;
- cutOf(14) == 1.0, cutOf(24) == 1.44 and cutOf(60) == 2.5.

5. 'decorative: nothing a screen reader reads': with ensureSemantics, no node has a non-empty label, no node has isImage, and every LogoTile has an ExcludeSemantics ancestor.

6. 'right to left: Claude on the right': under Directionality rtl, Claude's LogoTile is the rightmost.

### Change 5: The model's logo moves next to the model's name in the engine section

Files: lib/features/settings/widgets/ai/engine_picker.dart, lib/features/settings/widgets/ai/runtime_hero_card.dart, lib/features/settings/widgets/ai/routing_section.dart, test/features/settings/widgets/ai/engine_picker_test.dart, test/features/settings/widgets/ai/runtime_hero_card_test.dart, test/features/settings/widgets/ai/routing_section_test.dart

#### What

engine_picker.dart (import core/widgets/model_logo.dart):
- `_row(...)` gains `String? logoOf`: the model whose maker's logo takes the icon's place.
  - `final glyph = Icon(icon, size: 13, color: Colors.white.withValues(alpha: 0.6));`
  - The slot becomes `Padding(padding: EdgeInsets.only(top: 1), child: logoOf == null ? glyph : ModelMark(model: logoOf, size: 13, fallback: glyph))`.
  - At 13 px the slot keeps its width, so labels stay aligned. An unknown or blank name keeps the icon.
- Pass logoOf:
  - DS4: `ref.watch(ds4ShownModelProvider)`, the value it already shows.
  - Qwen: `profile.fixedModel`.
  - Ollama and Personalizzato: `chosen` (an empty string keeps the brain).
  - Each «In memoria» row: `m.name`, falling back to AppIcons.memory.
- Update the `_modelRows` doc: each model row has its maker's logo in the icon's place.

runtime_hero_card.dart, `_modelLine(String? model)` returns `Row(children: [ModelMark(model: model, size: 14, gap: 6), Flexible(child: model == null ? line : Tooltip(message: model, child: line))])`. A null model draws nothing, like the «Riserva» line's precedent (lines 356–363).

routing_section.dart:
- New `_modelLine(String text, String? model)` = `Padding(padding: EdgeInsets.only(top: 3), child: Row(children: [ModelMark(model: model, size: 14, gap: 6), Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: <today's _mono style, as a shared const>))]))`.
- Primary hop: `_modelLine(model.isEmpty ? 'nessun modello scelto' : model, model)`.
- Non-Ollama reserve: `_modelLine(model, model)`.
- `_mono` stays for the custom URL.

No badge at any of these sizes, since all are below 24 px.

#### Tests (write first)

Write first.

In engine_picker_test.dart, a new group '«Modello» e «In memoria»: il logo del modello accanto al nome', at width 1800:
1. 'the «Modello» row carries the model's logo in place of the brain', with the default settings (Ollama model qwen3:32b):
- findModelLogo(ModelMaker.qwen, size: 13) in the Ollama, Personalizzato and Qwen tiles;
- findModelLogo(ModelMaker.deepseek, size: 13) in the DS4 tile;
- byIcon(AppIcons.brain) inside EnginePicker finds nothing.
2. 'a model with no known maker keeps the brain' (ollamaModelName 'foo-bar'): the Ollama and Personalizzato tiles have no 13 px ModelLogo and exactly one byIcon(AppIcons.brain) each.
3. '«In memoria» carries the loaded model's logo' (live.ollamaLoaded [gemma3:12b 5 GiB, foo:1b 1 GiB]): findModelLogo(ModelMaker.google, size: 13) and byIcon(AppIcons.memory) each find one widget in the Ollama tile.
4. In the two DS4 tests (the GLM menu choice, and DS4 up holding glm-5.3-flash), add findModelLogo(ModelMaker.zai, size: 13) in the DS4 tile.
5. Narrow three existing tests to the header's logo with `find.descendant(of: find.byType(EngineMark), matching: find.byType(ModelLogo))`, because the 13 px row logos are not the header's:
- 'a model with no known maker leaves its tile as it was';
- 'at 1,3 and $width px no logo sits beside a cut name';
- 'with twice the text, a logo that shows keeps its 24 px'.

In runtime_hero_card_test.dart, 'the model line carries its model's logo':
- Ollama with gemma3:12b: findModelLogo(ModelMaker.google, size: 14) inside `find.ancestor(of: find.text('gemma3:12b'), matching: find.byType(Row)).first`.
- Custom with foo-bar and http://127.0.0.1:9000/v1: no ModelLogo of size 14 in that Row.

In routing_section_test.dart, 'each hop names its model with the model's logo':
- With _today: findModelLogo(ModelMaker.qwen, size: 14) in route-hop-primary.
- With _today.copyWith(aiFallbackBackend: 'ds4'): findModelLogo(ModelMaker.deepseek, size: 14) in route-hop-reserve.

### Change 6: Engines show their service's official logo

Files: lib/features/settings/widgets/ai/engine_mark.dart, lib/core/services/model_brand.dart, lib/features/settings/widgets/ai/engine_picker.dart, lib/features/settings/widgets/ai/runtime_hero_card.dart, lib/features/settings/widgets/ai/routing_section.dart, lib/features/settings/widgets/ai/agent_models_section.dart, lib/features/settings/widgets/ai/model_params/profile_summary.dart, test/features/settings/widgets/ai/engine_mark_test.dart, test/core/services/model_brand_test.dart, test/features/settings/widgets/ai/engine_picker_test.dart, test/features/settings/widgets/ai/runtime_hero_card_test.dart, test/features/settings/widgets/ai/routing_section_test.dart

#### What

engine_mark.dart:
`class EngineMark extends ConsumerWidget { const EngineMark({super.key, required this.engine, this.size = 16, this.gap = 0}); static double widthOf(LocalAiBackend engine, {required double size}) => switch (engineLogo(engine)) { ServiceLogos(:final logos) => ServiceMark.widthOf(logos.length, size), ModelBrandLogo() => size }; }`
- build keeps today's guard `final gguf = engine == LocalAiBackend.llamacpp && size >= kModelLogoBadgeMinSize ? ref.watch(qwenVramModelProvider) : null;`, so no other engine and no small mark reads Qwen's state.
- It returns `switch (engineLogo(engine, qwenGguf: gguf)) { ServiceLogos(:final logos) => ServiceMark(logos: logos, size: size, gap: gap), ModelBrandLogo(:final brand) => ModelMark.brand(brand: brand, size: size, gap: gap) }`.
- New class doc: the official logo of the service the engine runs on, for places that name the engine alone (the user's choice of 2026-11-20, afternoon, which replaces the model logo chosen that morning). Qwen keeps Qwen's logo, with the huihui-ai badge from 24 px. Where a model is named, alone or as «motore · modello», use ModelMark.

model_brand.dart: delete engineBrand and its doc (lines 123–144), and the imports of local_ai_presets.dart and qwen_model.dart.

engine_picker.dart:
- Add `static const _markSize = 24.0; static const _markGap = 8.0;`.
- Header: `if (showLogo) EngineMark(engine: _b, size: _markSize, gap: _markGap)`. The header no longer watches ds4ShownModelProvider; the «Modello» row still does. Comment: «Il logo ufficiale del servizio (scelta dell'utente, 2026-11-20 pomeriggio); il modello ha il suo logo nella riga «Modello».»
- `_logoFitsInHeader` gains `required double markWidth`, passed as `EngineMark.widthOf(_b, size: _markSize) + _markGap`. It measures `lines(nameWidth - markWidth)` and `lines(nameWidth - markWidth - 1)` in place of 32 and 33.
- Rewrite that method's doc to say the mark is one 24 px logo or Personalizzato's three (53.76 px) plus its 8 px gap. Rewrite the `_EngineTile.width` doc to say it measures whether the engine's logo leaves the name its room.
- New intro copy: «Quattro motori: tre server su questa macchina e uno all'indirizzo che scrivi. Il motore decide dove vive il modello e quanto va veloce; la GPU ne regge uno grande per volta.»

runtime_hero_card.dart: `EngineMark(engine: preset, size: 40, gap: 12)`. Comment: the official logo of the engine's service, the largest in the app; the model has its logo on the line below.

routing_section.dart:
- Hops: `EngineMark(engine: primary, size: 20, gap: 8)` and `EngineMark(engine: reserve, size: 20, gap: 8)`.
- Reserve-engine menu items: `EngineMark(engine: b, gap: 8)`.
- Delete the comment 'Ollama as reserve runs the reserve's model.'.
- `_engineDropdown(LocalAiBackend primary, LocalAiBackend reserve, bool on)` drops its unused `settings` parameter.
- `_HopBox.mark` doc: the official logo of the hop's engine, before its name.
- A reserve is never Personalizzato (fallbackFor, and the menu excludes it), so the trio appears only in the primary hop.

agent_models_section.dart (import core/widgets/model_logo.dart and core/services/engine_profiles.dart instead of engine_mark.dart):
- Menu items: `ModelMark(model: choice.model, gap: 8)`.
- Chip: `ModelMark(model: _logoModel(a), gap: 6)` with `static String? _logoModel(AgentModelOverride a) { final m = a.model?.trim() ?? ''; return m.isEmpty ? EngineProfile.of(LocalAiPresets.parse(a.backendId)).fixedModel : m; }`. Its doc: a null or blank model is the backend's own, so Qwen keeps Qwen's logo.
- Pixels are identical to today.

profile_summary.dart: `mark: id == ModelProfileId.background ? null : ModelMark(model: model, size: 14, gap: 6)`, importing '../../../../../core/widgets/model_logo.dart' instead of '../engine_mark.dart'.

#### Tests (write first)

Write first.

engine_mark_test.dart, rewritten (_pump unchanged):
1. 'Ollama shows its llama, whatever model it runs': with ollamaModelName 'gemma3:12b', findServiceMark([ServiceLogo.ollama], size: 16) finds one; find.byType(ModelLogo) finds nothing.
2. 'DS4 shows DwarfStar's symbol, not DeepSeek's whale' (24 px): findServiceMark([dwarfStar], size: 24) finds one, SvgPicture finds one, findModelLogo(deepseek) finds nothing.
3. 'Personalizzato shows Claude, ChatGPT and Google as one mark' (24 px, gap 8): findServiceMark([claude, chatGpt, google], size: 24) finds one, LogoTile finds three, and getSize(EngineMark) ≈ Size(61.76, 24).
4. Keep "Qwen's badge follows the GGUF chosen in the menu" and "a small Qwen mark never reads Qwen's state (no probe)" as they are.
5. New 'no engine but Qwen reads Qwen's state, even at 24 px': ollama, ds4 and custom at 24 with qwenVramModelProvider overridden to throw a StateError; takeException is null.
6. New 'widthOf is the width drawn': every engine × 16/20/24/40 with gap 0; getSize(EngineMark).width ≈ EngineMark.widthOf(engine, size: s).
7. Delete 'an unknown model keeps the fallback'.

model_brand_test.dart: delete the group 'engineBrand: the model an engine runs' (lines 125–178) and the imports only it used.

engine_picker_test.dart: rename the group to 'i loghi dei servizi'. Its comment: the user's choice of 2026-11-20, afternoon — the engine shows its service's logo, Qwen keeps Qwen's, and the model has its logo in its row.
1. 'each tile shows its service's official logo; Qwen keeps Qwen's' (1800):
- Ollama: findServiceMark([ollama], size: 24).
- DS4: [dwarfStar].
- Personalizzato: [claude, chatGpt, google].
- Qwen: findModelLogo(qwen, size: 24).
- No 24 px ModelLogo in the Ollama, DS4 or Personalizzato tile.
2. The two DS4 tests: findServiceMark([dwarfStar], size: 24) instead of zai at 24. The 13 px zai from change 5 stays.
3. foo-bar: the ServiceMarks are present in the Ollama and Personalizzato tiles.
4. 'a long model id still fits a narrow tile' (360): findModelLogo(qwen, size: 13) in the Ollama tile, with no exception.
5. 'at 1,3 and $width px no logo sits beside a cut name': in a cut tile, find.byType(EngineMark) finds nothing.
6. 'with twice the text, a mark that shows keeps its size' (420, 2,0): every EngineMark has Size(EngineMark.widthOf(m.engine, size: 24) + 8, 24).
7. New 'Personalizzato in use: its three logos beside a whole name': 1800 px; aiBackendPreset 'custom', ollamaEndpoint 'http://127.0.0.1:9000/v1'; EngineLive.up {ollama: true, llamacpp: true, custom: true}. The trio at 24 is in the custom tile, and its name's RenderParagraph.didExceedMaxLines is false.
8. New 'Personalizzato in use on a crowded four-column row: no trio rather than a cut name': 1100 px, same settings. The trio finds nothing in the custom tile, and the name is not exceeded.
9. New 'the intro names three servers here and one at the address you write': textContaining('tre server su questa macchina') finds one; textContaining('quattro server') finds nothing.
10. New 'the logos add nothing a screen reader reads' (1800, custom in use, ensureSemantics):
- `find.semantics.byPredicate((n) => n.getSemanticsData().flagsCollection.isImage)` finds nothing;
- no tile's `getSemantics(_tile(b)).label` matches RegExp('Claude|ChatGPT|Google');
- the custom tile is still isSelected.

runtime_hero_card_test.dart: rename the group to 'il logo del servizio; il modello nella sua riga'.
1. One case per preset:
- llamacpp → findModelLogo(qwen, size: 40).
- ds4 → findServiceMark([dwarfStar], size: 40).
- ollama with gemma3:12b → findServiceMark([ollama], size: 40), plus google at 14 on the model line.
- custom with http://127.0.0.1:9000/v1 and foo-bar → the trio at 40, and no 14 px ModelLogo on the model line.
2. 'DS4 holding another model…': findServiceMark([dwarfStar], size: 40) and findModelLogo(zai, size: 14).
3. New 'custom at 2,0 and 800 px: the header does not overflow': view 800×1600, textScaleFactorTestValue 2; takeException is null.
4. The «Riserva» and huihui tests stay.

routing_section_test.dart (update the group's comment):
1. 'each hop shows its engine's logo, and the model's beside the model':
- primary: findModelLogo(qwen, size: 20) and findModelLogo(qwen, size: 14);
- reserve: findServiceMark([ollama], size: 20), and findModelLogo(mistral, size: 20) finds nothing.
2. 'the reserve engine menu: each engine with its official logo': once open, findServiceMark([dwarfStar], size: 16) finds one and findModelLogo(deepseek, size: 16) finds nothing.
3. 'a long reserve model still fits a narrow section': findServiceMark([ollama], size: 20) and findModelLogo(qwen, size: 16) in the reserve hop (the selected item of «Modello per Ollama»).
4. New 'Personalizzato as the primary: its three logos in the hop' (custom, the endpoint, model qwen3:32b): the trio at 20 and qwen at 14 in route-hop-primary. Then at textScaleFactorTestValue 2 (900 px), takeException is null.
5. New 'a DS4 reserve: DwarfStar on the hop, DeepSeek beside its model': aiFallbackBackend 'ds4' gives findServiceMark([dwarfStar], size: 20) and findModelLogo(deepseek, size: 14) in route-hop-reserve.

These must pass without edits: agent_models_section_test (zai, qwen, google and deepseek at 16), model_params_section_test (qwen at 14 in each row), model_logo_test, model_mark_test and settings_keyboard_test.

### Change 7: Personalizzato's header keeps the height of a header with a pill

Files: lib/features/settings/widgets/ai/engine_picker.dart, test/features/settings/widgets/ai/engine_picker_test.dart

#### What

1. Key the header Row with `ValueKey('engine-tile-${_b.name}.header')`.

2. Add `static double _pillHeight(BuildContext context)` next to `_logoFitsInHeader`:
- a TextPainter of 'Spento' in `DefaultTextStyle.of(context).style.merge(const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600))`, with the same textScaler and direction;
- layout, then `10 + math.max(painter.height, 9)` (StatusPill has 5 px above and below its label; the busy spinner is 9);
- then dispose.

3. When `pill == null` (Personalizzato not probed), end the Row with `SizedBox(width: 0, height: _pillHeight(context))`.

4. Comment: as tall as a header with a pill. Personalizzato's rows started 2–4 px higher than the others' and moved once the first probe answered. The box is zero wide, so the name and the trio keep their room.

#### Tests (write first)

Write first, in engine_picker_test.dart: 'Personalizzato's header is as tall as one with a pill', at textScaleFactorTestValue 1.3 and width 1800.
- Expect getSize(header(custom)).height ≈ getSize(header(ollama)).height.
- Expect no StatusPill in the custom header.
- Why 1,3: in the test font the pill (10 + 14.95) is taller than the 24 px logo only from 1,3, and both names fit one line there.
- Today this fails: 24 against 24.95.

### Change 8: Tiles and «Come funziona» on the settings glass, so the light theme reads

Files: lib/features/settings/widgets/ai/engine_picker.dart, test/features/settings/settings_light_theme_contrast_test.dart

#### What

engine_picker.dart (import ../settings_card.dart and ../settings_group_header.dart):

1. EnginePicker's intro: `style: SettingsText.helper.copyWith(color: SettingsGroupHeader.descriptionColorOf(context))`, which is white in light and white 60 % in dark.

2. In _EngineTileState.build:
- `final surface = HudTheme.panel.withValues(alpha: SettingsCard.panelAlphaOf(context));`
- the Ink colour becomes `widget.selected ? Color.alphaBlend(AppColors.brandCoral.withValues(alpha: 0.08), surface) : surface`;
- the border does not change (coral 1.5 px chosen, white 12 % 1 px otherwise).

3. _Explanation's colour: `HudTheme.panel.withValues(alpha: SettingsCard.panelAlphaOf(context))`. Radius stays 10.

4. `_Tag(this.text, this.color, {this.ink})`, where `ink` is the text colour and defaults to `color`. _MissingTag passes `ink: _missingInk` with `static final _missingInk = Color.lerp(HudTheme.amber, Colors.white, 0.2)!`.

5. Comment with the numbers:
- On the light gradient, white at 3 % left the tiles' text at 2.6–3.3:1 and the coral border at 1.5:1. On the glass: about 5.2:1 for text and 3.4:1 for the border.
- The amber tag goes from 4.3:1 to 5.0:1 once lightened.
- Dark theme: the unselected fill moves by 2 or less per channel; the selected fill moves from (47,33,75) to (53,37,78).

#### Tests (write first)

Write first, in settings_light_theme_contrast_test.dart, inside the existing `for (final dark in [false, true])` loop: 'the engine tiles read on the page — $theme theme'.

Setup:
- `_pumpPage(t, dark: dark, size: Size(1280, 900), settle: false, settings: ExtendedAppSettings(aiBackendPreset: 'llamacpp', ollamaModelName: 'mistral-24b', ollamaEndpoint: 'http://localhost:8080'), child: SingleChildScrollView(child: Padding(padding: EdgeInsets.all(24), child: EnginePicker(onSelect: (_) {}))), overrides: [...])`.
- Overrides:
  - enginesLiveProvider → EngineLive(up {ollama: true, ds4: false, llamacpp: true}, qwen: the metrics of engine_picker_test's _qwenMetrics);
  - engineControlProvider → a fake that runs no process;
  - engineProbeProvider → EngineProbe(getJson: (_) async => null);
  - ds4LoadedModelProvider → null;
  - ollamaAvailableModelsProvider → ['qwen3:32b'].
- Two extra pumps, then `shot = await _shoot(t)`.

Assertions:
- `_expectReads(_inkOf(t, f), shot.at(_leftOf(t, f)), what)` at 4.5:1 or better for each of:
  - textContaining('Quattro motori');
  - the first 'Dove vive';
  - 'Tutto in VRAM, niente SSD';
  - 'ds4-server, avviato da ds4ctl';
  - 'non installato';
  - 'dal vivo';
  - textContaining('backend Go');
  - textContaining('Qwen tiene');
  - textContaining('Come funziona').
- In the chosen Qwen tile, the border pixel at (rect.left + 0.5, rect.center.dy) against the pixel 5 px inside: contrastRatio at least 3.0.
- Dark only: the Ollama tile's surface pixel at (rect.right − 6, y) is within ±6 per channel of Color.alphaBlend(white 3 %, the page pixel at rect.right + 6, y), which is today's fill.
- Before the change, the light theme fails at 2.6–3.3:1.

### Change 9: Review pictures, project instructions, and the final gates

Files: test/features/settings/settings_png_test.dart, .claude/CLAUDE.md, lib/core/services/model_maker.dart

#### What

1. settings_png_test.dart: add the PNG cases 'settings_engine_custom_1280' (dark) and 'settings_engine_custom_1280_light':
- home: ModernSettingsScreen(initialTabIndex: 0);
- settings: ExtendedAppSettings(aiBackendPreset: 'custom', ollamaEndpoint: 'http://127.0.0.1:9000/v1', ollamaModelName: 'qwen3:32b');
- list them in the file's header comment.

2. .claude/CLAUDE.md, the bullet «Loghi dei modelli» (lines 75–81). Replace its last sentence with: «Per un modello, anche in «motore · modello», `ModelMark`. Dove c'è solo il motore, il logo ufficiale del suo servizio (scelta dell'utente, 2026-11-20 pomeriggio): il lama di Ollama, il simbolo di DwarfStar, Qwen tiene il suo (distintivo huihui-ai da 24 px), Personalizzato Claude · ChatGPT · Google in un segno solo (illustrativo: l'app non manda chiavi); registro `ServiceLogo` (`lib/core/services/service_logo.dart`, file in `assets/images/engine_logos/`, fonte e data nel doc), widget `EngineMark`.»

3. In ModelMaker's doc, add one line: openai.webp and google.webp also serve ServiceLogo.chatGpt and ServiceLogo.google.

4. Run the three gates: `dart format lib test && flutter analyze && flutter test`.

5. Render with SETTINGS_PNG and open: settings_engine_1280, settings_engine_1280_light, settings_engine_800, settings_engine_custom_1280 (dark and light), settings_agent_1280 and page_model_params.

6. Push only with the user's explicit OK.

#### Tests (write first)

Two new PNG cases in settings_png_test.dart. They are skipped without SETTINGS_PNG.

The gate for this output is to open each picture and check:
- The llama, DwarfStar and the trio at 24 in the tiles.
- At 1280, the trio whole beside «Personalizzato» with its «Spento» pill.
- DwarfStar and the trio at 40 in the engine card and at 20 in the hops.
- The 13 and 14 px model logos on «Modello», «In memoria», and the card's and the hops' model lines.
- The light theme's tiles drawn as dark glass, with the coral border clear.
- The cut readable in both themes.
- The agent chips and the «Come risponde» rows unchanged.

settings_keyboard_test must stay green: nothing focusable and no tooltip was added.
