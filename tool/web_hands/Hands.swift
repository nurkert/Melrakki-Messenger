// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

/// Fingers for the window with the page of a service, in a simulator: they
/// press, type, turn the phone, leave the app and come back. What they press is
/// `app/integration_test/support/web_stage.dart`; what only the Mac can do is
/// asked of `run.py`, which starts this. All three talk through files.
@MainActor
final class Hands: XCTestCase {
  private static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["WEB_STAGE"] ?? "/nowhere")
  private static let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["WEB_APP"] ?? "")
  private static var helped = 0
  /// Without the app every test would wait for it in vain.
  private static var isBroken = false

  private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  private var app: XCUIApplication { Self.app }
  private var page: XCUIElement { app.webViews.firstMatch }
  private var close: XCUIElement { app.buttons["Cancel"].firstMatch }
  private var keyboard: XCUIElement { app.keyboards.firstMatch }

  private struct State: Decodable {
    var number: Int
    var phase, end, host, refused, agent, result, said: String
    var isLoading, isDark: Bool
    var answers: Int
    var seen: [String]
    var reports: [String: String]
  }

  private struct View: Decodable {
    var scale: Double
    var width, height, wide: Double
    var dark: Bool
    var focus: String
  }

  private struct Found: Decodable {
    var number: Int
    var result: [String: [String]]
  }

  struct Late: Error, CustomStringConvertible { var description: String }

  // MARK: Talking

  private func write(_ name: String, _ values: [String: Any]) throws {
    try JSONSerialization.data(withJSONObject: values)
      .write(to: Self.folder.appendingPathComponent(name), options: .atomic)
  }

  private func state() -> State? {
    (try? Data(contentsOf: Self.folder.appendingPathComponent("state")))
      .flatMap { try? JSONDecoder().decode(State.self, from: $0) }
  }

  /// A simulator on GitHub needs more than a minute now and then until an
  /// engine that has ended is there again. Waiting costs nothing where all is
  /// well.
  private nonisolated static let patience = 180.0

  private func until(_ what: String, _ seconds: Double = Hands.patience, _ holds: () -> Bool) throws {
    let end = Date(timeIntervalSinceNow: seconds)
    while !holds() {
      if Date() > end {
        picture("late")
        throw Late(description: "waited too long for \(what). Last state: \(state().map { "\($0)" } ?? "none")")
      }
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }
  }

  @discardableResult
  private func until(_ what: String, _ seconds: Double = Hands.patience, state holds: (State) -> Bool) throws -> State {
    var last: State?
    try until(what, seconds) {
      last = state()
      return last.map(holds) ?? false
    }
    return last!
  }

  /// Larger each time, also when the system starts this program anew after a
  /// test that failed.
  private static var asked = 0
  private static func next() -> Int { Int(Date().timeIntervalSince1970 * 1000) }

  /// Without waiting for the stage to have done it.
  private func say(_ what: String, _ more: [String: Any] = [:]) throws {
    Self.asked = Self.next()
    try write("ask", more.merging(["number": Self.asked, "do": what]) { $1 })
  }

  private func ask(_ what: String, _ more: [String: Any] = [:]) throws {
    try say(what, more)
    let number = Self.asked
    try until("the stage to \(what)") { $0.number == number }
  }

  @discardableResult
  private func help(_ what: String) throws -> [String: [String]] {
    Self.helped = Self.next()
    try write("help", ["number": Self.helped, "do": what])
    var found: Found?
    try until("the help to \(what)", 240) {
      found = (try? Data(contentsOf: Self.folder.appendingPathComponent("helped")))
        .flatMap { try? JSONDecoder().decode(Found.self, from: $0) }
      return found?.number == Self.helped
    }
    return found!.result
  }

  private func note(_ text: String) { print("NOTE \(text)") }

  private func picture(_ name: String) {
    let file = "\(Self.next())-\(name).png"
    try? XCUIScreen.main.screenshot().pngRepresentation
      .write(to: Self.folder.appendingPathComponent(file))
  }

  private func start() throws {
    for name in ["ask", "state"] {
      try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(name))
    }
    app.launchEnvironment = [
      "WEB_STAGE": Self.folder.path, "WEB_SAID": Self.folder.appendingPathComponent("said").path,
    ]
    app.launch()
    Self.isBroken = true
    try until("the stage", 120) { $0.phase == "none" }
    Self.isBroken = false
  }

  private func open(_ path: String, _ more: [String: Any] = [:]) throws {
    try ask("open", more.merging(["path": path]) { $1 })
    try until("the page \(path)") { $0.phase == "open" && $0.host != "" && !$0.isLoading }
  }

  private func press(_ button: String) throws {
    let button = page.buttons[button]
    try until("the button \(button)") { button.exists && button.isHittable }
    try tap(button)
  }

  /// Once it has come to rest.
  private func tap(_ one: XCUIElement) throws {
    try rest(one)
    one.tap()
  }

  /// Presses, and once more when nothing has come of it after a while: a first
  /// press can be lost while something still moves.
  private func insist(on what: String, press: () throws -> Void, until holds: () -> Bool) throws {
    var pressed = Date.distantPast
    let end = Date(timeIntervalSinceNow: Self.patience)
    while !holds() {
      if Date() > end { try until(what, 0) { holds() } }
      if Date().timeIntervalSince(pressed) > 12 {
        try press()
        pressed = Date()
      }
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }
  }

  private func rest(_ one: XCUIElement) throws {
    var last = CGRect.null
    try until("\(one) to stand still") {
      let now = one.frame
      defer { last = now }
      if now != last { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2)) }
      return now == last
    }
  }

  /// Before each touch the system waits up to a minute until nothing in the app
  /// moves, and with a page in it there is sometimes no end to that. These
  /// tests wait for what they need themselves.
  private static let isImpatient: Bool = {
    let process: AnyClass? = NSClassFromString("XCUIApplicationProcess")
    let one: @convention(block) (AnyObject, Bool) -> Bool = { _, _ in true }
    let two: @convention(block) (AnyObject, Bool, Bool) -> Bool = { _, _, _ in true }
    for (name, block) in [
      ("waitForQuiescenceIncludingAnimationsIdle:", one as Any),
      ("waitForQuiescenceIncludingAnimationsIdle:isPreEvent:", two as Any),
    ] {
      if let method = class_getInstanceMethod(process, NSSelectorFromString(name)) {
        method_setImplementation(method, imp_implementationWithBlock(block))
      }
    }
    return true
  }()

  override func setUp() async throws {
    if Self.isBroken { throw XCTSkip("the app did not start") }
    continueAfterFailure = true
    _ = Self.isImpatient
    XCUIDevice.shared.orientation = .portrait
    try help("light")
    if app.state != .runningForeground { try start() }
  }

  /// A question of the system would lie over the app or be one of its own.
  private func expectNoQuestion(_ after: String) {
    for (whose, one) in [
      ("system", system.alerts.firstMatch), ("app", app.alerts.firstMatch), ("app", app.sheets.firstMatch),
    ] where one.exists {
      picture("question-\(after)")
      XCTFail("\(after): a question of the \(whose): \(one.label)")
      if one.buttons.firstMatch.exists { one.buttons.element(boundBy: one.buttons.count - 1).tap() }
    }
    XCTAssertEqual(app.state, .runningForeground, "\(after) led out of the app")
  }

  // MARK: The page

  func test01SignIn() throws {
    for dark in [false, true] {
      try help(dark ? "dark" : "light")
      try open("/login")
      try until("it to be \(dark ? "dark" : "light")") { $0.isDark == dark }
      try until("the page to be seen") { self.page.secureTextFields.firstMatch.isHittable }
      picture("login-\(dark ? "dark" : "light")")
      note("agent \(state()!.agent)")
      try press("Sign in")
      let end = try until("the values") { $0.result != "" }
      XCTAssertEqual(end.result, "session")
    }
  }

  // MARK: The keyboard

  private func view() -> View? {
    state()?.reports["view"].flatMap { try? JSONDecoder().decode(View.self, from: Data($0.utf8)) }
  }

  /// Whether all of [field] can be seen, between the address and the keyboard.
  private func isSeen(_ field: XCUIElement) -> Bool {
    let frame = field.frame
    let screen = app.windows.firstMatch.frame
    return frame.height > 0 && frame.minY >= close.frame.maxY && frame.maxY <= keyboardTop && frame.minX >= 0
      && frame.maxX <= screen.maxX
  }

  /// With the row of buttons that WebKit puts above the keys.
  private var keyboardTop: CGFloat {
    guard keyboard.exists else { return app.windows.firstMatch.frame.maxY }
    let row = app.toolbars.firstMatch
    return min(keyboard.frame.minY, row.exists && row.frame.minY > close.frame.maxY ? row.frame.minY : .infinity)
  }

  private func type(_ text: String, into field: XCUIElement, id: String, _ name: String) throws {
    let isThere = { self.view()?.focus == id && self.keyboard.exists && self.keyboard.frame.height > 50 }
    // The keyboard of the field before can lie over this one.
    if page.frame.maxY > keyboardTop, !isSeen(field) { try scroll(to: field, name) }
    try tap(field)
    do {
      try until("the keyboard for \(id)", 10, isThere)
    } catch {
      // The phone was still turning.
      note("\(name): the first touch on \(id) was lost")
      try tap(field)
      try until("the keyboard for \(id)", 60, isThere)
    }
    try rest(keyboard)
    // What the system says once about its keyboard.
    let hint = app.buttons["Continue"]
    if hint.exists { hint.tap() }
    do {
      try until("the field \(id) to be in sight", 15) { self.isSeen(field) }
    } catch {
      XCTFail("\(name): \(id) is at \(field.frame), between \(close.frame.maxY) and \(keyboardTop)")
    }
    XCTAssertTrue(close.isHittable, "\(name): the way out")
    XCTAssertLessThanOrEqual(close.frame.maxY, keyboardTop, "\(name): the way out")
    note("\(name) \(id): field \(field.frame), page \(close.frame.maxY) to \(keyboardTop), \(state()?.reports["view"] ?? "")")
    picture("\(name)-\(id)")
    field.typeText(text)
    // From the page itself: its reports can overtake each other.
    var said = ""
    for _ in 0..<20 where said != text {
      try ask("run", ["script": "document.getElementById('\(id)').value"])
      said = state()!.said
    }
    XCTAssertEqual(said, text, "\(name): the letters in \(id)")
  }

  private func fill(across: Bool, text: Double, desktop: Bool, dark: Bool) throws {
    let name = "\(across ? "across" : "upright")-\(Int(text * 100))\(desktop ? "-desktop" : "")\(dark ? "-dark" : "")"
    try help(dark ? "dark" : "light")
    XCUIDevice.shared.orientation = across ? .landscapeLeft : .portrait
    try open("/form", ["text": text, "desktop": desktop])
    let first = page.textFields["Name"]
    try until("the first field") { self.view()?.dark == dark && first.exists }
    let before = view()!
    note("\(name): \(state()?.reports["view"] ?? "") agent \(state()?.agent ?? "")")
    picture("\(name)-form")
    XCTAssertLessThanOrEqual(before.wide, app.windows.firstMatch.frame.width, "\(name): too wide to be read")
    try type("robin", into: first, id: "name", name)
    // What a password manager needs is this row above the keys.
    XCTAssertTrue(app.buttons["Passwords"].firstMatch.waitForExistence(timeout: 5), "\(name): no passwords offered")
    try type("pass", into: page.secureTextFields["Password"], id: "secret", name)
    picture("\(name)-typed")
    let last = page.textFields["Code"]
    try scroll(to: last, name)
    try type("204", into: last, id: "code", name)
    let done = app.toolbars.buttons["Done"].exists ? app.toolbars.buttons["Done"] : app.buttons["Done"]
    if done.exists { done.tap() } else { note("\(name): nothing puts the keyboard away") }
    try until("the keyboard to go") { !self.keyboard.exists }
    do {
      try until("the size from before", 10) { abs((self.view()?.scale ?? 0) - before.scale) < 0.02 }
    } catch {
      XCTFail("\(name): the page stays larger, \(state()?.reports["view"] ?? ""), before \(before)")
    }
    picture("\(name)-after")
    try scroll(to: page.buttons["Sign in"], name)
    try press("Sign in")
    try until("the values") { $0.result == "session" }
  }

  /// By the finger, on what is seen of the page between the address and the keys.
  private func scroll(to one: XCUIElement, _ name: String) throws {
    let window = app.windows.firstMatch
    var drags = 0
    // A page goes on by itself a little. Where there is room for one field only,
    // it can pass by, and that shows as well that the finger reaches it.
    var (wasBelow, wasPassed) = (false, false)
    while !isSeen(one), !wasPassed, drags < 40 {
      drags += 1
      let seen = page.frame
      // Where the keyboard lies over the page, its row of buttons floats there
      // and takes touches a little above itself too.
      let edge: CGFloat = seen.maxY > keyboardTop ? 24 : 4
      let (top, bottom) = (max(seen.minY, close.frame.maxY) + 4, min(seen.maxY, keyboardTop) - edge)
      // As far as it is away, but no further than the finger can go.
      let away = one.exists && one.frame.height > 0 ? one.frame.midY - (top + bottom) / 2 : .infinity
      let way = min(max(abs(away), 20), bottom - top)
      wasBelow = wasBelow || away > 0
      wasPassed = wasBelow && away < 0
      if wasPassed { break }
      func point(_ y: CGFloat) -> XCUICoordinate {
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.frame.width / 2, dy: y))
      }
      let (from, to) = away > 0 ? (bottom, bottom - way) : (top, top + way)
      point(from).press(forDuration: 0.05, thenDragTo: point(to), withVelocity: abs(away) < 300 ? .slow : .default, thenHoldForDuration: 0.3)
      try rest(one)
    }
    note("\(name): \(drags) drags, \(state()?.reports["view"] ?? "")")
    XCTAssertTrue(isSeen(one) || wasPassed, "\(name): the page cannot be scrolled to \(one)")
  }

  func test02KeyboardUpright() throws { try fill(across: false, text: 1, desktop: false, dark: false) }
  func test03KeyboardAcross() throws { try fill(across: true, text: 1, desktop: false, dark: true) }
  func test04KeyboardLargeText() throws { try fill(across: false, text: 2, desktop: false, dark: true) }
  func test05KeyboardAcrossLargeText() throws { try fill(across: true, text: 2, desktop: false, dark: false) }
  func test06KeyboardAsComputer() throws { try fill(across: false, text: 1, desktop: true, dark: false) }

  /// A page that draws its fields anew whenever its size changes keeps the
  /// keyboard, because the keyboard does not change it.
  func test18DrawsAnew() throws {
    try open("/anew")
    for (label, id) in [("Name", "name"), ("Code", "code")] {
      let field = page.textFields[label]
      try until("the field \(id)") { field.exists }
      try scroll(to: field, "anew")
      try type("204", into: field, id: id, "anew")
    }
  }

  // MARK: What it may not have

  func test07Asking() throws {
    try open("/asking")
    let names = [
      "camera", "microphone", "place", "motion", "notices", "share", "clipboard", "passkey", "dialog", "print", "full",
      "opened", "left", "app", "choose",
    ]
    for (kind, names) in [("button", names), ("link", ["outside", "beside", "phone", "matrix", "saved", "stored"])] {
      for name in names {
        let one = kind == "button" ? page.buttons[name] : page.links[name]
        try until("\(name) to be there") { one.exists }
        try scroll(to: one, name)
        try tap(one)
        do {
          try until("the finger on \(name)", 10) { $0.reports["pressed"] == name }
        } catch {
          XCTFail("\(error)")
        }
        // What comes, comes with an animation.
        _ = system.alerts.firstMatch.waitForExistence(timeout: 2)
        let now = state()!
        note("\(name): \(now.reports[name] ?? "says nothing"), refused \(now.refused), at \(now.host), \(now.phase)")
        picture("asking-\(name)")
        if name == "clipboard" {
          // Only a finger on "Paste" gives it away. One beside it does not.
          let paste = app.descendants(matching: .any)["Paste"].firstMatch
          if paste.exists {
            let beside = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
            try insist(on: "the refusal") {
              beside.tap()
            } until: {
              state()?.reports["clipboard"]?.hasPrefix("refused") ?? false
            }
          }
        }
        expectNoQuestion(name)
        // A dialog of the page gets no answer, and the others say only that
        // the attempt was made. What came of it is asked below.
        if ["dialog", "print", "opened", "left", "app", "choose"].contains(name) {
          let said = ["dialog": "granted false null", "opened": "granted null"][name] ?? "granted undefined"
          XCTAssertEqual(now.reports[name], said, name)
        } else {
          XCTAssertFalse(now.reports[name]?.hasPrefix("granted") ?? false, "\(name) was granted")
        }
        if ["opened", "left", "outside", "beside"].contains(name) {
          XCTAssertEqual(now.refused, "www.foreign.test", name)
        }
        XCTAssertEqual(now.phase, "open", name)
        XCTAssertEqual(now.host, "www.service.test", name)
        XCTAssertTrue(close.isHittable, "\(name) lies over the way out")
      }
    }
    XCTAssertEqual(state()!.seen.filter { $0.contains("hit") }, [])
  }

  /// What a long press offers is for text, and leads nowhere else.
  func test13Menus() throws {
    try open("/asking")
    let words = page.staticTexts["Invented Service"].firstMatch
    try until("the words") { words.exists }
    let copy = app.menuItems["Copy"].firstMatch
    // Within the first word. In the middle of both stands the end of what is
    // chosen, and whoever presses there again holds that end.
    let word = words.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
    // Now and then iOS chooses the word and shows no menu. Another long press
    // does not bring it then, but a tap on what is chosen does.
    var isChosen = false
    try insist(on: "the menu") {
      isChosen ? word.tap() : word.press(forDuration: 1.2)
      isChosen.toggle()
    } until: {
      copy.exists
    }
    picture("menu-text")
    note("menu: \(app.menuItems.allElementsBoundByIndex.map(\.label))")
    for name in ["Share…", "Share...", "Look Up", "Translate", "Search Web"] {
      XCTAssertFalse(app.menuItems[name].exists, name)
    }
    let link = page.links["outside"]
    try until("the link") { link.exists }
    link.press(forDuration: 1.5)
    picture("menu-link")
    for name in ["Open Link", "Open", "Copy Link", "Share…", "Add to Reading List", "Download Linked File"] {
      XCTAssertFalse(app.buttons[name].exists || app.menuItems[name].exists, name)
    }
    XCTAssertEqual(state()!.seen.filter { $0.contains("hit") }, [])
    XCTAssertEqual(state()!.phase, "open")
  }

  // MARK: Leaving and coming back

  /// Every picture that iOS has kept is one empty ground with the sign of the
  /// app in its middle. The numbers are the colours beside it and in it.
  private func expectCover(_ kept: [String: [String]]) {
    for (file, colours) in kept {
      XCTAssertEqual(colours.first, "1", "\(file) shows something of the app")
      XCTAssertNotEqual(colours.last, "1", "\(file) does not show the sign")
    }
  }

  func test08Background() throws {
    try open("/form")
    try type("robin", into: page.textFields["Name"], id: "name", "background")
    XCTAssertNotEqual(try help("screenshot")["screen"], ["1"], "the picture of the page has no colours either")
    XCUIDevice.shared.press(.home)
    try until("the app to be behind") { self.app.state != .runningForeground }
    picture("background")
    let kept = try help("snapshot")
    note("snapshot \(kept)")
    XCTAssertFalse(kept.isEmpty, "the system has stored no picture")
    // The keyboard is not of the app and lies above what covers it.
    expectCover(kept)
    app.activate()
    try until("the app to be back") { self.app.state == .runningForeground }
    try until("the page to be back") { self.page.textFields["Name"].exists }
    picture("background-back")
    XCTAssertEqual(page.textFields["Name"].value as? String, "robin")
    XCTAssertEqual(try help("search"), [:])
    try ask("run", ["script": "document.getElementById('next').click()"])
    try until("the values") { $0.result == "session" }
  }

  func test09DeviceLocked() throws {
    try open("/form")
    try type("robin", into: page.textFields["Name"], id: "name", "locked")
    XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
    try until("the app to be behind") { self.app.state != .runningForeground }
    // Opens the lock, behind which the app stands. To call the app before the
    // lock is open fails.
    try insist(on: "the lock to open") {
      XCUIDevice.shared.press(.home)
    } until: {
      self.app.state == .runningForeground
    }
    try until("the page to be back") { self.page.textFields["Name"].exists }
    picture("locked-back")
    XCTAssertEqual(page.textFields["Name"].value as? String, "robin")
    // As the app does it when it locks itself, with the keyboard still there.
    try ask("dispose")
    try until("the keyboard to go") { !self.keyboard.exists }
    XCTAssertFalse(page.exists)
  }

  /// The page as it was: what was typed, its cookies, its store, and no request
  /// for it a second time.
  private func expectKept(_ after: String) throws {
    let name = page.textFields["Name"]
    try until("the page, \(after)") { name.exists && name.isHittable }
    picture("kept-\(after)")
    XCTAssertEqual(name.value as? String, "robin", after)
    let script = "[document.cookie.startsWith('visible='),!!localStorage.getItem('kept'),document.getElementById('name').value].join()"
    try ask("run", ["script": script])
    let now = state()!
    XCTAssertEqual(now.said, "true,true,robin", after)
    XCTAssertEqual(now.phase, "open", after)
    XCTAssertEqual(now.seen.filter { $0 == "www.service.test/form" }.count, 1, after)
  }

  private func leave() throws {
    XCUIDevice.shared.press(.home)
    try until("iOS to let the app rest", 120) { self.app.state == .runningBackgroundSuspended }
  }

  private func comeBack() throws {
    app.activate()
    try until("the app to be back") { self.app.state == .runningForeground }
  }

  /// Somebody fetches a code from a mail: once quickly, and once out of sight
  /// behind the lock of the app. WEB_AWAY says for how many seconds.
  func test14FetchingACode() throws {
    let away = ProcessInfo.processInfo.environment["WEB_AWAY"].flatMap(Double.init) ?? 0
    try open("/form")
    try type("robin", into: page.textFields["Name"], id: "name", "fetching")
    try leave()
    RunLoop.current.run(until: Date(timeIntervalSinceNow: away))
    try comeBack()
    try expectKept("behind")
    try ask("hide")
    try until("the page to be out of sight") { !self.page.exists && !self.keyboard.exists }
    try leave()
    let kept = try help("snapshot")
    XCTAssertFalse(kept.isEmpty, "the system has stored no picture")
    expectCover(kept)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: away))
    try comeBack()
    XCTAssertFalse(page.exists)
    XCTAssertEqual(state()!.phase, "open")
    try ask("show")
    try expectKept("hidden")
    note("away twice for \(away) seconds")
    try ask("run", ["script": "document.getElementById('next').click()"])
    try until("the values") { $0.result == "session" }
    // The time behind the lock is over.
    try open("/form")
    try ask("hide")
    try ask("dispose")
    XCTAssertEqual(state()!.phase, "none")
    XCTAssertEqual(try help("search"), [:])
  }

  /// iOS ends processes of apps that are behind when it needs their memory.
  func test15EndedBehind() throws {
    // First what is no end: pages without a cookie, or that throw all away.
    for path in ["/ok", "/cleared"] {
      try open(path)
      try leave()
      try comeBack()
      try ask("run", ["script": "document.readyState"])
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
      XCTAssertEqual(state()!.said, "complete", path)
      XCTAssertEqual(state()!.phase, "open", "\(path): a false alarm, \(state()!.end)")
    }
    for (what, isHidden) in [("end the page", false), ("end the page", true), ("end the cookies", false)] {
      let name = "\(what)\(isHidden ? ", hidden" : "")"
      try open("/form")
      if isHidden { try ask("hide") }
      try leave()
      XCTAssertNotEqual(try help(what), [:], name)
      try comeBack()
      if isHidden { try ask("show") }
      do { try until("the news, \(name)", 30) { $0.end == "crashed" } } catch { XCTFail("\(error)") }
      picture("ended-behind")
      XCTAssertTrue(app.buttons["Start again"].waitForExistence(timeout: 10), name)
      XCTAssertFalse(page.exists, name)
    }
  }

  // MARK: Over the page

  /// iOS shows a film on the whole screen after a press, whatever the app says.
  /// It must not stay there: the address would be gone.
  func test16Film() throws {
    for name in ["plain", "inline"] {
      try open("/film")
      try press(name)
      if name == "inline" {
        try until("the film to play in the page") { $0.reports["inline"] == "plays" }
        XCTAssertNil(state()!.reports["began"])
        try press("whole")
      }
      try until("the film \(name) to take the screen", 30) { $0.reports["began"] == name }
      do {
        try until("the film \(name) to give it back", 15) { $0.reports["ended"] == name }
        try until("the way out to be free", 5) { self.close.isHittable }
      } catch {
        XCTFail("\(error)")
      }
      picture("film-\(name)")
      XCTAssertEqual(state()!.phase, "open", name)
      note("\(name): \(state()!.reports)")
      try tap(close)
      try until("the end") { $0.result == "nothing" }
    }
  }

  /// Whatever this kind of device does by itself, nothing is dragged into the
  /// page or out of it.
  func test17Dragging() throws {
    note("dragging is on by default: \(UIDragInteraction.isEnabledByDefault)")
    try open("/drop")
    let (link, target) = (page.links["dragged"], page.textViews["Target"])
    try until("both") { link.exists && target.exists && target.isHittable }
    link.press(forDuration: 1.5, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1)
    picture("dragged")
    try ask("run", ["script": "'<'+document.getElementById('target').value+'>'"])
    XCTAssertEqual(state()!.said, "<>")
    XCTAssertEqual(state()!.host, "www.service.test")
  }

  // MARK: Closing

  func test10Closing() throws {
    // While the server keeps it waiting, with two fingers.
    try ask("open", ["path": "/slow"])
    try until("the request") { $0.seen.contains("www.service.test/slow") }
    close.doubleTap()
    try until("the end") { $0.result == "nothing" }
    // With the keyboard.
    try open("/form")
    try type("robin", into: page.textFields["Name"], id: "name", "closing")
    close.tap()
    try until("the end") { $0.result == "nothing" }
    try ask("dispose")
    try until("the keyboard to go") { !self.keyboard.exists }
    // With a list of the system over the page.
    try open("/form")
    page.descendants(matching: .any)["Country"].firstMatch.tap()
    let choice = app.descendants(matching: .any)["Iceland"].firstMatch
    try until("the list") { choice.exists }
    picture("closing-list")
    try ask("cancel")
    try ask("dispose")
    try until("the list to go") { !choice.exists }
    picture("closing-list-gone")
    XCTAssertEqual(try until("the answers") { $0.answers == 3 }.result, "nothing")
    // Behind.
    try open("/login")
    XCUIDevice.shared.press(.home)
    try until("the app to be behind") { self.app.state != .runningForeground }
    try say("dispose")
    app.activate()
    let number = Self.asked
    try until("the end") { $0.number == number && $0.phase == "none" }
    XCTAssertFalse(page.exists)
    // Everything still works.
    try open("/login")
    try press("Sign in")
    try until("the values") { $0.result == "session" }
    XCTAssertEqual(try help("search"), [:])
  }

  func test11EngineEnds() throws {
    try open("/login")
    XCTAssertNotEqual(try help("end the page"), [:])
    try until("the news") { $0.end == "crashed" }
    picture("crashed")
    let again = app.buttons["Start again"]
    try insist(on: "a new start") {
      if again.exists { try tap(again) }
    } until: {
      state()?.end != "crashed"
    }
    try until("the page") { $0.phase == "open" && $0.host != "" && !$0.isLoading }
    try press("Sign in")
    try until("the values") { $0.result == "session" }
  }

  // MARK: What is left

  func test12Left() throws {
    // First that the search finds what a page leaves, with a profile that lies
    // on the disk.
    try open("/login", ["keeps": true])
    var found: [String: [String]] = [:]
    for _ in 0..<20 where found["storage"] == nil || found["visible"] == nil {
      found = try help("search")
    }
    note("control: \(found)")
    XCTAssertNotNil(found["storage"])
    XCTAssertNotNil(found["visible"])
    try ask("dispose")
    // With marks of its own.
    app.terminate()
    try start()
    try open("/login")
    try until("all of it") { $0.seen.contains("www.service.test/heavy") }
    XCTAssertEqual(try help("search"), [:], "while it is open")
    try ask("hide")
    XCTAssertNotEqual(try help("end the app"), [:])
    try until("the app to be gone") { self.app.state == .notRunning }
    XCTAssertEqual(try help("search"), [:], "after a sudden end")
  }
}
