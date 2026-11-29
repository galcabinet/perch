// Perch lives in the menu bar: three small dots at the top of the screen. A click shows or hides the
// window under them. A right click has the rest: settings, updates, quit. There is no Dock icon.
import AppKit

extension AppDelegate {
  func installStatusItem() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.behavior = []
    if let b = item.button {
      b.image = Self.dots
      b.imagePosition = .imageLeading
      b.target = self
      b.action = #selector(statusClicked)
      b.sendAction(on: [.leftMouseUp, .rightMouseUp])
      b.toolTip = "Perch. Click to show or hide. Right-click for more."
    }
    statusItem = item
  }

  /// The icon's three dots, in their own colors, so they stand out among the grey icons around them.
  static let dots: NSImage = {
    let img = NSImage(size: NSSize(width: 26, height: 16), flipped: false) { _ in
      let colors = [NSColor(red: 0.37, green: 0.75, blue: 0.47, alpha: 1), NSColor(red: 0.94, green: 0.73, blue: 0.24, alpha: 1), NSColor(red: 0.92, green: 0.37, blue: 0.34, alpha: 1)]
      for (i, c) in colors.enumerated() {
        c.setFill()
        NSBezierPath(ovalIn: NSRect(x: 1 + CGFloat(i) * 8.5, y: 4.5, width: 7, height: 7)).fill()
      }
      return true
    }
    img.isTemplate = false
    return img
  }()

  /// How many pull requests have news nobody looked at yet, next to the dots.
  func showNewsCount(_ n: Int) {
    statusItem?.button?.title = n > 0 ? " \(n)" : ""
  }

  @objc func statusClicked() {
    let e = NSApp.currentEvent
    if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true { showStatusMenu(); return }
    // A click hides a window that is in front, and brings up one that is hidden or behind other apps.
    if Settings.isSetUp, window.isVisible, window.isKeyWindow, NSApp.isActive { window.orderOut(nil); return }
    let fresh = !window.isVisible
    showWindow()
    if fresh, Settings.isSetUp { placeUnderStatusItem() }
  }

  /// Puts the window right under the dots, inside the screen.
  private func placeUnderStatusItem() {
    guard let b = statusItem?.button, let bw = b.window, let screen = bw.screen ?? NSScreen.main else { return }
    let at = bw.convertToScreen(b.convert(b.bounds, to: nil))
    let v = screen.visibleFrame
    var f = window.frame
    f.size.height = min(f.height, v.height - 8)
    f.origin.x = min(max(at.midX - f.width / 2, v.minX + 8), v.maxX - f.width - 8)
    f.origin.y = v.maxY - f.height - 4
    window.setFrame(f, display: true)
  }

  private func showStatusMenu() {
    let m = NSMenu()
    func add(_ title: String, _ sel: Selector, _ key: String = "") { m.addItem(withTitle: title, action: sel, keyEquivalent: key).target = self }
    add("Open Perch", #selector(showWindow))
    add("Refresh", #selector(refreshAll), "r")
    m.addItem(.separator())
    add("Settings…", #selector(openSettings), ",")
    add("Check for Updates…", #selector(checkForUpdates))
    m.addItem(.separator())
    m.addItem(withTitle: "Perch \(Updater.current)", action: nil, keyEquivalent: "").isEnabled = false
    m.addItem(withTitle: "Quit Perch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    statusItem?.menu = m
    statusItem?.button?.performClick(nil)
    statusItem?.menu = nil
  }
}
