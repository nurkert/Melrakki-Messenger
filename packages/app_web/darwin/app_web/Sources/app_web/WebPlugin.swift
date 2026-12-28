// SPDX-License-Identifier: AGPL-3.0-or-later
import WebKit

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Hands the calls of `lib/src/system_engine.dart` to WebKit. Decides nothing:
/// whatever wants to open is asked for there, and without a yes it is refused.
public final class WebPlugin: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private let registrar: FlutterPluginRegistrar
  fileprivate var visits: [Int: Visit] = [:]

  init(channel: FlutterMethodChannel, registrar: FlutterPluginRegistrar) {
    self.channel = channel
    self.registrar = registrar
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(name: "app/web", binaryMessenger: messenger)
    let plugin = WebPlugin(channel: channel, registrar: registrar)
    registrar.addMethodCallDelegate(plugin, channel: channel)
    registrar.register(Surfaces(plugin), withId: "app/web")
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "look" {
      for visit in visits.values { visit.close {} }
      visits = [:]
      // See isLockdownModeEnabled below.
      guard #available(iOS 16.0, macOS 13.0, *) else { return result(nil) }
      // Requests are not among them: WebKit tells only of navigations.
      return result(["cookies", "userAgent", "scripts"])
    }
    guard let arguments = call.arguments as? [String: Any], let id = arguments["id"] as? Int else {
      return result(FlutterMethodNotImplemented)
    }
    if call.method == "open" {
      let visit = Visit(id: id, channel: channel, arguments: arguments)
      #if os(macOS)
        visit.view.around = registrar.view
      #endif
      visits[id] = visit
      return visit.prepare(arguments["cookies"] as? [[String: Any]] ?? []) {
        result(visit.userAgent)
      }
    }
    guard let visit = visits[id] else { return result(nil) }
    switch call.method {
    case "load":
      if let url = URL(string: arguments["address"] as? String ?? "") {
        visit.load(URLRequest(url: url))
      }
      result(nil)
    case "focus":
      visit.view.enter()
      result(nil)
    case "dark":
      visit.view.isDark = arguments["value"] as? Bool == true
      result(nil)
    case "cookies": visit.cookies(result)
    case "run": visit.run(arguments["script"] as? String ?? "", result)
    case "close":
      visits[id] = nil
      visit.close { result(nil) }
    default: result(FlutterMethodNotImplemented)
    }
  }
}

/// One window with a profile that lives in memory only.
private final class Visit: NSObject, WKNavigationDelegate, WKUIDelegate {
  let view: PageView
  private let id: Int
  private let channel: FlutterMethodChannel
  private var watch: NSKeyValueObservation?
  /// Until then the address is that of a page that is not there yet.
  private var isBetween = false
  private(set) var userAgent = ""
  /// The certificate of the invented service. Always nil outside of debug builds.
  private var testCertificate: Data?

