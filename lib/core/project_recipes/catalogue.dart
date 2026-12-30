import 'dart:convert';

import '../services/project_kind.dart';
import 'app_type.dart';
import 'blood_files.dart';
import 'cinematic_scroll.dart';
import 'creative_recipes.dart';
import 'legacy_files.dart';
import 'recipe.dart';

/// Every recipe BrainiacPlus can create a project from. Visible recipes are
/// the wizard's gallery; hidden `legacy.*` ones mirror the old per-toolchain
/// scaffolder exactly (a parity test holds them to it).
///
/// Versions of downloaded scaffolders are pinned: a moving `@latest` can
/// turn interactive or rename a flag overnight.
final List<Recipe> recipeCatalogue = List.unmodifiable([
  ..._legacy,
  _flutterApp(
    id: 'mobile.flutter',
    type: AppType.mobile,
    label: 'Flutter',
    blurb: 'Un\'unica base di codice per Android e desktop Linux.',
    platforms: 'android,linux',
    targets: const ['android', 'linux'],
  ),
  _flutterApp(
    id: 'desktop.flutter',
    type: AppType.desktop,
    label: 'Flutter',
    blurb: 'App desktop nativa per Linux, con Material 3.',
    platforms: 'linux',
    targets: const ['linux'],
  ),
  Recipe(
    id: 'web.vite-react',
    type: AppType.web,
    kind: ProjectKind.node,
    label: 'Vite + React + TypeScript',
    blurb: 'Interfaccia veloce nel browser, con ricarica istantanea.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('node', min: '20.19')],
    steps: const [
      // The NAME relative to the parent folder, not {dir}: create-vite
      // strips a leading «/» and scaffolds `./tmp/…` under the cwd —
      // exit 0, nothing where it was asked (found by the smoke tool).
      RecipeStep([
        'npm',
        'create',
        'vite@9.2.1',
        '{slug}',
        '--',
        '--template',
        'react-ts',
        '--no-interactive',
      ], network: true),
      RecipeStep(
        ['npm', 'install', '--no-audit', '--no-fund'],
        cwd: StepCwd.dir,
        network: true,
      ),
    ],
    files: noFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/',
    run: 'npm run dev -- --host 127.0.0.1 --port {port} --strictPort',
    build: 'npm run build',
    verify: 'npm run build',
    agentNotes:
        'Vite + React + TypeScript. Components in src/, one per file; '
        'state with React hooks; styles in CSS modules or src/index.css. '
        'The dev server is already started by the app: never run it. '
        '`npm run build` (tsc + vite build) is the check.',
    suggestions: const [
      'Aggiungi una pagina con un elenco e un modulo per inserire elementi',
      'Collega l\'interfaccia a un\'API locale',
    ],
  ),
  Recipe(
    id: 'fullstack.next',
    type: AppType.fullstack,
    kind: ProjectKind.node,
    label: 'Next.js + TypeScript + Tailwind',
    blurb: 'Pagine, API e dati in un solo progetto React, con App Router.',
    recommended: true,
    verified: true,
    // NEXT_TELEMETRY_DISABLED, set by the scaffold runner.
    telemetryOff: true,
    requires: const [ToolReq('node', min: '20.9')],
    steps: const [
      // Ogni domanda di create-next-app ha la sua risposta in un flag: una
      // domanda rimasta aperta bloccherebbe il passo fino al timeout. Il
      // nome è relativo alla cartella madre, come per Vite.
      RecipeStep(
        [
          'npx',
          'create-next-app@16.4.0',
          '{slug}',
          '--ts',
          '--tailwind',
          '--eslint',
          '--app',
          '--src-dir',
          '--import-alias',
          '@/*',
          '--use-npm',
          '--disable-git',
          '--no-agent-feedback',
          '--yes',
        ],
        network: true,
        timeout: Duration(minutes: 10),
      ),
    ],
    files: noFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/',
    run: 'npm run dev -- --hostname 127.0.0.1 --port {port}',
    build: 'npm run build',
    verify: 'npm run lint && npm run build',
    agentNotes:
        'Next.js 16 with the App Router, TypeScript and Tailwind, code under '
        'src/. Pages are src/app/<route>/page.tsx (Server Components by '
        "default; add 'use client' only for state or browser APIs), API "
        'routes are src/app/api/<name>/route.ts exporting GET/POST, shared '
        'code in src/lib/. Read AGENTS.md in the project for the current '
        'Next.js conventions. The dev server is already started by the app: '
        'never run it. `npm run lint && npm run build` is the check.',
    suggestions: const [
      'Aggiungi una pagina con un elenco e un modulo, con un\'API che salva '
          'i dati',
      'Aggiungi il login con una pagina riservata',
    ],
  ),
  Recipe(
    id: 'api.fastapi',
    type: AppType.api,
    kind: ProjectKind.python,
    label: 'FastAPI (Python, uv)',
    blurb: 'API tipizzate con documentazione automatica su /docs.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('uv'), ToolReq('python3')],
    steps: const [
      RecipeStep([
        'uv',
        'init',
        '--app',
        '--vcs',
        'none',
        '--no-readme',
        '{dir}',
      ]),
      RecipeStep(
        ['uv', 'add', 'fastapi[standard]'],
        cwd: StepCwd.dir,
        network: true,
      ),
      RecipeStep(
        ['uv', 'add', '--dev', 'pytest', 'httpx', 'ruff'],
        cwd: StepCwd.dir,
        network: true,
      ),
    ],
    files: _fastapiFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/docs',
    run: 'uv run fastapi dev main.py --host 127.0.0.1 --port {port}',
    test: 'uv run pytest -q',
    verify: 'uv run ruff check && uv run pytest -q',
    agentNotes:
        'FastAPI on uv. App in main.py (`app = FastAPI()`), routers in '
        'app/routers/ when it grows; pydantic models for bodies; tests in '
        'tests/ with fastapi.testclient. Add packages with `uv add`, never '
        'pip. The server is started by the app on 127.0.0.1: never run it. '
        '`uv run ruff check && uv run pytest -q` is the check.',
    suggestions: const [
      'Aggiungi un endpoint CRUD per le note, con i test',
      'Salva i dati in SQLite',
    ],
  ),
  Recipe(
    id: 'api.go',
    type: AppType.api,
    kind: ProjectKind.go,
    label: 'Go (net/http)',
    blurb: 'Un solo binario, solo la libreria standard: niente dipendenze.',
    verified: true,
    requires: const [ToolReq('go', min: '1.22')],
    steps: const [
      RecipeStep(['go', 'mod', 'init', '{slug}'], cwd: StepCwd.dir),
    ],
    files: _goApiFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/health',
    run: 'go run . -addr 127.0.0.1:{port}',
    build: 'go build ./...',
    test: 'go test ./...',
    verify: 'go vet ./... && go test ./...',
    agentNotes:
        'Go, standard library only (net/http with method patterns like '
        '"GET /items/{id}", encoding/json). Routes are registered in '
        'newMux() in main.go; handlers in handlers.go, tests next to them '
        'with net/http/httptest. Keep files gofmt-ed. The server is started '
        'by the app on 127.0.0.1: never run it. `go vet ./... && go test '
        './...` is the check.',
    suggestions: const [
      'Aggiungi un endpoint CRUD in memoria per le note, con i test',
      'Salva i dati in SQLite con database/sql',
    ],
  ),
  Recipe(
    id: 'api.axum',
    type: AppType.api,
    kind: ProjectKind.rust,
    label: 'Rust (Axum)',
    blurb: 'API in Rust con Axum e Tokio: tipizzata, e si prova senza porte.',
    verified: true,
    // The resolved crates (hyper-util, edition 2024) need Rust 1.85.
    requires: const [ToolReq('cargo', min: '1.85')],
    // The crates are fetched here, with the files already there: the
    // steps run on the Cargo.toml the recipe writes.
    filesFirst: true,
    steps: const [
      RecipeStep(
        ['cargo', 'fetch'],
        cwd: StepCwd.dir,
        network: true,
        timeout: Duration(minutes: 10),
      ),
    ],
    files: _axumFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/health',
    // `env`, not `PORT=… cargo run`: «Avvia» puts `exec` in front of a
    // single command, and `exec` takes a program, not an assignment. The
    // loopback address is in main.rs, not here (see the catalogue test).
    run: 'env PORT={port} cargo run --quiet',
    build: 'cargo build',
    test: 'cargo test --quiet',
    verify: rustVerify,
    clean: 'cargo clean',
    agentNotes:
        'Rust API on Axum 0.8 and Tokio. Routes are registered in app() in '
        'src/main.rs, which returns the Router: main and the tests share it. '
        'Split into modules (src/routes/…) when it grows; share state with '
        'Router::with_state. Handlers are async fns returning Json<T> or '
        'impl IntoResponse. Tests call app() through '
        'tower::ServiceExt::oneshot, no socket needed. Add crates with '
        '`cargo add` (serde and serde_json for typed JSON), never by editing '
        'Cargo.lock. No unwrap() or expect() outside tests: return a Result '
        'and turn the error into a response. The server is started by the '
        'app on 127.0.0.1 with PORT set (the address is fixed in main.rs): '
        'never run it. `cargo fmt --check && cargo clippy --all-targets '
        '--quiet -- -D warnings && cargo test --quiet` is the check; '
        '`cargo fmt` fixes the formatting.',
    suggestions: const [
      'Aggiungi un endpoint CRUD in memoria per le note, con i test',
      'Salva i dati in SQLite con sqlx',
    ],
  ),
  Recipe(
    id: 'api.spring-boot',
    type: AppType.api,
    kind: ProjectKind.java,
    label: 'Spring Boot (Java, Maven)',
    blurb: 'API Java con Spring Boot 4: Actuator, validazione e i test.',
    verified: true,
    requires: const [
      ToolReq('java', min: '17'),
      ToolReq('curl'),
      ToolReq('unzip'),
    ],
    steps: const [
      // Spring Initializr, la versione di Boot fissata: un «latest» che
      // cambia sotto i piedi è proprio ciò che il catalogo evita. Nomi
      // fissi nell'URL (un segnaposto dentro un argomento non è ammesso):
      // il nome del progetto lo mette application.properties.
      RecipeStep(
        [
          'curl',
          '-fsSL',
          '--max-time',
          '120',
          '-o',
          'starter.zip',
          'https://start.spring.io/starter.zip?type=maven-project'
              '&language=java&bootVersion=4.1.1&javaVersion=21'
              '&groupId=com.brainiac&artifactId=app&name=app'
              '&packageName=com.brainiac.app'
              '&dependencies=web,actuator,validation',
        ],
        cwd: StepCwd.dir,
        network: true,
      ),
      RecipeStep(['unzip', '-q', 'starter.zip'], cwd: StepCwd.dir),
    ],
    removeAfter: const ['starter.zip'],
    files: _springFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/actuator/health',
    // `sh mvnw`: lo script del wrapper funziona anche senza il bit di
    // esecuzione. Java arriva da toolEnv (il JDK di Android Studio).
    run:
        'sh mvnw -q spring-boot:run '
        '-Dspring-boot.run.arguments="--server.port={port} '
        '--server.address=127.0.0.1"',
    build: 'sh mvnw -q -DskipTests package',
    test: 'sh mvnw -q test',
    verify: 'sh mvnw -q test',
    clean: 'sh mvnw -q clean',
    agentNotes:
        'Spring Boot 4 with Maven (wrapper: `sh mvnw`). Package '
        'com.brainiac.app under src/main/java; one @RestController per '
        'resource next to AppApplication, request/response bodies as Java '
        'records, Bean Validation (@Valid) on inputs, services as @Service '
        'classes. Tests under src/test/java with JUnit 5: plain unit tests '
        'for logic, @SpringBootTest only when the context is needed. Add '
        'dependencies in pom.xml, never a jar by hand. The server is '
        'started by the app on 127.0.0.1: never run it. `sh mvnw -q test` '
        'is the check.',
    suggestions: const [
      'Aggiungi un endpoint CRUD per i prodotti, con validazione e test',
      'Salva i dati con Spring Data JPA su H2',
    ],
  ),
  Recipe(
    id: 'api.blood',
    type: AppType.api,
    kind: ProjectKind.blood,
    label: 'Blood (SQLite)',
    blurb:
        'API locale con i dati in SQLite, in un linguaggio nuovo fatto per '
        'gli agenti.',
    experimental: true,
    alpha: true,
    verified: true,
    requires: _bloodTools,
    pinsTool: 'blood',
    filesFirst: true,
    steps: const [_bloodLock],
    files: bloodApiFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/notes',
    run: 'blood run -- {port}',
    build: 'blood build',
    test: 'blood test',
    verify: bloodVerify,
    agentNotes:
        'HTTP API in Blood, a young language you do not know from training: '
        'it is not Rust. '
        'Read the skill «blood» before writing any, and `blood guide <topic>` '
        '(offline) for what it does not say. '
        'Each address is a function of the service '
        'Notes in main.blood (@http.get, @http.post); the layer Notes.Stored '
        'answers with sql"…" queries, where \$value is always a bound '
        'parameter. A new table is a new sql.Migration: never edit one that '
        'is there. Tests call the API through http.Call.Loopback with '
        'sql.sqlite.Memory: no port, no file. The data is in api.db. Never '
        'publish it on the internet: its TLS and cryptography are not '
        'audited. Leave `toolchain:` in package.blood as it is. The server is '
        'started by the app on 127.0.0.1: never run it. `$bloodVerify` is the '
        'check; there is no formatter.',
    suggestions: const [
      'Aggiungi la modifica e la cancellazione di una nota, con i test',
      'Aggiungi la ricerca nel testo delle note',
    ],
  ),
  Recipe(
    id: 'cli.python',
    type: AppType.cli,
    kind: ProjectKind.python,
    label: 'Python (uv, argparse)',
    blurb: 'Un comando con le sue opzioni, i test e il lint già pronti.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('uv'), ToolReq('python3')],
    steps: const [
      RecipeStep([
        'uv',
        'init',
        '--package',
        '--vcs',
        'none',
        '--no-readme',
        '{dir}',
      ]),
      RecipeStep(
        ['uv', 'add', '--dev', 'pytest', 'ruff'],
        cwd: StepCwd.dir,
        network: true,
      ),
    ],
    files: _pythonCliFiles,
    shape: RunShape.oneShot,
    run: 'uv run python -m {slug}',
    test: 'uv run pytest -q',
    verify: 'uv run ruff check && uv run pytest -q',
    agentNotes:
        'Python command-line tool on uv. Entry point main(argv) in '
        'src/<package>/__init__.py parses with argparse and returns an exit '
        'code; subcommands as argparse subparsers, logic in their own '
        'modules next to it. Tests in tests/ call main([...]) and check '
        'output with capsys. Add packages with `uv add`, never pip. '
        '`uv run ruff check && uv run pytest -q` is the check.',
    suggestions: const [
      'Aggiungi un sottocomando che legge un file CSV e ne stampa un riassunto',
      'Aggiungi l\'opzione --json per un output leggibile da altri programmi',
    ],
  ),
  Recipe(
    id: 'cli.rust',
    type: AppType.cli,
    kind: ProjectKind.rust,
    label: 'Rust (clap)',
    blurb: 'Un comando con i suoi sottocomandi, la logica in una libreria.',
    verified: true,
    // clap 4's current releases need Rust 1.85.
    requires: const [ToolReq('cargo', min: '1.85')],
    filesFirst: true,
    steps: const [
      RecipeStep(
        ['cargo', 'fetch'],
        cwd: StepCwd.dir,
        network: true,
        timeout: Duration(minutes: 10),
      ),
    ],
    files: _rustCliFiles,
    shape: RunShape.oneShot,
    run: 'cargo run --quiet -- greet',
    build: 'cargo build',
    test: 'cargo test --quiet',
    verify: rustVerify,
    clean: 'cargo clean',
    agentNotes:
        'Rust command-line tool on clap 4 (derive). The command line is the '
        'Cli struct and the Command enum in src/lib.rs, one variant per '
        'subcommand; run() turns a parsed Cli into the text to print, so '
        'the logic is testable without a process. src/main.rs only parses '
        'and prints. Tests sit next to the code (#[cfg(test)]) and parse '
        'with Cli::try_parse_from. Add crates with `cargo add`, never by '
        'editing Cargo.lock. No unwrap() or expect() outside tests: return '
        'a Result from run() and exit non-zero in main. `cargo fmt --check '
        '&& cargo clippy --all-targets --quiet -- -D warnings && cargo test '
        '--quiet` is the check; `cargo fmt` fixes the formatting.',
    suggestions: const [
      'Aggiungi un sottocomando che legge un file CSV e ne stampa un riassunto',
      'Aggiungi l\'opzione --json per un output leggibile da altri programmi',
    ],
  ),
  // Blood is a pre-alpha language (2026-12): its syntax still changes, so
  // the project is pinned to the version it was made with.
  Recipe(
    id: 'cli.blood',
    type: AppType.cli,
    kind: ProjectKind.blood,
    label: 'Blood',
    blurb:
        'Linguaggio nuovo, pensato per gli agenti: controlli in un attimo. '
        'Cambia ancora spesso.',
    experimental: true,
    alpha: true,
    verified: true,
    requires: _bloodTools,
    pinsTool: 'blood',
    files: bloodCliFiles,
    shape: RunShape.oneShot,
    run: 'blood run -- greet',
    build: 'blood build',
    test: 'blood test',
    verify: bloodVerify,
    agentNotes:
        'Command-line tool in Blood, a young language you do not know from '
        'training: it is not Rust. Read the skill «blood» before writing any, '
        'and `blood guide <topic>` (offline) for what it does not say. '
        'run(args) in main.blood turns the arguments into the text to print '
        'and fails with Usage; main only prints. Tests are `test "…" {}` '
        'blocks beside the code. Add packages with `blood pkg add`. Leave '
        '`toolchain:` in package.blood as it is. `$bloodVerify` is the check; '
        'there is no formatter.',
    suggestions: const [
      'Aggiungi un sottocomando che legge un file di testo e conta le parole',
      'Aggiungi l\'opzione --json per un output leggibile da altri programmi',
    ],
  ),
  Recipe(
    id: 'cli.blood-mcp',
    type: AppType.cli,
    kind: ProjectKind.blood,
    label: 'Blood (server MCP)',
    blurb:
        'Strumenti nuovi per gli agenti, Claude e BrainiacPlus compresi, in '
        'un solo programma.',
    experimental: true,
    alpha: true,
    verified: true,
    requires: _bloodTools,
    pinsTool: 'blood',
    filesFirst: true,
    steps: const [_bloodLock],
    files: bloodMcpFiles,
    shape: RunShape.oneShot,
    // It talks to an agent on its input: on its own there is nothing to see.
    run: 'blood test',
    build: 'blood build',
    test: 'blood test',
    verify: bloodVerify,
    agentNotes:
        'MCP server over stdio in Blood, a young language you do not know '
        'from training: it is not Rust. '
        'Read the skill «blood» before writing any, and `blood guide <topic>` '
        '(offline) for what it does not say. '
        'A tool is an mcp.Tool in catalog() and its '
        'answer in answer(), in main.blood; the work is in plain functions '
        'with tests. Standard output belongs to the protocol: print messages '
        'only with std.sys.Stdio.eprintln. `blood build` makes the program, '
        'and its full path is the command to give an MCP client '
        '(in BrainiacPlus: Impostazioni → Strumenti → Server MCP). Leave '
        '`toolchain:` in package.blood as it is. `$bloodVerify` is the check; there is no '
        'formatter.',
    suggestions: const [
      'Aggiungi uno strumento che legge un file di testo e ne dà le prime righe',
      'Spiegami come collegare questo server a BrainiacPlus e a Claude',
    ],
  ),
  Recipe(
    id: 'site.static',
    type: AppType.site,
    kind: ProjectKind.web,
    label: 'HTML, CSS e JavaScript',
    blurb: 'Pagine semplici, senza build né dipendenze: si aprono e basta.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('python3')],
    files: _staticSiteFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/',
    run: 'python3 -m http.server {port} --bind 127.0.0.1',
    verify: 'python3 tools/check_links.py',
    agentNotes:
        'Static site: plain HTML, CSS and JavaScript, no build step and no '
        'dependencies. Pages at the root (index.html first), styles in '
        'style.css, behaviour in script.js. Every local link and image must '
        'point to a file that exists: `python3 tools/check_links.py` is the '
        'check. The server is started by the app: never run it.',
    suggestions: const [
      'Aggiungi una sezione «Chi sono» e una con i contatti',
      'Rendi la pagina leggibile anche sul telefono',
    ],
  ),
  Recipe(
    id: 'site.scroll',
    type: AppType.site,
    kind: ProjectKind.web,
    label: 'Sito animato in HTML',
    blurb: 'Una storia che va avanti scorrendo, senza librerie né rete.',
    verified: true,
    requires: const [ToolReq('python3')],
    files: (c) => {
      ...cinematicSiteFiles(c),
      'tools/check_links.py': _checkLinksPy,
    },
    shape: RunShape.server,
    needsPort: true,
    openPath: '/',
    run: 'python3 -m http.server {port} --bind 127.0.0.1',
    verify: 'python3 tools/check_links.py && python3 tools/check_scroll.py',
    agentNotes:
        'Static site that plays as the visitor scrolls: plain HTML and CSS, '
        'no build step and no dependencies. Load the `cinematic-scroll` '
        'skill before changing the story: it has the moves, the attributes '
        'and the checks. The landscape in index.html is a starting point: '
        'replace it with this project\'s own subject, scene by scene. Do not '
        'rewrite scroll.js. `python3 tools/check_links.py` and `python3 '
        'tools/check_scroll.py` are the checks. The server is started by the '
        'app: never run it.',
    suggestions: const [
      'Scrivi le scene della storia, una riga per scena',
      'Metti il mio prodotto al centro e fallo aprire scorrendo',
    ],
  ),
  Recipe(
    id: 'site.astro',
    type: AppType.site,
    kind: ProjectKind.node,
    label: 'Astro',
    blurb:
        'Sito veloce da pagine e componenti, con il JavaScript solo dove '
        'serve.',
    verified: true,
    // ASTRO_TELEMETRY_DISABLED, set by the scaffold runner.
    telemetryOff: true,
    requires: const [ToolReq('node', min: '20.3')],
    steps: const [
      RecipeStep(
        [
          'npm',
          'create',
          'astro@5.2.6',
          '{slug}',
          '--',
          '--template',
          'minimal',
          '--install',
          '--no-git',
          '--no-ai',
          '--skip-houston',
          '--yes',
        ],
        network: true,
        timeout: Duration(minutes: 10),
      ),
    ],
    files: noFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/',
    run: 'npm run dev -- --host 127.0.0.1 --port {port}',
    build: 'npm run build',
    verify: 'npm run build',
    agentNotes:
        'Astro site. Pages in src/pages/ (one .astro file per route), '
        'components in src/components/, layouts in src/layouts/; ship no '
        'client JavaScript unless an island needs it. The dev server is '
        'started by the app: never run it. `npm run build` is the check.',
    suggestions: const [
      'Aggiungi un layout comune con intestazione e piè di pagina',
      'Aggiungi un blog con gli articoli in Markdown',
    ],
  ),
  Recipe(
    id: 'native.cmake',
    type: AppType.native,
    kind: ProjectKind.cpp,
    label: 'C++ (CMake, Ninja, ctest)',
    blurb: 'C++20 con una libreria, il programma e i test già collegati.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('cmake'), ToolReq('ninja'), ToolReq('gcc')],
    files: _cmakeFiles,
    shape: RunShape.oneShot,
    run:
        'cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug && '
        'cmake --build build && ./build/{slug}',
    build: 'cmake -S . -B build -G Ninja && cmake --build build',
    test:
        'cmake -S . -B build -G Ninja && cmake --build build && '
        'ctest --test-dir build --output-on-failure',
    verify:
        'cmake -S . -B build -G Ninja && cmake --build build && '
        'ctest --test-dir build --output-on-failure',
    clean: 'cmake --build build --target clean',
    agentNotes:
        'C++20 with CMake and Ninja. Logic in a library (include/ for '
        'headers, src/ for sources, linked as `core`), the program in '
        'src/main.cpp, tests in tests/ registered with add_test. Add every '
        'new source to CMakeLists.txt. `cmake --build build && ctest '
        '--test-dir build` is the check.',
    suggestions: const [
      'Aggiungi una funzione che legge un file di numeri e ne calcola la media',
      'Aggiungi le opzioni da riga di comando',
    ],
  ),
  Recipe(
    id: 'library.dart',
    type: AppType.library,
    kind: ProjectKind.dart,
    label: 'Pacchetto Dart',
    blurb: 'Una libreria Dart con l\'API pubblica, un esempio e i test.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('dart')],
    steps: const [
      RecipeStep(['dart', 'create', '-t', 'package', '{dir}'], network: true),
    ],
    files: noFiles,
    test: 'dart test',
    verify: 'dart analyze && dart test',
    agentNotes:
        'Dart package. The public API is exported from lib/<package>.dart, '
        'the implementation lives in lib/src/ and is not imported directly '
        'by users; tests in test/, a usage example in example/. Document '
        'every public member with ///. `dart analyze && dart test` is the '
        'check.',
    suggestions: const [
      'Aggiungi una funzione che converte date in testo in italiano, con i test',
      'Scrivi l\'esempio d\'uso in example/',
    ],
  ),
  Recipe(
    id: 'library.python',
    type: AppType.library,
    kind: ProjectKind.python,
    label: 'Pacchetto Python (uv)',
    blurb: 'Una libreria Python installabile, con test e lint pronti.',
    verified: true,
    requires: const [ToolReq('uv'), ToolReq('python3')],
    steps: const [
      RecipeStep([
        'uv',
        'init',
        '--lib',
        '--vcs',
        'none',
        '--no-readme',
        '{dir}',
      ]),
      RecipeStep(
        ['uv', 'add', '--dev', 'pytest', 'ruff'],
        cwd: StepCwd.dir,
        network: true,
      ),
    ],
    files: _pythonLibFiles,
    test: 'uv run pytest -q',
    verify: 'uv run ruff check && uv run pytest -q',
    agentNotes:
        'Python library on uv, src layout: the package in src/<package>/, '
        'its public API re-exported from __init__.py, tests in tests/. Add '
        'dependencies with `uv add`, never pip. `uv run ruff check && uv run '
        'pytest -q` is the check.',
    suggestions: const [
      'Aggiungi una funzione che pulisce e normalizza numeri di telefono, con '
          'i test',
      'Aggiungi i type hint e un esempio nel docstring',
    ],
  ),
  Recipe(
    id: 'library.rust',
    type: AppType.library,
    kind: ProjectKind.rust,
    label: 'Crate Rust',
    blurb: 'Una libreria Rust senza dipendenze, con un test e un doc-test.',
    verified: true,
    // No dependencies: edition 2021 is all it needs.
    requires: const [ToolReq('cargo', min: '1.80')],
    files: _rustLibraryFiles,
    // Nothing to start in a library: «Eseguilo» runs its tests, because
    // `cargo run` has no binary to find.
    shape: RunShape.oneShot,
    run: 'cargo test --quiet',
    build: 'cargo build',
    test: 'cargo test --quiet',
    verify: rustVerify,
    clean: 'cargo clean',
    agentNotes:
        'Rust library crate. The public API is in src/lib.rs (split into '
        'modules under src/ when it grows, re-exporting what users need); '
        'every public item has a /// doc comment with a runnable example '
        '(doc-tests run under `cargo test`), and unit tests sit next to the '
        'code in #[cfg(test)] modules. Integration tests go in tests/. Add '
        'crates with `cargo add`, never by editing Cargo.lock. No unwrap() '
        'or expect() outside tests and doc examples: return a Result with a '
        'real error type. `cargo fmt --check && cargo clippy --all-targets '
        '--quiet -- -D warnings && cargo test --quiet` is the check; '
        '`cargo fmt` fixes the formatting.',
    suggestions: const [
      'Aggiungi una funzione che ricava uno slug da un titolo, con i test',
      'Aggiungi un tipo d\'errore e fai restituire un Result alle funzioni',
    ],
  ),
  Recipe(
    id: 'game.flame',
    type: AppType.game,
    kind: ProjectKind.flutter,
    label: 'Flutter + Flame',
    blurb: 'Gioco 2D con il motore Flame: desktop, Android e browser.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('flutter')],
    steps: const [
      RecipeStep([
        'flutter',
        'create',
        '--empty',
        '--org',
        'com.brainiac',
        '--project-name',
        '{slug}',
        '--platforms=linux,android,web',
        '{dir}',
      ], timeout: Duration(minutes: 10)),
      RecipeStep(
        ['flutter', 'pub', 'add', 'flame:^1.38.2'],
        cwd: StepCwd.dir,
        network: true,
      ),
    ],
    files: _flameFiles,
    shape: RunShape.device,
    targets: const ['linux', 'android', 'web'],
    agentNotes:
        'Flutter game on the Flame engine. The game class (a FlameGame) in '
        'lib/main.dart until it grows, then components in lib/components/ '
        '(one PositionComponent subclass per file) and game logic kept in '
        'plain Dart classes that tests can build without rendering. Never '
        'run `flutter run`: the app is launched by BrainiacPlus. `flutter '
        'analyze && flutter test` is the check.',
    suggestions: const [
      'Aggiungi un giocatore che salta con la barra spaziatrice',
      'Aggiungi ostacoli che arrivano da destra e il game over',
    ],
  ),
  Recipe(
    id: 'bot.telegram',
    type: AppType.bot,
    kind: ProjectKind.node,
    label: 'Telegram (bun + grammY)',
    blurb: 'Un bot Telegram in TypeScript: il token resta nel file .env.',
    recommended: true,
    verified: true,
    // DO_NOT_TRACK, which bun reads; set by the scaffold runner.
    telemetryOff: true,
    requires: const [ToolReq('bun')],
    steps: const [
      RecipeStep(['bun', 'init', '-y'], cwd: StepCwd.dir),
      RecipeStep(
        ['bun', 'add', 'grammy@1.46.0'],
        cwd: StepCwd.dir,
        network: true,
      ),
    ],
    files: _telegramBotFiles,
    shape: RunShape.oneShot,
    run: 'bun run index.ts',
    test: 'bun test',
    verify: 'bun test',
    agentNotes:
        'Telegram bot on bun with grammY, TypeScript. The bot is wired in '
        'src/bot.ts; what it answers lives in pure functions in '
        'src/replies.ts, tested with bun:test in src/*.test.ts without '
        'Telegram. The token is BOT_TOKEN in .env (bun loads it): never '
        'write a token in the code or commit .env. Add packages with `bun '
        'add`. `bun test` is the check.',
    suggestions: const [
      'Fai rispondere il bot al comando /bollette con le prossime scadenze',
      'Fagli mandare un promemoria ogni mattina alle 8',
    ],
  ),
  Recipe(
    id: 'data.marimo',
    type: AppType.data,
    kind: ProjectKind.python,
    label: 'Notebook marimo + polars (uv)',
    blurb: 'Tabelle e grafici in un notebook reattivo, con l\'analisi testata.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('uv'), ToolReq('python3')],
    steps: const [
      RecipeStep([
        'uv',
        'init',
        '--app',
        '--vcs',
        'none',
        '--no-readme',
        '{dir}',
      ]),
      RecipeStep(
        ['uv', 'add', 'marimo', 'polars'],
        cwd: StepCwd.dir,
        network: true,
      ),
      RecipeStep(
        ['uv', 'add', '--dev', 'pytest', 'ruff'],
        cwd: StepCwd.dir,
        network: true,
      ),
    ],
    removeAfter: const ['main.py'],
    files: _marimoFiles,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/',
    run:
        'uv run marimo edit notebook.py --host 127.0.0.1 --port {port} '
        '--headless --no-token',
    test: 'uv run pytest -q',
    verify: 'uv run ruff check analysis.py tests && uv run pytest -q',
    agentNotes:
        'Data notebook: marimo (notebook.py, reactive cells — each cell '
        'defines what it returns, never reassign a variable another cell '
        'defines) and polars for tables. Keep the analysis in plain '
        'functions in analysis.py, tested in tests/, and call them from the '
        'notebook. Data files in data/. Add packages with `uv add`. The '
        'notebook server is started by the app: never run it. `uv run ruff '
        'check analysis.py tests && uv run pytest -q` is the check.',
    suggestions: const [
      'Leggi un CSV da data/ e mostra un grafico delle spese per mese',
      'Aggiungi un filtro per categoria nel notebook',
    ],
  ),
  Recipe(
    id: 'extension.wxt',
    type: AppType.extension,
    kind: ProjectKind.node,
    label: 'WXT + TypeScript',
    blurb: 'Popup, script nelle pagine e background, per Chrome e Firefox.',
    recommended: true,
    verified: true,
    requires: const [ToolReq('node', min: '22')],
    steps: const [
      // The name relative to the parent folder, like the other generators.
      RecipeStep([
        'npx',
        'wxt@0.21.4',
        'init',
        '{slug}',
        '-t',
        'vanilla',
        '--pm',
        'npm',
      ], network: true),
      RecipeStep(
        ['npm', 'install', '--no-audit', '--no-fund'],
        cwd: StepCwd.dir,
        network: true,
      ),
    ],
    // The template calls the extension «wxt-starter» (the manifest takes
    // package.json's name): the user's name and description instead.
    files: _wxtConfig,
    // `wxt` dev opens a browser with the extension loaded and reloads it on
    // every change; its dev server stays on the project's loopback port.
    shape: RunShape.window,
    needsPort: true,
    run: 'npm run dev -- --host 127.0.0.1 --port {port}',
    build: 'npm run build',
    verify: 'npm run compile && npm run build',
    agentNotes:
        'Browser extension with WXT (Manifest V3, TypeScript). Entry points '
        'in entrypoints/: popup/ (index.html + main.ts), content.ts '
        '(defineContentScript with its matches), background.ts '
        '(defineBackground); permissions go in wxt.config.ts under manifest. '
        'Use the `browser` global, not `chrome`. The browser is opened by '
        'the app: never run `npm run dev`. `npm run compile && npm run '
        'build` is the check; the built extension is in .output/chrome-mv3.',
    suggestions: const [
      'Fai mostrare al popup il titolo e il link della pagina aperta',
      'Aggiungi uno script che evidenzia una parola in ogni pagina',
    ],
  ),
  ...creativeRecipes,
  Recipe(
    id: 'other.blank',
    type: AppType.other,
    kind: ProjectKind.generic,
    label: 'Cartella vuota',
    blurb: 'Solo README, git e le regole del progetto.',
    recommended: true,
    verified: true,
    files: (c) => legacyFilesFor(
      slug: c.slug,
      kind: ProjectKind.generic,
      description: c.description,
    ),
  ),
]);

