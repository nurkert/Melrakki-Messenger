// SPDX-License-Identifier: AGPL-3.0-or-later
#include <flutter_linux/flutter_linux.h>
#include <webkit2/webkit2.h>

#include <map>
#include <set>
#include <string>
#include <utility>

// Hands the calls of lib/src/system_engine.dart to WebKitGTK. Decides nothing:
// whatever wants to open is asked for there, and without a yes it is refused.
namespace {

struct Visit {
  int64_t id;
  FlMethodChannel* channel;
  WebKitWebContext* context;
  WebKitWebView* view;
  GtkOverlay* overlay;
  FlView* flutter;
  GdkRectangle place{0, 0, 1, 1};
  // Of the two lower corners.
  double radius = 0;
  GdkRGBA around{};
  std::set<std::string> headers;
  // Until then the address is that of a page that is not there yet.
  bool is_between = false;
  // Of a page that failed. WebKitGTK goes on naming it although it never came.
  std::string never_came;
  int cookies_left = 0;
  FlMethodCall* opening = nullptr;
};

std::map<int64_t, Visit*> visits;

// Whether the engine can lock its processes for pages into its sandbox. Where
// the system forbids that, asking for it ends the whole app: see look.
bool has_sandbox = false;

FlValue* values_of(int64_t id) {
  FlValue* values = fl_value_new_map();
  fl_value_set_string_take(values, "id", fl_value_new_int(id));
  return values;
}

void tell(Visit* visit, const char* method, const char* name = nullptr, FlValue* value = nullptr) {
  g_autoptr(FlValue) values = values_of(visit->id);
  if (name) fl_value_set_string_take(values, name, value);
  fl_method_channel_invoke_method(visit->channel, method, values, nullptr, nullptr, nullptr);
}

FlValue* text(const char* value) { return fl_value_new_string(value ? value : ""); }

void tell_address(Visit* visit) {
  const char* address = webkit_web_view_get_uri(visit->view);
  if (!visit->is_between && address && visit->never_came != address) tell(visit, "address", "address", text(address));
}

const char* string_in(FlValue* values, const char* name) {
  FlValue* value = fl_value_lookup_string(values, name);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_STRING ? fl_value_get_string(value) : nullptr;
}

bool is_true(FlValue* values, const char* name) {
  FlValue* value = fl_value_lookup_string(values, name);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(value);
}

double number_in(FlValue* values, const char* name) {
  FlValue* value = fl_value_lookup_string(values, name);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT ? fl_value_get_float(value) : 0;
}

// The cookie manager looks into its context even while it goes itself, and an
// open question holds the manager, but not the context. Were the context gone by
// then, the app would end, or turn in a circle forever. So whoever asks holds the
// context too, and lets go only when the question is gone: not in its answer, but
// after it, from the main loop.
WebKitWebContext* hold(Visit* visit) { return WEBKIT_WEB_CONTEXT(g_object_ref(visit->context)); }

void let_go(WebKitWebContext* context) {
  g_idle_add_full(G_PRIORITY_DEFAULT, [](gpointer) -> gboolean { return G_SOURCE_REMOVE; }, context, g_object_unref);
}

void answer(FlMethodCall* call, FlValue* value) { fl_method_call_respond_success(call, value, nullptr); }

// What wants to open.

gboolean on_response(Visit* visit, WebKitResponsePolicyDecision* decision) {
  WebKitURIResponse* response = webkit_response_policy_decision_get_response(decision);
  SoupMessageHeaders* headers = webkit_uri_response_get_http_headers(response);
  g_autofree char* disposition = nullptr;
  bool is_file = headers && soup_message_headers_get_content_disposition(headers, &disposition, nullptr) &&
                 g_ascii_strcasecmp(disposition, "attachment") == 0;
  if (!is_file && webkit_response_policy_decision_is_mime_type_supported(decision)) {
    webkit_policy_decision_use(WEBKIT_POLICY_DECISION(decision));
  } else {
    webkit_policy_decision_ignore(WEBKIT_POLICY_DECISION(decision));
    // An error without a page, such as that of a proxy.
    if (!is_file && webkit_uri_response_get_status_code(response) >= 400 &&
        webkit_response_policy_decision_is_main_frame_main_resource(decision))
      tell(visit, "problem", "value", text("unreachable"));
    else
      tell(visit, "download", "address", text(webkit_uri_response_get_uri(response)));
  }
  return TRUE;
}

gboolean on_decide(WebKitWebView*, WebKitPolicyDecision* decision, WebKitPolicyDecisionType type, gpointer data) {
  auto* visit = static_cast<Visit*>(data);
  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) return on_response(visit, WEBKIT_RESPONSE_POLICY_DECISION(decision));
  const char* address = webkit_uri_request_get_uri(webkit_navigation_action_get_request(
      webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(decision))));
  if (type != WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) {
    webkit_policy_decision_ignore(decision);
    tell(visit, "window", "address", text(address));
    return TRUE;
  }
  g_autoptr(FlValue) values = values_of(visit->id);
  fl_value_set_string_take(values, "address", text(address));
  // WebKitGTK does not say whether it is a frame, and neither do we. Only a frame begins empty.
  const bool is_frame = address && g_str_has_prefix(address, "about:");
  fl_value_set_string_take(values, "frame", is_frame ? fl_value_new_bool(TRUE) : fl_value_new_null());
  fl_method_channel_invoke_method(
      visit->channel, "ask", values, nullptr,
      [](GObject* channel, GAsyncResult* result, gpointer data) {
        g_autoptr(WebKitPolicyDecision) decision = WEBKIT_POLICY_DECISION(data);
        g_autoptr(FlMethodResponse) response =
            fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(channel), result, nullptr);
        FlValue* may = response && FL_IS_METHOD_SUCCESS_RESPONSE(response)
                           ? fl_method_success_response_get_result(FL_METHOD_SUCCESS_RESPONSE(response))
                           : nullptr;
        if (may && fl_value_get_type(may) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(may)) {
          webkit_policy_decision_use(decision);
        } else {
          webkit_policy_decision_ignore(decision);
        }
      },
      g_object_ref(decision));
  return TRUE;
}

