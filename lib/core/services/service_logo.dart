import 'cloud/cloud_provider.dart';
import 'local_ai_presets.dart';
import 'model_brand.dart';
import 'model_maker.dart';
import 'qwen_model.dart';

/// The service an engine runs on, with that service's official logo, for
/// the places that name the engine alone.
///
/// The user asked on 2026-11-20 (pomeriggio): «Qui nei motori devono
/// esserci i loghi ufficiali dei servizi»: Ollama's for Ollama, DwarfStar's
/// for DS4, Qwen's kept as it is, and for Personalizzato Claude, ChatGPT
/// and Google, «Metticene tutti e tre». Each image was taken on
/// 2026-11-20. The rasters are kept as they came; DwarfStar's SVG is
/// cropped, its paths unchanged. None is redrawn:
///
/// - [ollama]: the llama, Ollama's GitHub avatar, from
///   `https://github.com/ollama.png?size=200` (PNG, 200×200).
/// - [dwarfStar]: the symbol of `logo.svg` in `github.com/antirez/ds4` at
///   commit cb51034 (2026-07-20; the README credits the logo to Salvatore
///   Sanfilippo and Ben Gnomino). Upstream's file is 462×372 with the
///   wordmark (the group `logotipo`): the wordmark was removed and the
///   canvas squared to 524 around the symbol (`viewBox="-31.5 -106 524
///   524"`, centred on (230.5, 156)), so it has the avatars' margin. ds4 is
///   MIT (Copyright (c) 2026 The ds4.c authors): the file carries the
///   notice, in a comment.
/// - [claude]: Claude's icon from `https://claude.ai/apple-touch-icon.png`
///   (PNG, 180×180, downloaded on 2026-11-20), kept as it came.
/// - [chatGpt]: OpenAI's knot, and [google]: the G. They are the same files
///   as [ModelMaker.openai] and [ModelMaker.google], one source per image.
///
/// The three logos of Personalizzato are examples of services that speak
/// OpenAI's API, as the user asked. The app sends no key, so they
/// illustrate; they do not connect.
///
/// The image engine has its program's logo too (spec
/// 2026-11-23-image-engine-deck, §17), on the big card of ComfyUI:
///
/// - [comfyUi]: Comfy-Org's avatar on Hugging Face, the file that
///   `https://huggingface.co/api/organizations/Comfy-Org/overview` names
///   (`avatarUrl`):
///   `https://cdn-avatars.huggingface.co/v1/production/uploads/630433fea362e7e8b51f5e2b/bsDc8lR72KhKvm-wXxYsv.png`,
///   taken on 2026-11-24, just after midnight of 2026-11-23. The address
///   ends in `.png`, but the server gave a WebP, 200×200 with
///   transparency: it was converted to PNG once, pixels and size
///   unchanged.
///
/// Git and GitHub have their official logos too, wherever the app speaks of
/// git or of GitHub (the user's request of 2026-12-06: «dove è usato
/// git/github icone ufficiali»), taken on 2026-12-06:
///
/// - [git]: the Git logo by Jason Long, `Git-Icon-1788C.svg` from
///   `https://git-scm.com/community/logos`, CC BY 3.0 (the file carries the
///   credit, in a comment); only width and height were set to its viewBox.
/// - [github]: GitHub's Invertocat, black, from the brand kit
///   `https://brand.github.com/GitHub_Logos.zip`
///   (`SVG/GitHub_Invertocat_Black.svg`): the canvas squared to 98
///   (`viewBox="0 -1 98 98"`), paths unchanged.
/// - [gitlab]: GitLab's tanuki in its colours, from
///   `https://about.gitlab.com/images/press/gitlab-logo-500-rgb.svg`, taken
///   on 2026-12-29: the canvas cropped, paths and colours unchanged.
///
/// The MCP servers page (the user's request of 2026-12-08: «aggiungi icone
/// degli mcp») shows the program's logo on a server it knows, taken on
/// 2026-12-08 (each file carries its source, in a comment):
///
/// - [playwright]: `static/img/playwright-logo.svg` of
///   `github.com/microsoft/playwright.dev` (CC BY 4.0), unchanged.
/// - [blender]: `release/freedesktop/icons/scalable/apps/blender.svg` of
///   `github.com/blender/blender`, unchanged.
/// - [mcp]: `docs/favicon.svg` of
///   `github.com/modelcontextprotocol/modelcontextprotocol`; a mask over
///   the whole canvas removed, paths unchanged. On the page's overview.
///
/// The map of the Core in Connessioni (the user's request of 2026-12-13:
/// every service around BrainiacPlus, «ognuna con una sua propria brand
/// identity») adds four, taken on 2026-12-13:
///
/// - [docker]: Docker's avatar on GitHub,
///   `https://github.com/docker.png?size=200` (PNG, 200×200), as it came.
/// - [chrome]: Google Chrome's icon as the `google-chrome-stable` package
///   installs it, `/usr/share/icons/hicolor/256x256/apps/google-chrome.png`.
/// - [openWa]: `docs/logo/openwa.svg` of `github.com/rmyndharis/OpenWA`
///   (commit 5bd4b5, MIT): the canvas squared to 1024, paths unchanged;
///   the file carries the notice, in a comment.
/// - [whatsApp]: the WhatsApp glyph in its green (#25D366), path from
///   simple-icons 15.0.0 (CC0), taken on 2026-12-18 for Connessioni (user's
///   request: «aggiungi icona ufficiale»); the file carries the source.
/// - [artCraft]: the ArtCraft Launcher's icon as it installs it,
///   `~/.local/share/icons/hicolor/scalable/apps/ai.storyteller.artcraft-launcher.svg`.
/// - [supabase]: `supabase-icon-green-transparent.svg` of
///   `https://supabase.com/brand-assets`, the canvas squared to 113
///   (`viewBox="-2 0 113 113"`), paths unchanged, taken on 2026-12-26
///   for the «Database» of the projects (user's request: «dobbiamo portare
///   anche i colori aziendali di Supabase»). Beside it, for dark
///   backgrounds, the wordmark `supabase-logo-green-white-transparent.svg`
///   ([supabaseWordmark]).
/// - [instagram]: the glyph in its own colours, from Meta's Brand Resource
///   Center
///   (`https://www.meta.com/brand/resources/instagram/instagram-brand/`, the
///   file `Instagram_Glyph_Gradient.png` of `IG_brand_asset_pack_2023.zip`),
///   only made smaller to 256×256, taken on 2026-12-28 for the page that
///   publishes on the person's own profiles.
/// - [openRouter]: the glyph and its colour from simple-icons 16.42.0 (CC0),
///   and [meta], the file of [ModelMaker.meta], on 2026-12-30: every cloud
///   engine has its service's logo (user's request).
///
/// The logos are their owners' trademarks, used only to say which service
/// it is, and never recoloured. One exception, decorative: the small engine
/// cards also lay the logo behind them, very large, as a watermark of black
/// ink only (`EngineWatermark`, 2026-11-22), so that it never lightens the
/// card under their text; the logo in colour stays in the card's title.
/// The new files live in the repo, in
/// `assets/images/engine_logos/`, declared on their own line in
/// `pubspec.yaml`: asset folders are not recursive.
enum ServiceLogo {
  ollama('Ollama', 'assets/images/engine_logos/ollama.png'),
  dwarfStar('DwarfStar', 'assets/images/engine_logos/dwarfstar.svg'),
  claude('Claude', 'assets/images/engine_logos/claude.png'),
  chatGpt('ChatGPT', 'assets/images/model_logos/openai.webp'),
  google('Google', 'assets/images/model_logos/google.webp'),
  comfyUi('ComfyUI', 'assets/images/engine_logos/comfyui.png'),
  git('Git', 'assets/images/engine_logos/git.svg'),
  github('GitHub', 'assets/images/engine_logos/github.svg'),
  gitlab('GitLab', 'assets/images/engine_logos/gitlab.svg'),
  playwright('Playwright', 'assets/images/engine_logos/playwright.svg'),
  blender('Blender', 'assets/images/engine_logos/blender.svg'),
  mcp('Model Context Protocol', 'assets/images/engine_logos/mcp.svg'),
  docker('Docker', 'assets/images/engine_logos/docker.png'),
  chrome('Google Chrome', 'assets/images/engine_logos/chrome.png'),
  openWa('OpenWA', 'assets/images/engine_logos/openwa.svg'),
  whatsApp('WhatsApp', 'assets/images/engine_logos/whatsapp.svg'),
  artCraft('ArtCraft', 'assets/images/engine_logos/artcraft.svg'),
  supabase('Supabase', 'assets/images/engine_logos/supabase.svg'),
  instagram('Instagram', 'assets/images/engine_logos/instagram.png'),
  openRouter('OpenRouter', 'assets/images/engine_logos/openrouter.svg'),
  meta('Meta', 'assets/images/model_logos/meta.webp');