  init(id: Int, channel: FlutterMethodChannel, arguments: [String: Any]) {
    self.id = id
    self.channel = channel
    let settings = WKWebViewConfiguration()
    settings.websiteDataStore = .nonPersistent()
    settings.mediaTypesRequiringUserActionForPlayback = .all
    settings.preferences.javaScriptCanOpenWindowsAutomatically = false
    // Otherwise a page that wants the microphone or the camera makes the system
    // ask for the app, before the app is asked for the page. This is the only
    // public way to a page without them. It also takes parts of the engine away
    // that were often attacked, and some pages may miss them.
    if #available(iOS 16.0, macOS 13.0, *) {
      settings.defaultWebpagePreferences.isLockdownModeEnabled = true
    }
    if arguments["desktop"] as? Bool == true {
      settings.defaultWebpagePreferences.preferredContentMode = .desktop
    }
    if let script = arguments["script"] as? String {
      settings.userContentController.addUserScript(
        WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
    #if DEBUG
      if let port = arguments["inventedServicePort"] as? Int, let pem = arguments["inventedServiceCertificate"] as? String,
        #available(iOS 17.0, macOS 14.0, *)
      {
        if arguments["inventedServiceKeeps"] as? Bool == true { settings.websiteDataStore = .default() }
        settings.websiteDataStore.proxyConfigurations = [
          ProxyConfiguration(
            httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: .init(rawValue: UInt16(port))!))
        ]
        testCertificate = Data(
          base64Encoded: pem.split(separator: "\n").filter { !$0.hasPrefix("-") }.joined())
      }
    #endif
    view = PageView(frame: .zero, configuration: settings)
    super.init()
    view.isDark = arguments["dark"] as? Bool == true
    view.isShown = false
    view.customUserAgent = arguments["agent"] as? String
    view.allowsBackForwardNavigationGestures = false
    view.allowsLinkPreview = false
    view.navigationDelegate = self
    view.uiDelegate = self
    view.onLeave = { [weak self] in
      // First the app chooses who gets the keyboard, and only then Flutter gets
      // it. Otherwise that gives it to what had it last, which is the page.
      channel.invokeMethod("leave", arguments: ["id": id]) { _ in self?.view.leave() }
    }
    watch = view.observe(\.url) { [weak self] _, _ in
      // The page has changed its own address. Later, once it is known whether
      // another page is on its way.
      DispatchQueue.main.async { self?.tellAddress() }
    }
  }

  private func tell(_ method: String, _ more: [String: Any] = [:]) {
    channel.invokeMethod(method, arguments: more.merging(["id": id]) { $1 })
  }

  private func tellAddress() {
    guard !isBetween, let address = view.url?.absoluteString else { return }
    tell("address", ["address": address])
  }

  /// Sets the cookies and finds out what the engine calls itself.
  func prepare(_ cookies: [[String: Any]], _ done: @escaping () -> Void) {
    let store = view.configuration.websiteDataStore.httpCookieStore
    let group = DispatchGroup()
    for cookie in cookies {
      guard let name = cookie["name"] as? String, let value = cookie["value"] as? String,
        let domain = cookie["domain"] as? String, let path = cookie["path"] as? String,
        let url = URL(string: "https://\(domain)\(path)"),
        // The only documented way to one that scripts cannot see.
        let made = HTTPCookie.cookies(
          withResponseHeaderFields: [
            "Set-Cookie": "\(name)=\(value); Domain=\(domain); Path=\(path); Secure"
              + (cookie["httpOnly"] as? Bool == true ? "; HttpOnly" : "")
          ], for: url
        ).first
      else { continue }
      group.enter()
      store.setCookie(made) { group.leave() }
    }
    group.enter()
    // In the empty document that every view begins with.
    view.evaluateJavaScript("navigator.userAgent", in: nil, in: .defaultClient) { [weak self] result in
      if case .success(let name) = result { self?.userAgent = name as? String ?? "" }
      group.leave()
    }
    group.notify(queue: .main, execute: done)
  }

  func load(_ request: URLRequest) {
    // The view names it at once, long before it is there.
    isBetween = true
    view.load(request)
  }