GtkWidget* on_create(WebKitWebView*, WebKitNavigationAction* action, gpointer data) {
  tell(static_cast<Visit*>(data), "window", "address",
       text(webkit_uri_request_get_uri(webkit_navigation_action_get_request(action))));
  return nullptr;
}

gboolean on_permission(WebKitWebView*, WebKitPermissionRequest* request, gpointer) {
  webkit_permission_request_deny(request);
  return TRUE;
}

// No password for a whole site: WebKitGTK would offer to keep it.
gboolean on_authenticate(WebKitWebView*, WebKitAuthenticationRequest* request, gpointer) {
  webkit_authentication_request_cancel(request);
  return TRUE;
}

// The page gets no file of this computer.
gboolean on_choose_file(WebKitWebView*, WebKitFileChooserRequest* request, gpointer data) {
  webkit_file_chooser_request_cancel(request);
  tell(static_cast<Visit*>(data), "file");
  return TRUE;
}

// Without this it could cover the address, or open the window for printing.
gboolean on_refuse() { return TRUE; }

// Only what is for text: no download, no window.
gboolean on_menu(WebKitWebView*, WebKitContextMenu* menu, GdkEvent*, WebKitHitTestResult*, gpointer) {
  static const std::set<WebKitContextMenuAction> kept = {
      WEBKIT_CONTEXT_MENU_ACTION_COPY,          WEBKIT_CONTEXT_MENU_ACTION_CUT,
      WEBKIT_CONTEXT_MENU_ACTION_PASTE,         WEBKIT_CONTEXT_MENU_ACTION_PASTE_AS_PLAIN_TEXT,
      WEBKIT_CONTEXT_MENU_ACTION_DELETE,        WEBKIT_CONTEXT_MENU_ACTION_SELECT_ALL,
      WEBKIT_CONTEXT_MENU_ACTION_INPUT_METHODS, WEBKIT_CONTEXT_MENU_ACTION_UNICODE};
  g_autoptr(GList) items = g_list_copy(webkit_context_menu_get_items(menu));
  for (GList* i = items; i; i = i->next) {
    auto* item = WEBKIT_CONTEXT_MENU_ITEM(i->data);
    if (!kept.count(webkit_context_menu_item_get_stock_action(item))) webkit_context_menu_remove(menu, item);
  }
  return webkit_context_menu_get_n_items(menu) == 0;
}

