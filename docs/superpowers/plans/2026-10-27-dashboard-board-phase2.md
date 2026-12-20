# Plancia a widget — Phase 2 Implementation Plan (Notizie e GitHub)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add two tiles to the board. «Notizie» shows dated headlines from SearXNG on the user's topics and, when the GPU is free, a three-line digest from the local model. «GitHub» is a read-only view through the active `gh` account. A board saved by an earlier build gains them at their designed place, through `BoardLayout.withNewTypes` from phase 1's final review.

**Architecture:**
- **Notizie.** The news search is pure parsing plus one injected fetcher, and talks only to SearXNG on loopback. A `NewsController` owns the per-tile feeds, the `news_cache.json` file and a one-at-a-time digest queue. The digest waits for the engine, the `InferenceGate`, the background queue and the research to be free. Its cadence is a `news` job group in `TaskSchedulerService`, held by the dashboard shell.
- **GitHub.** `GhClient` runs `gh` with argument lists, a closed stdin, `GH_PROMPT_DISABLED=1` and a kill at the timeout. A `GithubController` caches one snapshot in `github_cache.json`. The tile refreshes every 10 minutes while it is on screen.
- **Repos.** A project's repo comes from one shell line through the card git queue: `readlink -f`, `git rev-parse --show-toplevel` and `git remote get-url origin`. It counts only when the git root is the project folder itself.

**Tech Stack:** Flutter 3.44 / Dart, flutter_riverpod 2.5 (riverpod 2.6.1), shared_preferences, path_provider, url_launcher, package:cron through `TaskSchedulerService`, lucide_icons_flutter through `AppIcons`, flutter_test.

**Spec:** `docs/superpowers/specs/2026-10-26-dashboard-board-design.md`, §6.6, §6.7, §7 and §8 steps 14-21. This plan deviates from the spec in the places listed in «Rulings against the spec» below, and Task 25 writes them into the spec. Code map: `$SCRATCH/recon/phase2-map.md`, written at `48fe29e3`; phase 1's final review then added `known` and `withNewTypes` to the board (`ea2ba6c4`) and changed the card git command (`03a033f1`). Phase 1 plan, for its format and its helpers: `docs/superpowers/plans/2026-10-26-dashboard-board.md`.

`$WT` = `/home/utente/BrainiacPlus/.claude/worktrees/stato-sviluppo-continuazione-14a691`. `$SCRATCH` = `/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-stato-sviluppo-continuazione-14a691/9a8a7498-7893-4f19-8601-4cad70c71115/scratchpad`.

Task numbers go on from phase 1. Branch `feat/board-14-final-review` was phase 1's final review, so phase 2 starts at 16. Task 15 (an offers banner) was dropped, because phase 1's final review already brings new types to a saved board (Ruling 7). Spec §8 step N is plan Task N+2 (step 14 = Task 16 … step 21 = Task 24). Task 25 (live check and docs) has no spec step.

## Rulings against the spec

1. **Dated news (spec §6.6 «`categories=news`»).**
   - Measured on the user's SearXNG: `categories=news` merges a DuckDuckGo News hit into a Bing News record whose `publishedDate` is null, and those are the freshest items. `time_range` leaves only Bing, which is undated.
   - The search therefore asks `engines=duckduckgo news,wikinews` with `language`, keeps only dated items, and cuts at 7 days on the client.
   - A suspended DuckDuckGo News (`unresponsive_engines`) is said as such, never as «nessuna notizia».
   - Cost if wrong: headlines that only Bing finds are missing.
