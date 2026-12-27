// SPDX-License-Identifier: AGPL-3.0-or-later
package test.invented.web;

import android.app.Activity;
import android.graphics.Bitmap;
import android.net.Uri;
import android.net.http.SslError;
import android.os.Bundle;
import android.os.Handler;
import android.os.Message;
import android.util.Log;
import android.webkit.*;
import java.io.ByteArrayInputStream;
import java.util.ArrayDeque;
import java.util.Map;

/**
 * Shows the invented service in WebView and says what the engine asks and tells.
 * am start -n test.invented.web/.Main -e paths "/login /look /try/frame"
 */
public final class Main extends Activity {
  private final Handler later = new Handler();
  private WebView view;

  private static void say(String text) {
    Log.i("WEB", text.substring(0, Math.min(700, text.length())));
  }

  private static boolean allowed(Uri url) {
    String host = url.getHost();
    return "https".equals(url.getScheme()) && host != null && (host.equals("service.test") || host.endsWith(".service.test"));
  }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    WebView.setDataDirectorySuffix("sign-in");
    WebStorage.getInstance().deleteAllData();
    CookieManager cookies = CookieManager.getInstance();
    cookies.removeAllCookies(null);
    view = new WebView(this);
    view.clearCache(true);
    setContentView(view);
    WebSettings settings = view.getSettings();
    settings.setJavaScriptEnabled(true);
    settings.setDomStorageEnabled(true);
    settings.setSupportMultipleWindows(true);
    settings.setJavaScriptCanOpenWindowsAutomatically(true);
    say("AGENT " + settings.getUserAgentString());
    view.setWebViewClient(new WebViewClient() {
      @Override
      public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest request) {
        boolean good = allowed(request.getUrl());
        say("ASK " + (good ? "yes" : "no") + " main=" + request.isForMainFrame() + " redirect=" + request.isRedirect() + " "
            + request.getMethod() + " " + request.getUrl());
        return !good;
      }

      @Override
      public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest request) {
        Map<String, String> headers = request.getRequestHeaders();
        String accept = headers.getOrDefault("Accept", "");
        boolean page = request.isForMainFrame() || accept.startsWith("text/html");
        boolean good = !page || allowed(request.getUrl());
        say("REQUEST " + (good ? "yes" : "no") + " main=" + request.isForMainFrame() + " " + request.getMethod() + " "
            + request.getUrl() + " " + headers);
        return good ? null : new WebResourceResponse("text/plain", "utf-8", 403, "Refused", null,
            new ByteArrayInputStream(new byte[0]));
      }

      @Override
      public void onPageStarted(WebView v, String url, Bitmap icon) {
        say("STARTED " + url);
      }

      @Override
      public void onReceivedSslError(WebView v, SslErrorHandler handler, SslError error) {
        say("CERTIFICATE " + error.getPrimaryError());
        handler.cancel();
      }

      @Override
      public void onReceivedError(WebView v, WebResourceRequest request, WebResourceError error) {
        say("FAILED main=" + request.isForMainFrame() + " " + error.getDescription() + " " + request.getUrl());
      }
    });
    view.setWebChromeClient(new WebChromeClient() {
      @Override
      public boolean onCreateWindow(WebView v, boolean dialog, boolean user, Message result) {
        say("WINDOW");
        return false;
      }

      @Override
      public void onPermissionRequest(PermissionRequest request) {
        say("PERMISSION " + String.join(",", request.getResources()));
        request.deny();
      }

      @Override
      public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback answer) {
        say("PERMISSION place");
        answer.invoke(origin, false, false);
      }
    });
    view.setDownloadListener((url, agent, disposition, type, length) -> say("DOWNLOAD " + url));
    ArrayDeque<String> paths = new ArrayDeque<>();
    for (String path : getIntent().getStringExtra("paths").split(" ")) paths.add(path);
    next(paths);
  }

  private void next(ArrayDeque<String> paths) {
    String path = paths.poll();
    if (path == null) {
      say("END");
      return;
    }
    say("== " + path);
    if (path.equals("erase")) {
      CookieManager.getInstance().removeAllCookies(gone -> say("ERASED " + gone));
      CookieManager.getInstance().flush();
      WebStorage.getInstance().deleteAllData();
      view.clearCache(true);
    } else {
      view.loadUrl("https://www.service.test" + path);
    }
    later.postDelayed(() -> {
      say("ADDRESS " + view.getUrl() + " cookies=" + CookieManager.getInstance().getCookie("https://www.service.test/"));
      next(paths);
    }, path.equals("/login") ? 6000 : 2500);
  }
}