// What happens.

// The engine is white until a page has drawn something, in the dark too. So what
// lies below is seen until then.
void show_page(Visit* visit) { gtk_widget_set_opacity(GTK_WIDGET(visit->view), 1); }

// Paints the two lower corners in the colour around the page. The engine draws
// with GL and past every border that GTK sets, so nothing can cut it.
gboolean on_drawn(GtkWidget* view, cairo_t* cairo, gpointer data) {
  auto* visit = static_cast<Visit*>(data);
  double r = visit->radius, width = gtk_widget_get_allocated_width(view), height = gtk_widget_get_allocated_height(view);
  if (r <= 0) return FALSE;
  gdk_cairo_set_source_rgba(cairo, &visit->around);
  cairo_move_to(cairo, 0, height);
  cairo_arc(cairo, r, height - r, r, G_PI_2, G_PI);
  cairo_close_path(cairo);
  cairo_move_to(cairo, width, height);
  cairo_arc(cairo, width - r, height - r, r, 0, G_PI_2);
  cairo_close_path(cairo);
  cairo_fill(cairo);
  return FALSE;
}

// For the pages, and with them for what else GTK would draw in this app.
void set_dark(bool is_dark) {
  g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", is_dark, nullptr);
}

void on_load(WebKitWebView*, WebKitLoadEvent event, gpointer data) {
  auto* visit = static_cast<Visit*>(data);
  switch (event) {
    case WEBKIT_LOAD_STARTED:
      visit->is_between = true;
      tell(visit, "loading", "value", fl_value_new_bool(true));
      break;
    case WEBKIT_LOAD_REDIRECTED: break;
    case WEBKIT_LOAD_COMMITTED:
      visit->is_between = false;
      visit->never_came.clear();
      tell_address(visit);
      // Long enough for a page to draw something, also if a part never comes.
      g_timeout_add(
          1000,
          [](gpointer data) -> gboolean {
            auto found = visits.find(GPOINTER_TO_INT(data));
            if (found != visits.end()) show_page(found->second);
            return G_SOURCE_REMOVE;
          },
          GINT_TO_POINTER(static_cast<int>(visit->id)));
      break;
    case WEBKIT_LOAD_FINISHED: {
      // Also after a failure, and then there is no new document.
      bool is_there = !visit->is_between;
      const char* address = webkit_web_view_get_uri(visit->view);
      if (!is_there) visit->never_came = address ? address : "";
      visit->is_between = false;
      tell(visit, "loading", "value", fl_value_new_bool(false));
      if (is_there) {
        show_page(visit);
        tell(visit, "loaded");
      }
      break;
    }
  }
}

gboolean on_failed(WebKitWebView*, WebKitLoadEvent event, char*, GError* error, gpointer data) {
  // Cancelled, or refused by us, is no failure. TRUE keeps the page as it is.
  if (event != WEBKIT_LOAD_COMMITTED && !g_error_matches(error, WEBKIT_NETWORK_ERROR, WEBKIT_NETWORK_ERROR_CANCELLED) &&
      error->domain != WEBKIT_POLICY_ERROR)
    tell(static_cast<Visit*>(data), "problem", "value", text("unreachable"));
  return TRUE;
}

gboolean on_certificate(WebKitWebView*, char*, GTlsCertificate*, GTlsCertificateFlags, gpointer data) {
  tell(static_cast<Visit*>(data), "problem", "value", text("notSecure"));
  return TRUE;
}

void on_crash(WebKitWebView*, WebKitWebProcessTerminationReason reason, gpointer data) {
  if (reason != WEBKIT_WEB_PROCESS_TERMINATED_BY_API)
    tell(static_cast<Visit*>(data), "problem", "value", text("crashed"));
}

void on_sent(WebKitWebResource*, WebKitURIRequest* request, WebKitURIResponse*, gpointer data) {
  // A request can outlast the visit.
  auto found = visits.find(GPOINTER_TO_INT(data));
  SoupMessageHeaders* headers = webkit_uri_request_get_http_headers(request);
  if (found == visits.end() || !headers) return;
  g_autoptr(FlValue) wanted = fl_value_new_map();
  for (const std::string& name : found->second->headers) {
    const char* value = soup_message_headers_get_list(headers, name.c_str());
    if (value) fl_value_set_string_take(wanted, name.c_str(), fl_value_new_string(value));
  }
  if (fl_value_get_length(wanted) == 0) return;
  g_autoptr(FlValue) values = values_of(found->first);
  fl_value_set_string_take(values, "address", text(webkit_uri_request_get_uri(request)));
  fl_value_set_string(values, "headers", wanted);
  fl_method_channel_invoke_method(found->second->channel, "request", values, nullptr, nullptr, nullptr);
}