Recipe _flutterApp({
  required String id,
  required AppType type,
  required String label,
  required String blurb,
  required String platforms,
  required List<String> targets,
}) => Recipe(
  id: id,
  type: type,
  kind: ProjectKind.flutter,
  label: label,
  blurb: blurb,
  recommended: true,
  verified: true,
  requires: const [ToolReq('flutter')],
  steps: [
    RecipeStep([
      'flutter',
      'create',
      '--empty',
      '--org',
      'com.brainiac',
      '--project-name',
      '{slug}',
      '--platforms=$platforms',
      '{dir}',
    ], timeout: const Duration(minutes: 10)),
  ],
  // --empty writes no test/: `flutter test` would fail the first verify.
  files: (c) => {'test/widget_test.dart': _flutterSmokeTest(c.slug)},
  shape: RunShape.device,
  targets: targets,
  agentNotes:
      'Flutter app. Screens in lib/screens/, widgets in lib/widgets/, one '
      'class per file; state with setState until it grows, then a '
      'ChangeNotifier. Never run `flutter run`: the app is launched by '
      'BrainiacPlus. `flutter analyze && flutter test` is the check.',
  suggestions: const [
    'Crea la schermata principale con una lista e un pulsante per aggiungere',
    'Aggiungi la navigazione tra due schermate',
  ],
);