  func cookies(_ result: @escaping FlutterResult) {
    view.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
      result(
        cookies.map {
          [
            "name": $0.name, "value": $0.value, "domain": $0.domain, "path": $0.path,
            "httpOnly": $0.isHTTPOnly,
          ] as [String: Any]
        })
    }
  }

  func run(_ script: String, _ result: @escaping FlutterResult) {
    view.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { outcome in
      if case .success(let value) = outcome { result(value as? String) } else { result(nil) }
    }
  }

  func close(_ done: @escaping () -> Void) {
    watch = nil
    view.onLeave = nil
    view.navigationDelegate = nil
    view.uiDelegate = nil
    view.stopLoading()
    view.configuration.userContentController.removeAllUserScripts()
    view.removeFromSuperview()
    // It is in memory only and goes with the view. This also ends what the
    // engine would do with it until then.
    view.configuration.websiteDataStore.removeData(
      ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast,
      completionHandler: { [view] in
        _ = view
        done()
      })
  }

  // MARK: What wants to open

  func webView(
    _ view: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
  ) {
    let address = action.request.url?.absoluteString ?? ""
    if action.shouldPerformDownload {
      tell("download", ["address": address])
      return decisionHandler(.cancel)
    }
    guard let frame = action.targetFrame else {
      tell("window", ["address": address])
      return decisionHandler(.cancel)
    }
    channel.invokeMethod(
      "ask", arguments: ["id": id, "address": address, "frame": !frame.isMainFrame]
    ) { answer in
      guard answer as? Bool == true else { return decisionHandler(.cancel) }
      // The system can open a link to another host in the app of the service,
      // if that is installed, and the sign-in would go on there without us. It
      // never does so for what an app loads by itself.
      if action.navigationType == .linkActivated, frame.isMainFrame, action.request.httpMethod == "GET",
        let url = action.request.url, url.host != view.url?.host
      {
        decisionHandler(.cancel)
        return self.load(action.request)
      }
      decisionHandler(.allow)
    }
  }

  func webView(
    _ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
    decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
  ) {
    let answer = response.response as? HTTPURLResponse
    let disposition = answer?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
    let isFile = disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
    if response.canShowMIMEType && !isFile { return decisionHandler(.allow) }
    // An error without a page, such as that of a proxy.
    if !isFile, response.isForMainFrame, let answer, answer.statusCode >= 400 {
      tell("problem", ["value": "unreachable"])
    } else {
      tell("download", ["address": response.response.url?.absoluteString ?? ""])
    }
    decisionHandler(.cancel)
  }

  func webView(
    _ view: WKWebView, createWebViewWith: WKWebViewConfiguration, for action: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    tell("window", ["address": action.request.url?.absoluteString ?? ""])
    return nil
  }

  /// The page gets no file of this device. Before iOS 18.4 the system asks
  /// which one, and nobody can keep it from that.
  @available(iOS 18.4, *)
  func webView(
    _ view: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping @MainActor ([URL]?) -> Void
  ) {
    tell("file")
    completionHandler(nil)
  }

  func webView(
    _ view: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
    decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
  ) { decisionHandler(.deny) }

  #if os(iOS)
    func webView(
      _ view: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin,
      initiatedByFrame frame: WKFrameInfo,
      decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) { decisionHandler(.deny) }

    func webView(
      _ view: WKWebView, contextMenuConfigurationForElement element: WKContextMenuElementInfo,
      completionHandler: @escaping @MainActor (UIContextMenuConfiguration?) -> Void
    ) { completionHandler(nil) }
  #endif

  /// Only what the system itself trusts. No passwords for whole sites, and no
  /// certificates of this device.
  func webView(
    _ view: WKWebView, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
      return completionHandler(.cancelAuthenticationChallenge, nil)
    }
    #if DEBUG
      if let testCertificate, let trust = challenge.protectionSpace.serverTrust,
        let first = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
        SecCertificateCopyData(first) as Data == testCertificate
      {
        return completionHandler(.useCredential, URLCredential(trust: trust))
      }
    #endif
    completionHandler(.performDefaultHandling, nil)
  }

  // MARK: What happens

  func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    isBetween = true
    tell("loading", ["value": true])
  }

  func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
    isBetween = false
    tellAddress()
    // Long enough for a page to draw something, also if a part of it never comes.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.view.isShown = true }
  }

  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    self.view.isShown = true
    tell("loading", ["value": false])
    tell("loaded")
  }

  func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    tell("loading", ["value": false])
  }

  func webView(
    _ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
  ) {
    isBetween = false
    tell("loading", ["value": false])
    let error = error as NSError
    // Cancelled, or refused by us, is no failure.
    if error.domain != NSURLErrorDomain || error.code == NSURLErrorCancelled { return }
    let isCertificate =
      (NSURLErrorClientCertificateRequired...NSURLErrorSecureConnectionFailed).contains(error.code)
    tell("problem", ["value": isCertificate ? "notSecure" : "unreachable"])
  }

  func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
    tell("problem", ["value": "crashed"])
  }
}