void on_resource(WebKitWebView*, WebKitWebResource* resource, WebKitURIRequest*, gpointer data) {
  auto* visit = static_cast<Visit*>(data);
  if (!visit->headers.empty())
    g_signal_connect(resource, "sent-request", G_CALLBACK(on_sent), GINT_TO_POINTER(static_cast<int>(visit->id)));
}

gboolean on_key(GtkWidget*, GdkEventKey* event, gpointer data) {
  if (event->keyval != GDK_KEY_Escape) return FALSE;
  auto* visit = static_cast<Visit*>(data);
  // First the app chooses who gets the keyboard, and only then Flutter gets it.
  // Otherwise that may give it to what had it last, which is the page.
  g_autoptr(FlValue) values = values_of(visit->id);
  fl_method_channel_invoke_method(
      visit->channel, "leave", values, nullptr,
      [](GObject*, GAsyncResult*, gpointer data) {
        auto found = visits.find(GPOINTER_TO_INT(data));
        if (found != visits.end()) gtk_widget_grab_focus(GTK_WIDGET(found->second->flutter));
      },
      GINT_TO_POINTER(static_cast<int>(visit->id)));
  return TRUE;
}

gboolean on_position(GtkOverlay*, GtkWidget* widget, GdkRectangle* place, gpointer data) {
  auto* visit = static_cast<Visit*>(data);
  if (widget != GTK_WIDGET(visit->view)) return FALSE;
  *place = visit->place;
  return TRUE;
}

// The calls.

void open_done(Visit* visit) {
  g_autoptr(FlValue) agent = text(webkit_settings_get_user_agent(webkit_web_view_get_settings(visit->view)));
  answer(visit->opening, agent);
  g_clear_object(&visit->opening);
}

struct Given {
  int64_t id;
  WebKitWebContext* context;
};

void add_cookies(Visit* visit, FlValue* list) {
  WebKitCookieManager* manager = webkit_web_context_get_cookie_manager(visit->context);
  webkit_cookie_manager_set_accept_policy(manager, WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY);
  size_t count = list && fl_value_get_type(list) == FL_VALUE_TYPE_LIST ? fl_value_get_length(list) : 0;
  visit->cookies_left = 1;
  for (size_t i = 0; i < count; i++) {
    FlValue* values = fl_value_get_list_value(list, i);
    const char *name = string_in(values, "name"), *value = string_in(values, "value"),
               *domain = string_in(values, "domain"), *path = string_in(values, "path");
    if (!name || !value || !domain || !path) continue;
    // The dot also gives it to the domains below, as on the other systems.
    g_autofree char* wide = g_strconcat(".", domain, nullptr);
    SoupCookie* cookie = soup_cookie_new(name, value, wide, path, -1);
    soup_cookie_set_secure(cookie, TRUE);
    soup_cookie_set_http_only(cookie, is_true(values, "httpOnly"));
    visit->cookies_left++;
    webkit_cookie_manager_add_cookie(
        manager, cookie, nullptr,
        [](GObject* manager, GAsyncResult* result, gpointer data) {
          auto* given = static_cast<Given*>(data);
          webkit_cookie_manager_add_cookie_finish(WEBKIT_COOKIE_MANAGER(manager), result, nullptr);
          auto found = visits.find(given->id);
          if (found != visits.end() && --found->second->cookies_left == 0) open_done(found->second);
          let_go(given->context);
          delete given;
        },
        new Given{visit->id, hold(visit)});
    soup_cookie_free(cookie);
  }
  if (--visit->cookies_left == 0) open_done(visit);
}

