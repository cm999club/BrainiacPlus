# Componenti di terzi · Third-party components

BrainiacPlus è open source, sotto Apache License 2.0 (vedi [LICENSE](LICENSE)). Usa componenti open source di terzi, ognuno sotto la sua licenza, elencati qui. Le licenze complete sono nei pacchetti stessi e, nell'app, in Impostazioni → Sistema → Informazioni → «Licenze open source».

BrainiacPlus is open source under the Apache License 2.0 (see [LICENSE](LICENSE)). It uses the third-party open source components listed here, each under its own licence. Full licence texts ship with each package and, in the app, under Settings → System → About → «Open source licences».

Elenco generato il 18/12/2026 da `pubspec.lock` e `gateway/go.mod`.

## Font

| Componente | Licenza |
|---|---|
| Inter (`assets/fonts/inter`) | SIL Open Font License 1.1 ([OFL.txt](assets/fonts/inter/OFL.txt)) |

## Marchi e loghi · Trademarks and logos

I loghi in `assets/images/model_logos`, `assets/images/engine_logos`, `assets/images/language_logos` e `assets/images/stack_logos` (modelli AI, servizi, linguaggi, stack) sono marchi dei rispettivi titolari: compaiono solo per indicare il modello, il servizio o il linguaggio in uso, senza implicare affiliazione o approvazione. Fonte e data di ciascuno sono nel codice (`model_maker.dart`, `service_logo.dart`, `stack_logo.dart`).

The logos in those folders are trademarks of their owners, shown only to identify the model, service or language in use; no affiliation or endorsement is implied.