/// The view of the engine, without what leads out of it.
private final class PageView: WKWebView {
  var onLeave: (() -> Void)?

  /// The engine is white until a page has drawn something, in the dark too. So
  /// what lies below is seen until then.
  var isShown = false {
    didSet {
      #if os(macOS)
        alphaValue = isShown ? 1 : 0
      #else
        alpha = isShown ? 1 : 0
      #endif
    }
  }

  var isDark = false {
    didSet {
      #if os(macOS)
        appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
      #else
        overrideUserInterfaceStyle = isDark ? .dark : .light
      #endif
    }
  }

  #if os(macOS)
    /// The view of Flutter. The keyboard has to go back there by itself.
    weak var around: NSView?

    func enter() { window?.makeFirstResponder(self) }

    func leave() {
      if window?.firstResponder === self { window?.makeFirstResponder(around) }
    }

    override func viewWillMove(toWindow next: NSWindow?) {
      if next == nil { leave() }
      super.viewWillMove(toWindow: next)
    }

    private var given: NSEvent?

    override func keyDown(with event: NSEvent) {
      if event.keyCode == 53 { onLeave?() }
      // WebKit sends a key again that the page had no use for. Flutter, which is
      // next, would send it once more, and the page would get it for ever.
      else if event !== given {
        given = event
        super.keyDown(with: event)
      }
    }

    /// Only what is for text: no download, no window, no sharing.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
      super.willOpenMenu(menu, with: event)
      let kept: Set<Selector> = [
        #selector(NSText.cut(_:)), #selector(NSText.copy(_:)), #selector(NSText.paste(_:)),
      ]
      let names = ["WKMenuItemIdentifierCopy", "WKMenuItemIdentifierPaste", "WKMenuItemIdentifierCut"]
      for item in menu.items
      where !(item.action.map(kept.contains) ?? false) && !names.contains(item.identifier?.rawValue ?? "") {
        menu.removeItem(item)
      }
    }
  #else
    override var keyCommands: [UIKeyCommand]? {
      let leave = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(self.escape))
      return (super.keyCommands ?? []) + [leave]
    }

    func enter() { becomeFirstResponder() }

    func leave() { endEditing(true) }

    @objc private func escape() { onLeave?() }
  #endif
}

/// Puts the view of a visit between the layers of Flutter.
private final class Surfaces: NSObject, FlutterPlatformViewFactory {
  private weak var plugin: WebPlugin?

  init(_ plugin: WebPlugin) { self.plugin = plugin }

  private func view(_ arguments: Any?) -> WKWebView? {
    (arguments as? Int).flatMap { plugin?.visits[$0]?.view }
  }

  #if os(iOS)
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }

    func create(withFrame frame: CGRect, viewIdentifier: Int64, arguments: Any?) -> FlutterPlatformView {
      Holder(view(arguments), frame)
    }

    private final class Holder: NSObject, FlutterPlatformView {
      private let around: UIView
      init(_ page: UIView?, _ frame: CGRect) {
        around = UIView(frame: frame)
        super.init()
        guard let page else { return }
        page.frame = around.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        around.addSubview(page)
      }
      func view() -> UIView { around }
    }
  #else
    func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? { FlutterStandardMessageCodec.sharedInstance() }

    func create(withViewIdentifier viewIdentifier: Int64, arguments: Any?) -> NSView {
      let around = NSView()
      guard let page = view(arguments) else { return around }
      page.frame = around.bounds
      page.autoresizingMask = [.width, .height]
      around.addSubview(page)
      return around
    }
  #endif
}