2. **Job groups (spec step 14).** `sync` cancels every id it does not know, and «Solo su richiesta» syncs an empty list. Jobs therefore get a group, and a sync reconciles only its own group. The scheduler had no production user (`kAutomationsEnabled = false`), so the news schedule is the first; the shell holds it.
3. **The digest and the chat (spec §6.6 «entrano nell'`InferenceGate`»).**
   - The gate counts foreground users; it is not a lock.
   - The digest waits until four things are free: the gate is idle, the engine is up, the background queue is empty and no research is running.
   - Then it enters the gate, so queued background agents wait for it.
   - A chat message sent during the digest still runs beside it (llama.cpp queues it on the server).
   - Cost if wrong: one chat reply waits up to one digest call.
4. **No autonomy before the settings load.** Before its async load, `ExtendedAppSettings.autonomyLevel` reads `proactive`. Nothing refreshes on its own until the settings have loaded (`ExtendedSettingsController.ready`, new in Task 20) and the board has loaded (`boardReadyProvider`).
5. **`gh` needs its own process runner (spec §6.7).** `ProcessRunner` has no environment, and `KillOnTimeoutProcessRunner` never closes stdin. `GhClient` gets `runGhProcess`, and the shared runners stay as they are.
6. **Repos (spec §6.7).**
   - Four scanned projects live inside the BrainiacPlus repo, not three.
   - rete7 has its own repo but no `origin`, so the spec's mock line «rete7 · ultima CI passata» says «rete7 non ha un repo su GitHub» instead.
   - An `origin` with userinfo (a token in the URL) gives only `owner/repo`; the URL itself is never kept, shown or logged.
7. **The board the user already has (spec silent).**
   - Settled by phase 1's final review (`ea2ba6c4`, spec §5 «Tipi nuovi su una v2 già salvata»): a saved v2 records `known`, the types the build that wrote it knew.
   - On load, `BoardLayout.withNewTypes` puts each designed type this build draws that is neither known nor on the board at its designed place. A removed type is never re-added.
   - Registering `news` (Task 21) and `github` (Task 24) is therefore enough to bring them to the user's board, after «Progetti».
   - A test that seeds a saved v2 meant to stay as it is writes `known` with every registered type, as `board_grid_test`, `board_edit_test` and `jarvis_dashboard_test` already do.
8. **«Ultima occhiata» (spec §6.6 and §6.7).**
   - No store existed. News: the tile's `seenKeys`, the URL keys on the tile at the last look, live in `news_cache.json`. It is lit while it shows an item whose key is not in that set.
   - The first fetch, and a fetch for new topics or a new language, set `seenKeys` to every key, so they never light. Opening a headline or «Segna come lette» sets it to the current keys.
   - Publication dates are not compared, because the engines index hours late.
   - GitHub's light is a state (a review asked of you, a failed CI) and needs no look.

Smaller calls, mine:
- **Defaults.** Topics «Flutter», «AI locale» and «Linux» (spec §4.3's mock) when a tile has no `topics` key yet; an explicit empty list shows the empty state. Language `it`.
- **News limits.** At most 30 items per tile and 10 per topic.
- **The digest call.** Reasoning off, 1 024 answer tokens, temperature 0.3, the 15 newest items.
- **`gh` limits.** 20 s per call; at most 20 results per search; `GH_NO_UPDATE_NOTIFIER=1` and `NO_COLOR=1` next to `GH_PROMPT_DISABLED=1`.
- **A digest that failed** (an exception, an empty stream, the time limit) is retried at most 3 times per set of items in a session. One that answered nothing usable is not retried.
- **A news tile added from the catalogue** fetches at once, whatever the autonomy: adding it is the user's action.

## Global Constraints

Phase 1's Global Constraints hold unchanged (`docs/superpowers/plans/2026-10-26-dashboard-board.md`, «Global Constraints»): the worktree, `graphify-out/` never staged, the gates, merge and push, commits, locked files, no blocking work, palette, text colours, type scale, space and shape, light, icons, motion, copy, tests and test fakes. Branch names go on as `feat/board-NN-<slug>`. In addition:

- **No network in tests.**
  - No test reaches SearXNG, `gh`, `git`, GitHub or the model.
  - No test reads or writes outside a temporary directory.
  - Two exceptions: the throwaway scripts of Task 22, inside `Directory.systemTemp.createTemp`, and an in-process `HttpServer.bind('127.0.0.1', 0)` for the transport test of Task 17 (as `searxng_probe_test.dart` does).
- **Shell tests.** Every test that builds `DashboardScreen` puts `...dashboardShellOverrides()` first. From Task 21 a bare shell draws the news tile, and from Task 24 it would run `gh`.
- **Loopback only:** SearXNG is asked only when `isLoopbackUrl(endpoint)` (`lib/core/services/project_manifest.dart`). The endpoint is `ExtendedAppSettings.researchSearxngEndpoint`, read per call.
- **Links.**
  - A link opens only through a pure guard the tile calls first: `openNewsLink(WidgetRef, String url)` opens only when `isPublicWebUrl(url)` (`lib/features/ai_assistant/research/notebooklm_client.dart`); `openGithubLink(WidgetRef, String url)` opens only when `isGithubWebUrl(url)` (Task 22).
  - The guard then calls a plain launcher seam (`newsLinkLauncherProvider`, `githubLinkLauncherProvider`): `(uri) => launchUrl(uri, mode: LaunchMode.externalApplication)`.
  - Tests override the seam with a recorder, so the guard stays under test.
- **No token passes through the app.**
  - Never `gh auth token`, never `-t` or `--show-token`.
  - Never keep, show or log the raw output of `gh auth status` or a remote URL.
  - `githubAccessToken` and `githubUsername` stay retired.
- **The GPU:** at most one digest at a time, app-wide, and only under Ruling 3's conditions. Every digest runs inside `InferenceScope(ScopeKind.news)`.
- **Autonomy:**
  - Work that starts on its own (the news cron, a stale feed at start-up, the GitHub timer) needs `ExtendedSettingsController.ready`, `boardReadyProvider` and `autonomyLevel.allowsScheduledWork`.
  - A press of «Aggiorna», a change of a tile's topics or language, and a tile added from the catalogue always run.
- **Files.**
  - `news_cache.json` and `github_cache.json` live in `getApplicationSupportDirectory()` and are written only through `writeStringAtomic` (Task 19).
  - Their saves run one at a time; a save asked while one runs writes only the latest state when it ends.
  - Any error of a cache — the resolver throwing (path_provider is absent in unit tests), a missing or junk file, a failed write — is swallowed: load gives empty, save keeps the state for the session.
- **Model parameters** come from `ModelParamsSource` per call (`ModelUse.newsDigest`). No numeric `temperature:` or `maxTokens:` literal outside `ModelProfiles.defaults` (`no_hardcoded_params_test.dart`).
- **Test fakes.**
  - From Task 20, `boardOverrides()` neutralises the news world. It overrides `newsControllerProvider` with a controller whose state comes from `newsOverrides` and whose `refresh`/`markSeen` only record, `newsScheduleProvider.overrideWith((ref) {})`, and `llmAvailabilityProvider.overrideWith((ref) async => true)` (moved from `dashboardShellOverrides`).
  - From Task 24, it also neutralises GitHub: `githubControllerProvider` with a fixed state from `githubOverrides`, and no timer.
  - `dashboardShellOverrides()` keeps including `boardOverrides()`.

## Review Focus

1. **SearXNG off, slow, suspended or empty.**
   - A refused connection, a timeout (12 s) or a non-200 reads «SearXNG è spento…», with «Copia comando».
   - A suspended DuckDuckGo News reads «DuckDuckGo News è sospeso in SearXNG (<motivo>): riprova più tardi».
   - Zero dated results with the engine answering reads «Nessuna notizia sui temi scelti negli ultimi 7 giorni».
   - A non-loopback endpoint is never asked and reads «L'indirizzo di SearXNG nelle impostazioni non è locale: le notizie usano solo 127.0.0.1».
   - The cached feed stays on screen under every error.
   - Tests: Tasks 17, 20 and 21.
2. **A model reply that lies or rambles, or a digest that belongs to other items.**
   - Titles come back by index only; an index outside 1..n, or a second line for the same index, is dropped.
   - A summary line with `http` is dropped, a `<think>` block is cut, and at most 3 summary lines and 5 titles survive.
   - URLs, sources and dates always come from the search.
   - A digest is shown only over the exact items it was made from.
   - Tests: Tasks 19, 20 and 21.
3. **Autonomy and start-up.**
   - Before the settings and the board have loaded, nothing refreshes and nothing is scheduled.
   - At «Solo su richiesta» no cron job exists and no timer fires, but «Aggiorna» works.
   - Switching to «Assistito» schedules the jobs, and back removes them.
   - Automations syncing an empty list never removes a news job.
   - A feed fetched an hour ago (every 3 h) is not refetched at start, even when the cache loads after the settings.
   - Tests: Tasks 16, 20 and 24.
4. **The GPU stays single.**
   - A digest never starts while the gate is busy, the queue has an active task, a research runs, or the engine is down (or unknown).
   - It starts once all four clear.
   - Two tiles digest one after the other.
   - A tile removed mid-fetch costs no GPU call.
   - Tests: Tasks 19 and 20.
5. **What reaches `gh` and `git`.**
   - `gh` gets argument lists only, never a token flag, with the environment of Ruling 5.
   - A missing `gh` reads «`gh` non è installato…», and a logged-out one «`gh` non è collegato: esegui `gh auth login` nel terminale».
   - One stale token on a secondary account does not hide the active one.
   - Three accounts show «per l'altro account: `gh auth switch` nel terminale».
   - A project folder name is quoted with `shellQuote`.
   - A project inside another repo has no repo, and an `origin` with a token never shows.
   - Tests: Tasks 22, 23 and 24.

## Files (decomposition)

| File | Responsibility | Task |
|---|---|---|
| `lib/core/services/task_scheduler_service.dart` | Job groups | 16 |
| `lib/features/dashboard/news/news_search.dart` | `NewsItem`, the SearXNG query, parsing, merge, transport | 17 |
| `lib/core/model_params/model_profile.dart`, `lib/features/settings/widgets/ai/model_params/model_params_text.dart` | `ModelUse.newsDigest` | 18 |
| `lib/core/services/inference_scope.dart`, `lib/features/ai_assistant/widgets/chat/inference_chip.dart` | `ScopeKind.news`, `CallOrigin.news` | 18 |
| `lib/core/services/atomic_file.dart` | `writeStringAtomic` | 19 |
| `lib/features/dashboard/news/news_cache.dart` | `NewsFeed`, `NewsDigest`, `news_cache.json` | 19 |
| `lib/features/dashboard/news/news_digest.dart` | Prompt, parse, `NewsDigester`, `newsDigestCanRun` | 19 |
| `lib/features/settings/providers/extended_settings_provider.dart` | `ready` | 20 |
| `lib/features/dashboard/news/news_config.dart` | `NewsTileConfig` | 20 |
| `lib/features/dashboard/news/news_controller.dart` | Feeds, refresh, digest queue, `newsScheduleProvider` | 20 |
| `lib/features/dashboard/dashboard_screen.dart` | The shell watches `newsScheduleProvider` | 20 |
| `lib/features/dashboard/board/tiles/news_tile.dart` | «Notizie», its settings and `openNewsLink` | 21 |
| `lib/features/dashboard/board/board_edit.dart` | `showTileSettings` made public | 21 |
| `lib/features/dashboard/board/tile_registry.dart` | `news`, `github` types | 21, 24 |
| `lib/core/theme/app_icons.dart` | `newspaper`, `gitPullRequest` | 21, 24 |
| `lib/features/dashboard/github/gh_client.dart` | `runGhProcess`, `GhClient`, parsing, `isGithubWebUrl` | 22 |
| `lib/features/dashboard/github/project_repo.dart` | `projectRepoProvider` | 23 |
| `lib/features/dashboard/widgets/hud/projects_panel.dart` | `refreshProjects` also clears `projectRepoProvider` | 23 |
| `lib/features/dashboard/github/github_controller.dart` | Snapshot, cache, refresh | 24 |
| `lib/features/dashboard/board/tiles/github_tile.dart` | «GitHub» and `openGithubLink` | 24 |
| `test/features/dashboard/dashboard_fakes.dart` | `newsOverrides`, `githubOverrides`, neutral defaults in `boardOverrides`, `HeldSettingsStorage` | 20, 24 |
| `test/features/dashboard/dashboard_png_test.dart` | PNG states of §7 | 21, 24 |
| `test/live/board_live_check_test.dart` | Live check behind `BOARD_LIVE=1` | 25 |

---

### Task 15: dropped

Phase 1's final review already brings new tile types to a saved board (Ruling 7), so the offers banner planned here is not built.

---

### Task 16: Job groups in `TaskSchedulerService`

**Branch:** `feat/board-16-job-groups`.

**Files:**
- Modify: `lib/core/services/task_scheduler_service.dart`
- Test: `test/core/services/task_scheduler_service_test.dart`

**Interfaces:**
- Produces:

```dart
typedef ScheduledJob = ({String id, String cron});
const String kAutomationsJobGroup = 'automations';
void syncGroup(String group, List<ScheduledJob> jobs, {required Future<void> Function(String id) onFire});
  // adds, keeps, reschedules a changed cron and cancels by difference, inside [group] only
void sync(List<Automation> automations, {required Future<void> Function(String automationId) onFire});
  // = syncGroup(kAutomationsJobGroup, schedulable automations as jobs, onFire: onFire)
Iterable<String> scheduledIdsIn(String group);
Map<String, String> invalidIn(String group);
// unchanged meaning, for the automations group: scheduledIds, isScheduled(id), isRunning(id), invalid, cancelAutomation(id)
// activeTaskCount: every group
```

- [ ] **Step 1: Write the failing tests**, next to the existing ones, which must stay green unchanged:
  - `'a sync of one group leaves the others alone'`. `syncGroup('news', [(id:'n1', cron:'0 */3 * * *')])`, then `sync(const [])`: `scheduledIdsIn('news') == ['n1']` and `liveCount == 1`.
  - `'a group reconciles by difference'`. Add `a`, `b`; then sync `b`, `c`: `a` is cancelled, `b` is kept (`everScheduled` counts it once), `c` is added.
  - `'the same id in two groups is two jobs'`.
  - `'an invalid cron in a group stays visible'`: `invalidIn('news')` has `n1`.
  - `'firing a group job runs its own onFire with its own id'`.
  - `'dispose closes every group'`.
- [ ] **Step 2: Run and see FAIL** (`flutter test test/core/services/task_scheduler_service_test.dart`; `syncGroup` is undefined).
- [ ] **Step 3: Implement.** The internal key is `(group, id)`, and the running guard and the invalid map are keyed by it too. No `debugPrint` in new lines.
- [ ] **Step 4: Run and see PASS.** Run that file plus `test/features/automation/`. Expected: `All tests passed!`
- [ ] **Step 5: Gates, then commit.**

```bash
git -C $WT add lib/core/services/task_scheduler_service.dart test/core/services/task_scheduler_service_test.dart
git -C $WT commit -m "feat: scheduler jobs belong to a group and a sync touches only its own" -m "Automations synced an empty list at «Solo su richiesta», cancelling every job the scheduler held; the news needs jobs of its own that an automation sync never removes." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 17: News search on SearXNG, dated

**Branch:** `feat/board-17-news-search`.

**Files:**
- Create: `lib/features/dashboard/news/news_search.dart`
- Test: `test/features/dashboard/news/news_search_test.dart`, with fixtures in `test/features/dashboard/news/fixtures/`:
  - `searxng_news_ddg.json`: dated results;
  - `searxng_news_merged.json`: a Bing-merged record with `"publishedDate": null`;
  - `searxng_news_suspended.json`: only old wikinews results, and `"unresponsive_engines": [["duckduckgo news", "Suspended: CAPTCHA"]]`.

**Interfaces:**
- Consumes: `JsonFetcher` (`lib/features/ai_assistant/services/web_search_service.dart`), `isLoopbackUrl`, `isPublicWebUrl`.
- Produces:

```dart
const Duration kNewsMaxAge = Duration(days: 7);
const int kNewsCap = 30, kNewsPerTopic = 10;
class NewsItem {
  const NewsItem({required this.title, required this.url, required this.source, required this.publishedAt, required this.topic});
  final String title, url, source, topic; final DateTime publishedAt; // UTC
  Map<String, Object?> toJson(); static NewsItem? tryFromJson(Object? json);
}
sealed class NewsSearchResult {}
final class NewsFound extends NewsSearchResult { NewsFound(this.items); final List<NewsItem> items; }
final class NewsSearxngOff extends NewsSearchResult {}
final class NewsEndpointRefused extends NewsSearchResult {}
final class NewsEnginesDown extends NewsSearchResult { NewsEnginesDown(this.reason); final String reason; } // ≤ 80 chars
Uri newsSearchUri(String endpoint, String topic, String language);
  // '$endpoint/search' with q, format=json, engines='duckduckgo news,wikinews', language ('it' unless 'en')
DateTime? parseSearxngDate(Object? raw); // naive ISO → UTC; with Z or ±hh:mm → toUtc(); else null
({List<NewsItem> items, String? ddgDown}) parseNewsResults(String json, {required String topic, required DateTime now});
  // keeps title non-empty (whitespace collapsed, ≤ 200 chars), isPublicWebUrl(url), a date, now - date ≤ kNewsMaxAge;
  // source = url host without 'www.'; at most kNewsPerTopic, newest first;
  // ddgDown = the reason when 'duckduckgo news' is listed in unresponsive_engines, else null
String newsUrlKey(String url); // lower-case scheme and host, no fragment, no utm_* parameters, no trailing '/'
List<NewsItem> mergeNews(Iterable<List<NewsItem>> perTopic); // dedup by newsUrlKey (first topic wins), newest first, ≤ kNewsCap
Future<String> fetchLoopbackJson(Uri url); // HttpClient with findProxy DIRECT, 12 s, non-200 throws HttpException; refuses non-loopback
class NewsSearch {
  NewsSearch({JsonFetcher? fetch, this.timeout = const Duration(seconds: 12)}); // fetch defaults to fetchLoopbackJson
  Future<NewsSearchResult> search({required String endpoint, required List<String> topics, required String language, required DateTime now});
  // non-loopback → NewsEndpointRefused, no fetch; topics one after the other; a topic whose fetch fails is skipped;
  // every topic failing → NewsSearxngOff; no item at all and DuckDuckGo News down in every topic that answered → NewsEnginesDown(first reason);
  // otherwise NewsFound(mergeNews(...)) (possibly empty)
}
final newsSearchProvider = Provider<NewsSearch>((ref) => NewsSearch());
```

- [ ] **Step 1: Write the failing tests:**
  - `'the query asks the dated engines in the chosen language'`. Assert the parsed `Uri`'s `path` (`/search`) and its `queryParameters` map: `{'q': 'AI locale', 'format': 'json', 'engines': 'duckduckgo news,wikinews', 'language': 'it'}`. `language: 'de'` gives `it`.
  - `'dates: naive is UTC, an offset is honoured, junk is null'`:
    - `'2026-10-23T09:26:40'` gives `DateTime.utc(2026,10,23,9,26,40)`;
    - `'2026-10-23T11:26:40+02:00'` gives the same instant;
    - `null`, `''` and `'ieri'` give null.
  - `'undated, private, old and empty results are dropped'`:
    - the merged fixture gives no items;
    - with `now = DateTime.utc(2026,10,27)`, the dated fixture drops an item from 2026-10-10 and keeps the four from 2026-10-23..26;
    - it drops `http://192.168.1.4/x` and `http://localhost/x`.
  - `'merge removes duplicates and keeps the newest first'`: the same story under `?utm_source=a#top` and under its bare URL counts once, and 40 items cap at 30.
  - `'SearXNG off: every topic fails'`. The fetch throws `SocketException` for every topic, and the result is `NewsSearxngOff`.
  - `'one topic failing does not hide the others'`.
  - `'a suspended DuckDuckGo News is not «nessuna notizia»'`: the suspended fixture gives `NewsEnginesDown('Suspended: CAPTCHA')`.
  - `'a non-loopback endpoint is never asked'`: `http://192.168.1.2:8888` gives `NewsEndpointRefused`, with zero fetch calls.
  - `'fetchLoopbackJson: a 200 returns the body, a 503 throws HttpException'`: `HttpServer.bind('127.0.0.1', 0)`, closed in `tearDown`.
- [ ] **Step 2: Run and see FAIL.**
- [ ] **Step 3: Implement.** No `print`, and no use of `WebSearchService.search`, which falls back to DuckDuckGo on the open web.
- [ ] **Step 4: Run and see PASS** (`flutter test test/features/dashboard/news/`).
- [ ] **Step 5: Gates, then commit.**

```bash
git -C $WT add lib/features/dashboard/news/news_search.dart test/features/dashboard/news/
git -C $WT commit -m "feat: dated news from the local SearXNG" -m "categories=news merges DuckDuckGo hits into undated Bing records, so the search asks the dated news engines, keeps only dated public links from the last 7 days, and tells SearXNG off, a suspended engine and finding nothing apart; it never falls back to the open web." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 18: `ModelUse.newsDigest` and `ScopeKind.news`, alone

**Branch:** `feat/board-18-news-enums`. It touches shared enums and their parity tests, so it lands by itself (spec §8 step 16).

**Files:**
- Modify:
  - `lib/core/model_params/model_profile.dart`;
  - `lib/features/settings/widgets/ai/model_params/model_params_text.dart`;
  - `lib/core/services/inference_scope.dart`;
  - `lib/features/ai_assistant/widgets/chat/inference_chip.dart`.
- Test:
  - `test/core/model_params/defaults_parity_test.dart`;
  - `test/core/model_params/model_profiles_json_test.dart`;
  - `test/features/settings/profile_figures_test.dart`;
  - `test/features/ai_assistant/inference_chip_test.dart`.

**Interfaces:**
- Produces:
  - `ModelUse.newsDigest(ModelProfileId.quick)`, with a doc comment. Its row in the quick profile's defaults is `ModelUse.newsDigest: CallSettings(answerTokens: TokenLimit.limited(1024), temperature: 0.3, thinking: ThinkingMode.off)`, preceded by a comment saying why: three lines and a few rewritten titles need no reasoning; born with these numbers on 2026-10-27.
  - `useLabel`: `'Sintesi delle notizie'`. `_where`: `'nella sintesi delle notizie'`.
  - `enum ScopeKind { chat, task, research, background, news }`.
  - `enum CallOrigin { own, background, research, news, otherChat, other }`, with `ScopeKind.news` mapping to `CallOrigin.news`. `originLabel` gives `'notizie'`, and the queue line gives `'la sintesi delle notizie'` («In coda dietro la sintesi delle notizie… 12 s»).

- [ ] **Step 1: Write the failing tests:**
  - In `defaults_parity_test.dart`:
    - `ModelUse.newsDigest: (temperature: 0.3, total: 1024)`, with a comment like machineExpert's (new on 2026-10-27, reasoning off). `ModelParams.maxTokens` is the answer tokens alone when the row's thinking is off (`model_params.dart`), so the total is 1024 without touching the resolver.
    - Amend the C2 test «thinking is on everywhere but the research» to expect `ThinkingMode.off` also for `ModelUse.newsDigest` (`use.profile == ModelProfileId.research || use == ModelUse.newsDigest`). Its title says the news digest is the one quick use born with reasoning off.
  - In `model_profiles_json_test.dart`, the quick profile's keys end with `ModelUse.newsDigest`.
  - In `profile_figures_test.dart`, rename `'Strumenti rapidi lists its two totals'` to `'… its three totals'` and expect the line to start with the three totals 4 096 / 3 072 / 1 024 (the file's own thin-space constant), keeping `tempo massimo 90 s`.
  - In `inference_chip_test.dart`:
    - `'a news call reads «notizie»'`: `callOrigin(InferenceScope(ScopeKind.news), owner)` gives `CallOrigin.news`, and `originLabel` gives `'notizie'`;
    - a queued case whose current call is a news scope reads «In coda dietro la sintesi delle notizie…». Copy the shape of the existing research case.
- [ ] **Step 2: Run and see FAIL.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run and see PASS:** `flutter test test/core/model_params/ test/features/ai_assistant/inference_chip_test.dart test/features/settings/`.
- [ ] **Step 5: Gates, then commit.** One commit per enum:

```bash
git -C $WT add lib/core/model_params/model_profile.dart lib/features/settings/widgets/ai/model_params/model_params_text.dart test/core/model_params/defaults_parity_test.dart test/core/model_params/model_profiles_json_test.dart test/features/settings/profile_figures_test.dart
git -C $WT commit -m "feat: a model use for the news digest under «Strumenti rapidi»" -m "Three lines and a few titles rewritten by index: 1 024 answer tokens, 0.3, reasoning off; tunable in Settings like every other use." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git -C $WT add lib/core/services/inference_scope.dart lib/features/ai_assistant/widgets/chat/inference_chip.dart test/features/ai_assistant/inference_chip_test.dart
git -C $WT commit -m "feat: the news digest has its own inference scope, named in the chat chip" -m "A digest running while you chat reads «notizie», not «altro»." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 19: The news cache and the digest

**Branch:** `feat/board-19-news-digest`.

**Files:**
- Create:
  - `lib/core/services/atomic_file.dart`;
  - `lib/features/dashboard/news/news_cache.dart`;
  - `lib/features/dashboard/news/news_digest.dart`.
- Test:
  - `test/core/services/atomic_file_test.dart`;
  - `test/features/dashboard/news/news_cache_test.dart`;
  - `test/features/dashboard/news/news_digest_test.dart`.

**Interfaces:**
- Consumes:
  - `NewsItem` and `newsUrlKey` (Task 17);
  - `ModelUse.newsDigest` and `ScopeKind.news` (Task 18);
  - `OllamaService.chatStream`;
  - `InferenceGate` (`enter`, `leave`, `busy`, `whenIdle`);
  - `splitReasoning` (the one `research_controller.dart` imports);
  - `modelParamsSourceProvider`;
  - the `machineExpertServiceProvider` pattern.
- Produces:

```dart
// atomic_file.dart
Future<void> writeStringAtomic(File file, String content);
  // parent created; '<path>.<pid>.<n>.tmp' (n a process-wide counter) written with flush, then renamed over: two callers never share a temp file
// news_cache.dart
class NewsDigest { const NewsDigest({required this.key, required this.lines, required this.titles}); final String key; final List<String> lines; final Map<int, String> titles; /* 1-based index into the digested items → title */ toJson/tryFromJson }
class NewsFeed {
  const NewsFeed({this.fetchedAt, this.items = const [], this.digest, this.digestFailedKey, this.seenKeys, this.topics = const [], this.language = 'it'});
  // digestFailedKey: the items key whose digest answered nothing usable (no retry for it)
  // seenKeys: the newsUrlKeys on the tile at the last look; null before the first fetch
  NewsFeed copyWith({...}); Map<String, Object?> toJson(); static NewsFeed? tryFromJson(Object? json);
}
String newsItemsKey(List<NewsItem> items); // their newsUrlKeys joined with '\n'
String newsDigestKeyOf(List<NewsItem> items); // newsItemsKey(items.take(kNewsDigestItems).toList()): exactly what the model sees
class NewsCache {
  NewsCache(Future<File> Function() file);
  Future<Map<String, NewsFeed>> load();             // any error (resolver throwing, missing, junk) → {}; a junk feed or item is skipped
  Future<void> save(Map<String, NewsFeed> feeds);   // writeStringAtomic; one at a time, a save asked meanwhile writes only the latest; errors swallowed
}
final newsCacheProvider = Provider<NewsCache>((ref) => NewsCache(() async => File('${(await getApplicationSupportDirectory()).path}/news_cache.json')));
// news_digest.dart
const int kNewsDigestItems = 15;
String newsDigestPrompt(List<NewsItem> items, {required List<String> topics, required String language});
  // the first kNewsDigestItems numbered [1]..[n] as «[i] title — source, yyyy-mm-dd»; asks for the two blocks below,
  // in Italian (English when 'en'), with no links; never includes a URL
NewsDigest? parseNewsDigest(String reply, {required int count, required String key});
  // reply after splitReasoning; 'SINTESI' block: up to 3 lines (bullets '-', '•', '*' stripped, ≤ 240 chars, any line containing 'http' dropped);
  // 'TITOLI' block: lines '[n] text', 1 ≤ n ≤ count, first per n wins, ≤ 5, ≤ 160 chars; null when both are empty
bool newsDigestCanRun({required bool? engineUp, required bool gateBusy, required int queueActive, required String? queueActiveId, required bool researchRunning});
sealed class NewsDigestOutcome {}
final class NewsDigestDone extends NewsDigestOutcome { NewsDigestDone(this.digest); final NewsDigest digest; }
final class NewsDigestUnusable extends NewsDigestOutcome {}  // a complete reply with nothing usable
final class NewsDigestFailed extends NewsDigestOutcome {}    // an exception, or a stream that ended empty or at the time limit
class NewsDigester {
  const NewsDigester({required this.llm, required this.params, required this.gate});
  final OllamaService llm; final ModelParams Function() params; final InferenceGate gate;
  Future<NewsDigestOutcome> digest(List<NewsItem> items, {required List<String> topics, required String language});
  // gate.enter(); collects InferenceScope(ScopeKind.news).bind(llm.chatStream(...)); gate.leave() in finally
}
final newsDigesterProvider = Provider<NewsDigester>(...); // params: () => source(ModelUse.newsDigest)
```

The reply format the prompt asks for, verbatim:

```
SINTESI
- prima riga
- seconda riga
- terza riga
TITOLI
[3] titolo riscritto
[7] titolo riscritto
```

- [ ] **Step 1: Write the failing tests:**
  - `atomic_file_test.dart` (temp dir):
    - `'writes, replaces and leaves no .tmp'`;
    - `'creates the parent folder'`;
    - `'two writes at once never leave a mixed file'`.
  - `news_cache_test.dart`:
    - `'round trip'`, with two feeds, a digest and `seenKeys`;
    - `'a missing file is empty, a junk file is empty, a junk item is skipped'`;
    - `'a resolver that throws loads empty and saves nothing, without throwing'`;
    - `'two saves at once leave the second's content as valid JSON'`;
    - `'the digest key is the first 15 url keys in order'`.
  - `news_digest_test.dart`:
    - `'the prompt numbers the first 15 items and carries no link'`;
    - `'a clean reply parses'`;
    - `'an index out of range or repeated is dropped'`: `[0]`, `[16]` with count 15, and a second `[3]`;
    - `'a summary line with a link is dropped, at most 3 lines and 5 titles'`;
    - `'reasoning is cut before parsing'`: a `<think>…[2] x…</think>` block contributes nothing;
    - `'a reply with nothing usable is null'`;
    - `'newsDigestCanRun only when all four are free'`: the truth table, with `engineUp: null` false;
    - `'the digester holds the gate while it streams and runs in the news scope'`. A fake `OllamaService` whose `chatStream` records `gate.busy` and `InferenceScope.current?.kind` before yielding; afterwards `gate.busy` is false.
    - `'a throwing stream is Failed, an empty reply is Failed, a junk reply is Unusable, each freeing the gate'`.
- [ ] **Step 2: Run and see FAIL.**
- [ ] **Step 3: Implement.** Model numbers come only from `params()`. The save chain copies the `_saving` pattern of `KnowledgeGraphController`.
- [ ] **Step 4: Run and see PASS:** `flutter test test/core/services/atomic_file_test.dart test/features/dashboard/news/ test/core/model_params/no_hardcoded_params_test.dart`.
- [ ] **Step 5: Gates, then commit.**

```bash
git -C $WT add lib/core/services/atomic_file.dart test/core/services/atomic_file_test.dart
git -C $WT commit -m "feat: write a file atomically through a temporary sibling" -m "Caches written in place can be left half-written by a quit; a renamed temporary file, unique per write, never is." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git -C $WT add lib/features/dashboard/news/news_cache.dart lib/features/dashboard/news/news_digest.dart test/features/dashboard/news/news_cache_test.dart test/features/dashboard/news/news_digest_test.dart
git -C $WT commit -m "feat: cache news feeds and digest them through the gate, by index only" -m "The model sees numbered titles and answers three lines plus titles rewritten by index; links, sources and dates always come from the search. The digest holds the inference gate in the news scope, and tells a failure from a useless answer." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 20: The news controller and its schedule

**Branch:** `feat/board-20-news-controller`.

**Files:**
- Create:
  - `lib/features/dashboard/news/news_config.dart`;
  - `lib/features/dashboard/news/news_controller.dart`.
- Modify:
  - `lib/features/settings/providers/extended_settings_provider.dart`: `ready` is completed by `_load()` in a `finally`, so `FixedSettings` and the private copies in other tests get it after one microtask with no change.
  - `lib/features/dashboard/dashboard_screen.dart`: `ref.watch(newsScheduleProvider);` next to the other start-up watches, with a one-line comment.
  - `test/features/dashboard/dashboard_fakes.dart`:
    - `boardOverrides` gains `...newsOverrides()`, `newsScheduleProvider.overrideWith((ref) {})` and `llmAvailabilityProvider.overrideWith((ref) async => true)` (moved out of `dashboardShellOverrides`);
    - add `List<Override> newsOverrides({NewsTileState state = const NewsTileState()})`. It overrides `newsControllerProvider` with a `FakeNewsController` whose state maps every news tile id on the board to [state]; its `refresh` and `markSeen` record their calls (`refreshed`, `seen`). Add `newsLinkLauncherProvider` with a recorder;
    - add `class HeldSettingsStorage extends ExtendedSettingsStorage`, whose `load()` returns a `Completer<ExtendedAppSettings?>` future the test completes, and whose `save` does nothing.
  - `test/features/dashboard/dashboard_mcp_startup_test.dart` and `test/features/dashboard/dashboard_agents_badge_test.dart`: each override list starts with `...dashboardShellOverrides()`, replacing `...projectOverrides()`. Their own overrides stay after it and win.
- Test:
  - `test/features/dashboard/news/news_controller_test.dart`;
  - `test/features/settings/extended_settings_ready_test.dart`.

**Interfaces:**
- Consumes:
  - Tasks 16-19;
  - `boardControllerProvider` and `boardReadyProvider`; news tiles are those with `type == 'news'`;
  - `extendedSettingsProvider`;
  - `llmAvailabilityProvider` (`valueOrNull`);
  - `inferenceGateProvider`;
  - `backgroundAgentQueueProvider` (`activeCount`, `activeId`);
  - `researchControllerProvider` (running while `progress != null`);
  - `taskSchedulerProvider`.
- Produces:

```dart
// extended_settings_provider.dart
Future<void> get ready; // completes once the first load has finished, also when it failed
final extendedSettingsReadyProvider = FutureProvider<void>((ref) => ref.watch(extendedSettingsProvider.notifier).ready);
// news_config.dart
const List<String> kDefaultNewsTopics = ['Flutter', 'AI locale', 'Linux'];
class NewsTileConfig {
  const NewsTileConfig({this.topics = kDefaultNewsTopics, this.language = 'it', this.everyHours = 3, this.digest = true});
  factory NewsTileConfig.fromConfig(Map<String, Object?> config); // no 'topics' key → defaults; ≤ 6 topics, trimmed, ≤ 40 chars, no case-insensitive duplicates;
                                                                  // language 'it'|'en'; everyHours 1|3|6 (else 3); digest bool
  Map<String, Object?> toConfig();
  String get cron; // 1 → '0 * * * *', 3 → '0 */3 * * *', 6 → '0 */6 * * *'
}
// news_controller.dart
enum NewsStatus { idle, loading, ready, searxngOff, endpointRefused, enginesDown, noTopics }
class NewsTileState { const NewsTileState({this.status = NewsStatus.idle, this.feed, this.digestPending = false, this.digesting = false, this.reason}); }
  // reason: the suspension reason for enginesDown
bool newsFeedStale(NewsFeed? feed, NewsTileConfig config, DateTime now); // never fetched, older than everyHours, or other topics/language
bool newsLit(NewsFeed? feed); // seenKeys != null && some item's newsUrlKey not in seenKeys
NewsDigest? newsDigestFor(NewsFeed? feed); // feed.digest only when its key == newsDigestKeyOf(feed.items)
class NewsController extends StateNotifier<Map<String, NewsTileState>> {
  NewsController(Ref ref, {DateTime Function()? now});
  Future<void> get loaded;                                    // completes after the cache load, also when it fails
  Future<void> refresh(String tileId, NewsTileConfig config);
  Future<void> markSeen(String tileId);                       // seenKeys = the current keys, saved
}
final newsControllerProvider = StateNotifierProvider<NewsController, Map<String, NewsTileState>>(...);
final newsScheduleProvider = Provider<void>((ref) { ... });
```

The controller's rules:
- **Loading.**
  - `refresh`, `markSeen`, the stale pass and the digest drain all await `loaded`.
  - A fetch result is merged into the state only after it.
  - Nothing is saved, and so nothing is pruned, before `boardReadyProvider` is true.
- **Refreshing.**
  - One fetch runs at a time, app-wide. A `refresh` asked while one runs is queued after it, never joined. A queued refresh for the same tile replaces the earlier queued one, so the last config wins.
  - The cached feed stays in the state while loading and on every error.
  - A fetch or digest result lands only if `boardControllerProvider`'s layout still holds that id as a `news` tile. Otherwise it is discarded and its state entry removed.
- **After a fetch.**
  - `seenKeys` becomes every key when it was null, or when the topics or language differ from the feed's previous ones.
  - A new digest key (`newsDigestKeyOf(items)`) different from `feed.digest?.key` drops the old digest. `digestFailedKey` is kept only when it equals the new key.
  - The digest becomes pending when `config.digest` is on and the key has neither a digest nor a `digestFailedKey`.
- **The digest drain.** One digest at a time, app-wide.
  - It runs when `newsDigestCanRun(...)` holds, re-checked on changes of the engine, the queue and the research, and after `gate.whenIdle()`.
  - The engine is listened to (`ref.listen(llmAvailabilityProvider, …)`) only while at least one digest is pending. The subscription closes when nothing is pending, so no probe runs for the news when there is nothing to digest.
  - `NewsDigestUnusable` records `digestFailedKey`. `NewsDigestFailed` leaves the feed pending and retries at the next transition to «can run», at most 3 times per digest key in a session.
  - Pending digests of tiles no longer on the board are dropped.
- **User actions.** Once `boardReadyProvider` is true, the controller `ref.listen`s to `boardControllerProvider`.
  - A news tile id present before and after, whose topics or language changed, gets `refresh(id, config)` whatever the settings and the autonomy.
  - So does a news tile id that appears.
  - The board's own load is never a change.
  - A change of the frequency or of the digest switch only re-syncs the jobs.
- **`newsScheduleProvider`.**
  - It acts only after both `extendedSettingsReadyProvider` and `boardReadyProvider` have a value. Before that: no `syncGroup` and no stale pass.
  - It watches `boardControllerProvider.select((l) => [for (final t in l.tiles) if (t.type == 'news') (t.id, NewsTileConfig.fromConfig(t.config).cron)])`, so a drag or a resize rebuilds nothing. It also watches the autonomy.
  - When `autonomyLevel.allowsScheduledWork`, it runs `syncGroup('news', one job per news tile (id, cron), onFire: refresh with the tile's config read at fire time)`. Otherwise it runs `syncGroup('news', [])`.
  - Once ready and allowed, every stale feed refreshes, one after the other.

- [ ] **Step 1: Write the failing tests:**
  - `extended_settings_ready_test.dart`:
    - `'ready completes after the stored settings are in state'`, using `HeldSettingsStorage`;
    - `'ready completes when the storage throws'`.
  - `news_controller_test.dart`. Fakes: the scheduler's `_FakeBackend` pattern (copy it), `NewsSearch(fetch:)`, an in-memory `NewsCache` (it can delay its load), a scripted `NewsDigester`, `memAgentQueue()`, `FixedSettings`, `HeldSettingsStorage` and a seeded v2 board with `known`. Cases:
    - `'config defaults, limits and cron'`, pure: `{}` gives the three topics; `{'topics': []}` gives `[]`; seven topics give six; `{'everyHours': 2}` gives 3.
    - `'nothing auto-refreshes or schedules before the settings and the board are ready'`. With a stale cached feed and `HeldSettingsStorage` pending, there are zero fetches and no news job. After completing the load there is one fetch.
    - `'a feed fetched 1 h ago (every 3 h) is not refetched at start, even when the cache loads after the settings'`.
    - `'after a restart, an item not seen before lights'`.
    - `'«Solo su richiesta» schedules nothing but «Aggiorna» works'`: `scheduledIdsIn('news')` is empty, and `refresh` fetches.
    - `'«Assistito» schedules one job per news tile; back to «Solo su richiesta» removes them'`.
    - `'an empty automations sync keeps the news jobs'`.
    - `'at «Solo su richiesta», changing a tile's topics fetches it once'`.
    - `'a news tile added from the catalogue fetches at once'`.
    - `'the board's own load is not a change'`.
    - `'SearXNG off keeps the cached feed and says so'`: the status is `searxngOff`, and the feed is still the cached one.
    - `'a suspended engine is enginesDown with its reason'`.
    - `'the first fetch never lights; a new item lights; markSeen turns it off; changing the topics never lights'`.
    - `'the digest waits for the engine, the gate, the queue and the research'`: each one blocked alone gives no digest call, and clearing it runs exactly one.
    - `'no engine probe is subscribed while no digest is pending'`. A counting `llmAvailabilityProvider` override builds zero times while nothing is pending.
    - `'two tiles digest one after the other'`: the second starts only after the first completes.
    - `'a fetch with other items drops the old digest and marks the new one pending'`.
    - `'a useless digest is not retried for the same items; a failed one is retried at most 3 times'`.
    - `'a tile removed mid-fetch gets no feed and no digest'`.
    - `'topics applied mid-fetch win over the running fetch'`.
    - `'a removed tile's feed is dropped on save'`.
- [ ] **Step 2: Run and see FAIL.**
- [ ] **Step 3: Implement.** No `Timer` or subscription survives `dispose`. The controller listens with `ref.listen` and never `watch`es in a way that rebuilds it.
- [ ] **Step 4: Run and see PASS:** `flutter test test/features/dashboard/news/ test/features/settings/ test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/core/services/task_scheduler_service_test.dart test/features/dashboard/board/`.
- [ ] **Step 5: Gates, then commit.**

```bash
git -C $WT add lib/features/settings/providers/extended_settings_provider.dart test/features/settings/extended_settings_ready_test.dart
git -C $WT commit -m "feat: the settings say when their first load is done" -m "Before the load the autonomy reads «Proattivo»; scheduled work must wait for the user's real level." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git -C $WT add lib/features/dashboard/news/news_config.dart lib/features/dashboard/news/news_controller.dart lib/features/dashboard/dashboard_screen.dart test/features/dashboard/dashboard_fakes.dart test/features/dashboard/dashboard_mcp_startup_test.dart test/features/dashboard/dashboard_agents_badge_test.dart test/features/dashboard/news/news_controller_test.dart
git -C $WT commit -m "feat: news feeds refresh on their own schedule and digest when the GPU is free" -m "One cron job per news tile in the scheduler's news group, only at «Assistito» or «Proattivo» and after the settings and the board load; stale feeds refresh at start; the digest waits for the engine, the gate, the background queue and any research, one at a time, and is shown only over the items it was made from." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 21: The «Notizie» tile

**Branch:** `feat/board-21-news-tile`.

**Files:**
- Create: `lib/features/dashboard/board/tiles/news_tile.dart`
- Modify:
  - `tile_registry.dart`: the `news` type.
  - `board_edit.dart`: `Future<void> showTileSettings(BuildContext context, WidgetRef ref, BoardTile tile)` replaces the private call in the ⋯ menu. It keeps the same dialog (the dark `_NightDialog` from the final review), the flush and the `mounted` check.
  - `lib/core/theme/app_icons.dart`: `newspaper = LucideIcons.newspaper`.
  - `test/features/dashboard/dashboard_png_test.dart`: scenarios `notizie-caricamento`, `notizie-errore` (SearXNG off over a cached, digested feed), `notizie-spento` (SearXNG off, nothing cached) and `notizie-pronte`.
  - `test/features/dashboard/board/tile_registry_test.dart`: the `expected` map, and the settings set gains `news`.
  - `test/features/dashboard/board/tile_matrix_test.dart`: the group `'news with a full feed'`.
- Test: `test/features/dashboard/board/news_tile_test.dart`

**Interfaces:**
- Produces:
  - `TileType(id: 'news', label: 'Notizie', icon: AppIcons.newspaper, defaultSpan: TileSpan(2, 4), minSpan: TileSpan(2, 3), maxSpan: TileSpan(4, 8), multiInstance: true, builder: (_, tile) => NewsTile(tile: tile), settingsBuilder: newsSettings)`.
  - `class NewsTile extends ConsumerWidget { const NewsTile({super.key, required this.tile}); }`
  - `Widget newsSettings(BuildContext, BoardTile, ValueChanged<Map<String, Object?>>)`
  - `final newsLinkLauncherProvider = Provider<Future<void> Function(Uri)>((ref) => (uri) => launchUrl(uri, mode: LaunchMode.externalApplication));`
  - `Future<void> openNewsLink(WidgetRef ref, String url)` opens nothing unless `isPublicWebUrl(url)`.

Copy, verbatim:

| State | Text | Action |
|---|---|---|
| topics line | «Temi: Flutter · AI locale · Linux» (the tile's topics joined by « · ») | — |
| `idle`, nothing cached | «Premi Aggiorna per cercare le notizie» (secondary) | «Aggiorna» |
| `loading`, nothing cached | «Cerco le notizie…» | — |
| `searxngOff` | «SearXNG è spento: avvialo con `docker compose -f ~/ai/compose/search.yml up -d`» | «Copia comando» (copies the command) |
| `enginesDown` | «DuckDuckGo News è sospeso in SearXNG (<reason>): riprova più tardi» | — |
| `endpointRefused` | «L'indirizzo di SearXNG nelle impostazioni non è locale: le notizie usano solo 127.0.0.1» | — |
| `noTopics` | «Scegli i temi delle notizie» | «Scegli i temi» (`showTileSettings`) |
| ready, no items | «Nessuna notizia sui temi scelti negli ultimi 7 giorni» | — |
| digest pending | «Sintesi in attesa del modello» (secondary, one line) | — |
| item | title (13), then «fonte, 2 h fa» (12, white 0.60; the age by `formatRunAgo`) | tap: `openNewsLink`, then `markSeen` |
| head | refresh icon, tooltip «Aggiorna»; when lit, a check icon with tooltip «Segna come lette» | refresh / markSeen |
| settings | «Temi» (chips with ✕, a field «Aggiungi un tema», max 6), «Lingua» (Italiano / English), «Frequenza» (Ogni ora / Ogni 3 ore / Ogni 6 ore), «Sintesi del modello» (switch) | — |

- **Order.** With `newsDigestFor(feed)`, the summary lines come first. Then the items it chose, in its order, with their rewritten titles (index n is `feed.items[n-1]`). Then the rest, newest first. Without it: the headlines newest first, plus «Sintesi in attesa del modello» when pending.
- **Error and cache.** An error with a cached feed shows the feed under the error's text on one line.
- **Light.** The tile is lit when `newsLit(feed)` is true.

- [ ] **Step 1: Write the failing tests** in `news_tile_test.dart`, using `boardOverrides(registry: registryOf({'news'}))` and then `newsOverrides(state: …)`:
  - one case per state row above, finding the exact text;
  - `'an error over a cached feed shows the feed under the one-line error'`, for `searxngOff` and `endpointRefused`;
  - `'«Copia comando» copies the command'` (mock the clipboard channel);
  - `'«Scegli i temi» opens the settings outside edit mode, «Applica» saves the topics'`;
  - `'a digest puts its chosen items first with their rewritten titles, links from the search'`;
  - `'a digest made from other items is not shown'`;
  - `'a private or non-http link never opens'`: the launcher recorder stays empty for `http://10.0.0.1/x`, and holds one `Uri` for a public link;
  - `'opening a headline marks the tile seen'`;
  - `'lit only with items not seen'`;
  - `'two news tiles keep their own topics'` (`multiInstance`).

  Then:
  - add the matrix group `'news with a full feed'`: every allowed size at 260 and 460 px, and 1×h at 280 px. Use `newsOverrides` with 30 items, a 3-line digest, the lit check icon, and an error line over the cache. Same assertions as the main loop: no exception, title not cut;
  - update `tile_registry_test.dart` for `news`: `'news': ('Notizie', '2×4', '2×3', '4×8')`.
- [ ] **Step 2: Run and see FAIL.**
- [ ] **Step 3: Implement.**
  - The tile reads `newsControllerProvider.select((s) => s[tile.id])`, so another tile's change does not rebuild it.
  - The list scrolls inside the tile.
  - Below 2 lanes the topics line ellipsizes.
- [ ] **Step 4: Run and see PASS:** `flutter test test/features/dashboard/board/ test/features/dashboard/jarvis_dashboard_test.dart test/features/dashboard/dashboard_png_test.dart test/features/dashboard/hud_palette_guard_test.dart test/features/dashboard/dashboard_mcp_startup_test.dart test/features/dashboard/dashboard_agents_badge_test.dart`. Then render the PNGs: `DASHBOARD_PNG=$SCRATCH/board-png/task-21 flutter test test/features/dashboard/dashboard_png_test.dart`. Open three of them: `notizie-pronte` at 1440×900, 1100×760 and 375×812.
- [ ] **Step 5: Gates, then commit.**

```bash
git -C $WT add lib/features/dashboard/board/tiles/news_tile.dart lib/features/dashboard/board/tile_registry.dart lib/features/dashboard/board/board_edit.dart lib/core/theme/app_icons.dart test/features/dashboard/board/news_tile_test.dart test/features/dashboard/board/tile_registry_test.dart test/features/dashboard/board/tile_matrix_test.dart test/features/dashboard/dashboard_png_test.dart
git -C $WT commit -m "feat: the «Notizie» tile — dated headlines on your topics, digested when the GPU is free" -m "Headlines arrive first; the digest's three lines and its chosen titles follow, only over the items they were made from; every empty or error state says what to do, and links open only on the public web." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 22: `GhClient`

> **Done 2026-11-06 by the GitHub link** (spec
> `docs/superpowers/specs/2026-11-05-github-link-design.md` §4.1), in
> `lib/core/services/github/`: `gh_process.dart` (`runGhProcess`,
> `kGhEnvironment`, `GhRunner`) and `gh_client.dart` (the rest, same
> signatures); tests in `test/core/services/github/`. The tile (Task 24)
> imports them from there.

**Branch:** `feat/board-22-gh-client`.

**Files:**
- Create: `lib/features/dashboard/github/gh_client.dart`
- Test:
  - `test/features/dashboard/github/gh_client_test.dart`;
  - `test/features/dashboard/github/gh_process_test.dart`;
  - fixtures in `test/features/dashboard/github/fixtures/`:
    - `auth_status_three.txt` (the recon's format, with the token line masked as `gho_****`);
    - `auth_status_one_stale.txt` (two ✓ accounts, one `X Failed to log in to github.com account …`, and cm999club active);
    - `auth_status_logged_out.txt`;
    - `search_prs.json`;
    - `pr_view_checks_checkrun.json`;
    - `pr_view_checks_status.json`;
    - `run_list.json`;
    - `search_issues.json`.

**Interfaces:**
- Consumes: `ProcessRunResult` (`lib/core/services/process_runner.dart`).
- Produces:

```dart
typedef GhRunner = Future<ProcessRunResult> Function(List<String> args);
const Map<String, String> kGhEnvironment = {'GH_PROMPT_DISABLED': '1', 'GH_NO_UPDATE_NOTIFIER': '1', 'NO_COLOR': '1'};
Future<ProcessRunResult> runGhProcess(List<String> args, {String executable = 'gh', Duration timeout = const Duration(seconds: 20)});
  // Process.start(executable, args, environment: kGhEnvironment, runInShell: false); stdin closed at once; both streams read as they come (utf8);
  // on timeout SIGKILL and return ProcessRunResult.failed('timeout', exitCode: 124) WITHOUT awaiting the drains (as KillOnTimeoutProcessRunner
  // does: an orphaned child can keep the pipes open); ProcessException → exitCode 127
class GhAuth { const GhAuth({required this.installed, this.activeLogin, this.accounts = 0}); final bool installed; final String? activeLogin; final int accounts; bool get loggedIn => activeLogin != null; }
GhAuth parseGhAuthStatus(String output);
  // counts only lines containing 'Logged in to github.com account <login>' or 'Logged in to github.com as <login>' (a 'Failed to log in' line counts for nothing);
  // the active login is the account whose block carries '- Active account: true', or the 'as <login>' form
enum GhCi { none, running, passed, failed }
GhCi summarizeChecks(Object? rollup); // CheckRun {status, conclusion} and StatusContext {state}; any failure-like → failed; else any not done → running; else any → passed; empty → none
class GhPr { const GhPr({required this.repo, required this.number, required this.title, required this.url, required this.isDraft, required this.updatedAt, this.ci = GhCi.none}); copyWith(ci), toJson/tryFromJson }
  // repo = repository.nameWithOwner; an entry without a valid one is skipped
class GhIssue { repo (nameWithOwner), number, title, url, updatedAt; toJson/tryFromJson }
class GhWorkflowRun { workflowName, displayTitle, status, conclusion, url, createdAt; GhCi get ci; toJson/tryFromJson }
class GhCallFailed implements Exception { GhCallFailed(this.line); final String line; } // stderr's first line, ≤ 160 chars, never stdout
bool isGithubWebUrl(String url); // scheme https, host exactly github.com, no userinfo, no port
bool isGithubRepoName(String repo); // ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$
class GhClient {
  GhClient(this._run);
  Future<GhAuth> auth();
    // ['auth', 'status']; exit 127 → GhAuth(installed: false); any other exit (0 or 1 alike) → parseGhAuthStatus('${r.stdout}\n${r.stderr}'), never GhCallFailed
  Future<List<GhPr>> reviewRequested();   // ['search', 'prs', '--review-requested=@me', '--state=open', '--limit', '20', '--json', 'number,title,url,repository,isDraft,updatedAt']
  Future<List<GhPr>> myOpenPrs();         // the same with '--author=@me'
  Future<GhCi> prChecks(String repo, int number);   // ['pr', 'view', '$number', '-R', repo, '--json', 'statusCheckRollup']
  Future<List<GhWorkflowRun>> runs(String repo);     // ['run', 'list', '-R', repo, '--limit', '5', '--json', 'status,conclusion,workflowName,displayTitle,url,createdAt']
  Future<List<GhIssue>> assignedIssues(); // ['search', 'issues', '--assignee=@me', '--state=open', '--limit', '20', '--json', 'number,title,url,repository,updatedAt']
  // a repo failing isGithubRepoName → ArgumentError before any call; a non-zero exit of every call but auth → GhCallFailed
}
final ghClientProvider = Provider<GhClient>((ref) => GhClient(runGhProcess));
```

- [ ] **Step 1: Write the failing tests:**
  - `gh_client_test.dart`, with a recording `GhRunner`:
    - every method's exact argument list;
    - `'no call ever carries a token flag'`: over all recorded calls, no `-t`, `--show-token` or `token`;
    - auth with three accounts, fed as stdout, gives `cm999club`, `3`, logged in;
    - auth with one stale account (exit 1, fed as stdout) still gives `cm999club`, logged in;
    - logged out (exit 1, fed as stderr) gives `installed: true, loggedIn: false`;
    - exit 127 gives `installed: false`;
    - the PR, issue and run fixtures parse, with `repo == 'cm999club/brainiac_plus'` (the `nameWithOwner`);
    - `summarizeChecks` over CheckRun success, failure and in-progress, StatusContext success, pending and error, and `[]`;
    - `isGithubWebUrl` accepts `https://github.com/o/r/pull/6` and rejects `http://github.com/x`, `https://github.com.evil.io/x`, `https://u:p@github.com/x` and `https://gist.github.com/x`;
    - `'a bad repo name never reaches gh'`;
    - `'a failing call says stderr's first line, never stdout'`.
  - `gh_process_test.dart`: real throwaway scripts in a temp dir, made executable through `Process.run('chmod', ['+x', path])`.
    - `'stdin is closed and the environment is set'`. The script is `#!/bin/sh`, then `if read x; then echo got; else echo eof; fi; echo "$GH_PROMPT_DISABLED"`. It prints `eof\n1`.
    - `'a hung process is killed at the timeout'`: a script `#!/bin/sh` with `exec sleep 30`, and a 300 ms timeout, returns exit 124 in under 5 s.
    - `'a missing executable is 127'`.
- [ ] **Step 2: Run and see FAIL.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run and see PASS** (`flutter test test/features/dashboard/github/`).
- [ ] **Step 5: Gates, then commit.**

```bash
git -C $WT add lib/features/dashboard/github/gh_client.dart test/features/dashboard/github/
git -C $WT commit -m "feat: a read-only gh client that never handles a token" -m "Argument lists only, stdin closed, prompts disabled, killed at 20 s; the active account comes from gh auth status even when another account's token went stale, and only https://github.com links pass." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 23: From a project to its GitHub repo

> **Done 2026-11-06 by the GitHub link**, in
> `lib/core/services/github/project_repo.dart`, with two changes:
> git runs with argument lists (`readProjectRepo`, `projectRepoGitProvider`),
> not through `projectGitQueueProvider`'s shell line, and
> `projectRepoProvider` gives a `ProjectRepo` (`isGitRoot`, `hasOrigin`,
> `repo`) instead of `String?` — the agent needs to know an `origin` exists
> on another host. `refreshProjects` invalidating it is still to do (Task 24).

**Branch:** `feat/board-23-project-repo`.

**Files:**
- Create: `lib/features/dashboard/github/project_repo.dart`
- Modify: `lib/features/dashboard/widgets/hud/projects_panel.dart` (`refreshProjects` also invalidates `projectRepoProvider`; `rescanProjects` does not).
- Test: `test/features/dashboard/github/project_repo_test.dart`

**Interfaces:**
- Consumes: `projectGitQueueProvider` (the card git queue), `shellQuote`, `isGithubRepoName`.
- Produces:

```dart
String? parseGithubRepo(String remote); // https://github.com/o/r(.git)?, https://<userinfo>@github.com/o/r → 'o/r';
                                        // git@github.com:o/r(.git)?, ssh://git@github.com/o/r(.git)? → 'o/r'; anything else → null
String projectRepoCommand(String path) =>
    'readlink -f -- ${shellQuote(path)}; timeout -k 1 5 git -C ${shellQuote(path)} rev-parse --show-toplevel; timeout -k 1 5 git -C ${shellQuote(path)} remote get-url origin';
String? parseProjectRepo(String output);
  // line 1 (the resolved folder) must equal line 2 (the git toplevel), both without a trailing '/';
  // the first later line that parses as a GitHub remote gives the repo; else null
final projectRepoProvider = FutureProvider.family<String?, String>((ref, path) async { ... });
  // parseProjectRepo(await ref.read(projectGitQueueProvider).run(projectRepoCommand(path))); any error → null; no file system call in the provider
```

- [ ] **Step 1: Write the failing tests:**
  - `'the command quotes the folder'`, with a path containing `'`, a space and `$(x)`;
  - `parseGithubRepo` over the five forms; `https://gitlab.com/o/r` gives null; `https://x-access-token:abc@github.com/o/r.git` gives `o/r`;
  - `'a project inside another repo has no repo'`: the lines are `/home/u/BrainiacPlus/agent_workspace/x`, then `/home/u/BrainiacPlus`, then a GitHub URL;
  - `'no origin, no repo'`: the two equal path lines, then `error: No such remote 'origin'`;
  - `'cached until «Rileggi», never started inside a read'`, the same shape as the size test, on `/x` with a recording runner.
- [ ] **Step 2: Run and see FAIL.**
- [ ] **Step 3: Implement.** The remote URL never leaves `parseGithubRepo`.
- [ ] **Step 4: Run and see PASS:** `flutter test test/features/dashboard/github/ test/features/dashboard/projects_panel_rescan_test.dart test/features/dashboard/board/`.
- [ ] **Step 5: Gates, then commit.**

```bash
git -C $WT add lib/features/dashboard/github/project_repo.dart lib/features/dashboard/widgets/hud/projects_panel.dart test/features/dashboard/github/project_repo_test.dart
git -C $WT commit -m "feat: a project's GitHub repo, only when the project is its own git root" -m "Projects living inside the BrainiacPlus repo would otherwise borrow its remote; the origin URL never leaves the parser, so a token in it is never kept or shown." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 24: The «GitHub» tile

**Branch:** `feat/board-24-github-tile`.

**Files:**
- Create:
  - `lib/features/dashboard/github/github_controller.dart`;
  - `lib/features/dashboard/board/tiles/github_tile.dart`.
- Modify:
  - `tile_registry.dart`: the `github` type;
  - `app_icons.dart`: `gitPullRequest = LucideIcons.gitPullRequest`;
  - `dashboard_fakes.dart`:
    - `boardOverrides` gains `...githubOverrides(status: GithubStatus.ghMissing)` and `githubAutoRefreshProvider.overrideWithValue(false)`;
    - add `List<Override> githubOverrides({GithubSnapshot? snapshot, GithubStatus status = GithubStatus.ready, String? errorLine})`. It sets a fixed `GithubState` whose `refresh` records, and a `githubLinkLauncherProvider` recorder.
  - `dashboard_png_test.dart`: scenarios `github-senza-gh`, `github-non-collegato` and `github-collegato`. The last uses a fake last project with a repo and runs.
  - `tile_registry_test.dart`: `'github': ('GitHub', '2×4', '2×3', '4×8')`;
  - `tile_matrix_test.dart`: the group `'github logged in'`.
- Test:
  - `test/features/dashboard/github/github_controller_test.dart`;
  - `test/features/dashboard/board/github_tile_test.dart`.

**Interfaces:**
- Consumes: Tasks 22 and 23, `lastProjectProvider`, `writeStringAtomic`, `extendedSettingsReadyProvider`, `extendedSettingsProvider`, `HeldSettingsStorage`.
- Produces:

```dart
TileType(id: 'github', label: 'GitHub', icon: AppIcons.gitPullRequest, defaultSpan: TileSpan(2, 4), minSpan: TileSpan(2, 3), maxSpan: TileSpan(4, 8), builder: (_, _) => const GithubTile())
class GithubSnapshot {
  const GithubSnapshot({required this.login, required this.accounts, this.reviewRequested = const [], this.myPrs = const [], this.issues = const [],
    this.projectName, this.projectRepo, this.projectRuns = const [], required this.fetchedAt});
  toJson/tryFromJson
}
bool githubLit(GithubSnapshot? s); // a review asked of you, a PR whose CI failed, or the last project's newest run (projectRuns.firstOrNull) failed
enum GithubStatus { idle, loading, ready, ghMissing, loggedOut, failed }
class GithubState { const GithubState({this.status = GithubStatus.idle, this.snapshot, this.errorLine}); }
class GithubCache { GithubCache(Future<File> Function() file); Future<GithubSnapshot?> load(); Future<void> save(GithubSnapshot s); } // github_cache.json; the Files rules
final githubCacheProvider = Provider<GithubCache>(...);
class GithubController extends StateNotifier<GithubState> {
  GithubController(Ref ref, {DateTime Function()? now});
  Future<void> get loaded;  // after the cache load, also when it fails
  Future<void> refresh();
    // awaits loaded; auth → (missing | logged out → stop) → reviewRequested → myOpenPrs → prChecks for the 5 most recently updated
    // → the last project's repo and runs → assignedIssues; one call at a time; a refresh already running is joined.
    // Only auth and the three searches fail the snapshot (failed + errorLine, cached snapshot kept); a prChecks that throws leaves
    // that PR at GhCi.none, and a runs or repo lookup that throws leaves projectRuns empty: the snapshot is still ready and saved.
}
final githubControllerProvider = StateNotifierProvider<GithubController, GithubState>(...);
final githubAutoRefreshProvider = Provider<bool>((ref) => true); // tests turn the timer off
class GithubTile extends ConsumerStatefulWidget { const GithubTile({super.key}); }
  // conditions: mounted, TickerMode on, the app not hidden/paused (AppLifecycleListener), settings ready, autonomy allowsScheduledWork.
  // It listens to extendedSettingsReadyProvider and the autonomy: whenever the conditions become true it awaits loaded,
  // refreshes when the cache is older than 10 minutes, and starts a 10-minute Timer.periodic; when they turn false it cancels the timer.
final githubLinkLauncherProvider = Provider<Future<void> Function(Uri)>((ref) => (uri) => launchUrl(uri, mode: LaunchMode.externalApplication));
Future<void> openGithubLink(WidgetRef ref, String url); // opens nothing unless isGithubWebUrl(url)
```

Copy, verbatim:

| State | Text | Action |
|---|---|---|
| head | «come cm999club» (the active login) | refresh icon, tooltip «Aggiorna» |
| more than one account | «per l'altro account: `gh auth switch` nel terminale» | — |
| `idle`, nothing cached | «Premi Aggiorna per leggere GitHub» (secondary) | «Aggiorna» |
| `loading`, nothing cached | «Leggo GitHub…» | — |
| `ghMissing` | «`gh` non è installato: installalo con `sudo apt install gh`, poi esegui `gh auth login` nel terminale» | «Copia comando» (copies `sudo apt install gh`) |
| `loggedOut` | «`gh` non è collegato: esegui `gh auth login` nel terminale» | «Copia comando» (copies `gh auth login`) |
| `failed` | «GitHub non risponde: <errorLine>» | «Riprova» |
| sections | «Da rivedere», «Le tue PR», «CI dell'ultimo progetto», «Issue assegnate», each with its count | — |
| empty section | «Nessuna PR da rivedere», «Nessuna PR aperta», «Nessuna issue assegnata» | — |
| PR row | «brainiac_plus #6 titolo» (the repo's part after '/') + chip «CI in corso» (`HudTheme.amber`) / «CI fallita» (`HudTheme.accentGlow`, the ember) / «CI passata» (`HudTheme.ok`), none for `GhCi.none` | tap: `openGithubLink` |
| last project | «<nome> · <workflow>: passata / fallita / in corso, <età>» | tap: `openGithubLink` |
| last project, no repo | «<nome> non ha un repo su GitHub» | — |
| last project, repo, no runs | «<nome> · nessuna CI su GitHub» | — |
| no last project | «Nessun progetto aperto di recente» | — |

- **Error and cache.** An error with a cached snapshot shows the snapshot under the error's text on one line.
- **Light.** The tile is lit when `githubLit` is true.

- [ ] **Step 1: Write the failing tests:**
  - `github_controller_test.dart`, with a scripted `GhRunner`:
    - the call order;
    - `'the pr view calls carry -R cm999club/brainiac_plus'`;
    - `prChecks` only for the 5 most recently updated PRs;
    - missing and logged out stop after `auth`;
    - a failed search keeps the cached snapshot and sets `failed` with stderr's first line;
    - `'one failing pr view leaves the others' CI and the lists intact'`;
    - two refreshes at once make one series of calls;
    - the cache round trip, and a resolver that throws;
    - `'a 5-minute-old cache that loads after the tile mounts makes no gh call'`;
    - `githubLit` cases, including `'a last project with no runs is not lit'`.
  - `github_tile_test.dart`:
    - one case per state row;
    - `'an error over a cached snapshot shows it under the one-line error'`;
    - `'«Copia comando» copies the command'`;
    - `'a non-GitHub link never opens'`: the recorder stays empty for `https://gist.github.com/x`;
    - `'before the settings load nothing calls gh; when they load at «Assistito», a 20-minute-old cache refreshes once'` (with `HeldSettingsStorage`);
    - `'no timer at «Solo su richiesta», and «Aggiorna» calls gh there'`;
    - `'a refresh every 10 minutes at «Assistito» while shown, none while covered by an opaque route'` (fake async, `githubAutoRefreshProvider` true, a counting runner);
    - `'a repo without runs says so'`.

  Then add the matrix group `'github logged in'`. It uses a 21-character login, 3 accounts, every section full, a «CI fallita» chip and the `failed` row over a cache, at the same sizes and with the same assertions as the news group. Update `tile_registry_test.dart` too.
- [ ] **Step 2: Run and see FAIL.**
- [ ] **Step 3: Implement.** The tile reads the controller with `select` where it can, and the sections scroll inside the tile.
- [ ] **Step 4: Run and see PASS:** `flutter test test/features/dashboard/`. Then render the PNGs into `$SCRATCH/board-png/task-24` and open three of them.
- [ ] **Step 5: Gates, then commit.**

```bash
git -C $WT add lib/features/dashboard/github/github_controller.dart lib/features/dashboard/board/tiles/github_tile.dart lib/features/dashboard/board/tile_registry.dart lib/core/theme/app_icons.dart test/features/dashboard/dashboard_fakes.dart test/features/dashboard/dashboard_png_test.dart test/features/dashboard/board/tile_registry_test.dart test/features/dashboard/board/tile_matrix_test.dart test/features/dashboard/github/github_controller_test.dart test/features/dashboard/board/github_tile_test.dart
git -C $WT commit -m "feat: the «GitHub» tile — reviews, your PRs with CI, the last project's CI, assigned issues" -m "Read-only through the active gh account, refreshed every 10 minutes while the board is on screen and the autonomy allows it; one failing PR lookup never hides the rest; lit when a review waits for you or a CI failed." -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 25: Live check and docs

**Branch:** `docs/board-phase2`.

- [ ] **Step 1: Live check, outside the gate.**
  - Write `test/live/board_live_check_test.dart` (`@Tags(['live'])`). It is skipped unless `BOARD_LIVE=1`; copy the shape of `test/live/research_live_check_test.dart`. It checks three things:
    1. `NewsSearch()` on `http://127.0.0.1:8888` for «Flutter» (it) gives dated items, none later than now + 5 minutes. This checks the naive-date-as-UTC reading.
    2. `GhClient(runGhProcess)`:
       - `auth()` gives the active login with `accounts ≥ 1`, and `myOpenPrs()` parses;
       - `prChecks` runs on a PR found with `gh search prs --author=@me --checks=success --json number,repository --limit 1`, and gives a `GhCi` other than `none`. Skip when there is none. This checks the rollup shape.
    3. Under the existing «Qwen idle» precondition (the research live check's), one real digest of the fetched items prints its parsed lines.
  - Run it once, at a free GPU: `BOARD_LIVE=1 flutter test test/live/board_live_check_test.dart`.
- [ ] **Step 2: Spec.** Write the rulings where they bite:
  - §6.6: the engines, the suspended engine, the 7 days, the conditions of the digest, «ultima occhiata» as seen keys;
  - §6.7: the repo rule, rete7, the `gh` runner, stale accounts, partial failures;
  - §4.3: rete7's mock line.

  Then add «## 11. Esito della fase 2» with what shipped and the live check's numbers.
- [ ] **Step 3: `.claude/CLAUDE.md` «Mappa».** The board's bullet (written with phase 1's docs) gains `news/` (SearXNG-only search, cache, gated digest, the scheduler's `news` group) and `github/` (`GhClient`, `projectRepoProvider`, controller).
- [ ] **Step 4: Commit.**

```bash
git -C $WT add test/live/board_live_check_test.dart docs/superpowers/specs/2026-10-26-dashboard-board-design.md .claude/CLAUDE.md
git -C $WT commit -m "docs: the board spec records phase 2 as built and checked live; CLAUDE.md maps news and github" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

## Debt this phase leaves (ask before fixing)

- `TaskSchedulerService` still prints with `debugPrint` on three old lines.
- `WebSearchService` swallows SearXNG errors, so research cannot tell «spento» from «nessun risultato» either.
- No shared «board visible» signal; the GitHub tile builds its own from `TickerMode` and the app lifecycle.
- `projectChangesProvider` on the project page still counts a parent repo's changes for a nested folder (final review, `03a033f1` fixed only the cards).
