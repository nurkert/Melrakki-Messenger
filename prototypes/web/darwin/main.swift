// SPDX-License-Identifier: AGPL-3.0-or-later
// Shows the invented service in WKWebView and says what the engine asks and tells:
//   swiftc -o web main.swift && ./web PROXY_PORT service.pem TRY...
import Cocoa
import Network
import WebKit

setvbuf(stdout, nil, _IOLBF, 0)
let own = "service.test"
func allowed(_ url: URL?) -> Bool {
  guard let url, url.scheme == "https", let host = url.host else { return false }
  return host == own || host.hasSuffix("." + own)
}

@MainActor final class Visit: NSObject, WKNavigationDelegate, WKUIDelegate {
  let view: WKWebView
  let pem: Data

  init(port: UInt16, pem: Data, agent: String?) {
    self.pem = pem
    let settings = WKWebViewConfiguration()
    settings.websiteDataStore = .nonPersistent()
    if #available(macOS 14.0, *) {
      settings.websiteDataStore.proxyConfigurations = [
        ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!))
      ]
    }
    settings.userContentController.addUserScript(
      WKUserScript(source: "window.early='yes'", injectionTime: .atDocumentStart, forMainFrameOnly: true))
    settings.preferences.javaScriptCanOpenWindowsAutomatically = true
    view = WKWebView(frame: .init(x: 0, y: 0, width: 800, height: 600), configuration: settings)
    super.init()
    view.customUserAgent = agent
    view.navigationDelegate = self
    view.uiDelegate = self
  }

  func open(_ path: String, _ seconds: Double = 2) async {
    view.load(URLRequest(url: URL(string: "https://www.service.test" + path)!))
    try? await Task.sleep(for: .seconds(seconds))
  }

  func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
    let url = action.request.url
    let main = action.targetFrame?.isMainFrame
    let blank = main == false && url?.scheme == "about"
    let good = (allowed(url) || blank) && !action.shouldPerformDownload
    print("ASK \(good ? "yes" : "no") main=\(main.map(String.init) ?? "new") \(action.request.httpMethod ?? "") \(url?.absoluteString.prefix(90) ?? "") headers=\(action.request.allHTTPHeaderFields?.keys.sorted() ?? [])")
    return good ? .allow : .cancel
  }
  func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
    let good = response.canShowMIMEType && !disposition.lowercased().hasPrefix("attachment")
    if !good { print("ANSWER no \(response.response.url?.path ?? "")") }
    return good ? .allow : .cancel
  }
  func webView(_ view: WKWebView, createWebViewWith: WKWebViewConfiguration, for action: WKNavigationAction,
    windowFeatures: WKWindowFeatures) -> WKWebView? {
    print("WINDOW \(action.request.url?.absoluteString ?? "")")
    return nil
  }
  func webView(_ view: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
    print("PERMISSION \(type.rawValue)")
    return .deny
  }
  func webView(_ view: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
    -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    guard let trust = challenge.protectionSpace.serverTrust, !pem.isEmpty,
      let first = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
      SecCertificateCopyData(first) as Data == pem
    else { return (.performDefaultHandling, nil) }
    return (.useCredential, URLCredential(trust: trust))
  }
  func webView(_ view: WKWebView, didFailProvisionalNavigation: WKNavigation!, withError error: Error) {
    print("FAILED \((error as NSError).domain) \((error as NSError).code)")
  }
}

@MainActor func run() async {
  let arguments = CommandLine.arguments
  let port = UInt16(arguments[1])!
  let text = try! String(contentsOfFile: arguments[2], encoding: .utf8)
  let pem = Data(base64Encoded: text.split(separator: "\n").filter { !$0.hasPrefix("-") }.joined())!
  let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 800, height: 600), styleMask: [], backing: .buffered, defer: false)

  print("== certificate that nobody trusts")
  let strict = Visit(port: port, pem: Data(), agent: nil)
  window.contentView = strict.view
  await strict.open("/ok")
  print("ADDRESS \(strict.view.url?.absoluteString ?? "none") title=\(strict.view.title ?? "")")

  print("== sign-in")
  let first = Visit(port: port, pem: pem, agent: "Invented/1.0")
  window.contentView = first.view
  await first.open("/login", 5)
  print("ADDRESS \(first.view.url?.absoluteString ?? "none")")
  for cookie in await first.view.configuration.websiteDataStore.httpCookieStore.allCookies() {
    print("COOKIE \(cookie.name)=\(cookie.value) domain=\(cookie.domain) httpOnly=\(cookie.isHTTPOnly)")
  }
  let result = try? await first.view.callAsyncJavaScript(
    "return await (new Promise(y=>setTimeout(()=>y({a:document.title}),50)))", arguments: [:], in: nil, contentWorld: .page)
  print("RESULT \(result ?? "none")")
  await first.open("/look")
  await first.open("/permissions", 3)
  if arguments.contains("stay") { print("STAY"); return try! await Task.sleep(for: .seconds(100)) }

  print("== next sign-in")
  let next = Visit(port: port, pem: pem, agent: nil)
  window.contentView = next.view
  await next.open("/look")
  print("AGENT \(String(describing: next.view.value(forKey: "userAgent")))")
  for name in arguments.dropFirst(3) where name != "stay" {
    print("== \(name)")
    await next.open("/try/" + name, 1.5)
    print("ADDRESS \(next.view.url?.absoluteString ?? "none")")
  }
  exit(0)
}

NSApplication.shared.setActivationPolicy(.accessory)
Task { @MainActor in await run() }
NSApplication.shared.run()
