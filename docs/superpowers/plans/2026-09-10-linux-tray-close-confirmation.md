# Tray icon Linux + conferma di chiusura — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** La X della finestra smette di terminare il processo — mostra una scelta (minimizza nella tray / esci davvero), e una tray icon nativa dà un modo di tornare o uscire quando è nascosta.

**Architecture:** Lato nativo (GTK + AppIndicator in `linux/runner/`) intercetta `delete-event` e invoca un MethodChannel Dart (`closeRequested`); Flutter mostra un dialogo con lo stile già in uso per le altre conferme dell'app e richiama il canale con la scelta (`hideToTray` / `quit`). L'app diventa a istanza singola perché la finestra può restare nascosta senza terminare il processo.

**Tech Stack:** GTK3 + `libayatana-appindicator3` (nativo, C), `flutter_linux` MethodChannel, Riverpod (Dart).

**Spec:** [docs/superpowers/specs/2026-09-10-linux-tray-close-confirmation-design.md](../specs/2026-09-10-linux-tray-close-confirmation-design.md)

## Global Constraints

- Solo Linux — nessun equivalente Windows/macOS in questo piano.
- Nessuna nuova dipendenza `pubspec.yaml` (è locked): tutto il lato nativo è C/CMake, il lato Dart usa `MethodChannel` già disponibile in `flutter/services.dart`.
- La conferma di chiusura è **sempre chiesta** — nessuna persistenza "non chiedere più".
- Menu tray minimale: solo «Mostra finestra» e «Esci», nessuno stato duplicato.
- Richiede `libayatana-appindicator3-dev` installato sul sistema prima di compilare (Task 1) — **serve l'ok esplicito dell'utente per il comando `sudo apt install`, chiedilo in chat prima di eseguirlo, non best-effort silenzioso.**

---

### Task 1: Libreria di sistema + dipendenza CMake

**Files:**
- Modify: `linux/CMakeLists.txt`
- Modify: `linux/runner/CMakeLists.txt`

**Interfaces:**
- Produces: target `PkgConfig::APPINDICATOR` linkabile da `runner/CMakeLists.txt`, disponibile per Task 2.

- [x] **Step 1: Verificare/installare la libreria di sviluppo**

Chiedere conferma in chat prima di eseguire (comando con sudo, azione di sistema):

```bash
pkg-config --exists ayatana-appindicator3-0.1 && echo "già presente" || echo "manca"
```

Se manca, con l'ok esplicito dell'utente:

```bash
sudo apt install libayatana-appindicator3-dev
```

Verificare che sia stata installata:

```bash
pkg-config --exists ayatana-appindicator3-0.1 && echo OK
```

Expected: `OK`

- [x] **Step 2: Aggiungere il pkg-config check nel CMakeLists.txt di primo livello**

In `linux/CMakeLists.txt`, subito dopo il blocco esistente:

```cmake
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
```

aggiungere:

```cmake
pkg_check_modules(APPINDICATOR REQUIRED IMPORTED_TARGET ayatana-appindicator3-0.1)
```

- [x] **Step 3: Linkare la libreria nel target del runner**

In `linux/runner/CMakeLists.txt`, dopo la riga esistente:

```cmake
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
```

aggiungere:

```cmake
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::APPINDICATOR)
```

- [x] **Step 4: Verificare che CMake configuri senza errori**

```bash
flutter build linux --debug
```

Expected: build OK (nessun cambiamento di comportamento ancora — questo task collega solo la libreria, `my_application.cc` non la usa finché non arriva il Task 2). Se `flutter build` non rilancia CMake da zero (cache), forzare con:

```bash
rm -rf build/linux
flutter build linux --debug
```

- [x] **Step 5: Commit**

```bash
git add linux/CMakeLists.txt linux/runner/CMakeLists.txt
git commit -m "build(linux): collega libayatana-appindicator3 al runner"
```

---

### Task 2: Finestra unica, canale, e intercetto della chiusura

