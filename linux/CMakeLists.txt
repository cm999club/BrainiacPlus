# Project-level configuration.
cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "brainiac_plus")
# The unique GTK application identifier for this application. See:
# https://wiki.gnome.org/HowDoI/ChooseApplicationID
# Deve combaciare con LinuxDesktopIntegration.applicationId (il launcher
# .desktop nel dock porta questo nome) e con l'id Android com.cm999club.*.
# Cambiarlo sposta la cartella dati XDG derivata dall'id: vedi
# migrate_legacy_data_dir in runner/my_application.cc.
set(APPLICATION_ID "com.cm999club.brainiac_plus")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(SET CMP0063 NEW)

# Load bundled libraries from the lib/ directory relative to the binary.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Root filesystem for cross-building.
if(FLUTTER_TARGET_PLATFORM_SYSROOT)
  set(CMAKE_SYSROOT ${FLUTTER_TARGET_PLATFORM_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH ${CMAKE_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
  set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
endif()

# Define build configuration options.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE "Debug" CACHE
    STRING "Flutter build mode" FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
    "Debug" "Profile" "Release")
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror -Wno-deprecated-literal-operator)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# System-level dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
pkg_check_modules(APPINDICATOR REQUIRED IMPORTED_TARGET ayatana-appindicator3-0.1)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the install-generated bundle's copy of the executable will launch
# correctly, since the resources must in the right relative locations. To avoid
# people trying to run the unbundled copy, put it in a subdirectory instead of
# the default top-level location.
set_target_properties(${BINARY_NAME}
  PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run"
)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# By default, "installing" just makes a relocatable bundle in the build
# directory.
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Start with a clean build bundle directory every time.
install(CODE "
  file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")
  " COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

# Icona della finestra/launcher — derivata da Brand.markBytes in
# lib/core/theme/brand.dart (vedi linux/assets/README per rigenerarla se
# il brand cambia). Accanto all'eseguibile: lib/core/services/
# linux_desktop_integration.dart calcola lo stesso percorso a runtime per
# scriverlo nel campo Icon= del file .desktop di autostart.
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/assets/icon.png"
  DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)

# L'estensione GNOME (linux/gnome-extension) viaggia nel bundle: la installa
# l'app da Impostazioni → Sistema → «ESTENSIONI»
# (lib/core/services/desktop/gnome_extension.dart legge questa cartella).
set(GNOME_EXTENSION_UUID "brainiacplus@cm999club.com")
install(FILES
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/metadata.json"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/extension.js"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/core.js"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/core_paint.js"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/core_panel.js"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/core-brain.png"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/core-idle.png"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/core-greet.png"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/core-think.png"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/core-divine.png"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/hands.js"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/agent_marks.js"
  "${CMAKE_CURRENT_SOURCE_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}/stylesheet.css"
  "${CMAKE_CURRENT_SOURCE_DIR}/assets/icon.png"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}/gnome-extension/${GNOME_EXTENSION_UUID}"
  COMPONENT Runtime)

# Il lettore dell'accessibilità delle finestre per lo strumento `computer`
# (spec 2026-12-16-core-companion-design): un processo a parte, così una
# app bloccata non ferma né l'app né la shell.
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/hands/brainiac_atspi.py"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}/hands"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  install(FILES "${bundled_library}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endforeach(bundled_library)

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/linux/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Il gateway Go (gateway/, spec 2026-11-22-go-gateway) va in libexec/, dove
# lo cerca gatewayBinaryPath (lib/core/gateway/gateway_process.dart).
# GOTOOLCHAIN=local: nessun toolchain scaricato durante la build.
# Serve il Go della riga `go` di gateway/go.mod (letta qui sotto, mai copiata).
# Un Go assente o più vecchio non rompe le build
# di sviluppo: avviso e app senza gateway. Una release senza gateway non deve
# nascere: lì è un errore.
# La voce in cache si butta prima: un Go vecchio trovato una volta non resta
# attaccato alle build seguenti (find_program lo riutilizzerebbe).
# Il minimo è la riga `go` di gateway/go.mod: una copia a mano si
# scosterebbe alla prima `go get` che alza la versione.
file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/../gateway/go.mod" GATEWAY_GO_MOD_LINE
  REGEX "^go [0-9.]+")