  const ServiceLogo(this.label, this.asset);

  /// The service's name, as the service writes it; also the initial drawn
  /// when the image does not load.
  final String label;

  /// The bundled file, declared in `pubspec.yaml`.
  final String asset;
}

/// Which logo an engine shows: its service's ([ServiceLogos]) or, for Qwen,
/// the model's ([ModelBrandLogo]).
sealed class EngineLogo {
  const EngineLogo();
}

/// One or more services' logos, drawn as one mark.
final class ServiceLogos extends EngineLogo {
  const ServiceLogos(this.logos);

  final List<ServiceLogo> logos;
}

/// A model's logo, with its remaker's badge.
final class ModelBrandLogo extends EngineLogo {
  const ModelBrandLogo(this.brand);

  final ModelBrand brand;
}

/// The logo of [engine], for the places that name the engine alone (the
/// user's choice of 2026-11-20, pomeriggio). [qwenGguf] is the GGUF Qwen
/// runs: a variant puts its maker's badge on Qwen's logo (huihui-ai on
/// abliterated, DavidAU on Turbo). The switch is exhaustive, so a new
/// engine has to choose its logo here.
EngineLogo engineLogo(LocalAiBackend engine, {QwenModel? qwenGguf}) =>
    switch (engine) {
      LocalAiBackend.ollama => const ServiceLogos([ServiceLogo.ollama]),
      LocalAiBackend.ds4 => const ServiceLogos([ServiceLogo.dwarfStar]),
      // The user kept Qwen's logo («per Qwen va bene così»).
      LocalAiBackend.llamacpp => ModelBrandLogo(
        ModelBrand(ModelMaker.qwen, remaker: qwenGguf?.badge),
      ),
      // In the order the user named them.
      LocalAiBackend.custom => const ServiceLogos([
        ServiceLogo.claude,
        ServiceLogo.chatGpt,
        ServiceLogo.google,
      ]),
    };