**Files:**
- Modify: `linux/runner/my_application.cc`

**Interfaces:**
- Consumes: `PkgConfig::APPINDICATOR` (Task 1).
- Produces: canale `FlMethodChannel* self->window_channel` sul nome `"brainiac/window"`, metodi Dart→nativo `hideToTray` e `quit` gestiti; metodo nativo→Dart `closeRequested` invocato su `delete-event`. Campo `GtkWindow* self->window` sempre valorizzato dopo la prima `activate`. Funzione `get_bundle_dir()` (nuova, restituisce `gchar*` da liberare con `g_free`, o `nullptr`) — Task 3 la userà per l'indicatore.

Questo task NON tocca ancora la tray icon (Task 3): solo istanza singola, canale, e il dialogo che a questo punto — senza tray — bloccherebbe la chiusura senza un modo di riaprirla. Per questo il Task 2 collega `delete-event` SOLO se `self->indicator` esiste; fino al Task 3, `self->indicator` è sempre `nullptr` e la X si comporta come oggi (la costruzione è verificabile a build, il comportamento visibile arriva completo solo a fine Task 3 — normale per codice nativo che non è testabile a pezzi separati con l'infrastruttura di test esistente).

- [x] **Step 1: Aggiungere i campi alla struct e l'include**

In `linux/runner/my_application.cc`, sostituire l'include esistente:

```cpp
#include <unistd.h>
```

con:

```cpp
#include <unistd.h>
#include <libayatana-appindicator/app-indicator.h>
```

Sostituire la struct:

```cpp
struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};
```

con:

```cpp
struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_channel;
  AppIndicator* indicator;
};
```

- [x] **Step 2: Estrarre la risoluzione della cartella del bundle**

Sostituire la funzione `set_window_icon_from_bundle` esistente (quella che fa `readlink("/proc/self/exe", ...)` al suo interno) con due funzioni: una che risolve la cartella, una che carica l'icona da quella cartella già nota — la stessa cartella servirà anche all'indicatore nel Task 3, senza duplicare la readlink.

```cpp
// Percorso della cartella del bundle installato (dove vive icon.png accanto
// all'eseguibile) — vedi linux/CMakeLists.txt. /proc/self/exe è l'unico modo
// affidabile di trovarla indipendentemente da dove l'app è stata lanciata,
// lo stesso errore già fatto una volta con agent_workspace/il DB delle
// automazioni. Il chiamante libera il risultato con g_free; null se non
// risolvibile (mai un crash per questo — solo l'icona/la tray non compaiono).
static gchar* get_bundle_dir() {
  char exe_path[4096];
  ssize_t len = readlink("/proc/self/exe", exe_path, sizeof(exe_path) - 1);
  if (len == -1) {
    g_warning("Could not resolve /proc/self/exe for the bundle directory");
    return nullptr;
  }
  exe_path[len] = '\0';
  return g_path_get_dirname(exe_path);
}

static void set_window_icon_from_bundle(GtkWindow* window,
                                         const gchar* bundle_dir) {
  if (bundle_dir == nullptr) return;
  g_autofree gchar* icon_path =
      g_build_filename(bundle_dir, "icon.png", nullptr);
  g_autoptr(GError) error = nullptr;
  if (!gtk_window_set_icon_from_file(window, icon_path, &error)) {
    g_warning("Could not load window icon from %s: %s", icon_path,
              error ? error->message : "unknown error");
  }
}
```

- [x] **Step 3: Aggiungere l'handler dei metodi Dart→nativo**

Subito dopo le due funzioni del passo precedente, aggiungere:

```cpp
// hideToTray/quit: la RISPOSTA alla scelta che l'utente fa nel dialogo
// Flutter mostrato dopo closeRequested (vedi window_delete_event_cb più
// sotto) — due chiamate separate sullo stesso canale, non il valore di
// ritorno di closeRequested stessa (closeRequested è fire-and-forget: la
// UI che decide vive in Dart, non nel nativo).
static void window_channel_method_call_cb(FlMethodChannel* channel,
                                           FlMethodCall* method_call,
                                           gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(GError) error = nullptr;

  if (g_strcmp0(method, "hideToTray") == 0) {
    gtk_widget_hide(GTK_WIDGET(self->window));
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    if (!fl_method_call_respond(method_call, response, &error)) {
      g_warning("Failed to respond to hideToTray: %s", error->message);
    }
  } else if (g_strcmp0(method, "quit") == 0) {
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    // Rispondere PRIMA di uscire: g_application_quit può smontare il
    // canale prima che la risposta parta, e Dart resterebbe in attesa.
    if (!fl_method_call_respond(method_call, response, &error)) {
      g_warning("Failed to respond to quit: %s", error->message);
    }
    g_application_quit(G_APPLICATION(self));
  } else {
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(method_call, response, nullptr);
  }
}

// delete-event è sincrono (GTK vuole TRUE/FALSE subito): blocca sempre la
// chiusura di default e lascia che sia Dart, in modo asincrono, a
// richiamare hideToTray o quit sullo stesso canale — vedi la spec, sezione
// «Gestione errori», per cosa succede se quella risposta non arriva mai
// (il servizio Flutter chiama direttamente quit, non lascia la finestra
// bloccata senza risposta).
static gboolean window_delete_event_cb(GtkWidget* widget, GdkEvent* event,
                                        gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->indicator == nullptr || self->window_channel == nullptr) {
    // Nessuna tray (libreria assente a runtime o canale non pronto): una
    // finestra nascosta e irraggiungibile sarebbe una trappola, non una
    // funzione opzionale. Si torna al comportamento di sempre.
    return FALSE;
  }
  fl_method_channel_invoke_method(self->window_channel, "closeRequested",
                                   nullptr, nullptr, nullptr, nullptr);
  return TRUE;
}
```

- [x] **Step 4: Rendere l'app a istanza singola e creare/collegare canale + finestra**

Sostituire l'inizio di `my_application_activate` (dalla dichiarazione di `self` fino a — incluso — `gtk_window_set_default_size(window, 1280, 720);`):

```cpp
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
```

con:

```cpp
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  if (self->window != nullptr) {
    // Riattivazione (es. l'utente rilancia dal launcher mentre la finestra
    // è nascosta in tray): la si mostra, non se ne crea una seconda — due
    // istanze litigherebbero per lo stesso microfono.
    gtk_window_present(self->window);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  g_signal_connect(window, "delete-event",
                    G_CALLBACK(window_delete_event_cb), self);
```

(il resto del corpo — header bar, `gtk_window_set_default_size`, ecc. — resta invariato subito dopo).

Poi sostituire la riga esistente:

```cpp
  gtk_window_set_default_size(window, 1280, 720);
  set_window_icon_from_bundle(window);
```

con:

```cpp
  gtk_window_set_default_size(window, 1280, 720);
  g_autofree gchar* bundle_dir = get_bundle_dir();
  set_window_icon_from_bundle(window, bundle_dir);
```

Infine, dopo la riga esistente `FlView* view = fl_view_new(project);` e prima di `GdkRGBA background_color;`, aggiungere la creazione del canale (subito dopo la view, che è quando l'engine esiste):

```cpp
  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(messenger, "brainiac/window",
                                                FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->window_channel, window_channel_method_call_cb, self, nullptr);
```

- [x] **Step 5: Liberare canale e indicatore nel dispose**

Sostituire:

```cpp
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}
```

con:

```cpp
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->window_channel);
  g_clear_object(&self->indicator);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}
```

- [x] **Step 6: Istanza singola — togliere il flag NON_UNIQUE**

Sostituire in `my_application_new()`:

```cpp
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
```

con:

```cpp
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     nullptr));
```

(omettere del tutto la proprietà "flags": il default di `GApplication` è `G_APPLICATION_FLAGS_NONE`, che è l'istanza-singola voluta — non serve passarlo esplicitamente).

- [x] **Step 7: Build**

```bash
flutter build linux --debug
```

Expected: build pulita (compilazione con `-Wall -Werror`, vedi `linux/CMakeLists.txt` — un warning qualunque è un errore, non ignorarlo). `self->indicator` è sempre `nullptr` a questo punto (Task 3 non ancora fatto): `window_delete_event_cb` ritorna sempre `FALSE`, quindi la X chiude come oggi — comportamento verificabile ma non ancora quello finale, va bene così.

- [x] **Step 8: Commit**

```bash
git add linux/runner/my_application.cc
git commit -m "feat(linux): istanza singola + canale brainiac/window (intercetto in attesa della tray)"
```

---

### Task 3: Tray icon e menu

**Files:**
- Modify: `linux/runner/my_application.cc`

**Interfaces:**
- Consumes: `get_bundle_dir()`, `self->window`, `self->indicator` (Task 2).
- Produces: `self->indicator` valorizzato — da qui in poi `window_delete_event_cb` (Task 2) intercetta davvero la X.

- [x] **Step 1: Aggiungere la funzione che crea l'indicatore**

Dopo `set_window_icon_from_bundle` (e prima di `window_channel_method_call_cb`), aggiungere:

```cpp
// "icon" (senza estensione, senza percorso) + set_icon_theme_path: GTK
// cerca <bundle_dir>/icon.png anche senza le sottocartelle di un tema
// hicolor vero — pattern comune per un'icona bundled singola. Se
// bundle_dir è null (get_bundle_dir fallita), l'indicatore comunque nasce
// ma senza un'icona valida: cosmetico, non blocca la funzione.
static void create_tray_indicator(MyApplication* self,
                                   const gchar* bundle_dir) {
  self->indicator = app_indicator_new(
      APPLICATION_ID, "icon", APP_INDICATOR_CATEGORY_APPLICATION_STATUS);
  if (bundle_dir != nullptr) {
    app_indicator_set_icon_theme_path(self->indicator, bundle_dir);
    app_indicator_set_icon_full(self->indicator, "icon", "BrainiacPlus");
  }
  app_indicator_set_status(self->indicator, APP_INDICATOR_STATUS_ACTIVE);
  app_indicator_set_title(self->indicator, "BrainiacPlus");

  GtkWidget* menu = gtk_menu_new();

  GtkWidget* show_item = gtk_menu_item_new_with_label("Mostra finestra");
  g_signal_connect_swapped(show_item, "activate",
                            G_CALLBACK(gtk_window_present), self->window);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), show_item);

  // Esci dalla tray non chiede conferma: è già un'azione esplicita, non
  // ambigua come la X (vedi la spec).
  GtkWidget* quit_item = gtk_menu_item_new_with_label("Esci");
  g_signal_connect_swapped(quit_item, "activate", G_CALLBACK(g_application_quit),
                            G_APPLICATION(self));
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), quit_item);

  gtk_widget_show_all(menu);
  app_indicator_set_menu(self->indicator, GTK_MENU(menu));
}
```

- [x] **Step 2: Chiamarla da `my_application_activate`**

Subito dopo la riga (aggiunta nel Task 2):

```cpp
  set_window_icon_from_bundle(window, bundle_dir);
```

aggiungere:

```cpp
  create_tray_indicator(self, bundle_dir);
```

- [x] **Step 3: Build**

```bash
flutter build linux --debug
```

Expected: build pulita. Se il compilatore non trova `app_indicator_new`/i tipi `AppIndicator*`: verificare che l'include del Task 2 Step 1 sia `<libayatana-appindicator/app-indicator.h>` esatto (il pacchetto `libayatana-appindicator3-dev` installa l'header lì) e che `pkg-config --cflags ayatana-appindicator3-0.1` restituisca un percorso che lo contiene:

```bash
pkg-config --cflags ayatana-appindicator3-0.1
```

- [x] **Step 4: Verifica manuale end-to-end (nessuna automazione possibile per il lato nativo)**

```bash
pkill -x brainiac_plus 2>/dev/null
rm -f ~/.local/share/brainiac_plus/errors.log
./build/linux/x64/debug/bundle/brainiac_plus &
sleep 3
```

Verificare a mano:
1. L'icona nella tray/area di notifica compare (se l'estensione AppIndicator della sessione GNOME non è abilitata, l'icona può non essere visibile pur essendo creata correttamente — annotarlo se succede, non è un difetto del codice).
2. Click sulla X della finestra → appare il dialogo Flutter con «Minimizza nella tray» e «Esci davvero».
3. «Minimizza nella tray» → la finestra sparisce, il processo resta vivo:
   ```bash
   pgrep -x brainiac_plus && echo "vivo, come deve essere"
   ```
4. Rilanciare `./build/linux/x64/debug/bundle/brainiac_plus` una seconda volta → NON deve comparire un secondo processo, la finestra nascosta deve tornare in primo piano:
   ```bash
   pgrep -x brainiac_plus | wc -l   # deve restare 1
   ```
5. Click sulla X di nuovo → «Esci davvero» → il processo termina per davvero:
   ```bash
   sleep 1 && pgrep -x brainiac_plus || echo "terminato, come deve essere"
   ```
6. `~/.local/share/brainiac_plus/errors.log` resta vuoto per tutto il giro.

```bash
pkill -x brainiac_plus 2>/dev/null
```

- [x] **Step 5: Commit**

```bash
git add linux/runner/my_application.cc
git commit -m "feat(linux): tray icon nativa — mostra finestra + esci"
```

---

### Task 4: Servizio Flutter — dialogo di conferma

**Files:**
- Create: `lib/core/services/linux_window_lifecycle_service.dart`
- Test: `test/core/services/linux_window_lifecycle_service_test.dart`

**Interfaces:**
- Consumes: `scaffoldMessengerKey` da `lib/core/services/notification_service.dart` (già esportato, usato da `confirmPackageActionDialog`).
- Produces: `class LinuxWindowLifecycleService` con costruttore `LinuxWindowLifecycleService({MethodChannel? channel})` e metodo `void start()` — Task 5 lo userà.

- [x] **Step 1: Scrivere il test che fallisce — closeRequested con dialogo disponibile, «Minimizza» richiama hideToTray**

Creare `test/core/services/linux_window_lifecycle_service_test.dart`:

Il pattern di mock qui sotto (`tester.binding.defaultBinaryMessenger.setMockMethodCallHandler`) è quello già verificato in questo repo — vedi `test/core/debug/error_overlay_test.dart` («Copia» mette negli appunti), che lo usa su `SystemChannels.platform` con la stessa identica API.

```dart
import 'package:brainiac_plus/core/services/linux_window_lifecycle_service.dart';
import 'package:brainiac_plus/core/services/notification_service.dart'
    show scaffoldMessengerKey;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('brainiac/window');

  Future<void> pumpAppWithScaffoldMessenger(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: scaffoldMessengerKey,
        home: const Scaffold(body: SizedBox()),
      ),
    );
    await tester.pump();
  }

  // Simula la chiamata che il lato nativo farebbe su closeRequested —
  // l'unico modo di innescare l'handler che service.start() registra,
  // senza toccare davvero GTK.
  Future<void> simulateCloseRequested(WidgetTester tester) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('closeRequested')),
        (data) {},
      );

  testWidgets(
    'closeRequested mostra il dialogo; «Minimizza» richiama hideToTray',
    (tester) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      final service = LinuxWindowLifecycleService(channel: channel);
      await pumpAppWithScaffoldMessenger(tester);
      service.start();

      await simulateCloseRequested(tester);
      await tester.pumpAndSettle();

      expect(find.text('Minimizza nella tray'), findsOneWidget);
      expect(find.text('Esci davvero'), findsOneWidget);

      await tester.tap(find.text('Minimizza nella tray'));
      await tester.pumpAndSettle();

      expect(calls, ['hideToTray']);
    },
  );

  testWidgets('«Esci davvero» richiama quit', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final service = LinuxWindowLifecycleService(channel: channel);
    await pumpAppWithScaffoldMessenger(tester);
    service.start();

    await simulateCloseRequested(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Esci davvero'));
    await tester.pumpAndSettle();

    expect(calls, ['quit']);
  });

  testWidgets(
    'senza un context disponibile (nessuna UI a cui chiedere), chiama '
    'quit direttamente invece di restare bloccato senza risposta',
    (tester) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      // Nessun pumpWidget: scaffoldMessengerKey.currentContext è null.
      final service = LinuxWindowLifecycleService(channel: channel);
      service.start();

      await simulateCloseRequested(tester);

      expect(calls, ['quit']);
    },
  );
}
```

- [x] **Step 2: Eseguire il test e verificare che fallisca**

```bash
flutter test test/core/services/linux_window_lifecycle_service_test.dart
```

Expected: FAIL — `linux_window_lifecycle_service.dart` non esiste ancora.

- [x] **Step 3: Scrivere l'implementazione minima**

Creare `lib/core/services/linux_window_lifecycle_service.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'notification_service.dart' show scaffoldMessengerKey;

/// Risponde a `closeRequested` (invocato dal lato nativo quando l'utente
/// clicca la X — vedi linux/runner/my_application.cc) mostrando la scelta
/// invece di lasciare che il processo termini in silenzio: «Minimizza
/// nella tray» o «Esci davvero», sempre chiesta, mai una spunta "non
/// chiedere più" (deciso nello spec).
///
/// Se non c'è un context a cui chiedere (nessuna finestra Flutter ancora
/// montata), non lascia la finestra nativa bloccata senza risposta —
/// `delete-event` è sincrono lato GTK e aspetta comunque una risposta
/// asincrona su questo stesso canale: si richiama `quit` direttamente,
/// lo stesso comportamento che avrebbe una X in un'app Linux qualunque.
class LinuxWindowLifecycleService {
  final MethodChannel _channel;

  LinuxWindowLifecycleService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('brainiac/window');

  void start() {
    _channel.setMethodCallHandler(_handle);
  }

  Future<void> _handle(MethodCall call) async {
    if (call.method != 'closeRequested') return;

    final context = scaffoldMessengerKey.currentContext;
    if (context == null) {
      await _channel.invokeMethod('quit');
      return;
    }

    final hide = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Chiudere BrainiacPlus?'),
        content: const Text(
          'L\'ascolto e le automazioni continuano solo se resta in '
          'esecuzione, anche nascosta.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Esci davvero'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Minimizza nella tray'),
          ),
        ],
      ),
    );

    await _channel.invokeMethod(hide == true ? 'hideToTray' : 'quit');
  }
}
```

- [x] **Step 4: Eseguire il test e verificare che passi**

```bash
flutter test test/core/services/linux_window_lifecycle_service_test.dart
```

Expected: PASS — 3/3.

- [x] **Step 5: Analyzer e formato**

```bash
flutter analyze lib/core/services/linux_window_lifecycle_service.dart test/core/services/linux_window_lifecycle_service_test.dart
dart format lib/core/services/linux_window_lifecycle_service.dart test/core/services/linux_window_lifecycle_service_test.dart
```

Expected: nessun problema, nessuna modifica dal format (o applicarla e rilanciare i test).

- [x] **Step 6: Commit**

```bash
git add lib/core/services/linux_window_lifecycle_service.dart test/core/services/linux_window_lifecycle_service_test.dart
git commit -m "feat(linux): servizio di conferma alla chiusura, il dialogo"
```

---

### Task 5: Wiring — eager-init dalla shell

**Files:**
- Create: `lib/core/providers/linux_window_lifecycle_provider.dart`
- Test: `test/core/providers/linux_window_lifecycle_provider_test.dart`
- Modify: `lib/features/dashboard/dashboard_screen.dart`

**Interfaces:**
- Consumes: `LinuxWindowLifecycleService` (Task 4).
- Produces: `linuxWindowLifecycleServiceProvider` (`Provider<LinuxWindowLifecycleService>`), `linuxWindowLifecycleStartProvider` (`Provider<void>`) — watchato da `DashboardScreen`, stesso schema di `linuxAutostartSyncProvider` e `ambientListeningSyncProvider`.

- [x] **Step 1: Scrivere il test che fallisce**

Creare `test/core/providers/linux_window_lifecycle_provider_test.dart`:

```dart
import 'package:brainiac_plus/core/providers/linux_window_lifecycle_provider.dart';
import 'package:brainiac_plus/core/services/linux_window_lifecycle_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// LinuxWindowLifecycleService espone un solo membro pubblico (start()) — i
// suoi campi/metodi privati vivono nella libreria del servizio vero e non
// fanno parte del contratto di `implements` per un'altra libreria come
// questa: bastano da implementare, nessun noSuchMethod di riempimento.
class _RecordingService implements LinuxWindowLifecycleService {
  bool started = false;

  @override
  void start() {
    started = true;
  }
}

void main() {
  test('linuxWindowLifecycleStartProvider chiama start() una volta letto', () {
    final service = _RecordingService();
    final container = ProviderContainer(
      overrides: [
        linuxWindowLifecycleServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    expect(service.started, isFalse);
    container.read(linuxWindowLifecycleStartProvider);
    expect(service.started, isTrue);
  });
}
```

- [x] **Step 2: Eseguire il test e verificare che fallisca**

```bash
flutter test test/core/providers/linux_window_lifecycle_provider_test.dart
```

Expected: FAIL — il file del provider non esiste ancora.

- [x] **Step 3: Scrivere l'implementazione minima**

Creare `lib/core/providers/linux_window_lifecycle_provider.dart`:

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/linux_window_lifecycle_service.dart';

final linuxWindowLifecycleServiceProvider =
    Provider<LinuxWindowLifecycleService>(
      (ref) => LinuxWindowLifecycleService(),
    );

/// Eager-init: stesso schema di ambientListeningSyncProvider e
/// linuxAutostartSyncProvider — tenuto vivo dalla shell (DashboardScreen),
/// registra l'handler del canale una volta all'avvio dell'app.
///
/// A differenza di linuxAutostartSyncProvider, qui non serve una guardia
/// FLUTTER_TEST: registrare un handler su un MethodChannel non tocca mai
/// il filesystem né alcuno stato persistente, e in un widget test nessun
/// messaggio nativo reale arriva su questo canale a meno che il test non
/// lo simuli esplicitamente (vedi linux_window_lifecycle_service_test.dart).
final linuxWindowLifecycleStartProvider = Provider<void>((ref) {
  ref.read(linuxWindowLifecycleServiceProvider).start();
});
```

- [x] **Step 4: Eseguire il test e verificare che passi**

```bash
flutter test test/core/providers/linux_window_lifecycle_provider_test.dart
```

Expected: PASS.

- [x] **Step 5: Wiring da DashboardScreen**

In `lib/features/dashboard/dashboard_screen.dart`, aggiungere l'import (accanto agli altri import di `core/providers/`):

```dart
import '../../core/providers/linux_window_lifecycle_provider.dart';
```

e subito dopo la riga esistente (aggiunta in WAKE-A):

```dart
    ref.watch(linuxAutostartSyncProvider);
```

aggiungere:

```dart
    // Registra l'handler di brainiac/window una volta all'avvio — la
    // shell è l'unico widget vivo su tutte le schede.
    ref.watch(linuxWindowLifecycleStartProvider);
```

- [x] **Step 6: Analyzer, formato, test del file modificato**

```bash
flutter analyze lib/core/providers/linux_window_lifecycle_provider.dart lib/features/dashboard/dashboard_screen.dart test/core/providers/linux_window_lifecycle_provider_test.dart
dart format lib/core/providers/linux_window_lifecycle_provider.dart test/core/providers/linux_window_lifecycle_provider_test.dart
```

Expected: nessun problema.

- [x] **Step 7: Commit**

```bash
git add lib/core/providers/linux_window_lifecycle_provider.dart lib/features/dashboard/dashboard_screen.dart test/core/providers/linux_window_lifecycle_provider_test.dart
git commit -m "feat(linux): collega il servizio di chiusura alla shell"
```

---

### Task 6: Gate finali e verifica end-to-end reale

**Files:** nessuno nuovo — solo verifica.

- [x] **Step 1: Formato su tutto il repo**

```bash
dart format --output=none --set-exit-if-changed lib/ test/
```

Expected: nessun file da formattare (se sì, `dart format <file>` e rilanciare).

- [x] **Step 2: Analyzer su tutto il repo**

```bash
flutter analyze lib/ test/
```

Expected: `No issues found!`

- [x] **Step 3: Suite di test completa**

```bash
flutter test
```

Expected: tutti verdi (nessuna regressione sul resto dell'app).

- [x] **Step 4: Build finale**

```bash
flutter build linux --debug
```

Expected: OK.

- [x] **Step 5: Riverifica manuale end-to-end come nel Task 3 Step 4**, questa volta con la build finale (`flutter test`/gli altri task potrebbero aver toccato altro codice nel frattempo):

```bash
pkill -x brainiac_plus 2>/dev/null
rm -f ~/.local/share/brainiac_plus/errors.log
./build/linux/x64/debug/bundle/brainiac_plus &
sleep 3
```

Ripetere i controlli 1-6 del Task 3 Step 4. Poi:

```bash
pkill -x brainiac_plus 2>/dev/null
```

- [x] **Step 6: Rigenerare il knowledge graph**

```bash
graphify update .
git add graphify-out/
```

- [x] **Step 7: Commit finale (se il graph è cambiato) e push**

```bash
git commit -m "chore(graphify): rigenera il knowledge graph dopo tray+chiusura"
```

Poi, nel checkout base (`/home/utente/BrainiacPlus`, non il worktree): fast-forward `main` al branch del worktree e `git push origin main` — stesso schema già usato per WAKE-A.

---

## Self-Review

**Copertura spec:** Tray nativa (Task 1+3) ✓. `delete-event` intercettato solo con indicatore pronto (Task 2 Step 3) ✓. Dialogo Flutter stile `confirmPackageActionDialog` (Task 4) ✓. `hideToTray`/`quit` sul canale (Task 2 Step 3, Task 4) ✓. Istanza singola (Task 2 Step 4, Step 6) ✓. Tray «Esci» senza conferma (Task 3 Step 1) ✓. Gestione errori — indicatore assente → X normale (Task 2 Step 3); dialogo senza context → quit diretto (Task 4 Step 1, terzo test) ✓. Testing Dart via `TestDefaultBinaryMessengerBinding` (Task 4) ✓, nativo via verifica manuale (Task 3 Step 4, Task 6 Step 5) ✓. Fuori scope (persistenza scelta, stato ascolto nel menu) — nessun task li implementa, corretto per omissione.

**Scansione placeholder:** nessun TBD/TODO; ogni step di codice ha il codice reale, non una descrizione.

**Coerenza dei tipi:** `LinuxWindowLifecycleService({MethodChannel? channel})` (Task 4) usato identico in `linuxWindowLifecycleServiceProvider` (Task 5, senza argomenti → usa il default) e nel test (Task 4, con canale esplicito). Nome del canale `"brainiac/window"` identico in nativo (Task 2 Step 4) e Dart (Task 4, default del costruttore). Nomi dei metodi (`closeRequested`, `hideToTray`, `quit`) identici su entrambi i lati in tutti i task che li citano.