void open_visit(FlMethodChannel* channel, FlView* flutter, FlMethodCall* call, int64_t id, FlValue* values) {
  GtkWidget* parent = gtk_widget_get_parent(GTK_WIDGET(flutter));
  if (!GTK_IS_OVERLAY(parent)) return answer(call, nullptr);
  auto* visit = visits[id] = new Visit{id, channel};
  visit->flutter = flutter;
  visit->overlay = GTK_OVERLAY(parent);
  visit->opening = FL_METHOD_CALL(g_object_ref(call));
  FlValue* names = fl_value_lookup_string(values, "headers");
  for (size_t i = 0; names && i < fl_value_get_length(names); i++)
    visit->headers.insert(fl_value_get_string(fl_value_get_list_value(names, i)));

  g_autoptr(WebKitWebsiteDataManager) data = webkit_website_data_manager_new_ephemeral();
  webkit_website_data_manager_set_persistent_credential_storage_enabled(data, FALSE);
  visit->context = webkit_web_context_new_with_website_data_manager(data);
  webkit_web_context_set_sandbox_enabled(visit->context, has_sandbox);
  g_signal_connect(visit->context, "download-started",
                   G_CALLBACK(+[](WebKitWebContext*, WebKitDownload* download, gpointer) { webkit_download_cancel(download); }),
                   nullptr);
#ifndef NDEBUG
  // The invented service of the tests.
  FlValue* port = fl_value_lookup_string(values, "inventedServicePort");
  const char* pem = string_in(values, "inventedServiceCertificate");
  if (port && pem) {
    g_autofree char* address = g_strdup_printf("http://127.0.0.1:%d", static_cast<int>(fl_value_get_int(port)));
    WebKitNetworkProxySettings* proxy = webkit_network_proxy_settings_new(address, nullptr);
    webkit_website_data_manager_set_network_proxy_settings(data, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, proxy);
    webkit_network_proxy_settings_free(proxy);
    g_autoptr(GTlsCertificate) certificate = g_tls_certificate_new_from_pem(pem, -1, nullptr);
    if (certificate) {
      for (const char* host : {"service.test", "www.service.test", "check.service.test"})
        webkit_web_context_allow_tls_certificate_for_host(visit->context, certificate, host);
    }
  }
#endif

  set_dark(is_true(values, "dark"));
  visit->view = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(visit->context));
  g_object_ref_sink(visit->view);
  WebKitSettings* settings = webkit_web_view_get_settings(visit->view);
  // WebKitGTK is a browser on a computer anyway, so "desktop" changes nothing.
  if (const char* agent = string_in(values, "agent")) webkit_settings_set_user_agent(settings, agent);
  webkit_settings_set_javascript_can_open_windows_automatically(settings, FALSE);
  webkit_settings_set_enable_developer_extras(settings, FALSE);
  webkit_settings_set_enable_fullscreen(settings, FALSE);
  webkit_settings_set_enable_write_console_messages_to_stdout(settings, FALSE);
  if (const char* source = string_in(values, "script")) {
    WebKitUserScript* script =
        webkit_user_script_new(source, WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
                               WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, nullptr, nullptr);
    webkit_user_content_manager_add_script(webkit_web_view_get_user_content_manager(visit->view), script);
    webkit_user_script_unref(script);
  }
  gtk_widget_set_opacity(GTK_WIDGET(visit->view), 0);
  g_signal_connect_after(visit->view, "draw", G_CALLBACK(on_drawn), visit);
  g_signal_connect(visit->view, "decide-policy", G_CALLBACK(on_decide), visit);
  g_signal_connect(visit->view, "create", G_CALLBACK(on_create), visit);
  g_signal_connect(visit->view, "permission-request", G_CALLBACK(on_permission), visit);
  g_signal_connect(visit->view, "run-file-chooser", G_CALLBACK(on_choose_file), visit);
  g_signal_connect(visit->view, "enter-fullscreen", G_CALLBACK(on_refuse), visit);
  g_signal_connect(visit->view, "print", G_CALLBACK(on_refuse), visit);
  g_signal_connect(visit->view, "authenticate", G_CALLBACK(on_authenticate), visit);
  g_signal_connect(visit->view, "context-menu", G_CALLBACK(on_menu), visit);
  g_signal_connect(visit->view, "load-changed", G_CALLBACK(on_load), visit);
  g_signal_connect(visit->view, "load-failed", G_CALLBACK(on_failed), visit);
  g_signal_connect(visit->view, "load-failed-with-tls-errors", G_CALLBACK(on_certificate), visit);
  g_signal_connect(visit->view, "web-process-terminated", G_CALLBACK(on_crash), visit);
  g_signal_connect(visit->view, "resource-load-started", G_CALLBACK(on_resource), visit);
  g_signal_connect(visit->view, "key-press-event", G_CALLBACK(on_key), visit);
  g_signal_connect_swapped(visit->view, "notify::uri", G_CALLBACK(tell_address), visit);
  g_signal_connect(visit->overlay, "get-child-position", G_CALLBACK(on_position), visit);
  gtk_overlay_add_overlay(visit->overlay, GTK_WIDGET(visit->view));
  add_cookies(visit, fl_value_lookup_string(values, "cookies"));
}