/// The logo of a cloud engine's service, where a project's cloud engine is
/// named (chat chip, «Variabili d'ambiente», Settings). Null for a
/// service without a bundled logo: none today.
ServiceLogo? cloudServiceLogo(CloudProviderId id) => switch (id) {
  CloudProviderId.anthropic => ServiceLogo.claude,
  CloudProviderId.openai => ServiceLogo.chatGpt,
  CloudProviderId.gemini => ServiceLogo.google,
  CloudProviderId.openrouter => ServiceLogo.openRouter,
  CloudProviderId.meta => ServiceLogo.meta,
};

/// The logo of the image engine's program (spec
/// 2026-11-23-image-engine-deck, §17): ComfyUI's, the one image engine the
/// app knows, on its big card in the Motore tab (compact with «Nessuno»
/// too). One rule for the card and for the guard that every logo is shown.
const imageEngineLogos = [ServiceLogo.comfyUi];

/// The logos of version control: Git's where the app speaks of git
/// (history, branches, commits), GitHub's where it speaks of GitHub (the
/// card in «Connessioni», publishing, Actions secrets, the onboarding),
/// GitLab's where a project or an account lives there.
const codeHostLogos = [ServiceLogo.git, ServiceLogo.github, ServiceLogo.gitlab];

/// The logos of Connessioni's own sections that no engine shows: WhatsApp
/// and Instagram, in its list and on their pages.
const connectionLogos = [ServiceLogo.whatsApp, ServiceLogo.instagram];

/// The logo of a project's database.
const databaseLogos = [ServiceLogo.supabase];

/// Supabase's name as Supabase draws it, for a dark background.
const supabaseWordmark = 'assets/images/engine_logos/supabase_wordmark.svg';

/// The logos of the MCP servers page: the protocol's on the overview, and
/// the programs it recognises on their cards (`mcpBrandOf`).
const mcpLogos = [ServiceLogo.mcp, ServiceLogo.playwright, ServiceLogo.blender];
