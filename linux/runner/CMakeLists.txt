cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "control_center.cc"
  "shell_panel.cc"
  "browser_logins.cc"
  "frame_watchdog.cc"
  "network_state.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::APPINDICATOR)
# The web window's logins (browser_logins.cc): WebKit's cookie manager (the
# desktop_webview_window plugin already needs WebKitGTK 4.1), Chrome's key
# from the keyring, and libgcrypt to decrypt its cookies (libgcrypt comes
# with libsecret).
pkg_check_modules(WEBKIT REQUIRED IMPORTED_TARGET webkit2gtk-4.1)
pkg_check_modules(LIBSECRET REQUIRED IMPORTED_TARGET libsecret-1)
pkg_check_modules(LIBGCRYPT REQUIRED IMPORTED_TARGET libgcrypt)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::WEBKIT
  PkgConfig::LIBSECRET PkgConfig::LIBGCRYPT)
# frame_watchdog.cc talks to the X server itself; GTK's X11 backend already
# loads this library, and libgtk-3-dev brings its headers.
pkg_check_modules(X11 REQUIRED IMPORTED_TARGET x11)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::X11)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
