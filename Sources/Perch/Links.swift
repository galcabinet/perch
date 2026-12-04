// Links to pull requests from anywhere on the Mac (Slack, Mail, notes) can open in Perch. Off unless the user
// turns it on in Settings. macOS sends a link to one app only, the default browser, so Perch takes that place
// and hands every other link straight on to the browser the user had. Only links to pull requests of the
// repositories Perch watches stay in Perch: no other GitHub page, and no other site.
import AppKit

@MainActor
enum Links {
  private static let probe = URL(string: "https://example.com")!

  /// Off unless the user turned it on.
  static var wanted: Bool {
    get { UserDefaults.standard.bool(forKey: "openLinks") }
    set { UserDefaults.standard.set(newValue, forKey: "openLinks") }
  }

  /// True when macOS sends web links to Perch.
  static var active: Bool {
    NSWorkspace.shared.urlForApplication(toOpen: probe)?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
  }

  /// The browser links go on to: the one that was the default before Perch, or Safari.
  static var browser: URL? {
    let ws = NSWorkspace.shared
    if let id = UserDefaults.standard.string(forKey: "realBrowser"), id != Bundle.main.bundleIdentifier,
       let u = ws.urlForApplication(withBundleIdentifier: id) { return u }
    if let u = ws.urlForApplication(toOpen: probe), u.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL { return u }
    return ws.urlForApplication(withBundleIdentifier: "com.apple.Safari")
  }

  /// Asks macOS to send web links to Perch. macOS asks the user to confirm, once.
  static func take() {
    guard Bundle.main.bundlePath.hasSuffix(".app"), !active else { return }
    if let now = NSWorkspace.shared.urlForApplication(toOpen: probe), let id = Bundle(url: now)?.bundleIdentifier, id != Bundle.main.bundleIdentifier {
      UserDefaults.standard.set(id, forKey: "realBrowser")
    }
    for scheme in ["https", "http"] {
      NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme) { _ in }
    }
  }

  /// Gives web links back to the browser the user had.
  static func giveBack() {
    guard active, let b = browser else { return }
    for scheme in ["https", "http"] {
      NSWorkspace.shared.setDefaultApplication(at: b, toOpenURLsWithScheme: scheme) { _ in }
    }
  }

  /// At start: Perch never takes web links by itself. An earlier version took them without being asked, so
  /// when the user did not choose it, the links go back to their browser.
  static func startUp() {
    if !wanted, active { giveBack() }
  }

  /// The pull request a link points to, when it is one of the watched repository: its number and the tab to open.
  static func pullRequest(_ url: URL) -> (number: Int, tab: DetailTab)? {
    guard let host = url.host?.lowercased(), host == "github.com" || host == "www.github.com" else { return nil }
    let p = url.path.split(separator: "/").map(String.init)
    guard p.count >= 4, p[2] == "pull", let num = Int(p[3]), let repo = Repos.named("\(p[0])/\(p[1])") else { return nil }
    let n = Repos.id(repo, num)
    let tab: DetailTab = p.count > 4 ? (p[4] == "files" ? .files : (p[4] == "commits" ? .commits : (p[4] == "checks" ? .checks : .talk))) : .talk
    return (n, tab)
  }

  /// Opens a link in the real browser, never in Perch.
  static func toBrowser(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = true
    if active, let b = browser { NSWorkspace.shared.open(urls, withApplicationAt: b, configuration: cfg) }
    else { for u in urls { NSWorkspace.shared.open(u, configuration: cfg) } }
  }
}
