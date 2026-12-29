import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Centralized icon system using Lucide Icons
/// Modern, minimal, and consistent icon set for the entire application
class AppIcons {
  // Private constructor to prevent instantiation
  AppIcons._();

  // ==================== SYSTEM METRICS ====================

  /// CPU/Processor icon
  static const cpu = LucideIcons.cpu;

  /// Memory/RAM icon
  static const memory = LucideIcons.memoryStick;

  /// Disk/Storage icon
  static const disk = LucideIcons.hardDrive;

  /// A project's database.
  static const database = LucideIcons.database;

  /// GPU/Graphics card icon
  static const gpu = LucideIcons.gpu;

  /// USB icon
  static const usb = LucideIcons.usb;

  /// Network icon
  static const network = LucideIcons.network;

  /// «Instradamento»: dove va una richiesta e dove ripiega.
  static const route = LucideIcons.route;

  /// A project's cloud engine (API key, Console credit).
  static const cloud = LucideIcons.cloud;

  /// «Se non risponde, poi…»: il passo dal motore alla riserva.
  static const handOver = LucideIcons.cornerDownRight;

  /// Settings icon
  static const settings = LucideIcons.settings;

  /// Brain/AI icon (for app branding)
  static const brain = LucideIcons.brain;

  /// AI/Bot icon
  static const ai = LucideIcons.bot;

  /// Dashboard/Layout icon
  static const dashboard = LucideIcons.layoutDashboard;

  /// Hamburger: apre la sidebar dell'app, da qualunque pagina.
  static const menu = LucideIcons.menu;

  /// RAM is alias for memory
  static const ram = memory;

  // ==================== NAVIGATION ====================

  /// Back/Return arrow
  static const arrowBack = LucideIcons.arrowLeft;

  /// Home icon
  static const home = LucideIcons.home;

  /// Arrow up (navigate up in file system)
  static const arrowUp = LucideIcons.arrowUp;

  /// Chevron right (breadcrumb separator)
  static const chevronRight = LucideIcons.chevronRight;

  /// Chevron left: il risultato precedente di una ricerca.
  static const chevronLeft = LucideIcons.chevronLeft;

  /// Chevron down: apre un menu a tendina.
  static const chevronDown = LucideIcons.chevronDown;

  /// Chevron up: richiude ciò che il chevron down ha aperto.
  static const chevronUp = LucideIcons.chevronUp;

  /// Close/Exit icon
  static const close = LucideIcons.x;

  // ==================== TERMINAL ====================

  /// Terminal/Console icon
  static const terminal = LucideIcons.terminal;

  /// History icon
  static const history = LucideIcons.history;

  /// Stop/Kill process icon
  static const stop = LucideIcons.square;

  /// Clear/Delete output icon
  static const clear = LucideIcons.trash2;

  /// Send/Execute command icon
  static const send = LucideIcons.send;

  // ==================== FILE MANAGER ====================

  /// Folder icon (closed)
  static const folder = LucideIcons.folder;

  /// Folder icon (open)
  static const folderOpen = LucideIcons.folderOpen;

  /// Create new folder
  static const createFolder = LucideIcons.folderPlus;

  /// Generic file icon
  static const file = LucideIcons.file;

  /// Text file icon
  static const fileText = LucideIcons.fileText;

  /// Code file icon
  static const fileCode = LucideIcons.fileCode;

  /// Image file icon
  static const fileImage = LucideIcons.image;

  /// Video file icon
  static const fileVideo = LucideIcons.video;

  /// Audio file icon
  static const fileAudio = LucideIcons.music;

  /// PDF file icon
  static const filePdf = LucideIcons.fileText;

  /// Archive/Zip file icon
  static const fileArchive = LucideIcons.archive;

  /// Visibility on
  static const visibilityOn = LucideIcons.eye;

  /// Visibility off
  static const visibilityOff = LucideIcons.eyeOff;

  /// Refresh/Reload icon
  static const refresh = LucideIcons.refreshCw;

  // ==================== PACKAGES ====================

  /// Apps/Packages icon
  static const apps = LucideIcons.package;

  /// Download/Install icon
  static const download = LucideIcons.download;

