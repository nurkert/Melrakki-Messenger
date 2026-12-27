# SPDX-License-Identifier: AGPL-3.0-or-later
cmake_minimum_required(VERSION 3.13)
project(app_web LANGUAGES CXX)
find_package(PkgConfig REQUIRED)
pkg_check_modules(WEBKIT REQUIRED IMPORTED_TARGET webkit2gtk-4.1>=2.42)

add_library(app_web_plugin SHARED web_plugin.cc)
apply_standard_settings(app_web_plugin)
target_compile_features(app_web_plugin PRIVATE cxx_std_17)
set_target_properties(app_web_plugin PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(app_web_plugin PRIVATE FLUTTER_PLUGIN_IMPL)
target_include_directories(app_web_plugin INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(app_web_plugin PRIVATE flutter PkgConfig::GTK ${CMAKE_DL_LIBS})

# By itself, because it needs WebKitGTK. The plugin opens it with the first page,
# so the app also starts without that, and as fast as before.
add_library(app_web_engine MODULE web_engine.cc)
apply_standard_settings(app_web_engine)
target_compile_features(app_web_engine PRIVATE cxx_std_17)
set_target_properties(app_web_engine PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_link_libraries(app_web_engine PRIVATE flutter PkgConfig::GTK PkgConfig::WEBKIT)
add_dependencies(app_web_plugin app_web_engine)
set(app_web_bundled_libraries "$<TARGET_FILE:app_web_engine>" PARENT_SCOPE)