String _flutterSmokeTest(String slug) =>
    "import 'package:flutter_test/flutter_test.dart';\n"
    "import 'package:$slug/main.dart';\n\n"
    'void main() {\n'
    "  testWidgets('the app starts', (tester) async {\n"
    '    await tester.pumpWidget(const MainApp());\n'
    "    expect(find.text('Hello World!'), findsOneWidget);\n"
    '  });\n'
    '}\n';

Map<String, String> _fastapiFiles(RecipeContext c) => {
  'main.py':
      'from fastapi import FastAPI\n\n'
      // repr-style quoting is not needed: the slug is [a-z0-9_].
      'app = FastAPI(title="${c.slug}")\n\n\n'
      '@app.get("/health")\n'
      'def health() -> dict[str, str]:\n'
      '    return {"status": "ok"}\n',
  'tests/__init__.py': '',
  'tests/test_health.py':
      'from fastapi.testclient import TestClient\n\n'
      'from main import app\n\n\n'
      'def test_health() -> None:\n'
      '    response = TestClient(app).get("/health")\n'
      '    assert response.status_code == 200\n'
      '    assert response.json() == {"status": "ok"}\n',
};

Map<String, String> _goApiFiles(RecipeContext c) => {
  'main.go':
      'package main\n\n'
      'import (\n'
      '\t"encoding/json"\n'
      '\t"flag"\n'
      '\t"log"\n'
      '\t"net/http"\n'
      ')\n\n'
      '// newMux registers every route: main and the tests share it.\n'
      'func newMux() *http.ServeMux {\n'
      '\tmux := http.NewServeMux()\n'
      '\tmux.HandleFunc("GET /health", func(w http.ResponseWriter, r *http.Request) {\n'
      '\t\tw.Header().Set("Content-Type", "application/json")\n'
      '\t\t_ = json.NewEncoder(w).Encode(map[string]string{"status": "ok"})\n'
      '\t})\n'
      '\treturn mux\n'
      '}\n\n'
      'func main() {\n'
      '\taddr := flag.String("addr", "127.0.0.1:${c.port ?? 8080}", "address to listen on (loopback)")\n'
      '\tflag.Parse()\n'
      '\tlog.Printf("listening on http://%s", *addr)\n'
      '\tlog.Fatal(http.ListenAndServe(*addr, newMux()))\n'
      '}\n',
  'main_test.go':
      'package main\n\n'
      'import (\n'
      '\t"net/http"\n'
      '\t"net/http/httptest"\n'
      '\t"testing"\n'
      ')\n\n'
      'func TestHealth(t *testing.T) {\n'
      '\trec := httptest.NewRecorder()\n'
      '\tnewMux().ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/health", nil))\n'
      '\tif rec.Code != http.StatusOK {\n'
      '\t\tt.Fatalf("status %d, want 200", rec.Code)\n'
      '\t}\n'
      '\tif got, want := rec.Body.String(), "{\\"status\\":\\"ok\\"}\\n"; got != want {\n'
      '\t\tt.Fatalf("body %q, want %q", got, want)\n'
      '\t}\n'
      '}\n',
};