  /// Upload: file dal disco dentro il progetto («Importa asset»).
  static const upload = LucideIcons.upload;

  /// Delete/Remove icon
  static const delete = LucideIcons.trash2;

  /// Update icon
  static const update = LucideIcons.arrowUpCircle;

  /// Upgrade icon
  static const upgrade = LucideIcons.arrowUpCircle;

  /// More options icon
  static const moreVert = LucideIcons.moreVertical;

  /// Search icon
  static const search = LucideIcons.search;

  /// APT package icon
  static const aptPackage = LucideIcons.box;

  /// Snap package icon
  static const snapPackage = LucideIcons.package2;

  // ==================== AUTOMATION ====================

  /// Automation/Magic icon
  static const automation = LucideIcons.sparkles;

  /// Il Core che respira e si illumina (risparmio energia spento).
  static const glow = LucideIcons.sparkles;

  /// Il risparmio energia acceso.
  static const powerSave = LucideIcons.leaf;

  /// «Consumi e risparmio»: la pagina, il pulsante in plancia, il widget.
  static const savings = LucideIcons.piggyBank;

  /// Le spese della persona: una bolletta, e le voci che non hanno già un
  /// segno loro.
  static const bill = LucideIcons.receiptText;
  static const gas = LucideIcons.flame;
  static const water = LucideIcons.droplet;
  static const entertainment = LucideIcons.clapperboard;
  static const transport = LucideIcons.car;
  static const health = LucideIcons.heartPulse;
  static const otherExpense = LucideIcons.tag;
  static const salary = LucideIcons.wallet;
  static const contract = LucideIcons.fileSignature;
  static const management = LucideIcons.briefcase;
  static const income = LucideIcons.coins;
  static const trendUp = LucideIcons.trendingUp;
  static const trendDown = LucideIcons.trendingDown;
  static const advice = LucideIcons.lightbulb;

  /// La dimensione del testo (Impostazioni → Sistema → ASPETTO).
  static const textSize = LucideIcons.aLargeSmall;

  /// «Riduci animazioni» (Impostazioni → Sistema → ACCESSIBILITÀ).
  static const reduceMotion = LucideIcons.circlePause;

  /// «Testo in grassetto» (Impostazioni → Sistema → ACCESSIBILITÀ).
  static const boldText = LucideIcons.bold;

  /// Schedule/Calendar icon
  static const schedule = LucideIcons.calendar;

  /// Play/Run task icon
  static const play = LucideIcons.play;

  /// ⏸ in the time-lapse's strip (F4 spec §6.3), beside its ▶.
  static const pause = LucideIcons.pause;

  /// «Automazioni», l'area: lavoro che parte da solo a un'ora. Non le
  /// scintille di [automation], che sono anche le Skill e il Core.
  static const scheduledWork = LucideIcons.calendarClock;

  /// Un'ora precisa: il campo ora di «Quando», «prossima alle 08:00».
  static const clock = LucideIcons.clock;

  /// «Ogni ora», e in generale una cosa che si ripete.
  static const repeat = LucideIcons.repeat;

  /// Una durata che scorre: quanto è durata un'esecuzione.
  static const timer = LucideIcons.timer;

  /// Un'automazione in pausa: resta, ma non parte.
  static const circlePause = LucideIcons.circlePause;

  /// «Solo a mano»: parte quando la avvii tu.
  static const circlePlay = LucideIcons.circlePlay;

  /// Un'esecuzione fermata o interrotta.
  static const circleStop = LucideIcons.circleStop;

  /// «Modifica» un'automazione: la matita sul foglio, non quella di [edit].
  static const squarePen = LucideIcons.squarePen;

  /// Modello «Controllo mattutino dei progetti»: una lista da spuntare.
  static const listChecks = LucideIcons.listChecks;

  /// Modello «Riepilogo della settimana».
  static const calendarRange = LucideIcons.calendarRange;

  /// Modello «Dipendenze da aggiornare».
  static const packageSearch = LucideIcons.packageSearch;

  /// Scelta rapida «Ogni mattina».
  static const sunrise = LucideIcons.sunrise;

  /// Scelta rapida «Ogni sera».
  static const sunset = LucideIcons.sunset;

