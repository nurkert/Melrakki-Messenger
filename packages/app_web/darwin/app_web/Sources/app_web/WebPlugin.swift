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
  private var back: NSObjectProtocol?
  /// Lies among the cookies as long as they do. The process that keeps them can
  /// end by itself, mostly while the app is behind; the page would stay, signed
  /// out without a word. No page is ever at this address.
  private static let anchor = HTTPCookie(properties: [
    .name: "here", .value: "1", .domain: "app.invalid", .path: "/", .secure: "TRUE",
  ])!
  /// Until then the address is that of a page that is not there yet.
  private var isBetween = false
  /// What the app itself loads just now.
  private var ours: WKNavigation?
  /// Whose page is in the window.
  private var host: String?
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
    settings.allowsAirPlayForMediaPlayback = false
    settings.applicationNameForUserAgent = Name.ofBrowser
    #if os(iOS)
      // Without it every film would take the whole screen, the address included.
      // With it some still can, see PageView.closeFilm.
      settings.allowsInlineMediaPlayback = true
      settings.allowsPictureInPictureMediaPlayback = false
    #endif
    // Otherwise a page that wants the microphone or the camera makes the system
    // ask for the app, before the app is asked for the page. This is the only
    // public way to a page without them. It also takes parts of the engine away
    // that were often attacked, and some pages may miss them.
    if #available(iOS 16.0, macOS 13.0, *) {
      settings.defaultWebpagePreferences.isLockdownModeEnabled = true
    }
    #if os(iOS)
      var name = arguments["agent"] as? String
    #else
      let name = arguments["agent"] as? String
    #endif
    if arguments["desktop"] as? Bool == true {
      settings.defaultWebpagePreferences.preferredContentMode = .desktop
      #if os(iOS)
        // On a phone only the name is that of a computer, because that is what
        // a service looks at. The page keeps the width of the phone, also one
        // that does not say how wide it wants to be.
        if UIDevice.current.userInterfaceIdiom == .phone {
          settings.defaultWebpagePreferences.preferredContentMode = .mobile
          name = name ?? Name.onComputer
        }
      #endif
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
    view.customUserAgent = name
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
    #if os(iOS)
      back = NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.cookies { _ in } }
    #endif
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
    store.setCookie(Self.anchor) { group.leave() }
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
    ours = view.load(request)
  }

  func cookies(_ result: @escaping FlutterResult) {
    view.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
      let isAnchor = { (cookie: HTTPCookie) in cookie.domain == Self.anchor.domain }
      if !cookies.contains(where: isAnchor) { self?.tell("problem", ["value": "crashed"]) }
      result(
        cookies.filter { !isAnchor($0) }.map {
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
    if let back { NotificationCenter.default.removeObserver(back) }
    back = nil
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
      guard answer as? Bool == true else {
        // It may have been what we load, and nobody tells the end of that.
        if frame.isMainFrame { self.ours = nil }
        return decisionHandler(.cancel)
      }
      // The system can open an address of another host in the app of the
      // service, if that is installed, and the sign-in would go on there without
      // us. It does so for a link, and also for what a form or a script leads on
      // to, but never for what an app loads by itself. A form that is sent to
      // another host cannot be loaded that way.
      // A second press on a link is none of ours, even while the page of the first
      // one is on its way.
      let isOurs = self.ours != nil && action.navigationType != .linkActivated
      if frame.isMainFrame, !isOurs, action.request.httpMethod == "GET", action.request.url?.host != self.host {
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

  // Older systems, and older tools, know no such question: there a page gets the
  // place only if the app itself may have it, which never asks for it.
  #if compiler(>=6.4)
    @available(iOS 27.0, macOS 27.0, *)
    func webView(
      _ view: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
      initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) { decisionHandler(.deny) }
  #endif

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
    #if os(iOS)
      self.view.refuseDrags()
    #endif
    if ours == nil || navigation === ours {
      ours = nil
      host = view.url?.host
      isBetween = false
      tellAddress()
    } else if let url = view.backForwardList.currentItem?.url {
      // The page went on by itself just before what we load. The view names that
      // already, but this one is there.
      host = url.host
      tell("address", ["address": url.absoluteString])
    }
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
    // The end of what we load in another way now.
    if ours != nil, navigation !== ours { return }
    ours = nil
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

/// How the engine names itself. By default it leaves out which browser it
/// belongs to, and many pages turn away what they do not know. This is the name
/// of the browser with the same engine on the same system, as the engine of Linux
/// gives it by itself.
private enum Name {
  private static let version: String = {
    let system = ProcessInfo.processInfo.operatingSystemVersion
    #if os(macOS)
      // Before 26 the browser was three numbers ahead.
      let major = system.majorVersion < 26 ? system.majorVersion + 3 : system.majorVersion
    #else
      let major = system.majorVersion
    #endif
    return "Version/\(major).\(system.minorVersion)"
  }()

  #if os(macOS)
    static let ofBrowser = "\(version) Safari/605.1.15"
  #else
    static let ofBrowser = "\(version) Mobile/15E148 Safari/604.1"

    /// The one of a phone whose owner asks for the page of a computer.
    static let onComputer =
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
      + "\(version) Safari/605.1.15"
  #endif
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

    /// Only what is for text: no sharing, and no search elsewhere.
    override func buildMenu(with builder: any UIMenuBuilder) {
      super.buildMenu(with: builder)
      builder.remove(menu: .share)
      builder.remove(menu: .lookup)
    }

    /// Nothing is dragged out of the page, and no file or text of another app
    /// dropped on it. The engine makes both anew with each of its processes.
    func refuseDrags() {
      for part in scrollView.subviews {
        for way in part.interactions where way is UIDragInteraction || way is UIDropInteraction {
          part.removeInteraction(way)
        }
      }
    }

    /// A film may take the whole screen after a press on the page, and nobody is
    /// asked. It would lie over the address, and over what covers the app in the
    /// app switcher. It has a window of its own, so it is closed when one comes.
    private func closeFilm(in other: UIWindow, tries: Int = 40) {
      guard tries > 0, window != nil, !other.isHidden else { return }
      closeAllMediaPresentations {}
      // While it still opens, the engine does not listen.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak other] in
        if let other { self?.closeFilm(in: other, tries: tries - 1) }
      }
    }

    /// How large the page was before somebody began to type.
    private var scale: CGFloat?
    private var hears: [NSObjectProtocol] = []

    /// The keyboard lies over the lower part of the page, whose size stays. So
    /// that its last field can be brought up from below, as much as is covered
    /// can be scrolled on.
    private func makeRoom(for keyboard: CGRect) {
      guard let window else { return }
      let mine = convert(bounds, to: window)
      let theirs = window.convert(keyboard, from: window.screen.coordinateSpace)
      let covered = mine.intersection(theirs)
      let room = covered.isNull ? 0 : max(0, covered.height)
      guard abs(scrollView.contentInset.bottom - room) > 0.5 else { return }
      scrollView.contentInset.bottom = room
      scrollView.verticalScrollIndicatorInsets.bottom = room
    }

    /// iOS comes closer to a field with small letters, and stays there. So the
    /// page gets its size back when the keyboard goes.
    override func didMoveToWindow() {
      super.didMoveToWindow()
      hears.forEach(NotificationCenter.default.removeObserver)
      hears = []
      guard window != nil else { return }
      hears = [
        NotificationCenter.default.addObserver(
          forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main
        ) { [weak self] note in
          // The keyboard and lists of the system have windows too. For them this
          // does nothing.
          guard let self, let other = note.object as? UIWindow, other !== self.window else { return }
          self.closeFilm(in: other)
        },
        NotificationCenter.default.addObserver(
          // After the engine has made its own room, if it does.
          forName: UIResponder.keyboardDidChangeFrameNotification, object: nil, queue: .main
        ) { [weak self] note in
          guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
          self?.makeRoom(for: frame)
        },
        NotificationCenter.default.addObserver(
          forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main
        ) { [weak self] _ in
          guard let self, self.scale == nil else { return }
          self.scale = self.scrollView.zoomScale
        },
        NotificationCenter.default.addObserver(
          forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main
        ) { [weak self] _ in
          self?.makeRoom(for: .null)
          guard let self, let scale = self.scale else { return }
          self.scale = nil
          if self.scrollView.zoomScale > scale {
            self.scrollView.setZoomScale(scale, animated: !UIAccessibility.isReduceMotionEnabled)
          }
        },
      ]
    }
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