void close_visit(Visit* visit) {
  g_signal_handlers_disconnect_by_data(visit->view, visit);
  g_signal_handlers_disconnect_by_data(visit->overlay, visit);
  if (visit->opening) {
    answer(visit->opening, nullptr);
    g_clear_object(&visit->opening);
  }
  bool had_focus = gtk_widget_has_focus(GTK_WIDGET(visit->view));
  webkit_web_view_terminate_web_process(visit->view);
  gtk_widget_destroy(GTK_WIDGET(visit->view));
  if (had_focus) gtk_widget_grab_focus(GTK_WIDGET(visit->flutter));
  // The profile is in memory only and goes with the last of these. A question
  // that is still open holds the context: see hold.
  g_object_unref(visit->view);
  g_object_unref(visit->context);
  delete visit;
}

struct Asked {
  FlMethodCall* call;
  WebKitWebContext* context;
};

void get_cookies(Visit* visit, FlMethodCall* call) {
  auto* asked = new Asked{FL_METHOD_CALL(g_object_ref(call)), hold(visit)};
  webkit_cookie_manager_get_all_cookies(
      webkit_web_context_get_cookie_manager(visit->context), nullptr,
      [](GObject* manager, GAsyncResult* result, gpointer data) {
        auto* asked = static_cast<Asked*>(data);
        GList* all = webkit_cookie_manager_get_all_cookies_finish(WEBKIT_COOKIE_MANAGER(manager), result, nullptr);
        g_autoptr(FlValue) list = fl_value_new_list();
        for (GList* i = all; i; i = i->next) {
          auto* cookie = static_cast<SoupCookie*>(i->data);
          FlValue* values = fl_value_new_map();
          fl_value_set_string_take(values, "name", text(soup_cookie_get_name(cookie)));
          fl_value_set_string_take(values, "value", text(soup_cookie_get_value(cookie)));
          fl_value_set_string_take(values, "domain", text(soup_cookie_get_domain(cookie)));
          fl_value_set_string_take(values, "path", text(soup_cookie_get_path(cookie)));
          fl_value_set_string_take(values, "httpOnly", fl_value_new_bool(soup_cookie_get_http_only(cookie)));
          fl_value_append_take(list, values);
        }
        g_list_free_full(all, reinterpret_cast<GDestroyNotify>(soup_cookie_free));
        answer(asked->call, list);
        g_object_unref(asked->call);
        let_go(asked->context);
        delete asked;
      },
      asked);
}

void run_script(Visit* visit, FlMethodCall* call, const char* script) {
  webkit_web_view_call_async_javascript_function(
      visit->view, script ? script : "", -1, nullptr, nullptr, nullptr, nullptr,
      [](GObject* view, GAsyncResult* result, gpointer data) {
        g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
        g_autoptr(JSCValue) value =
            webkit_web_view_call_async_javascript_function_finish(WEBKIT_WEB_VIEW(view), result, nullptr);
        if (!value || !jsc_value_is_string(value)) return answer(call, nullptr);
        g_autofree char* json = jsc_value_to_string(value);
        g_autoptr(FlValue) said = text(json);
        answer(call, said);
      },
      g_object_ref(call));
}