  /// Scelta rapida «Ogni lunedì».
  static const calendarDays = LucideIcons.calendarDays;

  /// Scelta rapida «Solo a mano».
  static const hand = LucideIcons.hand;

  /// 🌱 «Crescita»: a graph's time-lapse (F4 spec §6.3). Never ▶, which
  /// on a project's page is «Avvia».
  static const sprout = LucideIcons.sprout;

  /// Add/Create new icon
  static const add = LucideIcons.plus;

  /// Edit icon
  static const edit = LucideIcons.edit;

  /// Enabled toggle icon
  static const toggleOn = LucideIcons.toggleRight;

  /// Disabled toggle icon
  static const toggleOff = LucideIcons.toggleLeft;

  // ==================== ACTIONS ====================

  /// Check/Confirm icon
  static const check = LucideIcons.check;

  /// Tutto a posto: la spunta nel cerchio.
  static const checkCircle = LucideIcons.circleCheck;

  /// La scelta attiva in un elenco a scelta singola.
  static const radioOn = LucideIcons.circleDot;

  /// Una scelta possibile, non attiva.
  static const radioOff = LucideIcons.circle;

  /// Error/Alert icon
  static const error = LucideIcons.alertCircle;

  /// Warning icon
  static const warning = LucideIcons.alertTriangle;

  /// Un'esecuzione da guardare: passata con riserva, o bloccata (F4 §3.7).
  static const triangleAlert = LucideIcons.triangleAlert;

  /// Un'esecuzione fermata da fuori: la chiamata al motore AI è fallita, o
  /// l'app si è chiusa (F4 §3.7). Mai il rosso di un errore.
  static const unplug = LucideIcons.unplug;

  /// Info icon
  static const info = LucideIcons.info;

  /// Barra del titolo: riduci a icona.
  static const windowMinimize = LucideIcons.minus;

  /// Barra del titolo: ingrandisci.
  static const windowMaximize = LucideIcons.square;

  /// Barra del titolo: ripristina (due finestre sovrapposte).
  static const windowRestore = LucideIcons.copy;

  /// Barra del titolo: chiudi la finestra.
  static const windowClose = LucideIcons.x;

  /// Copy icon
  static const copy = LucideIcons.copy;

  /// Paste icon
  static const paste = LucideIcons.clipboard;

  /// Something this device needs a permission for.
  static const lock = LucideIcons.lock;

  /// Key icon (for API keys)
  static const key = LucideIcons.key;

  /// Motore decisioni
  static const decisions = LucideIcons.listChecks;

  /// Binario del server (ds4)
  static const binary = LucideIcons.binary;

  /// Integrazioni esterne (server MCP)
  static const plug = LucideIcons.plug;

  /// Gli agenti, ciascuno col suo modello
  static const agents = LucideIcons.users;

  /// La macchina su cui girano i modelli locali
  static const machine = LucideIcons.server;

  /// Il sistema operativo
  static const os = LucideIcons.monitor;

  /// Attività registrate (osservabilità)
  static const activity = LucideIcons.activity;

  /// Consigliati
  static const thumbsUp = LucideIcons.thumbsUp;

  /// Qualcosa non c'è o non va: la croce nel cerchio, gemella di
  /// [checkCircle].
  static const xCircle = LucideIcons.circleX;

  /// In attesa di qualcuno o qualcosa.
  static const hourglass = LucideIcons.hourglass;

  // ==================== GENERALI ====================

  /// Gli avvisi del desktop.
  static const notifications = LucideIcons.bell;
  static const question = LucideIcons.circleHelp;
  static const notificationsOff = LucideIcons.bellOff;

  /// Accendersi con il computer.
  static const power = LucideIcons.power;

  /// Rifare da capo: rivedere il tour iniziale.
  static const replay = LucideIcons.rotateCcw;

  /// Tornare a com'era un attimo fa: «Annulla» dopo un suggerimento.
  static const undo = LucideIcons.undo2;

  // ==================== VOICE ====================

  /// Il microfono: registrare, provare, la card della sorgente.
  static const mic = LucideIcons.mic;

  /// Il microfono chiuso: l'orecchio spento, o senza un microfono da aprire.
  static const micOff = LucideIcons.micOff;