I disegni di `stack_logos` vengono in gran parte da [Devicon](https://github.com/devicons/devicon) 2.18.0 (MIT, Copyright (c) 2015 konpa) e da [simple-icons](https://github.com/simple-icons/simple-icons) 16.42.0 (CC0 1.0). Gli altri dai repository dei loro progetti (Blood e WXT, MIT; marimo, Apache 2.0). Il testo della licenza MIT è quello riportato più sotto, col titolare di ognuno: konpa, Anomaly, Aaron per WXT, Umami Software per il segno di Umami.

Le icone in `assets/images/google_apps` sono marchi di Google LLC, file originali presi dai suoi server, non modificati e **fuori dalla licenza Apache 2.0** del progetto ([NOTICE](NOTICE)). Fonte e data di ciascuna sono in `lib/core/google/google_product.dart`.

The icons in `assets/images/google_apps` are trademarks of Google LLC, original unmodified files from its servers and **not covered by the project's Apache 2.0 licence**.

## Programmi esterni · External programs

Alcuni strumenti girano come programmi separati e non sono inclusi nel codice: per esempio Ollama, llama.cpp, ComfyUI, Heretic (AGPL-3.0), Sculta (GPL-3.0), Blender, n8n, OpenWA, SearXNG. Hanno le loro licenze; BrainiacPlus li avvia o li contatta soltanto.

## Skill «Cinematic scroll»

Il metodo della skill in `lib/core/project_recipes/cinematic_scroll.dart` (le dieci mosse e le regole di scena) è adattato da «Cinematic Scroll Websites» di MotionSites, https://github.com/Motionsites-AI/cinematic-scroll, commit `31a0f83`. Il motore dello scorrimento e la pagina di partenza sono di BrainiacPlus.

The method of that skill is adapted from MotionSites' work, under this licence; the scroll engine and the starting page are BrainiacPlus's own.

```
MIT License

Copyright (c) 2026 MotionSites

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Skill «Blood»

La guida che un progetto in Blood riceve (`lib/core/project_recipes/blood_files.dart`)
è accorciata dalla skill ufficiale del linguaggio
([anomalyco/blood](https://github.com/anomalyco/blood)), con licenza MIT:

```
MIT License

Copyright (c) 2026 Anomaly

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## App per iPhone e iPad

Nell'app: sezione «Su questo iPad» → «Licenze dei componenti» (`mobile/brainiacplus_ios/Resources/Licenze.txt`).

| Componente | Versione | Licenza |
|---|---|---|
| [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) | 3.32.3 | MIT |
| [mlx-swift](https://github.com/ml-explore/mlx-swift) (con MLX, MLX C, fmt, nlohmann/json, metal-cpp) | 0.32.3 | MIT; metal-cpp Apache-2.0 |
| [swift-numerics](https://github.com/apple/swift-numerics) | 1.x | Apache-2.0 |

I modelli Qwen3 (Apache-2.0) li scarica la persona, non sono nell'app.

## Pacchetti Dart e Flutter (198)

| Pacchetto | Versione | Licenza | Tipo |
|---|---|---|---|
| [_discoveryapis_commons](https://pub.dev/packages/_discoveryapis_commons) | 1.0.7 | BSD-3-Clause | indiretta |
| [_fe_analyzer_shared](https://pub.dev/packages/_fe_analyzer_shared) | 93.0.0 | BSD-3-Clause | indiretta |
| [adaptive_number](https://pub.dev/packages/adaptive_number) | 1.0.0 | BSD-3-Clause | indiretta |
| [analyzer](https://pub.dev/packages/analyzer) | 10.0.1 | BSD-3-Clause | indiretta |
| [app_links](https://pub.dev/packages/app_links) | 6.4.1 | Apache-2.0 | indiretta |
| [app_links_linux](https://pub.dev/packages/app_links_linux) | 1.0.3 | Apache-2.0 | indiretta |
| [app_links_platform_interface](https://pub.dev/packages/app_links_platform_interface) | 2.0.2 | Apache-2.0 | indiretta |
| [app_links_web](https://pub.dev/packages/app_links_web) | 1.0.4 | Apache-2.0 | indiretta |
| [args](https://pub.dev/packages/args) | 2.7.0 | BSD-3-Clause | diretta |
| [async](https://pub.dev/packages/async) | 2.13.0 | BSD-3-Clause | indiretta |
| [boolean_selector](https://pub.dev/packages/boolean_selector) | 2.1.2 | BSD-3-Clause | indiretta |
| [build](https://pub.dev/packages/build) | 4.0.4 | BSD-3-Clause | indiretta |
| [build_config](https://pub.dev/packages/build_config) | 1.2.0 | BSD-3-Clause | indiretta |
| [build_daemon](https://pub.dev/packages/build_daemon) | 4.1.1 | BSD-3-Clause | indiretta |
| [built_collection](https://pub.dev/packages/built_collection) | 5.1.1 | BSD-3-Clause | indiretta |
| [built_value](https://pub.dev/packages/built_value) | 8.12.3 | BSD-3-Clause | indiretta |
| [characters](https://pub.dev/packages/characters) | 1.4.1 | BSD-3-Clause | indiretta |
| [checked_yaml](https://pub.dev/packages/checked_yaml) | 2.0.4 | BSD-3-Clause | indiretta |
| [cli_util](https://pub.dev/packages/cli_util) | 0.6.0 | BSD-3-Clause | indiretta |
| [clock](https://pub.dev/packages/clock) | 1.1.3 | Apache-2.0 | indiretta |
| [code_assets](https://pub.dev/packages/code_assets) | 1.0.0 | BSD-3-Clause | indiretta |
| [code_builder](https://pub.dev/packages/code_builder) | 4.11.1 | BSD-3-Clause | indiretta |
| [collection](https://pub.dev/packages/collection) | 1.19.1 | BSD-3-Clause | indiretta |
| [convert](https://pub.dev/packages/convert) | 3.1.2 | BSD-3-Clause | indiretta |
| [cron](https://pub.dev/packages/cron) | 0.6.2 | BSD-3-Clause | diretta |
| [cross_file](https://pub.dev/packages/cross_file) | 0.3.5+2 | BSD-3-Clause | indiretta |
| [crypto](https://pub.dev/packages/crypto) | 3.0.7 | BSD-3-Clause | diretta |
| [csslib](https://pub.dev/packages/csslib) | 1.0.2 | BSD-3-Clause | indiretta |
| [cupertino_icons](https://pub.dev/packages/cupertino_icons) | 1.0.8 | MIT | diretta |
| [cupertino_ui](https://pub.dev/packages/cupertino_ui) | 1.1.6 | BSD-3-Clause | indiretta |
| [dart_jsonwebtoken](https://pub.dev/packages/dart_jsonwebtoken) | 3.3.1 | MIT | indiretta |
| [dart_mcp](https://pub.dev/packages/dart_mcp) | 0.5.2 | BSD-3-Clause | diretta |
| [dart_style](https://pub.dev/packages/dart_style) | 3.1.5 | BSD-3-Clause | indiretta |
| [dart_webrtc](https://pub.dev/packages/dart_webrtc) | 1.9.0 | MIT | indiretta |
| [dbus](https://pub.dev/packages/dbus) | 0.7.14 | MPL-2.0 | indiretta |
| [desktop_drop](https://pub.dev/packages/desktop_drop) | 0.8.4 | Apache-2.0 | diretta |
| [desktop_multi_window](https://pub.dev/packages/desktop_multi_window) | 0.2.1 | Apache-2.0 | diretta |
| [desktop_webview_window](https://pub.dev/packages/desktop_webview_window) | 0.4.3 | Apache-2.0 | diretta |
| [device_info_plus](https://pub.dev/packages/device_info_plus) | 10.1.2 | BSD-3-Clause | diretta |
| [device_info_plus_platform_interface](https://pub.dev/packages/device_info_plus_platform_interface) | 7.0.3 | BSD-3-Clause | indiretta |
| [dio](https://pub.dev/packages/dio) | 5.9.1 | MIT | diretta |
| [dio_web_adapter](https://pub.dev/packages/dio_web_adapter) | 2.1.1 | MIT | indiretta |
| [ed25519_edwards](https://pub.dev/packages/ed25519_edwards) | 0.3.1 | Apache-2.0 | indiretta |
| [equatable](https://pub.dev/packages/equatable) | 2.0.8 | MIT | indiretta |
| [fake_async](https://pub.dev/packages/fake_async) | 1.3.3 | Apache-2.0 | indiretta |
| [ffi](https://pub.dev/packages/ffi) | 2.2.0 | BSD-3-Clause | diretta |
| [file](https://pub.dev/packages/file) | 7.0.1 | BSD-3-Clause | indiretta |
| [file_picker](https://pub.dev/packages/file_picker) | 10.3.10 | MIT | diretta |
| [fixnum](https://pub.dev/packages/fixnum) | 1.1.1 | BSD-3-Clause | indiretta |
| [fl_chart](https://pub.dev/packages/fl_chart) | 0.66.2 | MIT | diretta |
| [flutter_animate](https://pub.dev/packages/flutter_animate) | 4.5.2 | BSD-3-Clause | diretta |
| [flutter_local_notifications](https://pub.dev/packages/flutter_local_notifications) | 18.0.1 | BSD-3-Clause | diretta |
| [flutter_local_notifications_linux](https://pub.dev/packages/flutter_local_notifications_linux) | 5.0.0 | BSD-3-Clause | indiretta |
| [flutter_local_notifications_platform_interface](https://pub.dev/packages/flutter_local_notifications_platform_interface) | 8.0.0 | BSD-3-Clause | indiretta |
| [flutter_plugin_android_lifecycle](https://pub.dev/packages/flutter_plugin_android_lifecycle) | 2.0.33 | BSD-3-Clause | indiretta |
| [flutter_riverpod](https://pub.dev/packages/flutter_riverpod) | 2.6.1 | MIT | diretta |
| [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage) | 9.2.4 | BSD-3-Clause | diretta |
| [flutter_secure_storage_linux](https://pub.dev/packages/flutter_secure_storage_linux) | 1.2.3 | BSD-3-Clause | indiretta |
| [flutter_secure_storage_macos](https://pub.dev/packages/flutter_secure_storage_macos) | 3.1.3 | BSD-3-Clause | indiretta |
| [flutter_secure_storage_platform_interface](https://pub.dev/packages/flutter_secure_storage_platform_interface) | 1.1.2 | BSD-3-Clause | indiretta |
| [flutter_secure_storage_web](https://pub.dev/packages/flutter_secure_storage_web) | 1.2.1 | BSD-3-Clause | indiretta |
| [flutter_secure_storage_windows](https://pub.dev/packages/flutter_secure_storage_windows) | 3.1.2 | BSD-3-Clause | indiretta |
| [flutter_shaders](https://pub.dev/packages/flutter_shaders) | 0.1.3 | BSD-3-Clause | indiretta |
| [flutter_speed_dial](https://pub.dev/packages/flutter_speed_dial) | 7.0.0 | MIT | diretta |
| [flutter_svg](https://pub.dev/packages/flutter_svg) | 2.4.0 | MIT | diretta |
| [flutter_webrtc](https://pub.dev/packages/flutter_webrtc) | 1.7.0 | MIT | diretta |
| [font_awesome_flutter](https://pub.dev/packages/font_awesome_flutter) | 11.0.0 | MIT | diretta |
| [functions_client](https://pub.dev/packages/functions_client) | 2.5.0 | MIT | indiretta |
| [glassmorphism_ui](https://pub.dev/packages/glassmorphism_ui) | 0.3.0 | MIT | diretta |
| [glob](https://pub.dev/packages/glob) | 2.1.3 | BSD-3-Clause | indiretta |
| [globbing](https://pub.dev/packages/globbing) | 1.0.0 | BSD-3-Clause | indiretta |
| [google_identity_services_web](https://pub.dev/packages/google_identity_services_web) | 0.3.3+1 | BSD-3-Clause | indiretta |
| [googleapis](https://pub.dev/packages/googleapis) | 13.2.0 | BSD-3-Clause | diretta |
| [googleapis_auth](https://pub.dev/packages/googleapis_auth) | 1.6.0 | BSD-3-Clause | diretta |
| [gotrue](https://pub.dev/packages/gotrue) | 2.18.0 | MIT | indiretta |
| [graphs](https://pub.dev/packages/graphs) | 2.3.2 | BSD-3-Clause | indiretta |
| [grpc](https://pub.dev/packages/grpc) | 4.1.0 | Apache-2.0 | diretta |
| [gtk](https://pub.dev/packages/gtk) | 2.1.0 | MPL-2.0 | indiretta |
| [hooks](https://pub.dev/packages/hooks) | 1.0.1 | BSD-3-Clause | indiretta |
| [html](https://pub.dev/packages/html) | 0.15.7 | MIT | diretta |
| [http](https://pub.dev/packages/http) | 1.6.0 | BSD-3-Clause | diretta |
| [http2](https://pub.dev/packages/http2) | 2.3.1 | BSD-3-Clause | indiretta |
| [http_multi_server](https://pub.dev/packages/http_multi_server) | 3.2.2 | BSD-3-Clause | indiretta |
| [http_parser](https://pub.dev/packages/http_parser) | 4.1.2 | BSD-3-Clause | indiretta |
| [intl](https://pub.dev/packages/intl) | 0.20.3 | BSD-3-Clause | diretta |
| [io](https://pub.dev/packages/io) | 1.0.5 | BSD-3-Clause | indiretta |
| [js](https://pub.dev/packages/js) | 0.6.7 | BSD-3-Clause | indiretta |
| [json_annotation](https://pub.dev/packages/json_annotation) | 4.10.0 | BSD-3-Clause | indiretta |
| [json_rpc_2](https://pub.dev/packages/json_rpc_2) | 4.1.0 | BSD-3-Clause | indiretta |
| [jwt_decode](https://pub.dev/packages/jwt_decode) | 0.3.1 | BSD-3-Clause | indiretta |
| [leak_tracker](https://pub.dev/packages/leak_tracker) | 11.0.2 | BSD-3-Clause | indiretta |
| [leak_tracker_flutter_testing](https://pub.dev/packages/leak_tracker_flutter_testing) | 3.0.10 | BSD-3-Clause | indiretta |
| [leak_tracker_testing](https://pub.dev/packages/leak_tracker_testing) | 3.0.2 | BSD-3-Clause | indiretta |
| [lints](https://pub.dev/packages/lints) | 6.1.0 | BSD-3-Clause | indiretta |
| [listen](https://pub.dev/packages/listen) | 1.0.1 | BSD-3-Clause | indiretta |
| [logger](https://pub.dev/packages/logger) | 2.6.2 | MIT | diretta |
| [logging](https://pub.dev/packages/logging) | 1.3.0 | BSD-3-Clause | indiretta |
| [lucide_icons_flutter](https://pub.dev/packages/lucide_icons_flutter) | 3.1.14+2 | MIT | diretta |
| [marionette_flutter](https://pub.dev/packages/marionette_flutter) | 0.7.0 | Apache-2.0 | diretta |
| [matcher](https://pub.dev/packages/matcher) | 0.12.20 | BSD-3-Clause | indiretta |
| [material_color_utilities](https://pub.dev/packages/material_color_utilities) | 0.13.0 | Apache-2.0 | indiretta |
| [material_ui](https://pub.dev/packages/material_ui) | 1.11.0 | BSD-3-Clause | diretta |
| [meta](https://pub.dev/packages/meta) | 1.19.0 | BSD-3-Clause | indiretta |
| [mime](https://pub.dev/packages/mime) | 2.0.0 | BSD-3-Clause | indiretta |
| [multicast_dns](https://pub.dev/packages/multicast_dns) | 0.3.3+1 | BSD-3-Clause | diretta |
| [native_toolchain_c](https://pub.dev/packages/native_toolchain_c) | 0.17.4 | BSD-3-Clause | indiretta |
| [objective_c](https://pub.dev/packages/objective_c) | 9.3.0 | BSD-3-Clause | indiretta |
| [package_config](https://pub.dev/packages/package_config) | 2.2.0 | BSD-3-Clause | indiretta |
| [path](https://pub.dev/packages/path) | 1.9.1 | BSD-3-Clause | diretta |
| [path_parsing](https://pub.dev/packages/path_parsing) | 1.1.0 | MIT | indiretta |
| [path_provider](https://pub.dev/packages/path_provider) | 2.1.5 | BSD-3-Clause | diretta |
| [path_provider_android](https://pub.dev/packages/path_provider_android) | 2.2.22 | BSD-3-Clause | indiretta |
| [path_provider_foundation](https://pub.dev/packages/path_provider_foundation) | 2.6.0 | BSD-3-Clause | indiretta |
| [path_provider_linux](https://pub.dev/packages/path_provider_linux) | 2.2.1 | BSD-3-Clause | indiretta |
| [path_provider_platform_interface](https://pub.dev/packages/path_provider_platform_interface) | 2.1.2 | BSD-3-Clause | indiretta |
| [path_provider_windows](https://pub.dev/packages/path_provider_windows) | 2.3.0 | BSD-3-Clause | indiretta |
| [petitparser](https://pub.dev/packages/petitparser) | 7.0.2 | MIT | indiretta |
| [platform](https://pub.dev/packages/platform) | 3.1.6 | BSD-3-Clause | indiretta |
| [platform_info](https://pub.dev/packages/platform_info) | 3.2.0 | WTFPL-2.0 | indiretta |
| [plugin_platform_interface](https://pub.dev/packages/plugin_platform_interface) | 2.1.8 | BSD-3-Clause | indiretta |
| [pointycastle](https://pub.dev/packages/pointycastle) | 4.0.0 | MIT | indiretta |
| [pool](https://pub.dev/packages/pool) | 1.5.2 | BSD-3-Clause | indiretta |
| [postgrest](https://pub.dev/packages/postgrest) | 2.6.0 | MIT | indiretta |
| [process_run](https://pub.dev/packages/process_run) | 1.3.0 | BSD-2-Clause | diretta |
| [protobuf](https://pub.dev/packages/protobuf) | 4.2.0 | BSD-3-Clause | indiretta |
| [pub_semver](https://pub.dev/packages/pub_semver) | 2.2.0 | BSD-3-Clause | indiretta |
| [pubspec_parse](https://pub.dev/packages/pubspec_parse) | 1.5.0 | BSD-3-Clause | indiretta |
| [quiver](https://pub.dev/packages/quiver) | 3.2.2 | Apache-2.0 | indiretta |
| [realtime_client](https://pub.dev/packages/realtime_client) | 2.7.0 | MIT | indiretta |
| [retry](https://pub.dev/packages/retry) | 3.1.2 | Apache-2.0 | indiretta |
| [riverpod](https://pub.dev/packages/riverpod) | 2.6.1 | MIT | indiretta |
| [rxdart](https://pub.dev/packages/rxdart) | 0.28.0 | Apache-2.0 | indiretta |
| [shared_preferences](https://pub.dev/packages/shared_preferences) | 2.5.4 | BSD-3-Clause | diretta |
| [shared_preferences_android](https://pub.dev/packages/shared_preferences_android) | 2.4.20 | BSD-3-Clause | indiretta |
| [shared_preferences_foundation](https://pub.dev/packages/shared_preferences_foundation) | 2.5.6 | BSD-3-Clause | indiretta |
| [shared_preferences_linux](https://pub.dev/packages/shared_preferences_linux) | 2.4.1 | BSD-3-Clause | indiretta |
| [shared_preferences_platform_interface](https://pub.dev/packages/shared_preferences_platform_interface) | 2.4.1 | BSD-3-Clause | indiretta |
| [shared_preferences_web](https://pub.dev/packages/shared_preferences_web) | 2.4.3 | BSD-3-Clause | indiretta |
| [shared_preferences_windows](https://pub.dev/packages/shared_preferences_windows) | 2.4.1 | BSD-3-Clause | indiretta |
| [shelf](https://pub.dev/packages/shelf) | 1.4.2 | BSD-3-Clause | indiretta |
| [shelf_web_socket](https://pub.dev/packages/shelf_web_socket) | 3.0.0 | BSD-3-Clause | indiretta |
| [source_gen](https://pub.dev/packages/source_gen) | 4.2.0 | BSD-3-Clause | indiretta |
| [source_span](https://pub.dev/packages/source_span) | 1.10.2 | BSD-3-Clause | indiretta |
| [sqflite](https://pub.dev/packages/sqflite) | 2.4.2 | BSD-2-Clause | diretta |
| [sqflite_android](https://pub.dev/packages/sqflite_android) | 2.4.2+2 | BSD-2-Clause | indiretta |
| [sqflite_common](https://pub.dev/packages/sqflite_common) | 2.5.6 | BSD-2-Clause | indiretta |
| [sqflite_common_ffi](https://pub.dev/packages/sqflite_common_ffi) | 2.4.0+2 | BSD-2-Clause | diretta |
| [sqflite_darwin](https://pub.dev/packages/sqflite_darwin) | 2.4.2 | BSD-2-Clause | indiretta |
| [sqflite_platform_interface](https://pub.dev/packages/sqflite_platform_interface) | 2.4.0 | BSD-2-Clause | indiretta |
| [sqlite3](https://pub.dev/packages/sqlite3) | 3.1.6 | MIT | indiretta |
| [stack_trace](https://pub.dev/packages/stack_trace) | 1.12.2 | BSD-3-Clause | indiretta |
| [state_notifier](https://pub.dev/packages/state_notifier) | 1.0.0 | MIT | indiretta |
| [storage_client](https://pub.dev/packages/storage_client) | 2.4.1 | MIT | indiretta |
| [stream_channel](https://pub.dev/packages/stream_channel) | 2.1.4 | BSD-3-Clause | indiretta |
| [stream_transform](https://pub.dev/packages/stream_transform) | 2.1.1 | BSD-3-Clause | indiretta |
| [string_scanner](https://pub.dev/packages/string_scanner) | 1.4.1 | BSD-3-Clause | indiretta |
| [supabase](https://pub.dev/packages/supabase) | 2.10.2 | MIT | indiretta |
| [supabase_flutter](https://pub.dev/packages/supabase_flutter) | 2.12.0 | MIT | diretta |
| [synchronized](https://pub.dev/packages/synchronized) | 3.4.0 | MIT | indiretta |
| [system_info2](https://pub.dev/packages/system_info2) | 4.1.0 | BSD-3-Clause | diretta |
| [term_glyph](https://pub.dev/packages/term_glyph) | 1.2.2 | BSD-3-Clause | indiretta |
| [test_api](https://pub.dev/packages/test_api) | 0.7.14 | BSD-3-Clause | indiretta |
| [timezone](https://pub.dev/packages/timezone) | 0.10.1 | BSD-2-Clause | indiretta |
| [typed_data](https://pub.dev/packages/typed_data) | 1.4.0 | BSD-3-Clause | indiretta |
| [universal_platform](https://pub.dev/packages/universal_platform) | 1.1.0 | MIT | indiretta |
| [url_launcher](https://pub.dev/packages/url_launcher) | 6.3.2 | BSD-3-Clause | diretta |
| [url_launcher_android](https://pub.dev/packages/url_launcher_android) | 6.3.28 | BSD-3-Clause | indiretta |
| [url_launcher_ios](https://pub.dev/packages/url_launcher_ios) | 6.4.1 | BSD-3-Clause | indiretta |
| [url_launcher_linux](https://pub.dev/packages/url_launcher_linux) | 3.2.2 | BSD-3-Clause | indiretta |
| [url_launcher_macos](https://pub.dev/packages/url_launcher_macos) | 3.2.5 | BSD-3-Clause | indiretta |
| [url_launcher_platform_interface](https://pub.dev/packages/url_launcher_platform_interface) | 2.3.2 | BSD-3-Clause | indiretta |
| [url_launcher_web](https://pub.dev/packages/url_launcher_web) | 2.4.2 | Apache-2.0 | indiretta |
| [url_launcher_windows](https://pub.dev/packages/url_launcher_windows) | 3.1.5 | BSD-3-Clause | indiretta |
| [vector_graphics](https://pub.dev/packages/vector_graphics) | 1.3.1 | BSD-3-Clause | indiretta |
| [vector_graphics_codec](https://pub.dev/packages/vector_graphics_codec) | 1.2.0 | BSD-3-Clause | indiretta |
| [vector_graphics_compiler](https://pub.dev/packages/vector_graphics_compiler) | 1.3.6 | BSD-3-Clause | indiretta |
| [vector_math](https://pub.dev/packages/vector_math) | 2.4.4 | BSD-3-Clause | indiretta |
| [vm_service](https://pub.dev/packages/vm_service) | 15.0.2 | BSD-3-Clause | indiretta |
| [watcher](https://pub.dev/packages/watcher) | 1.2.1 | BSD-3-Clause | indiretta |
| [web](https://pub.dev/packages/web) | 1.1.1 | BSD-3-Clause | indiretta |
| [web_socket](https://pub.dev/packages/web_socket) | 1.0.1 | BSD-3-Clause | indiretta |
| [web_socket_channel](https://pub.dev/packages/web_socket_channel) | 3.0.3 | BSD-3-Clause | indiretta |
| [webrtc_interface](https://pub.dev/packages/webrtc_interface) | 1.6.0 | MIT | indiretta |
| [webview_all](https://pub.dev/packages/webview_all) | 1.5.5 | MIT | diretta |
| [webview_all_android](https://pub.dev/packages/webview_all_android) | 1.5.5 | BSD-3-Clause | indiretta |
| [webview_all_linux](https://pub.dev/packages/webview_all_linux) | 1.5.5 | MIT | indiretta |
| [webview_all_ohos](https://pub.dev/packages/webview_all_ohos) | 1.5.5 | MIT | indiretta |
| [webview_all_web](https://pub.dev/packages/webview_all_web) | 1.5.5 | MIT | indiretta |
| [webview_all_windows](https://pub.dev/packages/webview_all_windows) | 1.5.5 | MIT | indiretta |
| [webview_all_wkwebview](https://pub.dev/packages/webview_all_wkwebview) | 1.5.5 | BSD-3-Clause | indiretta |
| [webview_platform_interface](https://pub.dev/packages/webview_platform_interface) | 1.5.5 | BSD-3-Clause | indiretta |
| [win32](https://pub.dev/packages/win32) | 5.15.0 | BSD-3-Clause | indiretta |
| [win32_registry](https://pub.dev/packages/win32_registry) | 1.1.5 | BSD-3-Clause | indiretta |
| [xdg_directories](https://pub.dev/packages/xdg_directories) | 1.1.0 | BSD-3-Clause | indiretta |
| [xml](https://pub.dev/packages/xml) | 6.6.1 | MIT | indiretta |
| [xterm](https://pub.dev/packages/xterm) | 3.5.0 | MIT | diretta |
| [yaml](https://pub.dev/packages/yaml) | 3.1.3 | MIT | indiretta |
| [yet_another_json_isolate](https://pub.dev/packages/yet_another_json_isolate) | 2.1.0 | MIT | indiretta |

## Moduli Go del gateway (29)

| Modulo | Versione | Licenza |
|---|---|---|
| github.com/modelcontextprotocol/go-sdk | v1.7.0 | Apache-2.0 + MIT |
| github.com/pion/webrtc/v4 | v4.2.29 | MIT |
| golang.org/x/sys | v0.41.0 | BSD-3-Clause |
| github.com/google/jsonschema-go | v0.4.3 | MIT |
| github.com/google/uuid | v1.6.0 | BSD-3-Clause |
| github.com/pion/datachannel | v1.6.4 | MIT |
| github.com/pion/dtls/v3 | v3.1.16 | MIT |
| github.com/pion/ice/v4 | v4.4.9 | MIT |
| github.com/pion/interceptor | v0.1.51 | MIT |
| github.com/pion/logging | v0.2.4 | MIT |
| github.com/pion/mdns/v2 | v2.2.2 | MIT |
| github.com/pion/randutil | v0.1.0 | MIT |
| github.com/pion/rtcp | v1.2.20 | MIT |
| github.com/pion/rtp | v1.10.6 | MIT |
| github.com/pion/sctp | v1.12.1 | MIT |
| github.com/pion/sdp/v3 | v3.0.20 | MIT |
| github.com/pion/srtp/v3 | v3.1.3 | MIT |
| github.com/pion/stun/v4 | v4.0.1 | MIT |
| github.com/pion/transport/v5 | v5.1.5 | MIT |
| github.com/pion/turn/v5 | v5.1.3 | MIT |
| github.com/segmentio/asm | v1.1.3 | MIT |
| github.com/segmentio/encoding | v0.5.4 | MIT |
| github.com/wlynxg/anet | v0.0.5 | BSD-3-Clause |
| github.com/yosida95/uritemplate/v3 | v3.0.2 | BSD-3-Clause |
| golang.org/x/crypto | v0.48.0 | BSD-3-Clause |
| golang.org/x/net | v0.50.0 | BSD-3-Clause |
| golang.org/x/oauth2 | v0.35.0 | BSD-3-Clause |
| golang.org/x/sync | v0.20.0 | BSD-3-Clause |
| golang.org/x/time | v0.15.0 | BSD-3-Clause |

## Altro · Other

- `relay/` (Worker Cloudflare) usa le dipendenze in `relay/package.json`, sotto le loro licenze.
- App iPhone (`mobile/brainiacplus_ios`): solo framework Apple e Swift Package Manager.
