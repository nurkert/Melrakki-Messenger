// SPDX-License-Identifier: AGPL-3.0-or-later
// Shows the invented service in WebKitGTK and says what the engine asks and tells:
//   c++ -std=c++17 main.cc $(pkg-config --cflags --libs webkit2gtk-4.1) -o web
//   ./web PROXY_PORT service.pem /login /look new /look ...
#include <webkit2/webkit2.h>

#include <deque>
#include <string>

static std::deque<std::string> paths;
static WebKitWebView* view;
static WebKitWebContext* context;
static GtkWidget* window;
static std::string port, pem;

static bool allowed(const char* address) {
  g_autoptr(GUri) uri = g_uri_parse(address, G_URI_FLAGS_NONE, nullptr);
  if (!uri || g_strcmp0(g_uri_get_scheme(uri), "https") || !g_uri_get_host(uri)) return false;
  std::string host = g_uri_get_host(uri);
  return host == "service.test" || g_str_has_suffix(host.c_str(), ".service.test");
}

static gboolean on_decide(WebKitWebView*, WebKitPolicyDecision* decision, WebKitPolicyDecisionType type, gpointer) {
  if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
    auto* response = WEBKIT_RESPONSE_POLICY_DECISION(decision);
    WebKitURIResponse* answer = webkit_response_policy_decision_get_response(response);
    SoupMessageHeaders* headers = webkit_uri_response_get_http_headers(answer);
    const char* disposition = headers ? soup_message_headers_get_one(headers, "Content-Disposition") : nullptr;
    bool good = webkit_response_policy_decision_is_mime_type_supported(response) &&
                !(disposition && g_str_has_prefix(disposition, "attachment"));
    if (!good) g_print("ANSWER no %s\n", webkit_uri_response_get_uri(answer));
    good ? webkit_policy_decision_use(decision) : webkit_policy_decision_ignore(decision);
    return TRUE;
  }
  WebKitNavigationAction* action =
      webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(decision));
  WebKitURIRequest* request = webkit_navigation_action_get_request(action);
  const char* address = webkit_uri_request_get_uri(request);
  bool good = type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION && (allowed(address) || g_str_equal(address, "about:blank"));
  g_print("ASK %s %s %s redirect=%d frame=%s\n", good ? "yes" : "no", webkit_uri_request_get_http_method(request), address,
          webkit_navigation_action_is_redirect(action), webkit_navigation_action_get_frame_name(action));
  good ? webkit_policy_decision_use(decision) : webkit_policy_decision_ignore(decision);
  return TRUE;
}

static void on_resource(WebKitWebView*, WebKitWebResource* resource, WebKitURIRequest*, gpointer) {
  g_signal_connect(resource, "sent-request", G_CALLBACK(+[](WebKitWebResource*, WebKitURIRequest* request, WebKitURIResponse*, gpointer) {
    std::string names;
    if (SoupMessageHeaders* headers = webkit_uri_request_get_http_headers(request)) {
      soup_message_headers_foreach(headers, [](const char* name, const char* value, gpointer to) {
        bool own = g_str_has_prefix(value, "marker-");
        *static_cast<std::string*>(to) += std::string(" ") + name + (own ? std::string("=") + value : "");
      }, &names);
    }
    g_print("SENT %s%s\n", webkit_uri_request_get_uri(request), names.c_str());
  }), nullptr);
}