  /// Qualcuno parla: l'orecchio in conversazione, «Parla pure».
  static const speech = LucideIcons.speech;

  /// Una conversazione: aprire la chat.
  static const chat = LucideIcons.messageSquare;

  /// L'altoparlante: la voce del Core.
  static const speaker = LucideIcons.volume2;

  /// L'altoparlante spento: una voce zittita.
  static const speakerOff = LucideIcons.volumeX;

  /// La voce pronta: l'onda del parlato.
  static const audio = LucideIcons.audioLines;

  /// Le lingue della trascrizione.
  static const languages = LucideIcons.languages;

  /// L'orecchio sempre aperto.
  static const ear = LucideIcons.ear;

  /// Le scorciatoie da tastiera.
  static const keyboard = LucideIcons.keyboard;

  /// Il telefono usato come microfono.
  static const smartphone = LucideIcons.smartphone;

  /// Il QR con cui si appaia il telefono.
  static const qrCode = LucideIcons.qrCode;

  /// Inquadrare un codice col telefono (Telefoni → «Porta BrainiacPlus sul
  /// telefono»).
  static const scanQr = LucideIcons.scanQrCode;

  /// Un negozio di app (Google Play, App Store).
  static const appStore = LucideIcons.store;

  /// L'inbox di un progetto, dove arrivano i file dal telefono.
  static const inbox = LucideIcons.inbox;

  /// Un telefono non raggiungibile adesso.
  static const offline = LucideIcons.wifiOff;

  /// Scollegare un dispositivo appaiato.
  static const unlink = LucideIcons.unlink;

  /// Raggiungibile da ovunque (tailnet).
  static const globe = LucideIcons.globe;

  /// Numero di build («Informazioni sull'app»).
  static const hash = LucideIcons.hash;

  /// Runtime e codice («Informazioni sull'app»).
  static const code = LucideIcons.code;

  /// Raggiungibile solo dalla rete di casa.
  static const wifi = LucideIcons.wifi;

  // ==================== PROJECT TYPES ====================

  /// App mobile
  static const typeMobile = LucideIcons.smartphone;

  /// App desktop
  static const typeDesktop = LucideIcons.monitor;

  /// Web app
  static const typeWeb = LucideIcons.globe;

  /// API / backend
  static const typeApi = LucideIcons.server;

  /// Full-stack: interfaccia e server a strati
  static const typeFullstack = LucideIcons.layers;

  /// Sito / landing
  static const typeSite = LucideIcons.layoutTemplate;

  /// Nativo C/C++
  static const typeNative = LucideIcons.cpu;

  /// Gioco 2D
  static const typeGame = LucideIcons.gamepad2;

  /// Bot
  static const typeBot = LucideIcons.bot;

  /// Dati / notebook
  static const typeData = LucideIcons.chartColumn;

  /// Libreria
  static const typeLibrary = LucideIcons.package;

  /// Estensione del browser
  static const typeExtension = LucideIcons.puzzle;

  /// Altro: una cartella con le regole
  static const typeOther = LucideIcons.folderOpen;

  /// «Proponi un piano»
  static const propose = LucideIcons.wandSparkles;

  // ==================== GRAPH ====================

  /// Nodo «compito» nei grafi (un lampo: qualcosa che è stato fatto)
  static const zap = LucideIcons.zap;

  /// Nodo «nota» nei grafi
  static const stickyNote = LucideIcons.stickyNote;

  /// Nodo di tipo sconosciuto nei grafi
  static const circle = LucideIcons.circle;

  /// A file an agent's run wrote: the white presence ring of the map, in
  /// the legend and in the code graph's header (F4 spec §3.7).
  static const runPresence = LucideIcons.circle;

  /// «Centra»: riporta la mappa a tutta vista
  static const locate = LucideIcons.locateFixed;

  /// «Usa come filtro»: la ricerca diventa il filtro del grafo
  static const funnel = LucideIcons.funnel;

  /// «Impostazioni del grafo»: il pannello di filtri, gruppi e forze. Anche
  /// «Come risponde, uso per uso» dei parametri del modello: le stesse
  /// manopole.
  static const slidersHorizontal = LucideIcons.slidersHorizontal;