Map<String, String> _pythonCliFiles(RecipeContext c) => {
  'src/${c.slug}/__init__.py':
      '"""${c.slug}: a command-line tool."""\n\n'
      'import argparse\n\n\n'
      'def main(argv: list[str] | None = None) -> int:\n'
      '    parser = argparse.ArgumentParser(prog="${c.slug}")\n'
      '    parser.add_argument("--name", default="mondo", help="chi salutare")\n'
      '    args = parser.parse_args(argv)\n'
      '    print(f"Ciao, {args.name}!")\n'
      '    return 0\n',
  'src/${c.slug}/__main__.py':
      'from . import main\n\nraise SystemExit(main())\n',
  'tests/__init__.py': '',
  'tests/test_cli.py':
      'from ${c.slug} import main\n\n\n'
      'def test_greets(capsys) -> None:\n'
      '    assert main(["--name", "Brainiac"]) == 0\n'
      '    assert capsys.readouterr().out == "Ciao, Brainiac!\\n"\n',
};

/// The package name cargo accepts for a project folder called [slug]: the
/// slug itself, unless cargo refuses it (a keyword, the standard crates,
/// `test`, the directories it keeps in target/, a crate the recipes depend
/// on) — then `app_<slug>`. The folder keeps the slug.
String rustCrateName(String slug) =>
    _rustReserved.contains(slug) ? 'app_$slug' : slug;

