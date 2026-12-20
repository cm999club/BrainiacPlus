const pptxgen = require("pptxgenjs");
const React = require("react");
const RDS = require("react-dom/server");
const sharp = require("sharp");
const L = require("react-icons/lu");

const W = 13.333, H = 7.5;
const COL = {
  bg: "0B0717", ink: "FFFFFF", mute: "C9BFE6", dim: "9A8FBF",
  purple: "7D44F1", violet: "A77BFF", orange: "FF7A1A", magenta: "E040FB",
  cyan: "4FD8FF", green: "3EE08F", amber: "FFC24A", red: "FF5C7A",
};
const HEAD = "Arial", BODY = "Calibri";

async function icon(name, color, size = 256) {
  const svg = RDS.renderToStaticMarkup(React.createElement(L[name], { color: "#" + color, size }));
  const buf = await sharp(Buffer.from(svg)).png().toBuffer();
  return "image/png;base64," + buf.toString("base64");
}

const pres = new pptxgen();
pres.layout = "LAYOUT_WIDE";
pres.title = "BrainiacPlus: analisi completa";
pres.author = "BrainiacPlus";
pres.theme = { headFontFace: HEAD, bodyFontFace: BODY };

// ---- helpers ----
let slideNo = 0;
function base(bg, section) {
  const s = pres.addSlide({ sectionTitle: section });
  s.background = { path: bg };
  slideNo++;
  return s;
}
function footer(s) {
  s.addText(String(slideNo), { x: W - 1.0, y: H - 0.5, w: 0.5, h: 0.3, fontFace: BODY, fontSize: 10, color: COL.dim, align: "right", margin: 0, isTextBox: true });
  s.addText("BrainiacPlus · analisi 3 dicembre 2026", { x: 0.6, y: H - 0.5, w: 5, h: 0.3, fontFace: BODY, fontSize: 10, color: COL.dim, margin: 0, isTextBox: true });
}
function title(s, t, kicker) {
  if (kicker) s.addText(kicker.toUpperCase(), { x: 0.6, y: 0.32, w: 10, h: 0.3, fontFace: BODY, fontSize: 12, bold: true, color: COL.orange, charSpacing: 4, margin: 0, isTextBox: true });
  s.addText(t, { x: 0.6, y: 0.62, w: 12.1, h: 0.75, fontFace: HEAD, fontSize: 32, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
}
function glass(s, x, y, w, h, opts = {}) {
  s.addShape(pres.shapes.ROUNDED_RECTANGLE, {
    x, y, w, h, rectRadius: opts.r ?? 0.18,
    fill: { color: opts.tint || "FFFFFF", transparency: opts.t ?? 90 },
    line: { color: "FFFFFF", transparency: opts.lt ?? 72, width: 1 },
    shadow: { type: "outer", color: "000000", blur: 14, offset: 4, angle: 90, opacity: 0.35 },
    objectName: opts.name || "glass",
  });
  // liquid highlight: soft glossy band at the top of the card
  if (!opts.noGloss) s.addShape(pres.shapes.ROUNDED_RECTANGLE, {
    x: x + 0.08, y: y + 0.06, w: w - 0.16, h: Math.min(0.32, h * 0.18), rectRadius: 0.12,
    fill: { color: "FFFFFF", transparency: 96 }, line: { type: "none" }, objectName: "gloss",
  });
}
function txt(s, text, x, y, w, h, o = {}) {
  s.addText(text, Object.assign({ x, y, w, h, fontFace: BODY, fontSize: 15, color: COL.mute, margin: 0, valign: "top", isTextBox: true, paraSpaceAfter: 4 }, o));
}
function bullets(items, size = 15, color = COL.mute) {
  return items.map((t, i) => ({ text: t, options: { bullet: { indent: 16 }, breakLine: i < items.length - 1, fontSize: size, color, paraSpaceAfter: 6 } }));
}
async function iconCircle(s, name, x, y, d, color) {
  s.addShape(pres.shapes.OVAL, { x, y, w: d, h: d, fill: { color, transparency: 72 }, line: { color, transparency: 30, width: 1.25 } });
  s.addImage({ data: await icon(name, "FFFFFF"), x: x + d * 0.24, y: y + d * 0.24, w: d * 0.52, h: d * 0.52, altText: name.replace("Lu", "") });
}
function notes(s, n) { s.addNotes(n); }

let sectionIdx = 0;
async function divider(num, t, sub, section) {
  pres.addSection({ title: section });
  const s = base("bg_divider.jpg", section);
  s.addImage({ path: "orb.png", x: 7.6, y: 0.9, w: 5.4, h: 5.4, objectName: "anim_orb", altText: "Sfera di vetro" });
  s.addImage({ path: "logo.png", x: 8.55, y: 1.85, w: 3.5, h: 3.5, objectName: "anim_logo", altText: "Logo BrainiacPlus" });
  s.addText(num, { x: 0.8, y: 1.3, w: 4, h: 1.6, fontFace: HEAD, fontSize: 110, bold: true, color: COL.orange, margin: 0, isTextBox: true, objectName: "anim_num", glow: { size: 12, opacity: 0.45, color: COL.magenta } });
  s.addText(t, { x: 0.8, y: 3.0, w: 6.8, h: 1.7, fontFace: HEAD, fontSize: 44, bold: true, color: COL.ink, margin: 0, valign: "top", isTextBox: true, objectName: "anim_title" });
  s.addText(sub, { x: 0.8, y: 4.85, w: 6.6, h: 1.1, fontFace: BODY, fontSize: 18, color: COL.mute, margin: 0, valign: "top", isTextBox: true, objectName: "anim_sub" });
  footer(s);
  sectionIdx++;
  return s;
}

(async () => {
  // ================= 1. COVER =================
  pres.addSection({ title: "Apertura" });
  let s = base("bg_cover.jpg", "Apertura");
  s.addImage({ path: "orb.png", x: 7.2, y: 0.6, w: 6.2, h: 6.2, objectName: "anim_orb", altText: "Sfera di vetro" });
  s.addImage({ path: "logo.png", x: 8.2, y: 1.6, w: 4.2, h: 4.2, objectName: "anim_logo", altText: "Logo BrainiacPlus" });
  s.addText("ANALISI COMPLETA · BETA DEL 4 DICEMBRE 2026", { x: 0.8, y: 1.5, w: 7, h: 0.4, fontFace: BODY, fontSize: 14, bold: true, color: COL.orange, charSpacing: 4, margin: 0, isTextBox: true, objectName: "anim_num" });
  s.addText("BrainiacPlus", { x: 0.8, y: 2.0, w: 7, h: 1.3, fontFace: HEAD, fontSize: 66, bold: true, color: COL.ink, margin: 0, isTextBox: true, objectName: "anim_title", glow: { size: 10, opacity: 0.35, color: COL.purple } });
  s.addText("Tool e integrazioni, qualità dell'implementazione, architettura, mercato, domanda e la strada verso un modello tuo", { x: 0.8, y: 3.45, w: 6.4, h: 1.3, fontFace: BODY, fontSize: 20, color: COL.mute, margin: 0, isTextBox: true, objectName: "anim_sub" });
  s.addText("3 dicembre 2026 · letto dal codice di main (ffcabf2e) e dalla memoria del progetto", { x: 0.8, y: 6.3, w: 7, h: 0.4, fontFace: BODY, fontSize: 12, color: COL.dim, margin: 0, isTextBox: true });
  notes(s, "Analisi fatta il 3/12/2026 sul ramo main (commit ffcabf2e). Fonti di mercato nell'ultima slide.");

  // ================= 2. VERDETTO =================
  s = base("bg_content.jpg", "Apertura");
  title(s, "Il verdetto: un prodotto vero, costruito in 74 giorni", "In una slide");
  const stats = [
    ["980", "commit dal 21 settembre", COL.orange],
    ["505 mila", "righe Dart in 1.161 file", COL.violet],
    ["1.226", "file di test Dart + 114 test Go", COL.magenta],
    ["88", "spec di design scritte prima del codice", COL.cyan],
  ];
  stats.forEach(([n, l, c], i) => {
    const x = 0.6 + i * 3.08;
    glass(s, x, 1.65, 2.85, 1.9);
    s.addText(n, { x: x + 0.2, y: 1.85, w: 2.5, h: 0.9, fontFace: HEAD, fontSize: 38, bold: true, color: c, margin: 0, isTextBox: true });
    txt(s, l, x + 0.2, 2.8, 2.5, 0.6, { fontSize: 14 });
  });
  const verdict = [
    ["LuCircleCheck", COL.green, "Solido", "Motori AI locali, MCP, gateway Go, vault Obsidian, ricerca, ComfyUI, voce, telefono Android, sicurezza: fatti e coperti da test."],
    ["LuCircleDashed", COL.amber, "A metà", "Browser sul Chrome di tutti i giorni, thread nell'app (3 fasi su 5), iPhone, Workspace 3D R2, NotebookLM."],
    ["LuCircleX", COL.red, "Fermo o assente", "Pubblicazione social (parte B bloccata), addestramento con Unsloth, voce del brand nell'app, README vecchio."],
  ];
  for (let i = 0; i < 3; i++) {
    const [ic, c, h, d] = verdict[i];
    const x = 0.6 + i * 4.12;
    glass(s, x, 3.85, 3.9, 2.85);
    await iconCircle(s, ic, x + 0.25, 4.1, 0.7, c);
    s.addText(h, { x: x + 1.1, y: 4.18, w: 2.6, h: 0.55, fontFace: HEAD, fontSize: 20, bold: true, color: COL.ink, margin: 0, isTextBox: true });
    txt(s, d, x + 0.25, 4.95, 3.45, 1.65, { fontSize: 14 });
  }
  footer(s);
  notes(s, "Numeri contati sul repository il 3/12. 848 commit su 980 sono firmati dall'autore principale; novembre da solo ne conta 850.");

  // ================= 3. AGENDA =================
  s = base("bg_content2.jpg", "Apertura");
  title(s, "Il viaggio in sette tappe", "Indice");
  const ag = [
    ["01", "Il cervello", "Cos'è BrainiacPlus e come è cresciuto", "LuBrain"],
    ["02", "Tool e integrazioni", "Tutto ciò che usa, per famiglia", "LuLayers"],
    ["03", "Implementati bene?", "Pagella con le prove dal codice", "LuShieldCheck"],
    ["04", "Architettura", "Cuore Dart, gateway Go, motori sul loopback", "LuNetwork"],
    ["05", "Mercato e domanda", "Numeri, concorrenti, posizionamento", "LuTrendingUp"],
    ["06", "Dataset e Unsloth", "Dalla memoria dei progetti a un modello tuo", "LuFlaskConical"],
    ["07", "La rotta", "Cosa fare dopo la beta", "LuRocket"],
  ];
  for (let i = 0; i < ag.length; i++) {
    const [n, h, d, ic] = ag[i];
    const col = i < 4 ? 0 : 1, row = i < 4 ? i : i - 4;
    const x = 0.6 + col * 6.2, y = 1.65 + row * 1.25;
    glass(s, x, y, 5.9, 1.05, { noGloss: true });
    await iconCircle(s, ic, x + 0.2, y + 0.17, 0.7, [COL.purple, COL.magenta, COL.orange][i % 3]);
    s.addText(n, { x: x + 1.05, y: y + 0.12, w: 0.6, h: 0.8, fontFace: HEAD, fontSize: 22, bold: true, color: COL.orange, margin: 0, valign: "middle", isTextBox: true });
    s.addText([{ text: h, options: { fontSize: 18, bold: true, color: COL.ink, breakLine: true } }, { text: d, options: { fontSize: 14, color: COL.mute } }], { x: x + 1.7, y: y + 0.12, w: 4.1, h: 0.8, fontFace: BODY, margin: 0, valign: "middle", isTextBox: true });
  }
  glass(s, 6.8, 5.4, 5.9, 1.05, { noGloss: true, tint: COL.purple, t: 75 });
  txt(s, "Ogni tappa si apre con una slide animata: avviala in modalità presentazione.", 7.0, 5.55, 5.5, 0.8, { fontSize: 14, color: COL.ink, valign: "middle" });
  footer(s);

  // ================= DIVIDER 01 =================
  await divider("01", "Il cervello", "Un assistente che vive nel tuo PC e nel tuo telefono, e che esegue invece di chiacchierare.", "01 · Il cervello");

  // ================= 5. COS'È =================
  s = base("bg_content.jpg", "01 · Il cervello");
  title(s, "Non una chat: un assistente che esegue", "Cos'è BrainiacPlus");
  const pillars = [
    ["LuSparkles", "Agente con strumenti", "Legge, scrive, lancia comandi in sandbox, guida un Chrome vero, apre thread di lavoro."],
    ["LuCpu", "AI locale a preset", "Ollama, llama.cpp con Qwen 27B, DwarfStar; il cloud solo con la tua chiave e un tetto di spesa."],
    ["LuPalette", "Progetti creativi", "Ricette per 20+ stack, app ArtCraft, kit del brand, ComfyUI per le immagini."],
    ["LuSmartphone", "Telefono collegato", "Android e iPhone parlano col PC su TLS: voce, chat, file fino a 64 GiB, hub del progetto."],
    ["LuGauge", "La tua macchina", "Processore, memoria, GPU, disco, pacchetti apt e flatpak, Centro di controllo nella tray."],
    ["LuLock", "Privacy per costruzione", "Motori solo sul loopback, segreti oscurati prima di ogni invio, run in bubblewrap."],
  ];
  for (let i = 0; i < 6; i++) {
    const [ic, h, d] = pillars[i];
    const x = 0.6 + (i % 3) * 4.12, y = 1.65 + Math.floor(i / 3) * 2.6;
    glass(s, x, y, 3.9, 2.35);
    await iconCircle(s, ic, x + 0.25, y + 0.25, 0.7, [COL.purple, COL.magenta, COL.orange][i % 3]);
    s.addText(h, { x: x + 1.1, y: y + 0.3, w: 2.65, h: 0.6, fontFace: HEAD, fontSize: 18, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
    txt(s, d, x + 0.25, y + 1.1, 3.45, 1.15, { fontSize: 14 });
  }
  footer(s);

  // ================= 6. RITMO =================
  s = base("bg_content2.jpg", "01 · Il cervello");
  title(s, "Novembre ha fatto l'87 % del lavoro", "Ritmo di sviluppo");
  glass(s, 0.6, 1.6, 7.6, 5.1);
  s.addChart(pres.charts.BAR, [{ name: "Commit", labels: ["Settembre", "Ottobre", "Novembre", "1-3 dicembre"], values: [7, 25, 850, 98] }], {
    x: 0.8, y: 1.8, w: 7.2, h: 4.7, barDir: "col", chartColors: [COL.violet],
    showValue: true, dataLabelPosition: "outEnd", dataLabelColor: "FFFFFF", dataLabelFontSize: 14, dataLabelFontFace: "+mn-lt",
    catAxisLabelColor: "C9BFE6", catAxisLabelFontSize: 13, catAxisLabelFontFace: "+mn-lt", valAxisHidden: true,
    valGridLine: { style: "none" }, catGridLine: { style: "none" }, catAxisLineShow: false,
    showLegend: false, showTitle: true, title: "Commit al mese su main", titleColor: "FFFFFF", titleFontSize: 15, titleFontFace: "+mn-lt",
    plotArea: { fill: { color: "000000", transparency: 100 } }, barGapWidthPct: 60,
  });
  const facts = [
    ["206", "merge: un ramo per funzione, poi merge su main"],
    ["37", "pull request numerate, l'ultima oggi (memoria GPU condivisa)"],
    ["15", "domini in lib/features, dal terminale al Workspace 3D"],
    ["5", "lingue dell'interfaccia: it, en, es, pt-BR, zh"],
  ];
  facts.forEach(([n, l], i) => {
    const y = 1.6 + i * 1.3;
    glass(s, 8.5, y, 4.2, 1.1, { noGloss: true });
    s.addText(n, { x: 8.7, y: y + 0.15, w: 1.2, h: 0.8, fontFace: HEAD, fontSize: 30, bold: true, color: COL.orange, margin: 0, valign: "middle", isTextBox: true });
    txt(s, l, 9.9, y + 0.15, 2.65, 0.8, { fontSize: 14, valign: "middle" });
  });
  footer(s);
  notes(s, "Conteggio con git log su main. Novembre: 850 commit su 980. Ritmo altissimo ma concentrato: il rischio è il debito che si accumula nei mesi di corsa.");

  // ================= 7. DOMINI =================
  s = base("bg_content.jpg", "01 · Il cervello");
  title(s, "Quindici domini sotto lo stesso tetto", "Mappa delle funzioni");
  const doms = [
    ["ai_assistant", "chat, agente, coda, team, MCP, vault, thread"], ["dashboard", "plancia a widget, cronologia git, macchina, Centro di controllo"],
    ["settings", "Motore, immagini, parametri, MCP, voce, telefoni"], ["devices", "collegamento telefoni, selettore PC/telefono"],
    ["phone", "volto Android: Voce, Progetti, hub"], ["workspace3d", "stanza 3D col Core e l'ufficio degli agenti"],
    ["craft_apps", "app ArtCraft collegate ai progetti"], ["automation", "automazioni pianificate con cron"],
    ["voice", "Ctrl+M ovunque, router dei comandi"], ["connections", "client del gateway, GitHub"],
    ["terminal", "terminale con CommandGuard"], ["file_manager", "file a due pannelli"],
    ["packages", "apt, snap, flatpak via polkit"], ["activity", "storico delle attività"], ["onboarding", "wizard di primo avvio"],
  ];
  doms.forEach(([n, d], i) => {
    const col = i % 3, row = Math.floor(i / 3);
    const x = 0.6 + col * 4.12, y = 1.6 + row * 1.0;
    glass(s, x, y, 3.9, 0.85, { noGloss: true, t: i < 3 ? 82 : 90, tint: i < 3 ? COL.purple : "FFFFFF" });
    s.addText([{ text: n, options: { fontSize: 15, bold: true, color: COL.ink, breakLine: true, fontFace: "Courier New" } }, { text: d, options: { fontSize: 12, color: COL.mute } }], { x: x + 0.2, y: y + 0.08, w: 3.55, h: 0.7, fontFace: BODY, margin: 0, valign: "middle", isTextBox: true });
  });
  footer(s);
  notes(s, "I tre domini più grandi in viola. Il cuore condiviso sta in lib/core: servizi, grafi, motore immagini, browser, cloud, git.");

  // ================= DIVIDER 02 =================
  await divider("02", "Tool e integrazioni", "Tutto quello che BrainiacPlus usa, guida o parla: oltre 40 pezzi, divisi in sei famiglie.", "02 · Tool e integrazioni");

  // family slides helper
  async function family(t, kicker, items, note, bg = "bg_content.jpg") {
    const sl = base(bg, "02 · Tool e integrazioni");
    title(sl, t, kicker);
    const n = items.length, cols = n > 4 ? 3 : 2;
    const cw = cols === 3 ? 3.9 : 5.95, gap = cols === 3 ? 0.22 : 0.2;
    const rows = Math.ceil(n / cols), ch = rows === 2 ? 2.4 : 1.55;
    for (let i = 0; i < n; i++) {
      const [ic, h, d, c] = items[i];
      const x = 0.6 + (i % cols) * (cw + gap), y = 1.6 + Math.floor(i / cols) * (ch + 0.2);
      glass(sl, x, y, cw, ch);
      await iconCircle(sl, ic, x + 0.22, y + 0.22, 0.62, c || COL.purple);
      sl.addText(h, { x: x + 1.0, y: y + 0.22, w: cw - 1.15, h: 0.62, fontFace: HEAD, fontSize: 17, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
      txt(sl, d, x + 0.22, y + 0.95, cw - 0.4, ch - 1.05, { fontSize: 14 });
    }
    footer(sl);
    if (note) notes(sl, note);
    return sl;
  }

  await family("Motori AI: quattro locali, quattro cloud", "Famiglia 1 · Motori", [
    ["LuServer", "Ollama", "Servizio di sistema su :11434, avvio e stop solo con pkexec systemctl. Fa da riserva.", COL.purple],
    ["LuCpu", "llama.cpp · Qwen3.8-27B", "qwenctl su :8081: tre GGUF (normale Unsloth, abliterated, turbo). ~12× più veloce di DS4.", COL.magenta],
    ["LuOrbit", "DwarfStar (DS4)", "Server on-demand su :8000 via ds4ctl: DeepSeek V4 Flash, GLM, Qwen. Cache KV salvata allo stop.", COL.orange],
    ["LuCloud", "Cloud con la tua chiave", "Anthropic, OpenAI, Gemini, OpenRouter per singolo progetto, tetto mensile e registro della spesa.", COL.cyan],
    ["LuGauge", "Parametri e velocità", "Cinque profili d'uso, una tabella sola dei numeri; InferenceActivity misura i token dal vivo.", COL.purple],
    ["LuShieldCheck", "Rizzo Flow (facoltativo)", "Motore decisioni su :8017: può solo aggiungere cautela, mai sbloccare un blocco.", COL.magenta],
  ], "Client unico OllamaService che parla OpenAI /v1 con tool calling nativo e ripiego al parser a blocchi. La GPU regge un'inferenza per volta: coda seriale.");

  await family("Conoscenza, memoria e ricerca", "Famiglia 2 · Il secondo cervello", [
    ["LuBookOpen", "Vault Obsidian", "Proiezione della memoria e delle run: manifest con impronte, journal, canvas e basi, export filtrato dagli scrubber.", COL.purple],
    ["LuNetwork", "Knowledge graph + graphify", "Run degli agenti nel grafo, schermata /agent-runs; graphify per il codice con hook git.", COL.magenta],
    ["LuSearch", "SearXNG → DuckDuckGo", "Ricerca web locale nel container Docker su :8888; se è spento, ripiego automatico.", COL.orange],
    ["LuMessagesSquare", "NotebookLM (nlm)", "«Approfondisci»: fonti, proposte e notebook; il login scade e si rinnova a mano.", COL.cyan],
    ["LuMap", "Grafi del codice", "Grafo Dart in isolate, layout d3-force con Barnes-Hut, lingua di query, Vicinato.", COL.purple],
    ["LuWand", "Skill e sottoagenti", "Skill in .brainiac/skills, prompt MCP nel menu /, team del progetto con mandato.", COL.magenta],
  ], "Il vault Obsidian e le chat sono la materia prima più vicina a un dataset (sezione 06).", "bg_content2.jpg");

  await family("Agente, MCP e mondo esterno", "Famiglia 3 · Le mani", [
    ["LuWorkflow", "Client MCP con trust gate", "Server per progetto con allowlist degli strumenti, conferme in card, «sempre» solo in ~/.brainiac.", COL.purple],
    ["LuServer", "Gateway Go + ponte Claude", "brainiac-gateway su 127.0.0.1:9466: Claude Code e Desktop entrano col ponte e un token bpgw_.", COL.magenta],
    ["LuGlobe", "Browser vero", "@playwright/mcp o Chrome DevTools MCP via CDP: legge, clicca, scrive con conferme.", COL.orange],
    ["LuGithub", "GitHub App + gh + SafeGit", "Device flow senza secret, ogni git passa da SafeGit, segreti delle Actions solo su stdin.", COL.cyan],
    ["LuGitBranch", "Thread del progetto", "Il coordinatore apre thread come in Claude Projects: ogni giro è un compito della coda.", COL.purple],
    ["LuCalendarClock", "Automazioni", "Cron con task_scheduler_service, gate di autonomia, storico; frasi libere dalla chat.", COL.magenta],
  ], "Ponte Instagram in sola lettura: server MCP Python «instagram» registrato fra i mcpServers dell'app, in attesa della parte B del gateway.");

  await family("Creatività, immagini e 3D", "Famiglia 4 · Lo studio", [
    ["LuImage", "ComfyUI in Docker", "Avvia, ferma, libera la VRAM, «Prova» in coda; riparazione del nodo GGUF con pip fisso.", COL.purple],
    ["LuDatabase", "Hugging Face + Hugging Bay", "Catalogo e consigliati, download a revisione fissa con SHA-256, uno alla volta, controllo disco.", COL.magenta],
    ["LuPalette", "ArtCraft Launcher", "12 app curate + quelle del Launcher (AppImage), strumenti MCP solo delle app collegate.", COL.orange],
    ["LuBox", "Workspace V.3D", "Stanza 3D su Canvas con lettore .glb proprio, ufficio degli agenti con presenza derivata.", COL.cyan],
  ], "Kit del progetto: identità, logo e generatori per stack che scrivono solo file con intestazione GENERATED.", "bg_content2.jpg");

  await family("Voce e telefono", "Famiglia 5 · Le orecchie", [
    ["LuMic", "Handy + whisper.cpp", "Ctrl+M in ogni sezione: Handy trascrive in ~0,5 s a frase, whisper.cpp è la riserva.", COL.purple],
    ["LuMessagesSquare", "Piper (voce locale)", "Legge ad alta voce le risposte. La voce del brand (Bram, Qwen3-TTS) vive solo nei reel.", COL.magenta],
    ["LuSmartphone", "Android, stessa app", "Device link v2 su :9465 solo TLS, pinning dell'impronta nel QR, sessioni dati e file.", COL.orange],
    ["LuSmartphone", "iPhone SwiftUI", "App compagna costruita con xtool: microfono e sessioni; l'invio di file non c'è ancora.", COL.cyan],
  ], "Le approvazioni non si danno mai a voce: la voce risponde alle domande, i comandi distruttivi chiedono un clic.");

  await family("Sistema e sicurezza", "Famiglia 6 · Lo scheletro", [
    ["LuPackage", "apt, flatpak, polkit", "Pacchetti con pkexec, tool mancanti installati dal wizard (ToolSpec.aptPackages).", COL.purple],
    ["LuTerminal", "bubblewrap per ogni run", "Namespace propri, /dev proprio, cartelle dei token tmpfs, credenziali di git e gh mai dentro.", COL.magenta],
    ["LuLock", "age + scrubber", "Copia cifrata .env.age, segreti nascosti prima di ogni uscita, forme note in tempo lineare.", COL.orange],
    ["LuLayers", "Centro di controllo", "Finestra del runner GTK dalla tray, motore Flutter suo, un impulso al secondo solo se aperta.", COL.cyan],
    ["LuServer", "Docker e systemd", "Solo argv fissi da /usr/bin/docker, solo i container con le etichette giuste.", COL.purple],
    ["LuGlobe", "Lingue", "gen-l10n con l'italiano sorgente e quattro traduzioni, controllo di parità delle chiavi.", COL.magenta],
  ], "Flutter 3.50 con Impeller su OpenGL ES su Linux; widget da material_ui.", "bg_content2.jpg");

  // ================= DIVIDER 03 =================
  await divider("03", "Implementati bene?", "La pagella di ogni integrazione, con le prove trovate nel codice e nei test.", "03 · Implementati bene?");

  function scoreTable(t, rows, note) {
    const sl = base("bg_content.jpg", "03 · Implementati bene?");
    title(sl, t, "Pagella");
    glass(sl, 0.6, 1.55, 12.1, 5.25, { noGloss: true, t: 92 });
    const hdr = ["Integrazione", "Prove nel codice", "Stato"].map((h) => ({ text: h, options: { bold: true, color: COL.orange, fontSize: 14, fill: { color: "1A1030" } } }));
    const stc = { ok: [COL.green, "✓ Solido"], mid: [COL.amber, "◐ A metà"], no: [COL.red, "✗ Fermo"] };
    const body = rows.map(([a, b, st, extra]) => [
      { text: a, options: { bold: true, color: COL.ink } },
      { text: b, options: { color: COL.mute } },
      { text: stc[st][1] + (extra ? " · " + extra : ""), options: { color: stc[st][0], bold: true } },
    ]);
    sl.addTable([hdr, ...body], {
      x: 0.75, y: 1.7, w: 11.8, colW: [3.3, 5.2, 3.3], fontFace: BODY, fontSize: 13, color: COL.mute,
      border: { type: "solid", color: "3A2C5C", pt: 0.75 }, fill: { color: "120B24", transparency: 30 }, rowH: 0.43, valign: "middle", margin: [2, 6, 2, 6],
    });
    footer(sl);
    if (note) notes(sl, note);
  }
  scoreTable("Il cuore: motori, conoscenza, gateway", [
    ["Ollama · llama.cpp · DS4", "144 · 61 · 30 file in lib, 229 · 95 · 35 test", "ok"],
    ["Motori cloud con chiave", "ponte Anthropic, listino, registro spesa, 11 test", "ok", "dal vivo serve credito"],
    ["Client MCP + trust gate", "15 file, 22 test, allowlist per server", "ok"],
    ["Gateway Go + ponte Claude", "114 test Go: 5 pacchetti su 6 verdi qui", "ok", "1 test cade da root"],
    ["Vault Obsidian", "43 file, 37 test, manifest con impronte", "ok"],
    ["Knowledge graph + graphify", "grafo delle run, hook git, grafo Dart proprio", "ok"],
    ["SearXNG → DuckDuckGo", "20 file, 29 test, ripiego automatico", "ok"],
    ["NotebookLM (nlm)", "21 file, 17 test", "mid", "login a mano"],
    ["ComfyUI + Hugging Face", "59 file, 55 test, SHA-256 a revisione fissa", "ok"],
    ["Rizzo Flow", "solo cautela in più, mai uno sblocco", "ok"],
  ], "Conteggi: file di lib e di test che nominano l'integrazione (grep, 3/12). Test Go eseguiti oggi nel cloud: il test TestOwnedDialRetriesWhileTheSocketIsNotAcceptedYet simula l'uid 0 e il container gira come root, quindi cade solo qui. La suite Flutter non è stata eseguita in questa analisi.");
  scoreTable("Le mani e la voce: dove manca qualcosa", [
    ["Browser (Playwright / DevTools)", "lettura, click e type con conferme", "mid", "Chrome vero da provare"],
    ["GitHub App + SafeGit", "guardia su ogni git, segreti solo su stdin", "ok"],
    ["Voce: Handy, whisper, Piper", "Ctrl+M ovunque, router dei comandi", "ok"],
    ["Telefono Android + TLS", "sessioni, file 64 GiB, hub del progetto", "ok"],
    ["iPhone (SwiftUI)", "microfono e sessioni", "mid", "niente file"],
    ["Thread del progetto", "fasi 1-3 su 5 in main (PR #31, #32, #34)", "mid"],
    ["Workspace V.3D", "R1 su Canvas, 78 test", "mid", "R2 da decidere"],
    ["Social Meta (FB/Instagram)", "lettura via ponte MCP, parte B bloccata", "no"],
    ["Voce del brand (Qwen3-TTS)", "solo nei contenuti di marketing", "no"],
    ["Unsloth", "solo il GGUF Qwen e la memoria GTT (PR #37)", "no", "niente addestramento"],
  ], "Social: il modulo che pubblica su Facebook/Instagram resta fermo finché la sandbox non viene accettata per i token Meta (parte B del gateway).");

  // ================= GAPS =================
  s = base("bg_content2.jpg", "03 · Implementati bene?");
  title(s, "Cinque crepe da chiudere prima che si allarghino", "Cosa non torna");
  const gaps = [
    ["LuBookOpen", "Il README racconta un'altra app", "Dice Flutter 3.10, terminale xterm, social via Graph API. È la prima cosa che legge chi arriva con la beta."],
    ["LuPackage", "Sette dipendenze senza importatori", "fl_chart, font_awesome, flutter_secure_storage, xterm, flutter_speed_dial, glassmorphism_ui, supabase_flutter. Toglierle chiede il tuo ok."],
    ["LuTriangleAlert", "Social promesso, non consegnato", "Il pitch storico è «social automation», ma oggi pubblicare non si può: la parte B è bloccata."],
    ["LuGitBranch", "Rami e prove sul PC in sospeso", "Chrome di tutti i giorni (test 5), worktree per i thread, prove ROCm: aspettano la workstation."],
    ["LuUsers", "Un solo autore", "848 commit su 980 da una persona: il rischio vero è il bus factor, non il codice."],
  ];
  for (let i = 0; i < 5; i++) {
    const [ic, h, d] = gaps[i];
    const y = 1.55 + i * 1.04;
    glass(s, 0.6, y, 12.1, 0.92, { noGloss: true });
    await iconCircle(s, ic, 0.78, y + 0.14, 0.64, [COL.red, COL.amber, COL.red, COL.amber, COL.magenta][i]);
    s.addText(h, { x: 1.6, y: y + 0.1, w: 3.9, h: 0.72, fontFace: HEAD, fontSize: 16, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
    txt(s, d, 5.6, y + 0.1, 6.9, 0.72, { fontSize: 14, valign: "middle" });
  }
  footer(s);

  // ================= SICUREZZA =================
  s = base("bg_content.jpg", "03 · Implementati bene?");
  title(s, "La sicurezza è il lavoro più profondo del progetto", "Punto di forza");
  glass(s, 0.6, 1.6, 5.6, 5.1);
  s.addImage({ data: await icon("LuShieldCheck", COL.violet), x: 2.4, y: 1.9, w: 2.0, h: 2.0, altText: "Scudo" });
  s.addText("Un agente che esegue comandi è un rischio. BrainiacPlus lo tratta come tale.", { x: 0.9, y: 4.1, w: 5.0, h: 1.2, fontFace: HEAD, fontSize: 20, bold: true, color: COL.ink, align: "center", margin: 0, isTextBox: true });
  txt(s, "Nessun concorrente locale documenta un perimetro così: è un argomento di vendita, non solo un dettaglio tecnico.", 0.9, 5.4, 5.0, 1.1, { fontSize: 14, align: "center" });
  const sec = [
    ["Sandbox bubblewrap", "ogni run in namespace propri, token in tmpfs, niente /dev/input"],
    ["SafeGit", "configurazione letta una volta, hook mai eseguiti, worktree rifiutati"],
    ["Scrubber in uscita", "chiavi, JWT, PEM e valori del .env oscurati prima di ogni invio"],
    ["Solo loopback", "motori, gateway e ComfyUI su 127.0.0.1, Host e Origin controllati"],
    ["TLS col pinning", "il telefono verifica l'impronta SHA-256 del certificato"],
    ["Cassaforte age", "il .env cifrato per la tua chiave, mai nel progetto"],
  ];
  sec.forEach(([h, d], i) => {
    const y = 1.6 + i * 0.86;
    glass(s, 6.5, y, 6.2, 0.74, { noGloss: true });
    s.addText([{ text: h + "  ", options: { bold: true, color: COL.orange } }, { text: d, options: { color: COL.mute } }], { x: 6.7, y: y + 0.07, w: 5.85, h: 0.6, fontFace: BODY, fontSize: 14, margin: 0, valign: "middle", isTextBox: true });
  });
  footer(s);

  // ================= DIVIDER 04 =================
  await divider("04", "Architettura", "Un cuore Dart, un gateway Go al bordo, motori AI che non lasciano mai la macchina.", "04 · Architettura");

  // ================= ARCH DIAGRAM =================
  s = base("bg_content2.jpg", "04 · Architettura");
  title(s, "Come si parlano i pezzi", "Schema");
  const box = (x, y, w, h, head, sub, c) => {
    glass(s, x, y, w, h, { tint: c, t: 80 });
    s.addText([{ text: head, options: { bold: true, fontSize: 16, color: COL.ink, breakLine: true } }, { text: sub, options: { fontSize: 12, color: COL.mute } }], { x: x + 0.15, y: y + 0.1, w: w - 0.3, h: h - 0.2, fontFace: BODY, margin: 0, align: "center", valign: "middle", isTextBox: true });
  };
  const arrow = (x1, y1, x2, y2, label, lx, ly) => {
    s.addShape(pres.shapes.LINE, { x: Math.min(x1, x2), y: Math.min(y1, y2), w: Math.abs(x2 - x1) || 0.001, h: Math.abs(y2 - y1) || 0.001, flipH: x2 < x1, flipV: y2 < y1, line: { color: COL.violet, width: 2, beginArrowType: "triangle", endArrowType: "triangle" } });
    if (label) s.addText(label, { x: lx, y: ly, w: 2.2, h: 0.3, fontFace: BODY, fontSize: 11, color: COL.orange, margin: 0, align: "center", isTextBox: true });
  };
  box(4.6, 2.9, 4.1, 1.7, "App Flutter · cuore Dart", "Riverpod · agente · coda seriale · scrubber · SafeGit", COL.purple);
  box(0.6, 1.6, 3.2, 1.2, "Telefoni", "Android · iPhone · :9465 TLS", COL.magenta);
  box(0.6, 5.3, 3.2, 1.2, "Sandbox bubblewrap", "run e verify dell'agente", COL.magenta);
  box(9.5, 1.6, 3.2, 1.2, "Gateway Go", "127.0.0.1:9466 · /mcp", COL.orange);
  box(9.5, 3.15, 3.2, 1.2, "Claude Code · Desktop", "ponte con token bpgw_", COL.orange);
  box(9.5, 5.3, 3.2, 1.2, "Motori AI locali", "Ollama · llama.cpp · DS4 · ComfyUI", COL.cyan);
  box(4.6, 5.3, 4.1, 1.2, "Servizi locali", "SearXNG · Rizzo Flow · Docker · Chrome CDP", COL.cyan);
  box(4.6, 1.6, 4.1, 0.95, "Cloud (facoltativo)", "solo con la chiave del progetto", "555577");
  arrow(3.8, 2.2, 4.6, 3.4, "TLS + pinning", 2.5, 2.85);
  arrow(3.8, 5.9, 4.6, 4.3, "", 0, 0);
  arrow(8.7, 3.4, 9.5, 2.2, "JSON-RPC stdio", 7.9, 2.65);
  arrow(11.1, 2.8, 11.1, 3.15, "", 0, 0);
  arrow(8.7, 4.3, 9.5, 5.9, "OpenAI /v1", 8.3, 4.95);
  arrow(6.65, 4.6, 6.65, 5.3, "", 0, 0);
  arrow(6.65, 2.55, 6.65, 2.9, "", 0, 0);
  footer(s);
  notes(s, "Le fixture JSON del gateway e del protocollo telefono sono il contratto: le leggono i test Dart, Go e Swift.");

  // ================= PORTS =================
  s = base("bg_content.jpg", "04 · Architettura");
  title(s, "Una mappa delle porte, tutte su 127.0.0.1", "Confini");
  const ports = [
    ["11434", "Ollama", COL.purple], ["8081", "llama.cpp · Qwen", COL.magenta], ["8000", "DwarfStar DS4", COL.orange], ["8080", "container llamacpp", COL.dim],
    ["8188", "ComfyUI", COL.cyan], ["8888", "SearXNG", COL.purple], ["8017", "Rizzo Flow", COL.magenta], ["9466", "Gateway Go", COL.orange],
    ["9465", "Telefoni (TLS)", COL.cyan], ["CDP", "Chrome di BrainiacPlus", COL.dim],
  ];
  ports.forEach(([p, n, c], i) => {
    const x = 0.6 + (i % 5) * 2.45, y = 1.65 + Math.floor(i / 5) * 1.75;
    glass(s, x, y, 2.25, 1.55);
    s.addText(p, { x: x + 0.1, y: y + 0.2, w: 2.05, h: 0.7, fontFace: HEAD, fontSize: 30, bold: true, color: c === COL.dim ? COL.mute : c, align: "center", margin: 0, isTextBox: true });
    txt(s, n, x + 0.1, y + 0.95, 2.05, 0.45, { fontSize: 14, align: "center", color: COL.ink });
  });
  glass(s, 0.6, 5.35, 12.1, 1.35, { tint: COL.purple, t: 82, noGloss: true });
  txt(s, "Solo loopback è una scelta deliberata, non un bug. L'unico punto aperto: la porta di debug del Chrome di BrainiacPlus è raggiungibile da un run, perché la rete è condivisa.", 0.85, 5.5, 11.6, 1.05, { fontSize: 15, color: COL.ink, valign: "middle" });
  footer(s);

  // ================= RAM / GPU PER SISTEMA =================
  s = base("bg_content.jpg", "04 · Architettura");
  title(s, "RAM e GPU: dove gira davvero, sistema per sistema", "Memoria e scheda grafica");
  glass(s, 0.6, 1.55, 5.2, 5.15);
  await iconCircle(s, "LuCpu", 0.85, 1.8, 0.7, COL.purple);
  s.addText("Come decide l'app", { x: 1.7, y: 1.8, w: 3.9, h: 0.7, fontFace: HEAD, fontSize: 19, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
  s.addText(bullets([
    "I modelli li eseguono i motori locali: loro scelgono VRAM e offload in RAM",
    "L'app riconosce AMD (ROCm), NVIDIA (CUDA), Metal sui Mac arm64",
    "Legge VRAM, RAM e, da oggi, la memoria condivisa GTT (PR #37): mostrata, mai sommata",
    "Un modello «ci sta» se usa al massimo il 90 % della VRAM",
  ], 14), { x: 0.85, y: 2.7, w: 4.75, h: 3.9, fontFace: BODY, margin: 0, valign: "top", isTextBox: true });
  const osr = [
    ["Linux", "AMD e NVIDIA funzionano. Intel e Vulkan non riconosciuti (solo CPU), schede sotto 4 GB = nessuna GPU", COL.amber, "◐"],
    ["macOS", "Runner mai compilato; la RAM si legge da /proc/meminfo, che lì non esiste", COL.red, "✗"],
    ["Windows", "Nessuna versione dell'app", COL.red, "✗"],
    ["Android", "Niente modelli sul telefono: lavora il PC", COL.cyan, "→"],
    ["Altri PC", "Subito solo Ollama e Personalizzato: qwenctl e ds4ctl sono tuoi script in ~/ai/scripts", COL.amber, "◐"],
  ];
  osr.forEach(([h, d, c, mark], i) => {
    const y = 1.55 + i * 1.04;
    glass(s, 6.05, y, 6.65, 0.92, { noGloss: true });
    s.addText(mark, { x: 6.2, y: y + 0.12, w: 0.6, h: 0.68, fontFace: HEAD, fontSize: 24, bold: true, color: c, align: "center", valign: "middle", margin: 0, isTextBox: true });
    s.addText(h, { x: 6.85, y: y + 0.12, w: 1.3, h: 0.68, fontFace: HEAD, fontSize: 16, bold: true, color: COL.ink, valign: "middle", margin: 0, isTextBox: true });
    txt(s, d, 8.2, y + 0.08, 4.35, 0.76, { fontSize: 13, valign: "middle" });
  });
  footer(s);
  notes(s, "Dal codice, verificato nel thread «Mostrare la memoria GPU condivisa» il 3/12. Piano in quattro fasi: 1) Linux con Vulkan, Intel e schede piccole (una PR); 2) motori installabili su ogni PC con offload parziale deciso dall'app; 3) macOS (build e RAM da sysctl); 4) Windows, il progetto più grande, con un disegno di sicurezza nuovo. Piano: https://claude.ai/artifact/Dvy3sFXpcq1tr7SgFCnsN6");

  // ================= PIANO RAM/GPU =================
  s = base("bg_content2.jpg", "04 · Architettura");
  title(s, "Il piano per girare su ogni macchina", "Quattro fasi");
  const ph = [
    ["1", "Linux per tutti", "Vulkan, Intel e schede piccole riconosciute", "una PR", COL.green],
    ["2", "Motori installabili", "su ogni PC, con l'offload parziale deciso dall'app", "medio", COL.amber],
    ["3", "macOS", "prima build, RAM letta da sysctl", "medio", COL.amber],
    ["4", "Windows", "il progetto più grande: serve un nuovo disegno di sicurezza", "grande", COL.red],
  ];
  ph.forEach(([n, h, d, size, c], i) => {
    const x = 0.6 + i * 3.08;
    glass(s, x, 1.75, 2.85, 3.6);
    s.addShape(pres.shapes.OVAL, { x: x + 0.95, y: 2.0, w: 0.95, h: 0.95, fill: { color: c, transparency: 65 }, line: { color: c, width: 1.5 } });
    s.addText(n, { x: x + 0.95, y: 2.0, w: 0.95, h: 0.95, fontFace: HEAD, fontSize: 30, bold: true, color: COL.ink, align: "center", valign: "middle", margin: 0, isTextBox: true });
    s.addText(h, { x: x + 0.15, y: 3.15, w: 2.55, h: 0.5, fontFace: HEAD, fontSize: 18, bold: true, color: COL.ink, align: "center", margin: 0, isTextBox: true });
    txt(s, d, x + 0.2, 3.7, 2.45, 1.0, { fontSize: 14, align: "center" });
    s.addText(size.toUpperCase(), { x: x + 0.2, y: 4.8, w: 2.45, h: 0.35, fontFace: BODY, fontSize: 12, bold: true, color: c, align: "center", charSpacing: 3, margin: 0, isTextBox: true });
  });
  glass(s, 0.6, 5.65, 12.1, 1.05, { tint: COL.purple, t: 80, noGloss: true });
  txt(s, "Perché conta per il mercato: solo il 5,5 % dei PC ha 24 GB di VRAM. La fase 1 e la 2 aprono BrainiacPlus a chi ha 8-16 GB, cioè alla maggioranza.", 0.85, 5.75, 11.6, 0.85, { fontSize: 15, color: COL.ink, valign: "middle" });
  footer(s);
  notes(s, "Piano completo nella pagina del thread «Mostrare la memoria GPU condivisa»: https://claude.ai/artifact/Dvy3sFXpcq1tr7SgFCnsN6");

  // ================= ARCH PRO/CONTRO =================
  s = base("bg_content2.jpg", "04 · Architettura");
  title(s, "Scelte che reggono, scelte da sorvegliare", "Giudizio sull'architettura");
  glass(s, 0.6, 1.6, 5.95, 5.1);
  await iconCircle(s, "LuCircleCheck", 0.85, 1.85, 0.62, COL.green);
  s.addText("Reggono", { x: 1.65, y: 1.85, w: 4, h: 0.62, fontFace: HEAD, fontSize: 20, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
  s.addText(bullets([
    "Un client AI unico su OpenAI /v1: un motore nuovo è una colonna in una tabella",
    "Dart puro per la logica, IO ai bordi: testabile senza GPU",
    "Il gateway Go isola la rete dal cuore e parla con fixture condivise",
    "Spec prima del codice: 88 documenti di design",
    "Coda seriale coerente con una GPU che regge un'inferenza per volta",
  ], 14), { x: 0.85, y: 2.65, w: 5.5, h: 3.9, fontFace: BODY, margin: 0, valign: "top", isTextBox: true });
  glass(s, 6.75, 1.6, 5.95, 5.1);
  await iconCircle(s, "LuTriangleAlert", 7.0, 1.85, 0.62, COL.amber);
  s.addText("Da sorvegliare", { x: 7.8, y: 1.85, w: 4, h: 0.62, fontFace: HEAD, fontSize: 20, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
  s.addText(bullets([
    "Solo Linux sul desktop: il mercato più piccolo, senza Windows e macOS",
    "Molti servizi esterni da installare a mano (Docker, Handy, nlm, ds4ctl)",
    "Il file delle regole del progetto è enorme: la conoscenza vive in un posto solo",
    "Una GPU da 32 GB come riferimento: pochi utenti ce l'hanno",
    "Il ritmo di novembre (850 commit) accumula debito se non si ferma",
  ], 14), { x: 7.0, y: 2.65, w: 5.5, h: 3.9, fontFace: BODY, margin: 0, valign: "top", isTextBox: true });
  footer(s);

  // ================= DIVIDER 05 =================
  await divider("05", "Mercato e domanda", "Il mercato degli agenti corre, l'AI locale ha milioni di sviluppatori, ma pochi pagano.", "05 · Mercato e domanda");

  // ================= MARKET STATS =================
  s = base("bg_content.jpg", "05 · Mercato e domanda");
  title(s, "La domanda c'è, e cresce del 46 % l'anno", "Numeri del mercato");
  glass(s, 0.6, 1.6, 6.0, 5.1);
  s.addChart(pres.charts.BAR, [{ name: "Miliardi di dollari", labels: ["2025", "2030"], values: [7.84, 52.62] }], {
    x: 0.8, y: 1.8, w: 5.6, h: 4.3, barDir: "col", chartColors: [COL.orange],
    showValue: true, dataLabelPosition: "outEnd", dataLabelColor: "FFFFFF", dataLabelFontSize: 14, dataLabelFontFace: "+mn-lt", dataLabelFormatCode: '"$"0.0"B"',
    catAxisLabelColor: "C9BFE6", catAxisLabelFontSize: 14, catAxisLabelFontFace: "+mn-lt", valAxisHidden: true,
    valGridLine: { style: "none" }, catGridLine: { style: "none" }, showLegend: false,
    showTitle: true, title: "Mercato degli agenti AI", titleColor: "FFFFFF", titleFontSize: 15, titleFontFace: "+mn-lt", barGapWidthPct: 80,
  });
  txt(s, "MarketsandMarkets, aprile 2025: CAGR 46,3 %", 0.85, 6.15, 5.5, 0.4, { fontSize: 12, color: COL.dim });
  const mk = [
    ["8,9 M", "sviluppatori al mese usano Ollama, il motore che BrainiacPlus guida", COL.violet],
    ["84 %", "degli sviluppatori usa o userà strumenti AI; il 51 % ogni giorno", COL.magenta],
    ["81 %", "è preoccupato per sicurezza e privacy dei dati usati dagli agenti", COL.cyan],
  ];
  mk.forEach(([n, l, c], i) => {
    const y = 1.6 + i * 1.72;
    glass(s, 6.85, y, 5.85, 1.52);
    s.addText(n, { x: 7.05, y: y + 0.2, w: 1.95, h: 1.1, fontFace: HEAD, fontSize: 34, bold: true, color: c, margin: 0, valign: "middle", isTextBox: true });
    txt(s, l, 9.05, y + 0.2, 3.5, 1.1, { fontSize: 14, valign: "middle", color: COL.ink });
  });
  footer(s);
  notes(s, "Fonti: MarketsandMarkets (23/4/2025), TechCrunch 9/7/2026 (Ollama, Series B da 65 M$), Stack Overflow Developer Survey 2025. La cifra di 52 milioni di download di Ollama che gira online non è confermata da Ollama: non usarla.");

  // ================= WARNINGS =================
  s = base("bg_content2.jpg", "05 · Mercato e domanda");
  title(s, "Ma attenzione: pochi pagano, pochi hanno la GPU", "Segnali contrari");
  const warn = [
    ["3 %", "dei possessori di smartphone pagherebbe di più per funzioni AI (CNET via eMarketer)", COL.red],
    ["2,2–4,5 %", "delle famiglie USA paga un chatbot AI (dati di carte, PromptQuorum Q4 2026)", COL.amber],
    ["5,5 %", "dei PC su Steam ha 24 GB di memoria video; il 27,2 % ne ha 16 (settembre 2026)", COL.orange],
    ["46 %", "degli sviluppatori non si fida dell'accuratezza dell'AI; solo il 33 % sì", COL.magenta],
  ];
  warn.forEach(([n, l, c], i) => {
    const x = 0.6 + (i % 2) * 6.15, y = 1.6 + Math.floor(i / 2) * 2.0;
    glass(s, x, y, 5.95, 1.8);
    s.addText(n, { x: x + 0.25, y: y + 0.25, w: 2.4, h: 1.3, fontFace: HEAD, fontSize: 34, bold: true, color: c, margin: 0, valign: "middle", isTextBox: true });
    txt(s, l, x + 2.7, y + 0.25, 3.05, 1.3, { fontSize: 14, valign: "middle", color: COL.ink });
  });
  glass(s, 0.6, 5.65, 12.1, 1.05, { tint: COL.purple, t: 80, noGloss: true });
  txt(s, "Lettura: la privacy preoccupa tutti, ma si paga per il risultato, non per il «locale». BrainiacPlus deve vendere ciò che fa, e girare bene anche con 16 GB.", 0.85, 5.75, 11.6, 0.85, { fontSize: 15, color: COL.ink, valign: "middle" });
  footer(s);

  // ================= COMPETITION MAP =================
  s = base("bg_content.jpg", "05 · Mercato e domanda");
  title(s, "Dove sta BrainiacPlus fra i concorrenti", "Posizionamento");
  glass(s, 0.6, 1.55, 7.6, 5.2, { noGloss: true, t: 92 });
  const ox = 0.9, oy = 1.8, ow = 7.0, oh = 4.6;
  s.addShape(pres.shapes.LINE, { x: ox + ow / 2, y: oy, w: 0.001, h: oh, line: { color: "FFFFFF", transparency: 60, width: 1, dashType: "dash" } });
  s.addShape(pres.shapes.LINE, { x: ox, y: oy + oh / 2, w: ow, h: 0.001, line: { color: "FFFFFF", transparency: 60, width: 1, dashType: "dash" } });
  s.addText("Esegue compiti ↑", { x: ox + ow / 2 + 0.1, y: oy - 0.05, w: 2.2, h: 0.3, fontFace: BODY, fontSize: 11, color: COL.dim, margin: 0, isTextBox: true });
  s.addText("Solo chat ↓", { x: ox + ow / 2 + 0.1, y: oy + oh - 0.28, w: 2, h: 0.3, fontFace: BODY, fontSize: 11, color: COL.dim, margin: 0, isTextBox: true });
  s.addText("← Per sviluppatori", { x: ox, y: oy + oh / 2 + 0.05, w: 2.2, h: 0.3, fontFace: BODY, fontSize: 11, color: COL.dim, margin: 0, isTextBox: true });
  s.addText("Per creator e persone →", { x: ox + ow - 2.6, y: oy + oh / 2 + 0.05, w: 2.6, h: 0.3, fontFace: BODY, fontSize: 11, color: COL.dim, margin: 0, align: "right", isTextBox: true });
  const comp = [
    ["Ollama · LM Studio", 0.12, 0.85, COL.dim], ["Jan", 0.42, 0.8, COL.dim], ["AnythingLLM", 0.6, 0.66, COL.dim],
    ["Open Interpreter", 0.1, 0.22, COL.dim], ["Goose", 0.27, 0.12, COL.dim], ["Khoj", 0.62, 0.86, COL.dim],
    ["Claude Desktop (cloud)", 0.57, 0.42, COL.cyan],
  ];
  comp.forEach(([n, fx, fy, c]) => {
    const cx = ox + fx * ow, cy = oy + fy * oh;
    s.addShape(pres.shapes.OVAL, { x: cx - 0.09, y: cy - 0.09, w: 0.18, h: 0.18, fill: { color: c }, line: { type: "none" } });
    s.addText(n, { x: cx + 0.15, y: cy - 0.16, w: 2.4, h: 0.32, fontFace: BODY, fontSize: 12, color: COL.mute, margin: 0, isTextBox: true });
  });
  const bx = ox + 0.8 * ow, by = oy + 0.16 * oh;
  s.addShape(pres.shapes.OVAL, { x: bx - 0.32, y: by - 0.32, w: 0.64, h: 0.64, fill: { color: COL.magenta, transparency: 60 }, line: { color: COL.orange, width: 2 } });
  s.addImage({ path: "logo.png", x: bx - 0.26, y: by - 0.26, w: 0.52, h: 0.52, altText: "BrainiacPlus" });
  s.addText("BrainiacPlus", { x: bx - 1.3, y: by + 0.36, w: 2.6, h: 0.35, fontFace: HEAD, fontSize: 14, bold: true, color: COL.orange, align: "center", margin: 0, isTextBox: true });
  glass(s, 8.45, 1.55, 4.25, 5.2);
  s.addText("Il posto libero", { x: 8.7, y: 1.8, w: 3.8, h: 0.5, fontFace: HEAD, fontSize: 20, bold: true, color: COL.ink, margin: 0, isTextBox: true });
  s.addText(bullets([
    "I locali sono motori o chat: BrainiacPlus li usa come motori",
    "Gli agenti che eseguono parlano a sviluppatori, da terminale",
    "Nessuno ha volto, voce, ufficio 3D e telefono insieme",
    "Claude Desktop fa molto, ma nel cloud e a pagamento",
  ], 14), { x: 8.7, y: 2.45, w: 3.8, h: 4.1, fontFace: BODY, margin: 0, valign: "top", isTextBox: true });
  footer(s);
  notes(s, "Mappa qualitativa: le posizioni sono un giudizio, non una misura. Concorrenti dallo studio del 29/11 (marketing/competitori-e-riferimenti.md).");

  // ================= POSITIONING =================
  s = base("bg_content2.jpg", "05 · Mercato e domanda");
  title(s, "«L'assistente con personalità che vive nel tuo PC»", "Proposta di valore");
  const pos = [
    ["LuTarget", "Per chi", "Creator e smanettoni su Linux con una GPU seria, che vogliono un agente che lavora sui loro progetti senza mandarli nel cloud.", COL.purple],
    ["LuSparkles", "Perché noi", "Agente vero + sicurezza documentata + telefono + voce + 3D, sopra i motori locali che già usano.", COL.magenta],
    ["LuMessagesSquare", "Come lo diciamo", "Il cervello è tuo. Estetica neon cosmico, mascotte, build in public: nessun concorrente ha una storia.", COL.orange],
  ];
  for (let i = 0; i < 3; i++) {
    const [ic, h, d, c] = pos[i];
    const x = 0.6 + i * 4.12;
    glass(s, x, 1.65, 3.9, 3.55);
    await iconCircle(s, ic, x + 0.25, 1.9, 0.75, c);
    s.addText(h, { x: x + 1.15, y: 1.9, w: 2.6, h: 0.75, fontFace: HEAD, fontSize: 20, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
    txt(s, d, x + 0.25, 2.9, 3.45, 2.2, { fontSize: 15 });
  }
  glass(s, 0.6, 5.45, 12.1, 1.25, { tint: COL.orange, t: 85, noGloss: true });
  txt(s, "Modello possibile: nucleo gratuito per la beta, un piano Pro per il cloud con chiave, i thread e le funzioni di squadra. I numeri del mercato dicono di chiedere soldi per il tempo risparmiato, non per la privacy.", 0.85, 5.55, 11.6, 1.05, { fontSize: 15, color: COL.ink, valign: "middle" });
  footer(s);
  notes(s, "Il modello di prezzo è una proposta da discutere, non una decisione.");

  // ================= DIVIDER 06 =================
  await divider("06", "Dataset e Unsloth", "Hai già la materia prima per un modello tuo. Manca il passaggio che la trasforma in esempi da insegnare.", "06 · Dataset e Unsloth");

  // ================= DATASET =================
  s = base("bg_content.jpg", "06 · Dataset e Unsloth");
  title(s, "Un dataset? Non ancora. La materia prima, sì", "La risposta alla tua domanda");
  const raw = [
    ["LuBookOpen", "Vault Obsidian", "memoria e run proiettate in note, con impronte e journal"],
    ["LuMessagesSquare", "Chat per progetto", "ogni progetto ha la sua storia della chat su file"],
    ["LuNetwork", "Run dell'agente", "registrate nel knowledge graph, con strumenti ed esiti"],
    ["LuSearch", "Fonti di Approfondisci", "sources.json, proposte e notebook di NotebookLM"],
    ["LuWand", "Skill e sottoagenti", ".brainiac/skills e .brainiac/agents: istruzioni già scritte"],
  ];
  for (let i = 0; i < raw.length; i++) {
    const [ic, h, d] = raw[i];
    const y = 1.55 + i * 1.04;
    glass(s, 0.6, y, 6.6, 0.92, { noGloss: true });
    await iconCircle(s, ic, 0.78, y + 0.14, 0.64, [COL.purple, COL.magenta, COL.orange, COL.cyan, COL.purple][i]);
    s.addText([{ text: h, options: { bold: true, color: COL.ink, fontSize: 16, breakLine: true } }, { text: d, options: { color: COL.mute, fontSize: 13 } }], { x: 1.6, y: y + 0.08, w: 5.5, h: 0.76, fontFace: BODY, margin: 0, valign: "middle", isTextBox: true });
  }
  glass(s, 7.45, 1.55, 5.25, 5.15, { tint: COL.purple, t: 84 });
  s.addText("Cosa manca per farne un dataset", { x: 7.7, y: 1.8, w: 4.8, h: 0.55, fontFace: HEAD, fontSize: 19, bold: true, color: COL.ink, margin: 0, isTextBox: true });
  s.addText(bullets([
    "Coppie domanda → risposta buona, nel formato chat",
    "Il filtro scrubOutgoing su ogni riga: niente chiavi né .env",
    "La tua revisione riga per riga: solo ciò che approvi",
    "Qualche centinaio di esempi puliti valgono più di migliaia sporchi",
    "Resta sul PC: niente esce, niente finisce in .brainiac/",
  ], 14), { x: 7.7, y: 2.5, w: 4.8, h: 4.0, fontFace: BODY, margin: 0, valign: "top", isTextBox: true });
  footer(s);
  notes(s, "Oggi non esiste un file di addestramento. Le cinque fonti a sinistra sono già su disco e già filtrabili dagli scrubber.");

  // ================= UNSLOTH =================
  s = base("bg_content2.jpg", "06 · Dataset e Unsloth");
  title(s, "Unsloth: sì, ma guidato da fuori", "Conclusioni dell'analisi del 3/12");
  const uns = [
    ["A", "Studio come quinto motore", "Piccolo · 1 PR", "Preset unsloth accanto a ollama, ds4, llamacpp e custom, su una porta loopback (non 8888).", COL.green],
    ["B", "Card nella pagina Motore", "Medio · 1 PR", "Avvia, ferma, apri, strumenti di Studio spenti, GPU liberata prima.", COL.green],
    ["C", "Addestra sul progetto", "Grande · spec + PR", "Dataset, QLoRA in coda, export GGUF, nuovo modello in llama.cpp. Dopo la prova ROCm sulla R9700.", COL.amber],
    ["D", "Da non fare", "Escluso", "Copiare codice di Studio (AGPL-3.0), Data Recipes, computer use e memoria di Studio.", COL.red],
  ];
  uns.forEach(([l, h, size, d, c], i) => {
    const x = 0.6 + (i % 2) * 6.15, y = 1.6 + Math.floor(i / 2) * 2.05;
    glass(s, x, y, 5.95, 1.85);
    s.addShape(pres.shapes.OVAL, { x: x + 0.25, y: y + 0.25, w: 0.7, h: 0.7, fill: { color: c, transparency: 65 }, line: { color: c, width: 1.5 } });
    s.addText(l, { x: x + 0.25, y: y + 0.25, w: 0.7, h: 0.7, fontFace: HEAD, fontSize: 22, bold: true, color: COL.ink, align: "center", valign: "middle", margin: 0, isTextBox: true });
    s.addText([{ text: h, options: { bold: true, fontSize: 17, color: COL.ink, breakLine: true } }, { text: size, options: { fontSize: 12, color: c } }], { x: x + 1.1, y: y + 0.22, w: 4.7, h: 0.75, fontFace: BODY, margin: 0, valign: "middle", isTextBox: true });
    txt(s, d, x + 0.25, y + 1.05, 5.5, 0.75, { fontSize: 14 });
  });
  glass(s, 0.6, 5.75, 12.1, 0.95, { tint: COL.purple, t: 80, noGloss: true });
  txt(s, "La libreria è Apache-2.0, Studio è AGPL-3.0: si chiama come programma separato via HTTP, il suo codice non entra nell'app. Consiglio: A + B ora, C dopo la prova.", 0.85, 5.82, 11.6, 0.8, { fontSize: 14, color: COL.ink, valign: "middle" });
  footer(s);
  notes(s, "Sintesi del deck Unsloth_in_BrainiacPlus_analisi.pptx (13 slide, stesso giorno). Usiamo già Unsloth: il Qwen «normale» è il suo GGUF UD-Q4_K_XL, la memoria GTT è entrata con la PR #37.");

  // ================= PIPELINE =================
  s = base("bg_content.jpg", "06 · Dataset e Unsloth");
  title(s, "Dalla memoria dei tuoi progetti a un modello tuo", "Pipeline proposta");
  const steps = [
    ["LuDatabase", "Raccogli", "vault, chat, run e skill del progetto"],
    ["LuShieldCheck", "Filtra e approva", "scrubOutgoing, poi tu riga per riga"],
    ["LuFlaskConical", "Addestra", "QLoRA con Unsloth in coda seriale, loss dal vivo"],
    ["LuPackage", "Esporta", "GGUF con l'export di Unsloth"],
    ["LuRocket", "Usa", "nuovo modello in llama.cpp o Ollama, con logo"],
  ];
  for (let i = 0; i < 5; i++) {
    const [ic, h, d] = steps[i];
    const x = 0.6 + i * 2.47;
    glass(s, x, 2.0, 2.25, 3.1);
    await iconCircle(s, ic, x + 0.67, 2.25, 0.9, [COL.purple, COL.magenta, COL.orange, COL.cyan, COL.purple][i]);
    s.addText(String(i + 1), { x: x + 0.1, y: 2.1, w: 0.45, h: 0.45, fontFace: HEAD, fontSize: 16, bold: true, color: COL.orange, margin: 0, isTextBox: true });
    s.addText(h, { x: x + 0.1, y: 3.3, w: 2.05, h: 0.5, fontFace: HEAD, fontSize: 18, bold: true, color: COL.ink, align: "center", margin: 0, isTextBox: true });
    txt(s, d, x + 0.15, 3.85, 1.95, 1.15, { fontSize: 13, align: "center" });
    if (i < 4) s.addShape(pres.shapes.RIGHT_TRIANGLE, { x: x + 2.29, y: 3.4, w: 0.14, h: 0.3, rotate: 0, fill: { color: COL.orange }, line: { type: "none" }, flipH: false });
  }
  glass(s, 0.6, 5.45, 12.1, 1.25, { noGloss: true });
  txt(s, "Prima del codice: una spec da approvare e una prova reale sulla R9700 (installazione PyTorch ROCm e VRAM). Stima, non misura: su 32 GB un QLoRA fino a ~14B sta comodo; il Qwen da 27B va misurato.", 0.85, 5.55, 11.6, 1.05, { fontSize: 14, color: COL.ink, valign: "middle" });
  footer(s);

  // ================= DIVIDER 07 =================
  await divider("07", "La rotta", "Domani parte la beta. Ecco cosa conta nelle prossime settimane.", "07 · La rotta");

  // ================= ROADMAP =================
  s = base("bg_content2.jpg", "07 · La rotta");
  title(s, "Tre orizzonti dopo la beta", "Prossimi passi");
  const hz = [
    ["Questa settimana", COL.orange, ["Riscrivere il README per chi arriva con la beta", "Test 5 del Chrome di tutti i giorni sul PC", "Decidere la sorte delle 7 dipendenze inutilizzate", "Raccogliere i primi feedback dei beta tester"]],
    ["Entro gennaio", COL.magenta, ["Thread fasi 4 e 5: telefono e «Rivedi e unisci»", "Unsloth A + B: Studio come motore, card nel Motore", "RAM e GPU fasi 1-2: Vulkan, Intel, schede da 8-16 GB", "Invio file dall'iPhone"]],
    ["Primo trimestre 2027", COL.violet, ["Spec e prova di «Addestra sul progetto»", "Parte B social, se la sandbox è accettata", "RAM e GPU fasi 3-4: macOS, poi Windows", "Un secondo sviluppatore o contributori esterni"]],
  ];
  hz.forEach(([h, c, items], i) => {
    const x = 0.6 + i * 4.12;
    glass(s, x, 1.6, 3.9, 5.1);
    s.addShape(pres.shapes.OVAL, { x: x + 0.25, y: 1.85, w: 0.5, h: 0.5, fill: { color: c, transparency: 40 }, line: { color: c, width: 1.5 } });
    s.addText(String(i + 1), { x: x + 0.25, y: 1.85, w: 0.5, h: 0.5, fontFace: HEAD, fontSize: 16, bold: true, color: COL.ink, align: "center", valign: "middle", margin: 0, isTextBox: true });
    s.addText(h, { x: x + 0.9, y: 1.85, w: 2.85, h: 0.5, fontFace: HEAD, fontSize: 19, bold: true, color: COL.ink, margin: 0, valign: "middle", isTextBox: true });
    s.addText(bullets(items, 14), { x: x + 0.25, y: 2.65, w: 3.45, h: 3.9, fontFace: BODY, margin: 0, valign: "top", isTextBox: true });
  });
  footer(s);
  notes(s, "Proposte, da confermare: niente di questo parte senza il tuo ok, in particolare le rimozioni di dipendenze e la parte B social.");

  // ================= CLOSING =================
  s = base("bg_cover.jpg", "07 · La rotta");
  s.addImage({ path: "orb.png", x: 7.2, y: 0.6, w: 6.2, h: 6.2, objectName: "anim_orb", altText: "Sfera di vetro" });
  s.addImage({ path: "logo.png", x: 8.2, y: 1.6, w: 4.2, h: 4.2, objectName: "anim_logo", altText: "Logo BrainiacPlus" });
  s.addText("#ILCERVELLOÈTUO", { x: 0.8, y: 1.9, w: 7, h: 0.4, fontFace: BODY, fontSize: 14, bold: true, color: COL.orange, charSpacing: 4, margin: 0, isTextBox: true, objectName: "anim_num" });
  s.addText("Il cervello è tuo", { x: 0.8, y: 2.4, w: 7, h: 1.2, fontFace: HEAD, fontSize: 56, bold: true, color: COL.ink, margin: 0, isTextBox: true, objectName: "anim_title", glow: { size: 10, opacity: 0.35, color: COL.purple } });
  s.addText("Un prodotto solido costruito in tempo record. Ora serve chiudere le crepe, farlo girare su più macchine e insegnargli i tuoi progetti.", { x: 0.8, y: 3.75, w: 6.3, h: 1.4, fontFace: BODY, fontSize: 19, color: COL.mute, margin: 0, isTextBox: true, objectName: "anim_sub" });
  footer(s);

  // ================= SOURCES =================
  pres.addSection({ title: "Fonti" });
  s = base("bg_content.jpg", "Fonti");
  title(s, "Fonti", "Da dove vengono i numeri");
  glass(s, 0.6, 1.55, 12.1, 5.15, { noGloss: true, t: 92 });
  const src = [
    ["MarketsandMarkets, AI Agents Market (23/4/2025)", "https://www.marketsandmarkets.com/PressReleases/ai-agents.asp"],
    ["TechCrunch, Ollama raccoglie 65 M$ e quasi 9 M di utenti (9/7/2026)", "https://techcrunch.com/2026/07/09/popular-open-source-ai-developer-tool-ollama-raises-65m-grows-to-nearly-9m-users/"],
    ["Stack Overflow Developer Survey 2025, sezione AI", "https://survey.stackoverflow.co/2025/ai"],
    ["eMarketer su CNET Smartphone Innovation Survey 2025", "https://www.emarketer.com/content/interest-on-device-ai-continues-decline-consumers-arent-willing-pay"],
    ["PromptQuorum, State of Local AI Q4 2026 (23/10/2026, autore di parte)", "https://www.promptquorum.com/about/state-of-local-ai/2026-q4"],
    ["Vucense: verifica della cifra «52 M di download» di Ollama (7/10/2026)", "https://vucense.com/ai-intelligence/local-llms/ollama-hits-52-million-downloads-local-ai/"],
    ["Piano RAM e GPU su ogni sistema (thread del progetto, 3/12/2026)", "https://claude.ai/artifact/Dvy3sFXpcq1tr7SgFCnsN6"],
  ];
  s.addText(src.map(([t, u], i) => ({ text: t, options: { hyperlink: { url: u }, color: COL.violet, breakLine: i < src.length - 1, paraSpaceAfter: 8, bullet: { indent: 16 } } })), { x: 0.85, y: 1.75, w: 11.6, h: 3.3, fontFace: BODY, fontSize: 14, margin: 0, valign: "top", isTextBox: true });
  txt(s, "Dal codice: repository cm999club/brainiac_plus, main ffcabf2e, conteggi con git e grep il 3/12/2026; test Go eseguiti nel cloud (Go 1.27). Studio dei concorrenti del 29/11 e analisi Unsloth del 3/12 nella cartella del progetto. Le posizioni nella mappa dei concorrenti e il modello di prezzo sono giudizi, non misure.", 0.85, 5.2, 11.6, 1.35, { fontSize: 13, color: COL.dim });
  footer(s);

  await pres.writeFile({ fileName: "raw.pptx" });
  console.log("slides", slideNo);
})();