  /// «Come risponde, uso per uso» nella scheda Agente: lì le manopole sono
  /// già dell'Autonomia, e il contachilometri dice «quanto può durare».
  static const responseProfiles = LucideIcons.gauge;

  /// I colori dei gruppi del grafo
  static const palette = LucideIcons.palette;

  /// «Salva»: la barra dei pannelli del progetto
  static const save = LucideIcons.save;

  /// «Estrai dal logo»: i colori che il logo ha davvero
  static const pipette = LucideIcons.pipette;

  /// Le azioni di una riga («⋯»)
  static const moreHorizontal = LucideIcons.ellipsis;

  /// L'intestazione di un widget della plancia in modifica: si trascina.
  static const grip = LucideIcons.gripHorizontal;

  /// L'angolo di un widget della plancia in modifica: si tira per
  /// ridimensionare.
  static const resize = LucideIcons.moveDiagonal2;

  /// Giù di un posto (l'opposto di [arrowUp])
  static const arrowDown = LucideIcons.arrowDown;

  /// «Apri»: il dettaglio di un nodo del grafo.
  static const open = LucideIcons.squareArrowOutUpRight;

  /// «Vicinato»: il grafo locale attorno a un nodo.
  static const neighbourhood = LucideIcons.waypoints;

  /// «Impatto»: chi dipende da un file, fino a due import di distanza
  /// (F4 §5.1).
  static const radar = LucideIcons.radar;

  /// «Apri a tutto schermo»: la mappa del codice diventa il grafo del codice.
  static const maximize2 = LucideIcons.maximize2;

  /// Il vault Obsidian (F6): un segno generico, non il logo di Obsidian.
  static const vault = LucideIcons.gem;

  /// Nodo «libreria» nel grafo del codice (`dart:io`, un pacchetto); e la
  /// card piccola «Modelli» del motore delle immagini.
  static const library = LucideIcons.library;

  /// La card piccola «Funzioni» del motore delle immagini: quello che
  /// ComfyUI sa fare.
  static const sparkles = LucideIcons.sparkles;

  /// The Core's hands on the desktop: «Controllo del PC».
  static const mousePointer = LucideIcons.mousePointer;

  /// La card piccola «Consigliati» del motore delle immagini.
  static const star = LucideIcons.star;

  /// Nodo «test» nel grafo del codice.
  static const flaskConical = LucideIcons.flaskConical;

  /// Nodo «simbolo» nel grafo del codice (una classe, una funzione).
  static const braces = LucideIcons.braces;

  // ==================== CARD DEL COMPITO ====================

  /// La finestra di contesto del motore: quanti token tiene («12k/65k»).
  static const contextWindow = LucideIcons.layers;

  /// La verifica della run (il passo `verify`).
  static const shieldCheck = LucideIcons.shieldCheck;

  /// «verifica in sospeso»: un file scritto e non ancora verificato.
  static const shieldAlert = LucideIcons.shieldAlert;

  /// I file letti dalla run.
  static const bookOpen = LucideIcons.bookOpen;
  static const glasses = LucideIcons.glasses;

  /// I file scritti dalla run.
  static const filePlus = LucideIcons.filePlus;

  /// Uno sguardo alla mappa del codice («mappa ×3»).
  static const codeMap = LucideIcons.map;

  /// Apre altrove: la storia della GPU su Grafana.
  static const externalLink = LucideIcons.externalLink;

  /// Apre nella finestra web di BrainiacPlus (gli Artefatti HTML).
  static const appWindow = LucideIcons.appWindow;

  // ==================== WIDGET «PROGETTI» ====================

  /// «Griglia»: i progetti come schede.
  static const layoutGrid = LucideIcons.layoutGrid;

  /// «Lista»: i progetti come righe.
  static const list = LucideIcons.list;

  /// «Ordina: …».
  static const sort = LucideIcons.arrowUpDown;

  /// Lo stato git di un progetto.
  static const gitBranch = LucideIcons.gitBranch;

  /// «Workspace V.3D»: la stanza 3D col Core al centro.
  static const workspace3d = LucideIcons.cuboid;