void set_place(Visit* visit, FlValue* values) {
  if (!fl_value_lookup_string(values, "width")) return gtk_widget_hide(GTK_WIDGET(visit->view));
  visit->place = {static_cast<int>(number_in(values, "left") + 0.5), static_cast<int>(number_in(values, "top") + 0.5),
                  MAX(1, static_cast<int>(number_in(values, "width") + 0.5)),
                  MAX(1, static_cast<int>(number_in(values, "height") + 0.5))};
  visit->radius = number_in(values, "radius");
  gtk_widget_show(GTK_WIDGET(visit->view));
  FlValue* around = fl_value_lookup_string(values, "around");
  int64_t color = around && fl_value_get_type(around) == FL_VALUE_TYPE_INT ? fl_value_get_int(around) : 0;
  visit->around = {((color >> 16) & 255) / 255.0, ((color >> 8) & 255) / 255.0, (color & 255) / 255.0, 1};
  gtk_widget_queue_draw(GTK_WIDGET(visit->view));
  gtk_widget_queue_resize(GTK_WIDGET(visit->overlay));
}

void say_abilities(FlMethodCall* call) {
  g_autoptr(FlValue) reads = fl_value_new_list();
  for (const char* name : {"cookies", "headers", "userAgent", "scripts"}) fl_value_append_take(reads, text(name));
  answer(call, reads);
}

// Tries the sandbox with nothing in it, by the same program and with the same
// walls as WebKitGTK. A system can lack the program, or forbid the walls to
// those who are not root, as Ubuntu does and most containers. What it prints
// counts and not how it ends: Dart collects the ends of all processes, and GLib
// then takes a failure for a success.
void look(FlMethodCall* call) {
  g_autoptr(GSubprocess) attempt = nullptr;
  if (g_file_test("/usr/bin/xdg-dbus-proxy", G_FILE_TEST_IS_EXECUTABLE))
    attempt = g_subprocess_new(
        static_cast<GSubprocessFlags>(G_SUBPROCESS_FLAGS_STDOUT_PIPE | G_SUBPROCESS_FLAGS_STDERR_SILENCE), nullptr,
        "/usr/bin/bwrap", "--die-with-parent", "--unshare-user", "--unshare-pid", "--unshare-ipc", "--unshare-uts",
        "--unshare-net", "--ro-bind", "/", "/", "--proc", "/proc", "--dev", "/dev", "echo", "walls", nullptr);
  if (!attempt) return say_abilities(call);
  g_subprocess_communicate_utf8_async(
      attempt, nullptr, nullptr,
      [](GObject* attempt, GAsyncResult* result, gpointer data) {
        g_autoptr(FlMethodCall) call = FL_METHOD_CALL(data);
        g_autofree char* said = nullptr;
        has_sandbox =
            g_subprocess_communicate_utf8_finish(G_SUBPROCESS(attempt), result, &said, nullptr, nullptr) &&
            g_strcmp0(said, "walls\n") == 0;
        say_abilities(call);
      },
      g_object_ref(call));
}

}  // namespace

extern "C" __attribute__((visibility("default"))) void app_web_handle(FlMethodChannel* channel, FlView* flutter,
                                                                      FlMethodCall* call) {
  std::string method = fl_method_call_get_name(call);
  if (method == "look") {
    for (auto& [id, visit] : std::exchange(visits, {})) close_visit(visit);
    if (!GTK_IS_OVERLAY(gtk_widget_get_parent(GTK_WIDGET(flutter)))) return answer(call, nullptr);
    return look(call);
  }
  FlValue* values = fl_method_call_get_args(call);
  int64_t id = fl_value_get_int(fl_value_lookup_string(values, "id"));
  if (method == "open") return open_visit(channel, flutter, call, id, values);
  auto found = visits.find(id);
  if (found == visits.end()) return answer(call, nullptr);
  Visit* visit = found->second;
  if (method == "cookies") return get_cookies(visit, call);
  if (method == "run") return run_script(visit, call, string_in(values, "script"));
  if (method == "load") {
    // The view names it at once, long before it is there.
    visit->is_between = true;
    if (const char* address = string_in(values, "address")) webkit_web_view_load_uri(visit->view, address);
  } else if (method == "place") {
    set_place(visit, values);
  } else if (method == "dark") {
    set_dark(is_true(values, "value"));
  } else if (method == "focus") {
    gtk_widget_grab_focus(GTK_WIDGET(visit->view));
  } else if (method == "close") {
    visits.erase(found);
    close_visit(visit);
  }
  answer(call, nullptr);
}
