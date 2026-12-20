# Kit del progetto — design

Data: 2026-10-18 · Stato: approvato su delega dell'utente («procedi tu») — design vincente di un pannello a tre giudici, con gli innesti · Branch: `feat/project-kit` da `main` (f351cc08, dopo ricerca/fonti e wizard/Rust)

## Obiettivo

Un posto solo, per progetto, dove impostare **identità** (nome, tagline, logo, palette, font), **descrizione**, **piano**, **regole** e **impostazioni** (comandi, porta, target), e far sì che l'identità venga **applicata secondo l'architettura** del progetto e **letta dall'agente** in ogni prompt. Niente schermata nuova: il Kit entra nel sistema di pannelli che il progetto ha già.

## Stato di partenza (verificato nel codice)

- `project_detail_screen.dart` (2478 righe): header con `Icons.flutter_dash` fisso (r. 1217), menu ⋯ piatto con 10 voci, pannelli fluttuanti per id (`description`, `rules`, `memory`, `skills`, `plan`, `sources`, `git`, `agents`, `sourcemap`, `emulator`) via `_float(id)` / `_popOutButton(id)`; il rail si ricostruisce a ogni chunk di console (`_descriptionCache`, r. 255).
- `ProjectManifest.copyWith` accetta solo `onboarded`, `run`, `postgresPort` (r. 103).
- `projectAssistantContext` (`project_context.dart`) è l'unico punto di composizione: descrizione → regole → memoria → skill → piano → stack; chat, runner, team, coda e MCP `project_context` passano di lì.
- `ExecutionPolicy.contextPaths` (`execution_policy.dart` r. 214) già vieta a `write_file`/`edit_file` i file di contesto con rimando a `propose_update`: il guard per il brand è **una riga in più**, non infrastruttura nuova (i giudici lo davano per inesistente: nel branch c'è).
- `file_picker` e `desktop_drop` sono in pubspec (usati da `chat_input_bar.dart`); **`flutter_svg` no**, e nessun encoder ICO.
- `Ctrl+K` è già «Scrivi al Core»: nessuna scorciatoia per il Kit.

## Decisioni

1. **Il Kit è una card nel rail + due pannelli nuovi**, non una schermata (design vincente). La card riassume; i pannelli «Identità» e «Impostazioni» si aggiungono a Descrizione/Regole/Piano nel sistema esistente.
2. **Identità = dati, non prosa**: `.brainiac/identity.json` scritto solo dal pannello; l'agente la **legge** dal prompt e la **propone** con `propose_update field=identity` (innesto design 3, *scelta mia*: riuso del flusso proposte invece di un form parallelo).
3. **Applica = file posseduti dal Kit, mai regex sul codice dell'utente** (fatal flaw b): il Kit scrive solo file generati con intestazione marker; il cablaggio in `main.dart`, `layout.tsx`, `index.html`, `application.properties` ecc. è un brief per l'agente, rivisto come ogni run.
4. **Revisione prima della scrittura** (innesto design 3): «Applica» mostra elenco file nuovi/sovrascritti con diff per i testuali e anteprima+dimensioni per i binari, spunta per file, nessuna riga non deselezionabile (fatal flaw e).
5. **Ledger per generatore** (innesto design 3): `applied[generatorId] = fingerprint`, così cambiare un colore invalida tema e CSS ma non le icone.
6. **Generatori Flutter solo per app** (fatal flaw d): `mobile.flutter`, `desktop.flutter`, `game.flame`, adottati `kind flutter` con `targets`; `library.dart` riceve solo `description:` via agente.
7. **README come generatore universale** (innesto design 3): «Applica» non è mai vuoto.
8. **Logo**: PNG canonico; JPG/WebP ri-codificati in PNG via `dart:ui`; SVG conservato verbatim e usato solo dove i browser lo accettano. Dettagli in «Pipeline logo».
9. **Tailwind v3/v4 rilevato** (innesto design 1): `@theme` solo con `@import "tailwindcss"` in `globals.css`.
10. **Guard scrittura**: `.brainiac/identity.json` e `.brainiac/identity/` entrano in `contextPaths`.
11. **Coerenza pannelli**: testata + barra Salva condivise e icone Lucide adottate da Descrizione/Regole/Memoria/Skill (un commit per pannello); `canClose` su `FloatingPanel` entra come parametro facoltativo (null = chiude subito: git/sourcemap/emulatore invariati), con la domanda «Scartare le modifiche?» solo per i pannelli sporchi (scelta mia su delega).

## Componenti

### 1. Modello e servizio — `lib/features/ai_assistant/services/project_identity_service.dart`

`ProjectIdentity` immutabile, `copyWith`, `toJson`, `tryFromJson` difensivo (null su schema sconosciuto o colore malformato: mai mezza identità, come `ProjectManifest`). `load/save` sincroni → `bool`. `fingerprintFor(generatorId)` = FNV-1a 32 bit dei soli campi che quel generatore consuma (puro Dart, nessun `crypto`).

Schema `<project>/.brainiac/identity.json`:

```json
{
  "schema": 1,
  "name": "Palestra Pro",
  "tagline": "Iscritti, abbonamenti, tornello",
  "logo": { "png": "identity/logo.png", "svg": "identity/logo.svg", "width": 1024, "height": 1024 },
  "colors": {
    "primary": "#6366F1",
    "secondary": "#7C3AED",
    "accent": "#FB923C",
    "background": { "light": "#FFFFFF", "dark": "#1E1B4B" },
    "surface":    { "light": "#F4F4F5", "dark": "#2A2550" },
    "text":       { "light": "#111827", "dark": "#F4F4F5" }
  },
  "schemes": "both",
  "fonts": { "display": "Inter", "body": "Inter", "mono": null },
  "applied": { "flutter.theme": "9f3a1c20", "flutter.icons": "c01d77e4", "readme": "0b55aa10" },
  "updatedAt": "2026-10-18T10:22:00Z"
}
```

Vincoli: `name` 1–60 (default Title Case della cartella, o `name` da pubspec/package.json), `tagline` ≤ 80, colori `#RRGGBB` maiuscoli, `primary` obbligatorio, `secondary`/`accent` null ammessi, `schemes ∈ both|light|dark`, `logo` null se assente (PNG e SVG convivono: salvare l'uno non tocca l'altro, e «Rimuovi» può togliere uno o entrambi; con `pngDigest` e `svgDigest` facoltativi, uno per formato: FNV-1a 32 bit, 8 caratteri esadecimali minuscoli, dei byte del file salvato — distinguono due loghi con lo stesso percorso e la stessa dimensione, così lo scambio del PNG o dell'SVG invecchia le sole derivate che li consumano; scritti solo se presenti), `fonts` nomi di famiglia soltanto. Colori «on» (bianco/nero su primario) e ratio di contrasto **non** si memorizzano: li calcola `lib/core/theme/contrast.dart` (luminanza relativa WCAG 2.1, `contrastRatio`, `onColor`). `lib/core/theme/palette_suggest.dart`: «Suggerisci dal primario» (HSL: superfici chiare L 98/95 %, testo L 10 %; scure L 10/15/96 %) e «Estrai dal logo» (quantizzazione 4 bit RGB dei pixel con alpha ≥ 128 su una copia di al più 48×48 campionata senza interpolazione, così escono solo colori che il logo ha davvero e nessuna sfumatura tra due; alfa «straight», non premoltiplicato; top 3).

### 2. Logo — `lib/core/services/logo_raster.dart`

Solo `dart:ui`: `decode(bytes)` → `instantiateImageCodec(targetWidth/Height)` → `toByteData(png)`; variante `padded(size, background)` con `PictureRecorder` (logo all'80 % su fondo primario) per maskable/adaptive. Import: cap 4 MB, lato ≤ 2048 (downscale), non quadrato ammesso (letterbox trasparente). Derivate generate **solo in Applica** (non a ogni Salva) e non versionate in `.brainiac/`.

**Cosa può fare senza dipendenze**: PNG/JPG/WebP → PNG; resize; padding; colori dominanti; anteprima PNG. **Cosa non può**: renderizzare o rasterizzare SVG (anteprima = monogramma + chip «SVG · 12 KB»), produrre `.ico` (i target web usano `<link rel="icon" type="image/png">`; `favicon.ico` di Next viene *proposto* in cancellazione, spuntabile). Se `rsvg-convert` è nel PATH il pannello offre «Converti in PNG» via `CommandRunner`; altrimenti: «per icone serve anche un PNG ≥ 512 px».

### 3. Widget condivisi

- `lib/core/widgets/project_logo.dart` — `ProjectLogo(projectPath, size)`: PNG → `Image.memory`; altrimenti monogramma della prima lettera su `colors.primary` (o `HudTheme.accent` senza identità). Sostituisce `Icons.flutter_dash` nell'header (22 px); riusabile nelle card dashboard in seguito.
- `lib/features/ai_assistant/widgets/project/panel_chrome.dart` — `ProjectPanelHeader` (icona Lucide 18 px, titolo, hint, trailing) e `ProjectPanelSaveBar` (stato «Salvato» / «Non sono riuscito a scrivere <file>» / «Salva», Ctrl+S). Lo schema `_dirty/_justSaved/_saveFailed` di `project_description_panel.dart` diventa il contratto per tutti.
- `lib/core/widgets/diff_view.dart` — estratto da `proposal_review_dialog.dart` (`lineDiff` + `_DiffRow` ripiegato), usato da revisione proposte e revisione Applica.

### 4. Kit card — `lib/features/dashboard/widgets/project_kit_card.dart`

`HudPanel` titolo «KIT», icona `AppIcons.palette`, montato sopra `_verticalStack` in `_dockedContext` (`Column([KitCard, Expanded(stack)])`, ~150 px; nel drawer su schermo stretto). Righe: logo 40 px + nome + tagline; swatch 18 px con tooltip ruolo+hex e badge contrasto; chip di stato «Descrizione ✓/–», «Regole ✓/–», «Piano 3/8»; monospace `flutter run -d linux · :8080` con badge kind; `Wrap` di `ActionChip` **Identità · Descrizione · Regole · Piano · Impostazioni** → `_float(id)`. Riga ambra «Identità modificata, non applicata · Riapplica» quando un fingerprint del ledger è stale. Stato vuoto: monogramma + «Nessuna identità: aprila da Identità». Pop-out con id `kit`.

Dati da `kitStatusProvider` (`lib/features/dashboard/providers/project_kit_provider.dart`, `autoDispose.family<KitStatus, String>`): un solo read dei 5 file, invalidato da `_refreshProject` e dagli `onSaved` dei pannelli. **Nessun IO in build**.

### 5. Entry point in `project_detail_screen.dart` (commit minimo)

Header: `ProjectLogo` al posto del dash; sottotitolo `tagline ?? descrizione`. Menu ⋯: titolo non selezionabile «KIT DEL PROGETTO» (`PopupMenuItem enabled: false`, `HudTheme.accent` 11 px, letterSpacing 2) sopra Identità · Descrizione · Regole · Piano · Impostazioni; sotto, «ALTRO»: Memoria · Skill · Fonti · Emulatore. `first_steps_card.dart`: riga «Dai un'identità al progetto →» per progetti senza `identity.json`.

### 6. Pannello «Identità» — `project_identity_panel.dart` (480×620)

Sezioni con etichette: **Nome**, **Tagline** (contatore ≤ 80), **Logo** (drop target `DropTarget` + «Scegli file…» `png/jpg/webp/svg`, anteprima, «Rimuovi», avviso «< 512 px» o «SVG: serve anche un PNG»), **Palette** (sei `HexSwatchField`: chip + campo esadecimale + popover con 3 slider HSL e «Incolla»; sotto, **Contrasto**: badge AA ≥ 4.5 / AAA ≥ 7 / ✗ per testo/sfondo e testo/superficie chiaro e scuro, e bianco-o-nero su primario; avvisa, non blocca), bottoni **Suggerisci dal primario** e **Estrai dal logo** (solo PNG), **Schemi** (Chiaro e scuro / Solo chiaro / Solo scuro), **Font** (tre nomi, nota «il file del font lo aggiungi tu»). `ProposalBanner` per `field: identity` (JSON diff nella revisione esistente; `ResearchButton` nascosto). Barra: `ProjectPanelSaveBar` + **Applica al progetto ▸** (abilitato dopo Salva). Stato dal `projectIdentityProvider` (`NotifierProvider.autoDispose.family`), condiviso con header e card.

### 7. Pannello «Impostazioni» — `project_settings_panel.dart` (460×560)

Card **Stack** in sola lettura: tipo (`AppType.label`), ricetta/stack rilevato, kind, forma, requisiti (`ToolReq` + `which`, spunta verde/rossa), «Rileva di nuovo» per gli adottati. Form: **Avvia · Compila · Test · Verifica · Pulisci** (monospace, vuoto = non disponibile, `{port}` evidenziato, avviso se un server è in catena `&&`), **Porta** (1024–65535, errore se occupata per `port_allocator`), **Apri** (rifiuta tutto ciò che non passa `isLoopbackUrl`), **Target** (`FilterChip` android/linux/web, solo Flutter), **Primi passi** (`onboarded`), **PostgreSQL** (porta sola lettura). Bottoni **Ripristina dalla ricetta** (`recipeById`, tiene la porta) e **Salva**. Senza manifest: «Usa questi comandi» (logica di `AdoptStackCard`). Dopo il salvataggio: `ProjectRunner` invalida `_kindCache` + `_refreshProject`, così «Avvia» usa i comandi nuovi. `ProjectManifest.copyWith` esteso a tutti i campi (schema invariato).

### 8. Applica — `lib/core/services/brand_apply/`

`brand_generator.dart`: `abstract BrandGenerator { id; label; bool applies(ProjectProbe); KitProposal plan(identity, raster, probe); }` dove `ProjectProbe` (exists/read/list, in-memory nei test) e `KitProposal = (changes: [FileChange(path, text|bytes|delete, previous)], notes: [String])`. `brandGeneratorsFor(projectPath)` risolve su `manifest.recipe/kind/targets`, `DetectedStack.id` e sonde di file. `ProjectFileWriter`: solo dentro la radice, niente `..`, symlink rifiutati, cartelle create.

Dialog `kit_review_dialog.dart` (da «Applica al progetto» o «Riapplica»): a sinistra l'elenco (nuovo / sovrascrivo / salto perché modificato dopo l'ultima applicazione — spunta per riattivarlo), a destra `DiffView` o anteprima binaria «192×192 · 8 KB», box **Note** (ciò che il generatore non fa), **Applica** / **Annulla**. Dopo: snackbar «7 file scritti», ledger aggiornato, `sourceChangesProvider.wroteFile` per il rescan, e bottone **Collega con l'agente** che **prefilla il composer** (`composerPrefill`) con il brief dello stack + le note (niente run silenziosa in coda).

| Stack | File generati (posseduti dal Kit, intestazione `GENERATED by BrainiacPlus Kit from .brainiac/identity.json — do not edit`) | Come |
|---|---|---|
| `mobile.flutter`, `desktop.flutter`, `game.flame`, adottato `flutter` con targets | `lib/brand/brand_tokens.dart` (`BrandTokens` 9 `Color` const, `ColorScheme light()/dark()` da `fromSeed(primary)` con surface/onSurface sovrascritti, `ThemeData` con `fontFamily`); con PNG: `android/app/src/main/res/mipmap-{m,h,xh,xxh,xxxh}dpi/ic_launcher.png` 48/72/96/144/192 **salvo** `mipmap-anydpi-v26/ic_launcher.xml` presente (nota, non sovrascrive); se `web/`: `web/favicon.png` 32, `web/icons/Icon-192/512.png`, `Icon-maskable-192/512.png`, chiavi `name/short_name/theme_color/background_color` in `web/manifest.json`. Linux: nessuna icona (nota) | revisione + brief agente: «MaterialApp(theme: BrandTokens.light(), darkTheme: …), name/description in pubspec, label in AndroidManifest» |
| `web.vite-react`, adottato `node.vite` | `src/brand/tokens.css` (`:root{--brand-*}`, `@media (prefers-color-scheme: dark)` e `.dark` secondo `schemes`); `public/favicon.png` 32, `apple-touch-icon.png` 180, `icon-512.png`, `favicon.svg` se SVG | revisione + brief: import in `main.tsx`, `<title>`, link icona in `index.html` |
| `fullstack.next`, adottato `node.next` | `src/app/brand.css` (variables + `@theme inline {--color-brand-*}` solo se `globals.css` contiene `@import "tailwindcss"`); `src/app/icon.png` 512 e `apple-icon.png` 180 (convenzione App Router); `favicon.ico` proposto in cancellazione | revisione + brief: `@import "./brand.css"` in `globals.css`, `metadata.title/description` in `layout.tsx`, con v3 `theme.extend.colors` |
| `site.astro`, `site.static` | `src/styles/brand.css` (static: `css/brand.css`), `public/favicon.png` + `favicon.svg` | revisione + brief: link nel layout, `<title>`/`<meta description>` |
| `extension.wxt` | `public/icon/{16,32,48,96,128}.png` (raccolte da WXT) | revisione + brief: `manifest.name/description` in `wxt.config.ts` |
| `api.fastapi`, `api.go`, `api.spring-boot`, `api.axum`, `bot.telegram` | nessun file di palette (sezione colori collassata «Questo stack non ha un'interfaccia») | solo brief: `FastAPI(title=, description=)`, `spring.application.name`, banner axum, testo `/start`; per il bot «carica `identity/logo.png` in BotFather → Edit Botpic» |
| `cli.python`, `cli.rust`, `library.*`, `native.cmake`, `data.marimo`, `other.blank` | nessun file | solo brief: `description` in pyproject/Cargo.toml/pubspec, `project(DESCRIPTION)` in CMake, `about`/`description=` dei parser |
| **tutti** | regione marker `<!-- brainiac:brand start/end -->` in cima a `README.md` (logo 96 px, `# Nome`, tagline, tabella palette); creato se manca, regione sostituita se c'è | revisione |

### 9. Agente e MCP

`ProjectIdentityService.identityBlock(projectPath)` entra in `projectAssistantContext` **dopo la descrizione** (cos'è → come appare → come si lavora); vuoto senza `identity.json`; **cap 600 caratteri**:

```
PROJECT IDENTITY (user-owned; propose changes with propose_update field=identity, never write .brainiac/identity*): name "Palestra Pro" — "Iscritti, abbonamenti, tornello". Colors: primary #6366F1 (on it: white), secondary #7C3AED, accent #FB923C; background light #FFFFFF / dark #1E1B4B; surface …; text …. Schemes: light+dark. Fonts: display Inter, body Inter. Logo: .brainiac/identity/logo.png. Tokens: lib/brand/brand_tokens.dart — use BrandTokens.*, never hard-code colours.
```

La riga `Tokens:` cita solo i file presenti nel ledger `applied` (l'agente non cerca file inesistenti). Chat, runner, team, coda e tool MCP `project_context` lo ricevono senza modifiche: nessun tool MCP nuovo. `ContextField` guadagna `identity` (wire `identity`, etichetta «Identità»): `ContextFieldStore.textToWrite` ripassa il JSON da `tryFromJson` e rifiuta ciò che non parsa; `contextPaths` += `.brainiac/identity.json`, `.brainiac/identity`.

## Error handling

- Letture difensive: file assente → null/vuoto; JSON corrotto → pannello mostra «identity.json illeggibile» e non sovrascrive finché l'utente non salva.
- Scritture → `bool`; cartella in sola lettura → «Non sono riuscito a scrivere <file>» come oggi.
- Decode immagine fallito → «Formato non riconosciuto», logo non toccato. SVG mai decodificato.
- Applica: un `FileChange` che fallisce non ferma gli altri; l'esito elenca i file non scritti; il ledger si aggiorna solo per i generatori completi.
- `updatedAt` diverso dall'ultimo salvataggio in-app → riga «modificato fuori dal Kit», ricarica.

## Testing

- Puri: `ProjectIdentity` round-trip e rifiuti (`#GGG`, schema 2), `contrast.dart` su coppie note (bianco/nero 21:1), `palette_suggest`, fingerprint stabile per generatore, ogni generatore su `ProjectProbe` in memoria per **ogni id di ricetta** più fixture Tailwind v3/v4, adaptive icon presente/assente, README con e senza regione, `ProjectFileWriter` (`..`, symlink, assoluti).
- `dart:ui` sotto `TestWidgetsFlutterBinding`: resize, padded, colori dominanti su PNG generato con `PictureRecorder`, JPG→PNG.
- Servizi su cartella temporanea: save/load, `saveLogo` che tiene l'altro formato (PNG e SVG convivono), ledger.
- `project_context_injection_test.dart`: blocco dopo la descrizione, cap 600, riga Tokens solo con ledger; `execution_policy_test.dart`: `write_file` su `identity.json` rifiutato con rimando.
- Widget: Kit card (stato vuoto, chip, riga ambra), pannello Identità (contrasto live, Salva, banner), Impostazioni (loopback rifiutato, Ripristina), dialog Applica (spunte, diff), header con `ProjectLogo` e tagline, menu con titolo di sezione, `dashboard_panels_test` sui pannelli esistenti invariati.
- Dal vivo: un progetto Flutter e uno Next reali: Applica, `flutter run`/`pnpm dev`, icone visibili.

## Ordine dei commit (una responsabilità ciascuno)

1. `feat(identity): model + service + contrast + palette_suggest` — puro Dart, test ≥ 90 %.
2. `feat(identity): logo_raster on dart:ui` — decode/resize/padded/dominant, JPG/WebP→PNG.
3. `feat(project): ProjectLogo in header, tagline subtitle, «KIT DEL PROGETTO» menu section` — entry point minimo in `project_detail_screen.dart`.
4. `feat(kit): Identità panel + projectIdentityProvider + id 'identity'`.
5. `feat(kit): Kit card in the rail + kitStatusProvider + pop-out 'kit'` + riga «Dai un'identità» in Primi passi.
6. `feat(kit): Impostazioni panel + ProjectManifest.copyWith esteso + runner cache invalidation + id 'settings'`.
7. `feat(brand-apply): generator core, ProjectFileWriter, README + Flutter generators (adaptive-icon guard)`.
8. `feat(brand-apply): web generators (Vite, Next v3/v4, Astro, static, WXT)`.
9. `feat(kit): Applica review dialog (DiffView extracted), ledger, rescan, «Collega con l'agente» prefill`.
10. `feat(agent): identityBlock in projectAssistantContext, ContextField.identity, contextPaths guard`.

11–14. `panel_chrome.dart` adottato da Descrizione/Regole/Memoria/Skill con icone Lucide, un commit per pannello.
15. `feat(panels): a dirty panel asks before it closes` — `canClose` facoltativo su `FloatingPanel`.

## Fuori scope

Schermata Kit a tutto schermo; scorciatoie da tastiera; font come file o Google Fonts; rendering SVG, `.ico`, icona finestra Linux, iOS/macOS/Windows, adaptive icon XML; modifiche automatiche a `main.dart`, `index.html`, `layout.tsx`, `pubspec.yaml`, `application.properties` (sempre via agente); generazione loghi/palette con AI; storico dell'identità (è git); logo nelle card dashboard e nel picker chat (segue in un commit di una riga); nuovo tool MCP; Android (il Kit è desktop: picker e drop non sono testati lì).
## Esito (2026-10-19)

Costruito in 12 task su `feat/project-kit` (plan `53893d93`, task `b24f355b`
… `013c65f9`), ognuno con la sua revisione e, dove serviva, i suoi giri di
correzione; il tredicesimo è questo, la prova dal vivo e i documenti. Cosa è
stato consegnato, cosa è diverso da quanto scritto sopra, cosa è stato provato
dal vivo e cosa no, cosa resta aperto.

### Consegnato

| Task | Commit | Cosa |
|---|---|---|
| 1 | `b24f355b` | `ProjectIdentity` e `BrandColor` con parser difensivo, `fingerprintFor` (FNV-1a per generatore, campi in `identityFieldsByGenerator`), `contrast.dart` (WCAG), `palette_suggest.dart` |
| 2 | `5a51d9d2` … `3478c560` | `LogoRaster` su `dart:ui` (decode con tetto di 40 MP, `resized`, `padded`, `dominant`), `saveLogo`/`removeLogo`, PNG e SVG che convivono |
| 3 | `7cf2cda4` | `ProjectLogo` nell'header, tagline come sottotitolo, sezione «KIT DEL PROGETTO» nel menu ⋯, riga «Dai un'identità» nei Primi passi |
| 4 | `518f4887` … `36407f5b` | pannello Identità (nome, tagline, logo con drop, palette con contrasto, schemi, font) |
| 5 | `65e3ec47` … `373bd418` | card Kit nel rail, `kitStatusProvider` |
| 6 | `8f51d0fc` … `0f85f5fa` | pannello Impostazioni, `ProjectManifest.copyWith` esteso, `isValidRecipeSlug` condivisa col wizard |
| 7 | `9b1c5e2b` … `68a1603f` | nucleo dei generatori, `ProjectFileWriter`, README e Flutter |
| 8 | `478d86c7` … `48edbbe6` | Vite, Next (Tailwind v3/v4), Astro, sito statico, WXT |
| 9 | `9b3c3386` … `938dc48b` | «Applica»: revisione riga per riga, registro `applied`, rescan, «Collega con l'agente» |
| 10 | `6ea3a586` … `f2800996` | `identityBlock` nel prompt, `ContextField.identity`, guardia di scrittura, modello puro per il server MCP |
| 11 | `1a8d619f` … `3e1c99be` | `panel_chrome` (testata + barra Salva) su sei pannelli, icone Lucide, titoli italiani |
| 12 | `1523137c` … `013c65f9` | `FloatingPanel.canClose` e «Scartare le modifiche?», `PopScope` sulla pagina |
| 13 | questo commit | prova dal vivo (`test/live/kit_live_check_test.dart`), spec, Mappa |

**Nessuna dipendenza aggiunta**: `git diff 53893d93^..HEAD -- pubspec.yaml
pubspec.lock` è vuoto. Il decode, il resize e la rasterizzazione sono `dart:ui`;
l'SVG resta una copia byte per byte. A fine task 13 `flutter analyze` non
trova problemi e la suite intera passa: 7794 test verdi, 10 saltati (tre sono
la prova dal vivo, che parte solo con `KIT_LIVE=1`).

### Corretto rispetto al testo sopra

- **PNG e SVG convivono.** Il brief del task 2 diceva che salvare un formato
  toglie l'altro; la spec (§1, §2) dice il contrario e vale la spec. `saveLogo`
  tocca solo il file del proprio formato, `removeLogo({LogoKind? kind})` toglie
  uno o entrambi, e ogni formato ha il suo digest (`pngDigest`, `svgDigest`):
  scambiare l'SVG invecchia solo ciò che lo consuma.
- **`light()`/`dark()` restituiscono `ThemeData`**; gli schemi sono
  `lightScheme()`/`darkScheme()`. Il testo di §8 dava lo stesso nome a due
  coppie. Il brief per l'agente dice `theme: BrandTokens.light()`.
- **`onColor`**: bianco finché il bianco sul primario regge 3:1, nero altrimenti
  (non «il più contrastato»), così `#6366F1` ha il bianco, come nell'esempio di
  §9. Il pannello mostra il rapporto misurato e non lo ricava da `onColor`. I
  neutri suggeriti tengono una saturazione assoluta ≤ 0,25.
- **Nove campi di colore, non sei**: §6 contava un campo per ruolo, ma sfondo,
  superficie e testo hanno ciascuno il valore chiaro e quello scuro (3 + 3 × 2).
- **Colori dominanti** su una copia ≤ 48×48 campionata senza interpolazione, con
  alfa «straight»; **tetto di 40 MP** al decode (un PNG di pochi KB può dichiarare
  un'immagine da gigabyte); il downscale usa `FilterQuality.medium`.
- **Mai «salto» per un file con l'intestazione.** Un file del Kit che porta
  `GENERATED by BrainiacPlus Kit…` è del Kit anche se qualcuno ci ha scritto
  sotto: si sovrascrive (un Tailwind v3→v4 lo cambia da sé). «Salto» è solo per
  un file del Kit rimasto senza intestazione e per la regione del README e le
  chiavi di `web/manifest.json` quando il registro è corrente e il testo
  differisce. Le icone sono sempre «nuovo», «sovrascrivo» o «identico».
- **Riga «identico»**: il file è già quello che il Kit scriverebbe; parte non
  spuntata e conta come applicata. **Il registro `applied` si muove solo con un
  apply completo**: ogni riga scelta scritta e nessuna riga lasciata fuori che
  non sia «identico» (un «salto» tenuto dall'utente lascia il valore vecchio, e
  il chip «da riapplicare» resta acceso apposta).
- **Il writer rifiuta un piano vecchio** (`FileChange.previous`/`existed`: il
  file è cambiato dopo la revisione), un `<file>.kit-tmp` già occupato (salvo
  un suo avanzo: *Generatori, 2026-10-25*), un
  percorso dietro un collegamento simbolico; tiene il BOM; non crea mai la
  radice. Un collegamento simbolico in un percorso del Kit è una nota, non
  «nuovo». Le icone Android non si toccano con un'icona adattiva in qualunque
  `mipmap-anydpi*`.
- **Il modello dell'identità è Dart puro** (§9 prometteva «senza modifiche» al
  server MCP): `dart compile exe` non ammette `dart:ui`, e con un `import`
  condizionale il server componeva il contesto senza l'identità. Ora
  `project_identity_model.dart` e `project_identity_store.dart` sono puri
  (`BrandColor.color` è un'estensione nella faccia con `dart:ui`,
  `project_identity_service.dart`) e il server compone lo stesso blocco. I
  percorsi dell'identità sono **vietati in scrittura ma non nascosti**: il logo
  resta leggibile e inoltrabile. Le proposte non possono riscrivere `logo`,
  `applied`, `updatedAt` (restano quelli su disco); `tool_call_parser` ricodifica
  in JSON un `content` che arriva come oggetto.
- **`identityBlock` nomina il percorso vero** dei token (`app/brand.css` in un
  Next senza `src/`) e i due file del logo quando ci sono entrambi.
- **SvelteKit = `@sveltejs/kit` in `package.json`**, non `svelte.config.js`: i
  template Svelte di create-vite ne hanno uno e servono `public/`. **Astro e il
  sito statico hanno le loro icone** (`astro.icons`, `static.icons`; §8 le
  prometteva ma le mappe non le avevano); un logo solo-SVG scrive comunque
  `favicon.svg`; il `favicon.ico` di Next si cancella solo insieme all'`icon.png`
  che lo sostituisce, e una cartella chiamata `favicon.ico` non si propone.
- **Un `identity.json` illeggibile è un progetto nuovo**: «Salva» è acceso fin
  dall'inizio e il file si sostituisce solo al Salva. Il logo si valida prima di
  creare l'identità e, se qualcosa va storto, non resta niente di nuovo su disco.
- **La card Kit è alta ≈200 px, non ~150**: la cornice di `HudPanel` ne pesa 77.
  Ha tre disposizioni (piena con il rail ≥ 380 px, compatta altrimenti, la
  sola riga del titolo — pallino ambra e pop-out — sotto 330 px) e non scorre
  mai da sola; mappa e git tengono ≥ 120 px ciascuno dove il rail lo permette.
- **Impostazioni**: i comandi mostrano `{port}` al posto del numero e lo
  riscrivono (cambiare Porta aggiorna tutti); «Ripristina dalla ricetta» applica
  la regex del wizard allo slug e, se la cartella non la passa, lascia i comandi
  com'erano (stessa classe di bug dell'iniezione del 2026-08-27).
- **«Collega con l'agente» è l'azione della snackbar** dopo Applica, non un
  bottone del dialog; precompila il composer e non parte da solo.
- **I pannelli sporchi**: «sporco» vuol dire bozza ≠ testo salvato (prima il
  listener del controller scattava a ogni spostamento del cursore). Ogni pannello
  espone un `ValueNotifier<bool>` (`ReportsUnsavedEdits`), e la pagina del
  progetto ha un `PopScope` che chiede lo stesso «Scartare le modifiche?» (§11
  parlava del solo `FloatingPanel.canClose`); chiede anche ogni salto che passa
  da `NavigationService.navigateToTab` (`leaveGuardsProvider`): la barra
  laterale, i marchi (`goToDashboard`, anche quello del grafo del codice aperto
  sopra la pagina), «Impostazioni AI» della chat, il banner del modello e i chip
  dell'agente (`AppRoutes.navigateTo`). Il dialog veste
  come gli altri del Kit (fondo e cornice HUD): `GlassmorphismDecoration`,
  nominata nel brief, non esiste.
- **«Converti in PNG» passa da `ProcessRunner`**, non da un `CommandRunner`:
  quelli del progetto prendono una stringa per la shell, e qui gli argomenti
  vanno in lista. Nell'app è un `KillOnTimeoutProcessRunner`, che allo scadere
  dei 30 s uccide `rsvg-convert` invece di lasciarlo sulla CPU. Il comando ha
  anche `-a` (un SVG non quadrato non si stira). **La palette raccolta** (§8)
  vale per le ricette `api.*`, `bot.*`, `cli.*` e `library.*` (o lo stack
  rilevato con quell'id), non per «dei generatori si applica solo il README»:
  un'app create-react-app, un sito Django, un notebook marimo, un progetto
  adottato o una cartella che nessuno riconosce tengono la palette.
- **Il logo PNG salvato sta sotto i 4 MB** che chi lo legge accetta
  (`readProjectBytes`): un JPEG fotografico di 1 MB diventa un PNG da 12 MB a
  2048 px, quindi `saveLogo` prova 2048, 1536, 1024, 768 e 512 px e si ferma al
  primo che ci sta; se nemmeno 512 px basta rifiuta («Immagine troppo
  dettagliata…»).

### Prova dal vivo

Headless, perché una istanza di sviluppo di BrainiacPlus del checkout principale
era già aperta (una seconda parte e fallisce in silenzio: GApplication unica) e
il GUI non è stato toccato. `KIT_LIVE=1 flutter test
test/live/kit_live_check_test.dart` (saltato nella suite normale) costruisce tre
progetti veri con le toolchain vere, scrive l'identità «Palestra Pro» con un logo
1024 px disegnato con `dart:ui` (e un SVG per il sito statico) e applica con lo
stesso codice del dialog (`BrandApplyController.plan` → `kitRows` → `apply`).
Flutter 3.44.0, node v24.15.0, npm; **`pnpm` non è installato** e le ricette del
catalogo usano npm, quindi non serviva. Tempi su quattro esecuzioni, tutte
verdi (cache di pub e npm già calde, salvo il primo scaffold di Next):

| Progetto | Scaffold | Piano | Apply | Controllo |
|---|---|---|---|---|
| Flutter (`flutter create --platforms=linux,android,web`) | 1,0–1,2 s | 88–99 ms | 3–4 ms, 13 file | `flutter analyze`: nessun problema, 0,9–2,0 s |
| Next (`fullstack.next`, create-next-app 16.4.0, Tailwind v4) | 28 s la prima volta (npm install), 4–5 s poi | 40–42 ms | 0–1 ms, 5 righe (4 scritte, `favicon.ico` rimosso) | `npm run build` con `brand.css` collegato: 2,9–3,7 s, `.bg-brand-primary` nel CSS compilato |
| Statico (`site.static`) | 0 s | 26–30 ms | 0 ms, 4 file | — |

Verificato su disco: `lib/brand/brand_tokens.dart` con l'intestazione e pulito
sotto `flutter_lints` in un progetto vero; la regione del README in cima, con il
testo del progetto sotto; i cinque `ic_launcher.png` decodificati a 48/72/96/144/192
(centro bianco, angolo trasparente); `web/favicon.png` 32; le quattro
`web/icons/*` (la maskable ha l'angolo sul primario); le chiavi `name`,
`short_name`, `theme_color`, `background_color` di `web/manifest.json` con le
altre intatte; `src/app/brand.css` con l'intestazione e `@theme inline` perché
`globals.css` importa `tailwindcss`; `icon.png` 512 e `apple-icon.png` 180;
`favicon.ico` rimosso; nella build la pagina che Next prerenderizza collega
`/icon.png` e `/apple-icon.png` (nessun `favicon.ico`) e la route `/icon.png`
serve i byte del file del Kit; `css/brand.css`, `public/favicon.png` 32 e
`public/favicon.svg` byte per byte uguale all'SVG dell'identità, e un
`README.md` nuovo (la ricetta statica non ne ha); il registro
`applied` pari a `fingerprintFor` per ogni generatore; **un secondo piano trova
ogni riga «identico»** (13, 4 e 4 righe per Flutter, Next e il sito statico: dal
lotto A anche un file di testo già giusto è una riga; al task 13 erano 10, 2 e
2); `identityBlock` cita il file dei token dopo Applica ed è ≤ 600 caratteri;
il brief dell'agente si compone per ogni stack.

**Rifatta dopo i lotti A–C e il round D** (2026-10-19, `KIT_LIVE=1`, tutti e tre
i progetti, verde in 30 s): Flutter 13 righe al primo Applica, 13 scritte,
`flutter analyze` pulito, il secondo piano 13 righe «identico»; Next
(create-next-app 16.4.0, Tailwind v4) 5 righe, 5 scritte e `favicon.ico`
rimosso, `npm run build` con `brand.css` collegato in 3,1 s, il secondo piano 4
righe «identico»; statico 4 righe, 4 scritte, il secondo piano 4 righe
«identico». Le esecuzioni dei lotti A, B e C non l'avevano rifatta.

**Non verificato**: l'app non è stata guidata. Le icone «visibili» in un
`flutter run -d linux`/Android e il favicon in `npm run dev` non sono stati
visti con gli occhi (la build di Next li collega e li serve, ma non c'era un
browser; Linux, poi, non riceve icona: lo dice una nota); il
cablaggio che il Kit lascia all'agente (`MaterialApp(theme:)`, `<title>`,
`layout.tsx`) non è stato fatto né eseguito, salvo l'`@import "./brand.css"` e
una classe d'uso fatti a mano per provare la compilazione di Tailwind; i sei
pannelli e il dialog di Applica non sono stati aperti in una finestra vera (li
coprono i test di widget); il `.mcpb` non è stato ricostruito né reinstallato.

### Corretto nella review finale

La revisione dell'intero branch (6 lenti, ogni rilievo verificato da tre
scettici, più un critico) ha dato 28 rilievi, 26 confermati; corretti in tre
lotti, ognuno test prima, poi la correzione. A fine lotto C `flutter analyze`
non trova problemi e la suite intera passa: 7935 test verdi, 10 saltati; il
server MCP si compila ancora (`dart compile exe`, niente `dart:ui`).

*Lotto A — nucleo e sicurezza*

1. `ef5e74dc` lo store dell'identità non legge, non scrive e non cancella
   attraverso un collegamento simbolico (`corruptReason` «collegamento
   simbolico»).
2. `c3ac9de8` il PNG del logo si legge con `readProjectBytes` ovunque
   (testata, Applica, «Estrai dal logo»): niente link, al massimo 4 MB.
3. `6722c8ab` un file già giusto è una riga «identico», così un registro
   vecchio si rimette in pari senza scrivere niente.
4. `569f30fc` l'impronta del README segue solo il percorso del PNG.
5. `448a6896` `favicon.svg` è una copia byte per byte fino a 4 MB; quello
   rimasto da un SVG tolto è proposto in cancellazione, senza spunta.
6. `9fd67f70` l'escape del README copre i marcatori di blocco a inizio riga.
7. `f66791dc` «da riapplicare» solo fra i generatori che si applicano;
   Applica toglie le voci orfane del registro.
8. `d38cf717` `lineDiff` toglie testa e coda comuni prima dell'LCS (un README
   lungo non si mostra più tutto cancellato e riscritto).
9. `838e0449` un test di proprietà: ogni campo consumato cambia i file.
10. `54a286aa` un test: un PNG salvato con `saveLogo` arriva alle icone
    Android di Applica.

*Lotto B — il brief per l'agente e il prompt*

1. `54d43012` il brief collega solo le icone che il Kit ha nel progetto.
2. `8bd90b81` nel markup i nomi si scrivono con le entità (`&amp;`…), non con
   la barra rovescia.
3. `c577fd1e` un progetto SvelteKit ha il suo brief (`+layout.svelte`,
   `app.html`).
4. `1497e9df` il brief Next prende la cartella da `nextAppDir`; con il Pages
   Router nessun passo dell'App Router.
5. `9971334c` il blocco dell'identità nomina i due file del logo.
6. `293bb096` una proposta d'identità non risulta «cambiata» dopo un Applica
   o un logo.
7. `e2e7c9cc` le icone web improntano solo i campi che i loro file usano.

*Lotto C — interfaccia, pannelli, card Kit, e i due punti della spec mai
costruiti*

1. `1935d593` un logo scritto mentre il pannello Identità si chiude arriva
   all'identità condivisa; «Salva» prende logo e registro dal disco.
2. `9e4250a9` la snackbar dice «N file scritti · M cancellati».
3. `65659ba6` il dialog di revisione su una finestra bassa non sfora: cede
   prima l'anteprima, poi le note, poi l'elenco.
4. `7c65745a` «Riapplica» con l'Identità non salvata chiede di salvare prima;
   il Kit fluttuante ha «Riapplica»; dopo Applica si rilegge anche git.
5. `296ad3eb` «Usa questi comandi» nel rail annuncia `project.json` e la
   pagina lo rilegge (card Kit, toolchain).
6. `d842c73c` le coppie scure sulla card per «Solo scuro»; `bb9520ff` il
   conteggio dell'altezza segue `textScaler` e va a capo per parole;
   `4dd57cff` sotto un rail di 330 px la card è la sola riga del titolo.
7. `5b6953ab` nome e tagline si misurano in code point come in
   `identity.json` («Troppo lungo»); `73b317ff` ogni formato del logo si
   toglie da solo, «Rimuovi» chiede prima; `87751a0c` oltre 40 megapixel lo
   dice («Immagine troppo grande…»).
8. `739f32a0` **«Converti in PNG»** (§2) con `rsvg-convert` nel PATH.
9. `e578443b` **la palette raccolta** per gli stack senza interfaccia (§8).
10. `e0ea3db9` la barra laterale chiede alla pagina del progetto prima di
    portarla via (`leaveGuardsProvider`).
11. `388d4f34` il controllo degli overflow della card legge gli oggetti di
    render, non il nome del file nell'errore.
12. questo commit: questa sezione e l'«Aperto» qui sotto.
13. `d55a50c5` un'identità dietro un collegamento simbolico lo dice (pannello e
    card) e «Salva» resta spento.
14. `bd59848c` il brief nomina un file dei token solo se è stato scritto o c'è
    già; altrimenti dice che non è stato scritto.

*Round D — dalla revisione mirata dei tre lotti* (62 punti chiusi, 20 rilievi
nuovi confermati da due scettici, 8 chiusi a metà). Ogni punto con il suo test
prima della correzione; a fine round `flutter analyze` non trova problemi, la
suite intera passa (7980 test verdi, 10 saltati: 45 in più del lotto C) e il
server MCP si compila senza `dart:ui`.

1. `b9dc010e` il brief: il Pages Router in `src/pages` riceve
   `src/pages/_app.tsx` e l'avviso di non creare `pages/` nella radice; i valori
   di `<title>` e `<meta content>` vanno come stringhe JS (`{'L\'Officina'}`),
   così un apostrofo non rompe `react/no-unescaped-entities` in `next build`;
   il layout SvelteKit da creare è `<slot />` (Svelte 4) o `let { children } =
   $props();` con `{@render children()}` (Svelte 5); WXT dice «icone già in
   `public/icon/`» solo se ci sono; Telegram nomina il PNG vero, con un logo
   solo SVG dice che BotFather vuole PNG o JPG, senza logo tace.
2. `f9f7c986` il PNG salvato resta sotto i 4 MB (2048 → 512 px), oltre rifiuta.
3. `4cd2f130` tolto il logo PNG dopo un Applica, le icone web che il Kit aveva
   fatto sono proposte in cancellazione senza spunta (`FileChange.suggested`) e
   il registro si rimette in pari; un generatore che ha solo la nota «nessun
   logo PNG» è in pari; tutto «identico» registra solo una voce mancante o
   vecchia, così un progetto già in linea dice «Niente da scrivere» con Applica
   spento.
4. `5d33d076` il `favicon.svg` rimasto si propone solo se il Kit ha già
   applicato le icone (il template minimo di Astro ne ha uno suo), con una nota
   che non ne afferma la provenienza.
5. `a243d712` `identityBlock` nomina un file dei token solo se c'è nel
   progetto (una voce orfana non manda più l'agente a un file che nessuno ha).
6. `d950aac7` la palette raccolta si decide dalla ricetta (`api.`, `bot.`,
   `cli.`, `library.`).
7. `c73758a3` pannello Identità: «Richiudi» porta via la digitazione dei colori
   (prima «Salva» restava spento per sempre); la × sull'ultimo formato del logo
   chiede come «Rimuovi»; il contatore della tagline conta i code point; l'avviso
   del collegamento simbolico nomina la parte: `.brainiac` (una cartella vera) o
   `identity.json` (un file vero).
8. `e36551c3` gli `onSaved` di Identità e Descrizione non toccano una pagina già
   chiusa.
9. `481f8987` «Converti in PNG» uccide `rsvg-convert` allo scadere del tempo.
10. `87654e21` ogni salto di `NavigationService` chiede alla pagina del
    progetto prima di portarla via.
11. questo commit: la prova dal vivo rifatta, i conteggi «identico», questo
    elenco e l'«Aperto».

### Aperto

- **Il `.mcpb` va ricostruito e reinstallato** (`tool/mcpb/build.sh`, poi dal
  client): finché non lo fa l'utente, un assistente esterno non vede il blocco
  `PROJECT IDENTITY`.
- **Revisione mirata del round D** (fatta prima del merge): 10 punti su 11
  chiusi con test veri; un rilievo importante corretto subito dopo — senza
  manifest, lo stack *rilevato* decideva la palette compressa per prefisso
  (`api.`, `bot.`, …) che nessun id rilevato ha: ora `python.fastapi`,
  `java.spring-*`, `rust.axum`/`actix`/`bin`/`lib` la comprimono, Django,
  Flask, i server Node e le build Java no. Con esso: un `LeaveGuard` che
  lancia conta come un sì (una pagina rotta non intrappola l'utente) e la
  nota delle icone PNG rimaste non attribuisce più al Kit un favicon
  dell'utente. Restano minori: il `favicon.svg` del template Astro è offerto
  in cancellazione a ogni revisione dopo la prima Applica; cancellare
  l'`icon.png` residuo di Next può lasciare l'app senza favicon e la nota non
  lo dice.
- ~~**«Converti in PNG» non è provato con un `rsvg-convert` vero**~~ —
  provato il 2026-10-23 con `rsvg-convert` 2.61.3 (`librsvg2-bin`): un SVG
  200×100 diventa un PNG 1024×512, proporzioni mantenute; il test in
  `test/core/services/svg_to_png_test.dart` gira dove il programma c'è e si
  salta dove manca.
- **Dal round D**: `flutter.icons` non propone di cancellare le sue icone
  senza logo PNG (le chiamano il manifest Android e `web/manifest.json`): in
  un progetto con `android/` e `linux/` ma senza `web/` la nota Linux lo tiene
  «da riapplicare»; la pillola della card Kit dice «identity.json: collegamento
  simbolico» anche quando il collegamento è `.brainiac`, e così il rifiuto di
  un logo nel pannello; il contatore del nome resta nascosto; uno stack
  adottato (`adopted.python.fastapi`) tiene la palette aperta.
- **Dalle ondate**: `fonts.mono` non lo usa nessun generatore e
  `flutter.theme` ignora `fonts.display` quando c'è `body`; il pannello legge
  la dimensione dell'SVG con `File.lengthSync` (segue un link: solo un numero,
  nessun contenuto); con la console aperta a 1400×760 mappa e git restano a
  ≈111 px anche con la card ridotta al titolo; le icone Android conoscono
  solo il nome `ic_launcher`, così un progetto con il nome personalizzato di
  `flutter_launcher_icons` (`@mipmap/launcher_icon`) riceve file che non usa,
  registrati come applicati (un minore del critico non assegnato ai lotti).
  - *Icone Android, 2026-10-25*: chiuso — `flutter.icons` legge il nome da
    `android:icon` dell'`<application>` in `AndroidManifest.xml` (mai
    scritto) e scrive `mipmap-*/<nome>.png`, più quelli di `android:roundIcon`
    se è un'altra mipmap; l'icona adattiva si cerca con quel nome, e un
    `<nome>.webp` (o `.jpg`, …) in una cartella di densità lascia quel nome
    com'è, con una nota (Android rifiuta due risorse uguali); senza
    manifest, illeggibile, senza `android:icon` o con un `@drawable/…` resta
    `ic_launcher` e una nota lo dice.
- **Rimandati dalle revisioni dei task** (tutti minori):
  - *Modello e servizio*: import circolare `palette_suggest` ↔ modello
    d'identità; `identityTokenFiles` duplica i percorsi dei generatori (un test
    li tiene uguali); ~~`save` scrive sul posto, senza write-then-rename~~
    (2026-10-25); un arresto fra la rinomina del `.bak` e lo spostamento
    lascia senza logo fino al salvataggio dopo; `flutter.icons` resta vecchio
    con un cambio di sola SVG (deciso).
  - *Modello e servizio, 2026-10-25*: `save` scrive il testo accanto, in
    `.brainiac/identity.json.tmp`, lo scarica sul disco e lo rinomina sopra
    `identity.json`: una scrittura che si ferma a metà (un arresto, il disco
    pieno) lascia l'identità di prima com'era, o nessuna al primo
    salvataggio, mai mezza nuova; il `.tmp` di un tentativo fallito si
    cancella. Lo passano tutte le scritture dell'identità: il pannello, il
    registro di Applica, una proposta accettata. Un `.tmp` lasciato da un
    arresto si sovrascrive; un collegamento o una cartella al suo posto fanno
    fallire il salvataggio senza toccarli. Un `identity.json` in sola
    lettura resta non sostituibile come quando si scriveva sul posto (la
    rinomina non lo chiederebbe: lo si prova ad aprire in scrittura prima),
    e il file nuovo ha i permessi predefiniti, non quelli del vecchio. La
    prova è un `IOOverrides` che a ogni scrittura di `identity.json*` mette
    sul disco metà del testo e poi fallisce.
  - *Pannelli*: ~~il menu ⋯ è alto ≈736 px e scorre sotto ~752 px senza un
    segno~~ (2026-10-25); il pannello Identità è di ≈950 righe (il blocco del
    logo può diventare un controller); ~~«Suggerisci dal primario» sovrascrive
    senza annulla~~ (2026-10-25); ~~il popover del colore non ha Esc né
    etichette~~ (2026-10-25); `_settingsChanged` non rinfresca i cambiamenti
    git; ~~il controllo della porta ignora `portsInManifests`~~ (2026-10-26); ~~«Rileva di
    nuovo» non carica nel modulo~~ (2026-10-25); il suggerimento dei Target
    promette più di quanto il runner usi; ~~il pulsante Ricerca supera il 60 %
    della testata a 240 px~~ (2026-10-25); ~~gli avvisi «file spostato» e
    «bozza tenuta» non si spengono tornando alla base~~ (2026-10-25).
  - *Pannelli, 2026-10-25*: «Suggerisci dal primario» ha accanto un
    «Annulla» che rimette nella bozza la palette di prima (i soli colori:
    nome, font e schemi restano come sono); c'è finché la palette non cambia
    in un altro modo, il modulo non si salva o non riparte dal file. Più clic
    di fila tengono la palette di prima del primo (il suggerimento dipende
    dal solo primario: il secondo rifà gli stessi colori), e un suggerimento
    che non cambia niente non offre «Annulla». Il
    popover del colore si chiude con Esc (dal popover o dal campo esadecimale)
    e il colore resta quello che i cursori hanno lasciato, come col tocco
    fuori; chiuso, Esc resta della pagina. Il chip si legge «Primario:
    #6366F1» (o «nessuno»), il popover «Colore Primario», ogni cursore il suo
    canale. «Rileva di nuovo» mette nel modulo, come bozza, i comandi che
    trova (Pulisci compreso) e per un server l'indirizzo, con la porta che il
    modulo ha già; ciò che la cartella non dice resta com'era, e
    `project.json` cambia solo con «Salva». Il riquadro di ciò che ha
    trovato («Messi nel modulo…») se ne va con la bozza: con «Ricarica dal
    file», col file che si muove sotto un modulo senza modifiche e con
    «Salva». Gli avvisi «file spostato»
    (Identità, Impostazioni) e «bozza tenuta» (Descrizione, Regole) restano
    finché il modulo tiene ciò che il file non ha, e si spengono quando torna
    a dire ciò che il file dice, oltre che con «Salva» o «Ricarica dal
    file»; una modifica dopo è contro il file com'è, senza avviso. Per
    questo, quando il file si muove sotto le modifiche, Identità le misura
    dal file nuovo (come già Impostazioni e Descrizione): riscritte com'erano
    all'apertura restano da salvare. Un `project.json` sparito sotto le
    modifiche lascia l'avviso acceso e «Salva» lo riscrive. Il menu ⋯ della
    pagina tiene la barra di scorrimento sempre visibile mentre sfora (a
    1280×700 si vede senza passarci sopra; quando ci sta non ne disegna);
    su Android, dove Flutter non mette barre ai menu, resta com'era. Il
    cursore è bianco al 50 % (≈4,7:1 sul fondo del menu, sempre
    `HudTheme.panel`) e non l'`onSurface` del tema, che l'app segue dal
    sistema: col tema chiaro era nero al 10 % (≈1,06:1), col scuro bianco
    al 30 % (≈2,6:1).
    «Approfondisci» nella testata di Descrizione e Regole tiene l'etichetta
    finché il suo 60 % della riga la contiene (misurata col testo e la sua
    scala) e sotto è la sola icona, con «Approfondisci» nel tooltip; il
    badge accanto prende il resto. A 240 px niente sfora, neanche col testo
    a 1,5×.
  - *Pagina progetto*: con la console aperta a 1400×760 la colonna della chat
    sfora di 29 px (esisteva prima del Kit); **lasciano la pagina senza
    chiedere** solo i comandi vocali e il collegamento col telefono
    (`NavigationService.navigateFromAnywhere`, fuori scope: non hanno uno
    schermo loro su cui chiedere) e la chiusura della finestra dell'app;
    «Indietro», Esc e ogni salto di `navigateToTab` (barra laterale, marchi,
    «Impostazioni AI», banner del modello, chip dell'agente, il comando
    `goHome`/`openSettings` della buca UI) chiedono. Piano e Fonti perdono la
    bozza al Riaggancia; niente anteprima del «indietro» predittivo su Android.
  - *Pagina progetto, 2026-10-25*: ora chiedono anche i comandi vocali, il
    collegamento col telefono (`navigateFromAnywhere` chiede alle
    `LeaveGuards`, che mostrano la domanda sulla pagina; due comandi di fila
    ricevono una domanda sola) e «Esci davvero» alla chiusura della finestra
    (un «no» annulla l'uscita); resta fuori la voce «Esci» del menu della
    tray, nativa (`linux/runner`), che esce senza chiedere.
  - *Generatori*: ~~un `<file>.kit-tmp` lasciato da un arresto blocca quel
    file (il messaggio lo nomina)~~ (2026-10-25); ~~un README con front-matter
    YAML riceve la regione sopra~~ (2026-10-25); ~~la regione di un README
    fatto dal Kit, con sotto delle sezioni fra righe `---` dell'utente, si
    sposta in mezzo al README, scambiate per front-matter~~ (2026-10-25); il
    rilevatore di Tailwind legge solo
    `<app>/globals.css` e il suo togli-commenti non conosce le stringhe;
    «identico» è giudicato all'apertura del dialog; ~~un apply solo-registro
    dice «Nessun file scritto» senza dire che il registro si è mosso~~
    (2026-10-25).
  - *Generatori, 2026-10-25*: un `<file>.kit-tmp` che è un file normale, non
    toccato da quando l'applicazione è cominciata, è l'avanzo di una corsa
    fermata fra la scrittura e la rinomina: si cancella e il file si scrive.
    Un collegamento, una cartella o un file più recente dell'inizio (di
    un'altra corsa, a metà) restano, e quel file non si scrive, come prima;
    così un cambiamento che non torna più col disco non tocca l'avanzo. La
    prova è il nome: il Kit non lascia altro con quel suffisso, e un file
    dell'utente chiamato così si perderebbe (il test che lo teneva è
    sostituito da quello dell'avanzo).
    Un README che si apre col front-matter YAML (prima riga `---`, chiuso da
    una riga `---` o `...`, come lo leggono GitHub e Jekyll) riceve la
    regione subito dopo, così il front-matter resta la prima cosa del file;
    dopo il BOM, se c'è, e col fine riga del file. Una prima riga `---` mai
    chiusa, `----` o una riga vuota prima non sono front-matter: la regione
    va in cima, come prima. Una regione già dopo si sostituisce dov'è; una
    che il Kit di prima aveva messo sopra il front-matter si sposta subito
    dopo, come la metterebbe una prima Applica. Con il registro corrente
    quello spostamento è una riga «salto» (il testo fuori dalla regione
    cambia): si spunta per farlo.
    Due righe `---` dell'utente chiudono un blocco allo stesso modo, così
    conta anche cosa c'è dentro: è front-matter solo se vuoto o se si legge
    come YAML — prima riga non vuota, una riga `chiave:` prima di ogni
    voce `- ` o riga rientrata, e nient'altro che queste, righe vuote e
    commenti `#`. La chiave è di lettere, cifre, `_`, `.`, `-` (niente
    spazi: «Vedi anche: x» è testo) o fra virgolette; un blocco di soli `#`
    si legge come titoli Markdown. Così la regione di un README fatto dal
    Kit, con sotto delle sezioni fra righe `---` (un titolo, del testo, un
    elenco, una riga vuota in testa), resta in cima e non va in mezzo al
    README; e un README che si apre con una sezione così riceve la regione
    in cima, non dopo la sua seconda riga `---`. Un front-matter vero con
    commenti, elenchi sotto una chiave, mappe annidate e blocchi `|` resta
    tale, anche sotto una regione vecchia. Il prezzo: un front-matter con
    la prima riga vuota, solo commenti o chiavi con spazi riceve la regione
    sopra, come prima del 2026-10-25.
    Un'Applica che non scrive né cancella niente ma porta in pari il
    registro (i file erano già giusti) dice «Nessun file scritto: registro
    aggiornato», così la riga «Identità modificata, non applicata» della card
    che se ne va ha una causa detta; con dei file non scritti segue
    «· N non scritti», e un registro che non si scrive resta «Nessun file
    scritto» col suo motivo sotto.
  - *Agente*: ~~il testo del blocco dice `propose_update` anche ai client
    MCP~~ (2026-10-25), ~~e la
    descrizione di `propose_update` offre ancora «logo»~~ (2026-10-25); ~~un
    commento stantio su `_hiddenSubtrees`~~ (2026-10-25). Dalla
    ri-revisione: ~~l'intestazione per i client MCP, 8 caratteri più lunga,
    vicino al tetto perde il logo (o i font) che il blocco dell'app
    tiene~~ (2026-10-25); ~~il commento su `_hiddenSubtrees` dice che il
    server non mostra mai i file di contesto, che `project_context`
    pubblica~~ (2026-10-25).
  - *Agente, 2026-10-25*: `projectAssistantContext` e `identityBlock` sanno
    per chi compongono (`ContextAudience`: `app` di norma, `mcpClient` dal
    server MCP, per lo strumento e la risorsa `project_context`). Cambia solo
    l'intestazione dell'identità: all'agente e alla chat dell'app «propose
    changes with propose_update field=identity», a un client MCP, che quello
    strumento non ce l'ha, «ask the user to edit it in BrainiacPlus ›
    Identità»; «never write .brainiac/identity*» resta per tutti, e il
    resto del contesto è lo stesso byte per byte. Il tetto di 600 caratteri
    vale per entrambi, e anche al tetto il resto è lo stesso: le due frasi
    sono lunghe uguali (50 caratteri), così il tetto lascia fuori le stesse
    parti per chiunque legga. La prima frase per i client MCP («ask the user
    to change it in BrainiacPlus's Identità panel», 58) faceva perdere
    loro il logo con un blocco dell'app fra 593 e 600 caratteri; un test
    porta il blocco dell'app a 600 esatti e confronta il corpo per ogni
    lettore. La descrizione dello strumento `project_context` non dice più
    «lo stesso blocco»: come BrainiacPlus lo mette nei propri prompt, salvo
    come si cambia l'identità.
    La descrizione di `propose_update` dice «identity (name, tagline, colours,
    fonts)»: il logo non c'è più, è file che l'utente sceglie nel pannello. Un
    `field` «logo» (con maiuscole o spazi intorno) è rifiutato con «The logo is
    not proposed: the user picks it in the Identità panel. An identity
    proposal keeps the current logo.», al posto dell'elenco dei campi. Un'identità
    proposta con un logo diverso da quello del file (un altro, uno nuovo, o
    nessuno dove c'è) tiene il logo del file come prima, ma ora lo dice
    (`ContextFieldStore.changesLogo`): se il logo era l'unica differenza il
    rifiuto è «Nothing to propose: but for the logo, …» con la stessa frase,
    altrimenti la proposta si salva e la risposta la aggiunge. Un'identità
    col logo com'è non ne parla.
    Il commento su `_hiddenSubtrees` (server MCP) dice ciò che il codice fa:
    nasconde a `code_map` e `code_dependents`, i due soli strumenti che lo
    usano, `ExecutionPolicy.alwaysForbidden`, i sottoalberi chiusi a ogni
    run e a chiunque altro (`.git`, `.env`, `secrets/`, le uscite di build,
    `node_modules/`, il manifest, i sottoagenti, i file di contesto), non
    tutto ciò che l'agente non scrive: l'identità, vietata solo in
    scrittura, non c'è. Il contenuto dei file di contesto (descrizione,
    regole, piano, indice delle skill) lo stesso server lo pubblica con
    `project_context`, strumento e risorsa, e il commento lo dice. Solo un
    commento: nessun test può fallire per esso
    (che l'identità resti fuori da `alwaysForbidden` lo prova già
    `execution_policy_test`).