  /// Il menu «Qualità» della stanza 3D (Piena, Bilanciata, Essenziale).
  static const roomQuality = LucideIcons.gauge;

  // Modifica della stanza 3D: catalogo, import, sposta, ruota, scala.
  static const roomCatalog = LucideIcons.shapes;
  static const roomImport = LucideIcons.import;
  static const arrowRight = LucideIcons.arrowRight;
  static const raise = LucideIcons.chevronsUp;
  static const lower = LucideIcons.chevronsDown;
  static const rotateLeft = LucideIcons.rotateCcw;
  static const rotateRight = LucideIcons.rotateCw;
  static const grow = LucideIcons.maximize2;
  static const shrink = LucideIcons.minimize2;

  // Le forme del Catalogo della stanza 3D: una per forma.
  static const shapeBox = LucideIcons.box;
  static const shapeCylinder = LucideIcons.cylinder;
  static const shapeSphere = LucideIcons.circle;
  static const shapeTorus = LucideIcons.torus;
  static const shapeRug = LucideIcons.rectangleHorizontal;

  // L'aspetto di un oggetto della stanza 3D: la scritta e la luce propria.
  static const roomLabel = LucideIcons.type;
  static const roomLabelRemove = LucideIcons.eraser;
  static const roomGlow = LucideIcons.sun;
  static const roomGlowOff = LucideIcons.sunDim;

  // «Il mio catalogo» della stanza 3D: le creazioni salvate dalla persona.
  static const myCatalog = LucideIcons.bookmark;
  static const myCatalogSave = LucideIcons.bookmarkPlus;
  static const myCatalogPutBack = LucideIcons.undo2;

  // L'ufficio della stanza 3D: postazioni, corpi, ricollegare.
  static const officeSeat = LucideIcons.armchair;
  static const officeSeated = LucideIcons.personStanding;
  static const officeRelink = LucideIcons.link;

  // Come sta un agente dell'ufficio: ogni stato ha il suo segno.
  // «Pronta»: un cerchio vuoto, calmo; la lampada spenta sapeva di guasto.
  static const officeFree = LucideIcons.circle;
  static const officeQueued = LucideIcons.ticket;
  static const officeWorking = LucideIcons.loaderCircle;
  static const officeMove = LucideIcons.move;
  static const officeCard = LucideIcons.idCard;
  static const shuffle = LucideIcons.shuffle;

  // I lotti della stanza 3D: più oggetti scelti, copiati, tolti o messi
  // insieme, e l'ufficio disposto in un colpo.
  static const roomMulti = LucideIcons.boxes;
  static const roomDuplicateAll = LucideIcons.copyPlus;
  static const roomClear = LucideIcons.brushCleaning;

  // Le viste salvate della stanza 3D (menu «Vista», tasti 1-4).
  static const roomViews = LucideIcons.camera;
  static const officeArrange = LucideIcons.layoutTemplate;

  // La linea del tempo di un compito dell'ufficio: un segno per chi o cosa
  // (la persona, la coda, il lavoro, l'attesa di te, la fine del giro).
  static const timelinePerson = LucideIcons.user;
  static const timelineQueue = LucideIcons.ticket;
  static const timelineWork = LucideIcons.loaderCircle;
  static const timelineWaitsYou = LucideIcons.hand;
  static const timelineEnd = LucideIcons.flag;

  // I file di condivisione della stanza 3D: una creazione esportata in un
  // `.brainiac3d.json`, importata da uno, e la sua anteprima.
  static const shareExport = LucideIcons.fileOutput;
  static const shareImport = LucideIcons.fileInput;
  static const sharePreview = LucideIcons.packageOpen;

  // ==================== LA SCHEDA DI UN GGUF ====================
  // Le righe del menu del modello di Qwen. File, VRAM, contesto e
  // velocità usano disk, gpu, contextWindow e zap.

  /// La quantizzazione (UD-Q4_K_XL…): i bit di ogni peso.
  static const quantization = LucideIcons.binary;

  /// La bozza MTP: i token proposti in anticipo.
  static const draftTokens = LucideIcons.fastForward;

