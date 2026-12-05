// Perch lives in the menu bar: three small dots at the top of the screen. A click shows or hides the
// window under them. A right click has the rest: settings, updates, quit. There is no Dock icon.
import AppKit
import Carbon.HIToolbox

extension AppDelegate {
  func installStatusItem() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.behavior = []
    if let b = item.button {
      b.image = Self.dots
      b.imagePosition = .imageLeading
      b.target = self
      b.action = #selector(statusClicked)
      // On the way down, not on the way up: the sheet is on screen before the finger has left the button.
      b.sendAction(on: [.leftMouseDown, .rightMouseDown])
      b.toolTip = "Perch. Click to show or hide. Right-click for more."
    }
    statusItem = item
  }

  /// The icon's three dots, in their own colors, so they stand out among the grey icons around them.
  static let dots = frame(nil)

  /// The dots at one moment. With a phase, they are thinking: a wave runs through them, green, then amber,
  /// then red. The dot the wave is on rises a little and lights up; the others wait, dimmed. One turn takes a second.
  static func frame(_ phase: Double?) -> NSImage {
    let img = NSImage(size: NSSize(width: 26, height: 16), flipped: false) { _ in
      let colors = [NSColor(red: 0.37, green: 0.75, blue: 0.47, alpha: 1), NSColor(red: 0.94, green: 0.73, blue: 0.24, alpha: 1), NSColor(red: 0.92, green: 0.37, blue: 0.34, alpha: 1)]
      for (i, c) in colors.enumerated() {
        var lift = 0.0, light = 1.0, grow = 0.0
        if let phase {
          // The wave walks over the three dots in turn and comes round again: 1 on the dot it is on, 0 a dot away.
          let at = phase * 3, d0 = abs(at - Double(i)), dist = min(d0, 3 - d0)
          let w = max(0, 1 - dist)
          lift = 2.2 * w; light = 0.38 + 0.62 * w; grow = 1.0 * w
        }
        let d = 7 + grow
        let r = NSRect(x: 1 + CGFloat(i) * 8.5 + (7 - d) / 2, y: 4.5 + lift - (d - 7) / 2, width: d, height: d)
        if phase != nil, light > 0.8 {
          // A soft glow around the dot that is lit.
          c.withAlphaComponent(0.28 * (light - 0.8) / 0.2).setFill()
          NSBezierPath(ovalIn: r.insetBy(dx: -1.6, dy: -1.6)).fill()
        }
        c.withAlphaComponent(light).setFill()
        NSBezierPath(ovalIn: r).fill()
      }
      return true
    }
    img.isTemplate = false
    return img
  }

  /// How many pull requests have news nobody looked at yet, next to the dots.
  func showNewsCount(_ n: Int) {
    statusItem?.button?.title = n > 0 ? " \(n)" : ""
  }

  @objc func statusClicked() {
    let e = NSApp.currentEvent
    if e?.type == .rightMouseUp || e?.type == .rightMouseDown || e?.modifierFlags.contains(.control) == true { showStatusMenu(); return }
    guard Settings.isSetUp else { showWindow(); return }
    // One click opens, one click closes. "Open" means the user can see it: on this desktop and with no other
    // app's window over it. Whether Perch is the active app says nothing here, because a click on a menu bar
    // icon does not make its app active, and that is what made the window show twice.
    // The quick look belongs to the shortcut alone. The dots bring down their own small sheet.
    toggleDrop()
  }

  /// Shows the window where the user left it, at the size they left it. Only the very first time does it go
  /// under the dots. It is only moved again when it would not fit the screen.
  func bringBack() {
    fitToScreen()
    if window.isMiniaturized { window.deminiaturize(nil) }
    // The window first, so it is on screen before the app has finished coming forward.
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  /// Option-Space, from any app: the same as a click on the dots. Registered with the system, so it needs
  /// no permission and costs nothing while it waits. Control-Option-P, the first shortcut, still works.
  func installHotKey() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
      // The key arrives on the main thread. No hop to a later turn: every millisecond counts here.
      MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.hotKeyPressed() }
      return noErr
    }, 1, &spec, nil, nil)
    let keys: [(Int, Int)] = [(kVK_Space, optionKey), (kVK_ANSI_P, controlKey | optionKey)]
    for (i, k) in keys.enumerated() {
      var ref: EventHotKeyRef?
      let id = EventHotKeyID(signature: OSType(0x50524348), id: UInt32(i + 1))  // "PRCH"
      RegisterEventHotKey(UInt32(k.0), UInt32(k.1), id, GetApplicationEventTarget(), 0, &ref)
    }
  }

  @objc func hotKeyPressed() {
    guard Settings.isSetUp else { showWindow(); return }
    if windowInSight, NSApp.isActive { dismissSummoned(); return }
    drop?.orderOut(nil)
    // Remember who had the keys, so Esc can hand them back.
    let front = NSWorkspace.shared.frontmostApplication
    before = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
    UserDefaults.standard.set(true, forKey: "peekPlaced")
    NotificationCenter.default.post(name: .peekSummoned, object: nil)
    Fit.summon(window, list: prs.opened == nil)
    bringBack()
    summoned = true
    // Things may have changed while the window was away. Once it has drawn, take the height again.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
      guard let self, self.summoned, self.window.showing else { return }
      Fit.summon(self.window, list: self.prs.opened == nil, animate: true)
    }
  }

  /// Esc after the shortcut: the window goes away and the app that was in front gets the keys back.
  func dismissSummoned() {
    summoned = false
    // With an app to hand the keys to, the window stays drawn and only turns clear. Otherwise it goes for real.
    if let b = before, !b.isTerminated { window.veil(); b.activate() } else { window.orderOut(nil) }
    before = nil
  }

  /// True when the window is showing on the desktop in view, with nothing from another app lying over it.
  var windowInSight: Bool {
    guard window.showing, window.isOnActiveSpace, !window.isMiniaturized else { return false }
    let mine = ProcessInfo.processInfo.processIdentifier
    let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements], CGWindowID(window.windowNumber)) as? [[String: Any]] ?? []
    // Screen coordinates here count from the top of the main screen.
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    let me = CGRect(x: window.frame.minX, y: top - window.frame.maxY, width: window.frame.width, height: window.frame.height)
    for w in above {
      guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? Int32) != mine,
            (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
            let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
      let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
      // A sliver of overlap is not "covered". A real part of the window under another one is.
      let o = r.intersection(me)
      if !o.isNull, o.width * o.height > me.width * me.height * 0.12 { return false }
    }
    return true
  }

  /// Puts the window right under the dots, on their screen, and never taller or wider than that screen.
  /// Done before the window is shown, so it does not jump.
  func placeUnderStatusItem() {
    guard let b = statusItem?.button, let bw = b.window, let screen = bw.screen ?? NSScreen.main else { return }
    let at = bw.convertToScreen(b.convert(b.bounds, to: nil))
    let v = screen.visibleFrame
    var f = window.frame
    f.size.height = min(f.height, v.height - 12)
    f.size.width = min(f.width, v.width - 16)
    f.origin.x = min(max(at.midX - f.width / 2, v.minX + 8), v.maxX - f.width - 8)
    f.origin.y = v.maxY - f.height - 4
    if f != window.frame { window.setFrame(f, display: false) }
  }

  /// Keeps a window that is shown some other way (a news pill, the end of the welcome) inside its screen.
  func fitToScreen() {
    guard let screen = window.screen ?? NSScreen.main else { return }
    let v = screen.visibleFrame
    var f = window.frame
    // A frame set in code is not held to the smallest size, so a window could come back shorter than its page.
    if f.height < window.minSize.height { f.origin.y -= window.minSize.height - f.height; f.size.height = window.minSize.height }
    f.size.width = max(f.width, window.minSize.width)
    f.size.height = min(f.height, v.height - 12)
    f.size.width = min(f.width, v.width - 16)
    f.origin.x = min(max(f.minX, v.minX + 8), v.maxX - f.width - 8)
    f.origin.y = min(max(f.minY, v.minY + 4), v.maxY - f.height - 4)
    if f != window.frame { window.setFrame(f, display: false) }
  }

  private func showStatusMenu() {
    let m = NSMenu()
    func add(_ title: String, _ sel: Selector, _ key: String = "") { m.addItem(withTitle: title, action: sel, keyEquivalent: key).target = self }
    m.addItem(withTitle: "Open Perch", action: #selector(showWindow), keyEquivalent: "p").target = self
    m.items.last?.keyEquivalentModifierMask = [.control, .option]
    add("Refresh", #selector(refreshAll), "r")
    m.addItem(.separator())
    add("Settings…", #selector(openSettings), ",")
    add("Perch Wrapped", #selector(openWrapped))
    add("Check for Updates…", #selector(checkForUpdates))
    m.addItem(.separator())
    m.addItem(withTitle: "Perch \(Updater.current)", action: nil, keyEquivalent: "").isEnabled = false
    m.addItem(withTitle: "Quit Perch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    statusItem?.menu = m
    statusItem?.button?.performClick(nil)
    statusItem?.menu = nil
  }
}

/// Shows on the menu bar dots that the AI is at work. Every call to it is counted, so overlapping calls keep the
/// wave going until the last one is done. The frames are drawn once and reused, so the wave costs next to nothing.
@MainActor
enum Thinking {
  private static var busy = 0
  private static var timer: Timer?
  private static var tick = 0
  private static let steps = 24
  private static let frames: [NSImage] = (0..<steps).map { AppDelegate.frame(Double($0) / Double(steps)) }
  private static var who = ""

  static func begin(_ assistant: Assistant) {
    busy += 1
    who = "\(assistant.name), on \(assistant.model)"
    guard timer == nil, let b = button else { return }
    b.toolTip = "Perch is reading with \(who)"
    let t = Timer(timeInterval: 1.0 / Double(steps), repeats: true) { _ in
      Task { @MainActor in
        tick = (tick + 1) % steps
        button?.image = frames[tick]
      }
    }
    RunLoop.main.add(t, forMode: .common)  // keeps moving while a menu is open
    timer = t
  }

  static func end() {
    busy = max(0, busy - 1)
    guard busy == 0 else { return }
    timer?.invalidate(); timer = nil; tick = 0
    button?.image = AppDelegate.dots
    button?.toolTip = "Perch. Click to show or hide. Right-click for more."
  }

  static var isBusy: Bool { busy > 0 }
  private static var button: NSStatusBarButton? { (NSApp.delegate as? AppDelegate)?.statusItem?.button }
}