static void begin(const char* agent) {
  if (view) gtk_widget_destroy(GTK_WIDGET(view));
  g_clear_object(&context);
  g_autoptr(WebKitWebsiteDataManager) data = webkit_website_data_manager_new_ephemeral();
  WebKitNetworkProxySettings* proxy = webkit_network_proxy_settings_new(("http://127.0.0.1:" + port).c_str(), nullptr);
  webkit_website_data_manager_set_network_proxy_settings(data, WEBKIT_NETWORK_PROXY_MODE_CUSTOM, proxy);
  webkit_network_proxy_settings_free(proxy);
  webkit_website_data_manager_set_persistent_credential_storage_enabled(data, FALSE);
  context = webkit_web_context_new_with_website_data_manager(data);
  if (g_getenv("SANDBOX")) webkit_web_context_set_sandbox_enabled(context, TRUE);
  g_signal_connect(context, "download-started", G_CALLBACK(+[](WebKitWebContext*, WebKitDownload* download, gpointer) {
    g_print("DOWNLOAD\n");
    webkit_download_cancel(download);
  }), nullptr);
  if (!pem.empty()) {
    g_autoptr(GTlsCertificate) certificate = g_tls_certificate_new_from_file(pem.c_str(), nullptr);
    webkit_web_context_allow_tls_certificate_for_host(context, certificate, "www.service.test");
  }
  view = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(context));
  WebKitSettings* settings = webkit_web_view_get_settings(view);
  if (agent) webkit_settings_set_user_agent(settings, agent);
  webkit_settings_set_javascript_can_open_windows_automatically(settings, TRUE);
  webkit_settings_set_enable_media_stream(settings, TRUE);
  g_print("AGENT %s\n", webkit_settings_get_user_agent(settings));
  WebKitUserScript* script = webkit_user_script_new("window.early='yes'", WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
                                                    WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, nullptr, nullptr);
  webkit_user_content_manager_add_script(webkit_web_view_get_user_content_manager(view), script);
  webkit_user_script_unref(script);
  g_signal_connect(view, "decide-policy", G_CALLBACK(on_decide), nullptr);
  g_signal_connect(view, "resource-load-started", G_CALLBACK(on_resource), nullptr);
  g_signal_connect(view, "create", G_CALLBACK(+[](WebKitWebView*, WebKitNavigationAction*, gpointer) -> GtkWidget* {
    g_print("WINDOW\n");
    return nullptr;
  }), nullptr);
  g_signal_connect(view, "permission-request", G_CALLBACK(+[](WebKitWebView*, WebKitPermissionRequest* request, gpointer) -> gboolean {
    g_print("PERMISSION %s\n", G_OBJECT_TYPE_NAME(request));
    webkit_permission_request_deny(request);
    return TRUE;
  }), nullptr);
  g_signal_connect(view, "load-failed-with-tls-errors", G_CALLBACK(+[](WebKitWebView*, char*, GTlsCertificate*, GTlsCertificateFlags flags, gpointer) -> gboolean {
    g_print("CERTIFICATE %d\n", flags);
    return FALSE;
  }), nullptr);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_show_all(window);
}

static gboolean next(gpointer) {
  static bool first = true;
  if (!first) {
    g_print("ADDRESS %s\n", webkit_web_view_get_uri(view));
    webkit_cookie_manager_get_cookies(webkit_web_context_get_cookie_manager(context), "https://www.service.test/", nullptr,
        [](GObject* manager, GAsyncResult* result, gpointer) {
          GList* all = webkit_cookie_manager_get_cookies_finish(WEBKIT_COOKIE_MANAGER(manager), result, nullptr);
          for (GList* i = all; i; i = i->next) {
            auto* cookie = static_cast<SoupCookie*>(i->data);
            g_print("COOKIE %s=%s domain=%s httpOnly=%d\n", soup_cookie_get_name(cookie), soup_cookie_get_value(cookie),
                    soup_cookie_get_domain(cookie), soup_cookie_get_http_only(cookie));
          }
          g_list_free_full(all, reinterpret_cast<GDestroyNotify>(soup_cookie_free));
        }, nullptr);
  }
  first = false;
  if (paths.empty()) {
    g_print("END\n");
    gtk_widget_destroy(window);
    g_timeout_add(500, [](gpointer) -> gboolean { gtk_main_quit(); return FALSE; }, nullptr);
    return FALSE;
  }
  std::string path = paths.front();
  paths.pop_front();
  g_print("== %s\n", path.c_str());
  if (path == "new") {
    first = true;
    // The question for cookies has to be answered first: without its context it ends the process.
    g_timeout_add(500, [](gpointer) -> gboolean {
      begin(nullptr);
      g_timeout_add(100, next, nullptr);
      return FALSE;
    }, nullptr);
    return FALSE;
  }
  webkit_web_view_load_uri(view, ("https://www.service.test" + path).c_str());
  g_timeout_add(path == "/login" ? 5000 : 1800, next, nullptr);
  return FALSE;
}

int main(int count, char** arguments) {
  gtk_init(&count, &arguments);
  setvbuf(stdout, nullptr, _IOLBF, 0);
  port = arguments[1];
  pem = arguments[2];
  for (int i = 3; i < count; i++) paths.push_back(arguments[i]);
  window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_default_size(GTK_WINDOW(window), 800, 600);
  begin(g_getenv("AGENT"));
  next(nullptr);
  gtk_main();
}