const _rustReserved = <String>{
  // Built-in crates and the directories cargo keeps in target/.
  'test', 'core', 'std', 'alloc', 'proc_macro',
  'build', 'deps', 'examples', 'incremental',
  // A package cannot share its name with a crate it depends on.
  'clap', 'axum', 'tokio', 'tower',
  // Keywords, strict and reserved.
  'abstract', 'as', 'async', 'await', 'become', 'box', 'break', 'const',
  'continue', 'crate', 'do', 'dyn', 'else', 'enum', 'extern', 'false',
  'final', 'fn', 'for', 'gen', 'if', 'impl', 'in', 'let', 'loop', 'macro',
  'match', 'mod', 'move', 'mut', 'override', 'priv', 'pub', 'ref',
  'return', 'self', 'static', 'struct', 'super', 'trait', 'true', 'try',
  'type', 'typeof', 'unsafe', 'unsized', 'use', 'virtual', 'where',
  'while', 'yield',
};

/// The Cargo.toml and .gitignore every Rust recipe writes: edition 2021
/// (read by every cargo the recipes accept), [dependencies] as given.
Map<String, String> _cargoFiles(
  RecipeContext c, {
  String dependencies = '',
  String devDependencies = '',
}) => {
  'Cargo.toml':
      '[package]\n'
      'name = "${rustCrateName(c.slug)}"\n'
      'version = "0.1.0"\n'
      'edition = "2021"\n\n'
      '[dependencies]\n'
      '$dependencies'
      '${devDependencies.isEmpty ? '' : '\n[dev-dependencies]\n$devDependencies'}',
  // The first commit is taken before the first build: target/ must not be
  // in it.
  '.gitignore': '/target\n',
};