string(REGEX MATCH "^go ([0-9]+\\.[0-9]+(\\.[0-9]+)?)" GATEWAY_GO_MOD_MATCH
  "${GATEWAY_GO_MOD_LINE}")
set(GATEWAY_MIN_GO "${CMAKE_MATCH_1}")
unset(GO_EXECUTABLE CACHE)
find_program(GO_EXECUTABLE go)
set(GATEWAY_SKIP_REASON "")
if(GATEWAY_MIN_GO STREQUAL "")
  set(GATEWAY_SKIP_REASON
    "gateway/go.mod non ha una riga go leggibile: build senza brainiac-gateway")
elseif(NOT GO_EXECUTABLE)
  set(GATEWAY_SKIP_REASON "Go non trovato: build senza brainiac-gateway")
else()
  execute_process(
    COMMAND ${CMAKE_COMMAND} -E env GOTOOLCHAIN=local ${GO_EXECUTABLE} env GOVERSION
    OUTPUT_VARIABLE GO_VERSION_RAW
    RESULT_VARIABLE GO_VERSION_RESULT
    OUTPUT_STRIP_TRAILING_WHITESPACE
    ERROR_QUIET)
  # "go1.27.4" -> "1.27.4"; "go1.27rc1" -> "1.27".
  string(REGEX MATCH "^go([0-9]+\\.[0-9]+(\\.[0-9]+)?)" GO_VERSION_MATCH "${GO_VERSION_RAW}")
  set(GO_VERSION "${CMAKE_MATCH_1}")
  if(NOT GO_VERSION_RESULT EQUAL 0 OR GO_VERSION_MATCH STREQUAL "")
    set(GATEWAY_SKIP_REASON
      "Go non utilizzabile (${GO_EXECUTABLE}): build senza brainiac-gateway")
  elseif(GO_VERSION VERSION_LESS "${GATEWAY_MIN_GO}")
    set(GATEWAY_SKIP_REASON
      "Go ${GO_VERSION} è più vecchio della ${GATEWAY_MIN_GO}: build senza brainiac-gateway")
  endif()
endif()

if(GATEWAY_SKIP_REASON)
  if(CMAKE_BUILD_TYPE MATCHES "Release")
    message(FATAL_ERROR "${GATEWAY_SKIP_REASON} (una release la richiede)")
  else()
    # Flutter mostra solo le righe con "warning:" o "error:": senza il prefisso
    # il motivo del salto resterebbe nascosto.
    message(WARNING "warning: ${GATEWAY_SKIP_REASON}")
    # Flutter filtra solo l'uscita del passo di build, non quella della
    # configurazione: lo stesso avviso esce anche da qui.
    add_custom_target(gateway_skipped_notice ALL
      COMMAND ${CMAKE_COMMAND} -E echo "warning: ${GATEWAY_SKIP_REASON}"
      VERBATIM)
  endif()
else()
  set(GATEWAY_BINARY "${CMAKE_BINARY_DIR}/gateway/brainiac-gateway")
  # Flutter mostra solo le righe con "error:": un go build fallito ne stampa
  # una, il resto dell'uscita di Go resta sopra.
  add_custom_target(brainiac_gateway ALL
    COMMAND sh -c "\"$@\" || { echo 'error: go build failed, see above'; exit 1; }" sh
      ${CMAKE_COMMAND} -E env GOTOOLCHAIN=local
      ${GO_EXECUTABLE} build -trimpath -ldflags "-s -w"
      -o "${GATEWAY_BINARY}" ./cmd/brainiac-gateway
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/../gateway"
    COMMENT "Building brainiac-gateway"
    VERBATIM)
  install(PROGRAMS "${GATEWAY_BINARY}"
    DESTINATION "${CMAKE_INSTALL_PREFIX}/libexec"
    COMPONENT Runtime)
endif()

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()