  /// Un modello che non rifiuta (abliterated); [shieldCheck] è quello che
  /// rifiuta come l'originale.
  static const shieldOff = LucideIcons.shieldOff;

  /// La licenza dei pesi.
  static const license = LucideIcons.scale;

  /// Da dove viene il file: revisione e SHA-256 verificati.
  static const provenance = LucideIcons.fingerprint;

  // ==================== CHAT: PANNELLO DEI FILE ====================

  /// La riga di un file già aperto nel pannello accanto alla chat.
  static const panelRightOpen = LucideIcons.panelRightOpen;

  /// «Rimetti a lato»: il pannello flottante torna agganciato a destra.
  static const panelDock = LucideIcons.panelRight;

  /// «Stacca»: il pannello agganciato diventa una finestrella che galleggia.
  static const panelFloat = LucideIcons.pictureInPicture2;

  /// «Leggi»: il file torna in sola lettura, colorato.
  static const read = LucideIcons.eye;

  // ==================== PANNELLI DEL PROGETTO ====================
  // Uno per pannello del menu ⋯: prima Identità e App creative avevano la
  // stessa tavolozza, Motore e Memoria lo stesso cervello, Regole e Thread
  // la stessa lista. La riga del menu e la testata del pannello usano lo
  // stesso.

  /// «Identità del progetto»: nome, logo, colori.
  static const identity = LucideIcons.fingerprint;

  /// «App creative» collegate al progetto.
  static const craftApps = LucideIcons.paintbrush;

  /// «Hub del brand».
  static const brand = LucideIcons.megaphone;

  /// «Regole del progetto».
  static const rules = LucideIcons.scrollText;

  /// «Piano del progetto».
  static const plan = LucideIcons.listTodo;

  /// «Motore AI» del progetto.
  static const engine = LucideIcons.cpu;

  /// «Thread» del progetto.
  static const threads = LucideIcons.messagesSquare;

  /// «Fonti del progetto».
  static const sources = LucideIcons.library;

  // ==================== SQUADRA DEL PROGETTO ====================
  // Il segno di ogni membro nella striscia «Squadra» degli agenti in
  // background (`team_strip.dart`): il generalista e i sei specialisti di
  // `team_roles.dart`.

  static const teamGeneralist = LucideIcons.brain;
  static const teamReviewer = LucideIcons.scanSearch;
  static const teamTester = flaskConical;
  static const teamSecurity = shieldCheck;
  static const teamDocs = bookOpen;
  static const teamInterface = palette;
  static const teamArchitect = LucideIcons.compass;
  static const teamFlutter = LucideIcons.smartphone;
  static const teamGame = LucideIcons.gamepad2;
  static const teamScript = LucideIcons.clapperboard;
  static const teamWriter = LucideIcons.penLine;
  static const teamGraphics = LucideIcons.image;
  static const teamPhoto = LucideIcons.camera;
  static const teamEditor = LucideIcons.scissors;
  static const teamAudio = LucideIcons.audioLines;
  static const team3d = LucideIcons.box;
  static const teamResearch = LucideIcons.telescope;
  static const teamFinalCheck = LucideIcons.listChecks;
  static const teamAdd = LucideIcons.userPlus;
  static const clearFinished = LucideIcons.eraser;

  // ==================== SERVIZI GOOGLE ====================
  // Le icone dei prodotti sono immagini di Google: `google_product.dart`.

  static const signOut = LucideIcons.logOut;

  // Nei box dei risultati.
  static const mapPin = LucideIcons.mapPin;
  static const likes = LucideIcons.heart;
  static const comments = LucideIcons.messageCircle;
  static const people = LucideIcons.users;
  static const attached = LucideIcons.paperclip;
  static const videoCall = LucideIcons.video;
  static const rain = LucideIcons.cloudRain;
  static const humidity = LucideIcons.droplets;
  static const windSpeed = LucideIcons.wind;

  // ==================== COLORS & METADATA ====================

  /// Default icon size for consistent UI
  static const double defaultSize = 22.0;

  /// Small icon size
  static const double smallSize = 18.0;

  /// Large icon size
  static const double largeSize = 28.0;

  /// Extra large icon size (for hero elements)
  static const double extraLargeSize = 48.0;
}