/// An Axum server whose router is a function, so the tests drive it
/// without a socket.
Map<String, String> _axumFiles(RecipeContext c) => {
  ..._cargoFiles(
    c,
    dependencies:
        'axum = "0.8"\n'
        'tokio = { version = "1", features = ["macros", "rt-multi-thread", "net"] }\n',
    devDependencies: 'tower = { version = "0.5", features = ["util"] }\n',
  ),
  'src/main.rs':
      'use std::collections::HashMap;\n'
      'use std::env;\n\n'
      'use axum::{routing::get, Json, Router};\n'
      'use tokio::net::TcpListener;\n\n'
      '/// Every route is registered here: `main` and the tests share it.\n'
      'fn app() -> Router {\n'
      '    Router::new().route("/health", get(health))\n'
      '}\n\n'
      'async fn health() -> Json<HashMap<&\'static str, &\'static str>> {\n'
      '    Json(HashMap::from([("status", "ok")]))\n'
      '}\n\n'
      '#[tokio::main]\n'
      'async fn main() -> std::io::Result<()> {\n'
      '    // The app starts the server with PORT set. The address is not\n'
      '    // configurable on purpose: this server listens on loopback only.\n'
      '    let port = env::var("PORT")\n'
      '        .ok()\n'
      '        .and_then(|p| p.parse::<u16>().ok())\n'
      '        .unwrap_or(${c.port ?? 8080});\n'
      '    let listener = TcpListener::bind(("127.0.0.1", port)).await?;\n'
      '    println!("listening on http://{}", listener.local_addr()?);\n'
      '    axum::serve(listener, app()).await\n'
      '}\n\n'
      '#[cfg(test)]\n'
      'mod tests {\n'
      '    use axum::body::{to_bytes, Body};\n'
      '    use axum::http::{Request, StatusCode};\n'
      '    use tower::ServiceExt;\n\n'
      '    use super::*;\n\n'
      '    #[tokio::test]\n'
      '    async fn health_answers_ok() {\n'
      '        let response = app()\n'
      '            .oneshot(Request::get("/health").body(Body::empty()).unwrap())\n'
      '            .await\n'
      '            .unwrap();\n\n'
      '        assert_eq!(response.status(), StatusCode::OK);\n'
      '        let body = to_bytes(response.into_body(), usize::MAX).await.unwrap();\n'
      '        assert_eq!(&body[..], br#"{"status":"ok"}"#);\n'
      '    }\n'
      '}\n',
};

/// A clap command whose logic lives in the library half of the crate.
Map<String, String> _rustCliFiles(RecipeContext c) {
  final crate = rustCrateName(c.slug);
  return {
    ..._cargoFiles(
      c,
      dependencies: 'clap = { version = "4", features = ["derive"] }\n',
    ),
    'src/lib.rs':
        'use clap::{Parser, Subcommand};\n\n'
        '// The command line lives here, not in main.rs, so the tests reach it.\n'
        '/// ${c.slug}: a command-line tool.\n'
        '#[derive(Debug, Parser)]\n'
        '#[command(version)]\n'
        'pub struct Cli {\n'
        '    #[command(subcommand)]\n'
        '    pub command: Command,\n'
        '}\n\n'
        '#[derive(Debug, Subcommand)]\n'
        'pub enum Command {\n'
        '    /// Say hello to someone\n'
        '    Greet {\n'
        '        /// Who to greet\n'
        '        #[arg(default_value = "mondo")]\n'
        '        name: String,\n'
        '        /// Shout it\n'
        '        #[arg(long)]\n'
        '        loud: bool,\n'
        '    },\n'
        '}\n\n'
        '/// Runs the parsed command and returns the text to print.\n'
        'pub fn run(cli: Cli) -> String {\n'
        '    match cli.command {\n'
        '        Command::Greet { name, loud } => greeting(&name, loud),\n'
        '    }\n'
        '}\n\n'
        'fn greeting(name: &str, loud: bool) -> String {\n'
        '    let text = format!("Ciao, {name}!");\n'
        '    if loud {\n'
        '        text.to_uppercase()\n'
        '    } else {\n'
        '        text\n'
        '    }\n'
        '}\n\n'
        // The program name in the tests is a fixed word: a project name
        // changes how rustfmt wraps a line, and the check must not care.
        '#[cfg(test)]\n'
        'mod tests {\n'
        '    use clap::CommandFactory;\n\n'
        '    use super::*;\n\n'
        '    fn output(args: &[&str]) -> String {\n'
        '        run(Cli::try_parse_from(args).unwrap())\n'
        '    }\n\n'
        '    #[test]\n'
        '    fn the_command_line_is_well_formed() {\n'
        '        Cli::command().debug_assert();\n'
        '    }\n\n'
        '    #[test]\n'
        '    fn greets_the_world_by_default() {\n'
        '        assert_eq!(output(&["tool", "greet"]), "Ciao, mondo!");\n'
        '    }\n\n'
        '    #[test]\n'
        '    fn greets_by_name_and_can_shout() {\n'
        '        assert_eq!(output(&["tool", "greet", "Ada"]), "Ciao, Ada!");\n'
        '        assert_eq!(output(&["tool", "greet", "Ada", "--loud"]), "CIAO, ADA!");\n'
        '    }\n\n'
        '    #[test]\n'
        '    fn a_missing_subcommand_is_an_error() {\n'
        '        assert!(Cli::try_parse_from(["tool"]).is_err());\n'
        '    }\n'
        '}\n',
    'src/main.rs':
        // A blank line between the two: rustfmt sorts a group, and where
        // the crate falls among its neighbours depends on the project name.
        'use clap::Parser;\n\n'
        'use $crate::{run, Cli};\n\n'
        'fn main() {\n'
        '    println!("{}", run(Cli::parse()));\n'
        '}\n',
  };
}

