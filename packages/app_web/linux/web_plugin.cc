// SPDX-License-Identifier: AGPL-3.0-or-later
#include "include/app_web/web_plugin.h"

#include <dlfcn.h>

#include <string>

// Hands everything to web_engine.cc, which is opened with the first question.
namespace {

using Handle = void (*)(FlMethodChannel*, FlView*, FlMethodCall*);

FlPluginRegistrar* registrar;
Handle handle;
bool is_missing;

Handle open_engine() {
  Dl_info self;
  if (!dladdr(reinterpret_cast<void*>(&open_engine), &self)) return nullptr;
  g_autofree char* folder = g_path_get_dirname(self.dli_fname);
  g_autofree char* path = g_build_filename(folder, "libapp_web_engine.so", nullptr);
  void* library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  return library ? reinterpret_cast<Handle>(dlsym(library, "app_web_handle")) : nullptr;
}

void on_call(FlMethodChannel* channel, FlMethodCall* call, gpointer) {
  if (!handle && !is_missing) {
    handle = open_engine();
    is_missing = !handle;
  }
  FlView* view = fl_plugin_registrar_get_view(registrar);
  if (handle && view) return handle(channel, view, call);
  // Null as the answer to "look" says that there is no engine.
  fl_method_call_respond_success(call, nullptr, nullptr);
}

}  // namespace

void web_plugin_register_with_registrar(FlPluginRegistrar* to) {
  registrar = FL_PLUGIN_REGISTRAR(g_object_ref(to));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel =
      fl_method_channel_new(fl_plugin_registrar_get_messenger(to), "app/web", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, on_call, nullptr, nullptr);
}