/// A library with one function, a unit test and a doc-test.
Map<String, String> _rustLibraryFiles(RecipeContext c) {
  final crate = rustCrateName(c.slug);
  return {
    ..._cargoFiles(c),
    'src/lib.rs':
        '//! ${c.slug}: a small library. Public items get a `///` comment with\n'
        '//! an example: `cargo test` runs the examples too.\n\n'
        '/// Counts the words in `text`, split on any whitespace.\n'
        '///\n'
        '/// ```\n'
        '/// assert_eq!($crate::word_count("ciao  mondo"), 2);\n'
        '/// ```\n'
        'pub fn word_count(text: &str) -> usize {\n'
        '    text.split_whitespace().count()\n'
        '}\n\n'
        '#[cfg(test)]\n'
        'mod tests {\n'
        '    use super::*;\n\n'
        '    #[test]\n'
        '    fn counts_words_across_any_whitespace() {\n'
        '        assert_eq!(word_count("uno due\\ttre\\nquattro"), 4);\n'
        '    }\n\n'
        '    #[test]\n'
        '    fn an_empty_text_has_no_words() {\n'
        '        assert_eq!(word_count(""), 0);\n'
        '        assert_eq!(word_count("   "), 0);\n'
        '    }\n'
        '}\n',
  };
}

Map<String, String> _wxtConfig(RecipeContext c) => {
  'wxt.config.ts':
      "import { defineConfig } from 'wxt';\n\n"
      '// See https://wxt.dev/api/config.html\n'
      'export default defineConfig({\n'
      '  manifest: {\n'
      // JSON strings are valid TypeScript strings: quotes and backslashes
      // in the user's text stay text.
      '    name: ${jsonEncode(c.name.trim().isEmpty ? c.slug : c.name.trim())},\n'
      '    description: ${jsonEncode(c.description.trim())},\n'
      '  },\n'
      '});\n',
};

/// The old scaffolder, one recipe per toolchain, hidden from the gallery.
/// Steps are the argv form of its shell commands; files come from the same
/// [legacyFilesFor]. Run/build/test stay null: the kind's defaults apply.
final List<Recipe> _legacy = [
  for (final kind in legacyKinds)
    Recipe(
      id: 'legacy.${kind.name}',
      type: AppType.other,
      kind: kind,
      label: kind.label,
      blurb: 'Il vecchio scaffold per ${kind.label}.',
      hidden: true,
      requires: [?_legacyTool[kind]],
      steps: _legacySteps(kind),
      files: (c) =>
          legacyFilesFor(slug: c.slug, kind: kind, description: c.description),
      shape: kind == ProjectKind.flutter
          ? RunShape.device
          : kind == ProjectKind.generic || kind == ProjectKind.web
          ? RunShape.none
          : RunShape.oneShot,
      targets: kind == ProjectKind.flutter
          ? const ['linux', 'android', 'chrome']
          : const [],
    ),
];

/// The toolchains the old sheet could create.
const legacyKinds = [
  ProjectKind.flutter,
  ProjectKind.dart,
  ProjectKind.node,
  ProjectKind.python,
  ProjectKind.go,
  ProjectKind.rust,
  ProjectKind.cpp,
  ProjectKind.java,
  ProjectKind.asm,
  ProjectKind.web,
  ProjectKind.generic,
];

const _legacyTool = <ProjectKind, ToolReq>{
  ProjectKind.flutter: ToolReq('flutter'),
  ProjectKind.dart: ToolReq('dart'),
  ProjectKind.node: ToolReq('node'),
  ProjectKind.python: ToolReq('python3'),
  ProjectKind.go: ToolReq('go'),
  ProjectKind.rust: ToolReq('cargo'),
  ProjectKind.cpp: ToolReq('cmake'),
  ProjectKind.java: ToolReq('java'),
  ProjectKind.asm: ToolReq('nasm'),
};

List<RecipeStep> _legacySteps(ProjectKind kind) => switch (kind) {
  ProjectKind.flutter => const [
    RecipeStep(['flutter', 'create', '--project-name', '{slug}', '{dir}']),
  ],
  ProjectKind.dart => const [
    RecipeStep(['dart', 'create', '--no-pub', '-t', 'console', '{dir}']),
  ],
  ProjectKind.rust => const [
    RecipeStep(['cargo', 'new', '{dir}', '--name', '{slug}']),
  ],
  ProjectKind.go => const [
    RecipeStep(['go', 'mod', 'init', '{slug}'], cwd: StepCwd.dir),
  ],
  _ => const [],
};

Recipe? recipeById(String id) {
  for (final r in recipeCatalogue) {
    if (r.id == id) return r;
  }
  return null;
}

/// The gallery's recipes for [type], recommended first.
List<Recipe> recipesFor(AppType type) => [
  for (final r in recipeCatalogue)
    if (!r.hidden && r.type == type && r.recommended) r,
  for (final r in recipeCatalogue)
    if (!r.hidden && r.type == type && !r.recommended) r,
];

/// The recipe the wizard proposes for [type].
Recipe? defaultRecipeFor(AppType type) {
  final all = recipesFor(type);
  return all.isEmpty ? null : all.first;
}

/// What Spring Initializr's starter does not know: the project's own name,
/// loopback only, the health endpoint exposed, and one endpoint with its
/// test so the agent starts from a pattern, not from nothing.
Map<String, String> _springFiles(RecipeContext ctx) {
  // Il nome finisce in una stringa Java: virgolette e backslash vanno
  // protetti, o un nome come «Il "mio" negozio» non compila.
  final name = ctx.name.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  return {
    'src/main/resources/application.properties':
        'spring.application.name=${ctx.slug}\n'
        'server.address=127.0.0.1\n'
        'management.endpoints.web.exposure.include=health,info\n',
    'src/main/java/com/brainiac/app/HelloController.java':
        '''
package com.brainiac.app;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class HelloController {

    public record Hello(String message) {}

    @GetMapping("/api/hello")
    public Hello hello() {
        return new Hello("Ciao da $name");
    }
}
''',
    'src/test/java/com/brainiac/app/HelloControllerTests.java':
        '''
package com.brainiac.app;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class HelloControllerTests {

    @Test
    void saysHello() {
        assertEquals("Ciao da $name", new HelloController().hello().message());
    }
}
''',
  };
}

/// A static site with no dependencies, and the one check it can honestly
/// have: every local link and image points to a file that exists.
Map<String, String> _staticSiteFiles(RecipeContext c) {
  String esc(String v) => v
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
  final name = esc(c.name);
  final about = esc(c.description.isEmpty ? c.name : c.description);
  return {
    'index.html':
        '<!doctype html>\n'
        '<html lang="it">\n'
        '<head>\n'
        '  <meta charset="utf-8">\n'
        '  <meta name="viewport" content="width=device-width, '
        'initial-scale=1">\n'
        '  <title>$name</title>\n'
        '  <link rel="stylesheet" href="style.css">\n'
        '</head>\n'
        '<body>\n'
        '  <main>\n'
        '    <h1>$name</h1>\n'
        '    <p>$about</p>\n'
        '  </main>\n'
        '  <script src="script.js"></script>\n'
        '</body>\n'
        '</html>\n',
    'style.css':
        'body {\n'
        '  margin: 0;\n'
        '  font-family: system-ui, sans-serif;\n'
        '  line-height: 1.6;\n'
        '  color: #1d1d1f;\n'
        '  background: #fafafa;\n'
        '}\n'
        '\n'
        'main {\n'
        '  max-width: 42rem;\n'
        '  margin: 0 auto;\n'
        '  padding: 3rem 1.5rem;\n'
        '}\n',
    'script.js': "document.documentElement.classList.add('js');\n",
    'tools/check_links.py': _checkLinksPy,
  };
}

const _checkLinksPy = r'''
"""Every local href and src in the site's HTML points to a file that exists."""
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parent.parent


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.found = []

    def handle_starttag(self, tag, attrs):
        for key, value in attrs:
            if key in ("href", "src") and value:
                self.found.append(value)


broken = []
for page in ROOT.rglob("*.html"):
    if "node_modules" in page.parts:
        continue
    parser = Links()
    parser.feed(page.read_text(encoding="utf-8"))
    for link in parser.found:
        url = urlparse(link)
        if url.scheme or url.netloc or link.startswith(("#", "mailto:", "tel:")):
            continue
        path = url.path
        if path.startswith("/"):
            target = ROOT / path.lstrip("/")
        else:
            target = page.parent / path
        if path.endswith("/"):
            target = target / "index.html"
        if not target.exists():
            broken.append(f"{page.relative_to(ROOT)}: {link}")

if broken:
    print("Link rotti:")
    print("\n".join(broken))
    sys.exit(1)
print("Link a posto.")
''';

/// C++20 with a library, the program and a test, all wired in CMake.
Map<String, String> _cmakeFiles(RecipeContext c) => {
  'CMakeLists.txt':
      'cmake_minimum_required(VERSION 3.20)\n'
      'project(${c.slug} LANGUAGES CXX)\n'
      '\n'
      'set(CMAKE_CXX_STANDARD 20)\n'
      'set(CMAKE_CXX_STANDARD_REQUIRED ON)\n'
      'set(CMAKE_EXPORT_COMPILE_COMMANDS ON)\n'
      '\n'
      'add_library(core src/core.cpp)\n'
      'target_include_directories(core PUBLIC include)\n'
      '\n'
      'add_executable(${c.slug} src/main.cpp)\n'
      'target_link_libraries(${c.slug} PRIVATE core)\n'
      '\n'
      'enable_testing()\n'
      'add_executable(core_test tests/core_test.cpp)\n'
      'target_link_libraries(core_test PRIVATE core)\n'
      'add_test(NAME core_test COMMAND core_test)\n',
  'include/core.hpp':
      '#pragma once\n'
      '\n'
      '#include <string>\n'
      '\n'
      'std::string greet(const std::string& name);\n',
  'src/core.cpp':
      '#include "core.hpp"\n'
      '\n'
      'std::string greet(const std::string& name) {\n'
      '  return "Ciao, " + name + "!";\n'
      '}\n',
  'src/main.cpp':
      '#include <iostream>\n'
      '\n'
      '#include "core.hpp"\n'
      '\n'
      'int main() {\n'
      '  std::cout << greet("mondo") << std::endl;\n'
      '  return 0;\n'
      '}\n',
  'tests/core_test.cpp':
      '#include <iostream>\n'
      '\n'
      '#include "core.hpp"\n'
      '\n'
      'int main() {\n'
      '  if (greet("Ada") != "Ciao, Ada!") {\n'
      '    std::cerr << "greet: risultato inatteso" << std::endl;\n'
      '    return 1;\n'
      '  }\n'
      '  return 0;\n'
      '}\n',
  '.gitignore': 'build/\n',
};

/// The test uv's library template does not write.
Map<String, String> _pythonLibFiles(RecipeContext c) => {
  'tests/test_${c.slug}.py':
      'from ${c.slug} import hello\n'
      '\n'
      '\n'
      'def test_hello():\n'
      '    assert hello().startswith("Hello")\n',
};

/// A Flame game with a score, and a test that builds it without rendering.
Map<String, String> _flameFiles(RecipeContext c) => {
  'lib/main.dart': '''import 'package:flame/components.dart';
import 'package:flame/events.dart';
import 'package:flame/game.dart';
import 'package:flutter/widgets.dart';

void main() => runApp(GameWidget(game: MainGame()));

/// The game: a tap anywhere scores a point.
class MainGame extends FlameGame with TapCallbacks {
  int score = 0;
  late final TextComponent _label;

  @override
  Future<void> onLoad() async {
    _label = TextComponent(
      text: 'Tocca lo schermo',
      position: size / 2,
      anchor: Anchor.center,
    );
    add(_label);
  }

  @override
  void onTapDown(TapDownEvent event) {
    score++;
    _label.text = 'Punti: \$score';
  }
}
''',
  'test/game_test.dart':
      "import 'package:flutter_test/flutter_test.dart';\n"
      "import 'package:${c.slug}/main.dart';\n"
      '\n'
      'void main() {\n'
      "  test('il gioco parte con il punteggio a zero', () {\n"
      '    expect(MainGame().score, 0);\n'
      '  });\n'
      '}\n',
};

/// A Telegram bot whose replies are pure functions, tested without
/// Telegram; the token only ever comes from .env.
Map<String, String> _telegramBotFiles(RecipeContext c) => {
  'index.ts': '''import { createBot } from "./src/bot";

const token = process.env.BOT_TOKEN;
if (!token) {
  console.error(
    "Manca BOT_TOKEN: copia .env.example in .env e mettici il token di @BotFather.",
  );
  process.exit(1);
}

const bot = createBot(token);
console.log("Bot avviato: scrivigli /start su Telegram.");
bot.start();
''',
  'src/bot.ts': '''import { Bot } from "grammy";
import { replyTo } from "./replies";

export function createBot(token: string): Bot {
  const bot = new Bot(token);
  bot.command("start", (ctx) => ctx.reply(replyTo("/start")));
  bot.on("message:text", (ctx) => ctx.reply(replyTo(ctx.message.text)));
  return bot;
}
''',
  'src/replies.ts':
      '''/** What the bot answers: pure, so it is tested without Telegram. */
export function replyTo(text: string): string {
  if (text === "/start") return "Ciao! Scrivimi qualcosa e te lo ripeto.";
  return `Hai scritto: \${text}`;
}
''',
  'src/replies.test.ts': '''import { expect, test } from "bun:test";
import { replyTo } from "./replies";

test("risponde a /start", () => {
  expect(replyTo("/start")).toContain("Ciao");
});

test("ripete il testo", () => {
  expect(replyTo("ciao")).toBe("Hai scritto: ciao");
});
''',
  '.env.example': 'BOT_TOKEN=\n',
};

/// A marimo notebook calling a tested analysis module.
Map<String, String> _marimoFiles(RecipeContext c) => {
  'notebook.py': '''import marimo

app = marimo.App(width="medium")


@app.cell
def _():
    import marimo as mo
    import polars as pl

    from analysis import summary

    return mo, pl, summary


@app.cell
def _(mo, pl, summary):
    spese = pl.DataFrame(
        {"mese": ["gen", "feb", "mar"], "importo": [120.0, 95.5, 143.2]}
    )
    riepilogo = summary(spese, "importo")
    mo.vstack([mo.ui.table(spese), mo.md(f"Totale: **{riepilogo['totale']}**")])
    return


if __name__ == "__main__":
    app.run()
''',
  'analysis.py': '''import polars as pl


def summary(df: pl.DataFrame, column: str) -> dict[str, float]:
    """Rows, total and mean of a numeric column."""
    values = df[column]
    return {
        "righe": float(df.height),
        "totale": float(values.sum()),
        "media": float(values.mean()),
    }
''',
  'tests/test_analysis.py': '''import polars as pl

from analysis import summary


def test_summary():
    df = pl.DataFrame({"importo": [10.0, 20.0]})
    assert summary(df, "importo") == {"righe": 2.0, "totale": 30.0, "media": 15.0}
''',
  // Senza, pytest non vede analysis.py dalla cartella tests/.
  'conftest.py': '',
  'data/.gitkeep': '',
};

const _bloodTools = [
  ToolReq('blood', min: '0.0.28'),
  ToolReq('clang', min: '16'),
];

/// Fetches Blood's own packages, at the tag of the pinned version.
const _bloodLock = RecipeStep(
  ['blood', 'pkg', 'lock'],
  cwd: StepCwd.dir,
  network: true,
  timeout: Duration(minutes: 5),
);
