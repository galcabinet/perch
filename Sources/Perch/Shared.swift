import AppKit
import SwiftUI

// The command line tools ship no plugin for the State macro, so small view state lives in a box.
final class Box<T>: ObservableObject {
  @Published var v: T
  init(_ v: T) { self.v = v }
}

/// When the self-test runs, links are written here instead of opened.
nonisolated(unsafe) var selfTestLog: [String]? = nil

/// Opens a link in the default browser and brings the browser to the front.
func openLink(_ link: String) {
  guard let url = URL(string: link) else { return }
  if selfTestLog != nil { selfTestLog!.append(link); return }
  // Perch may be the default browser. A link it opens itself must reach the real one, not come back.
  MainActor.assumeIsolated { Links.toBrowser([url]) }
}

/// A small round button. Quiet until the pointer is on it.
struct IconButton: View {
  let icon: String
  let help: String
  var tint: Color = .primary
  var filled = false
  let action: () -> Void
  @StateObject private var h = Box(false)

  var body: some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: Zoom.s * 10.5, weight: .bold))
        .foregroundStyle(Color.white)
        .frame(width: z(24), height: z(24))
        .glass(Circle(), tint: filled ? .accentColor : nil, plain: filled ? Color.accentColor.opacity(h.v ? 0.3 : 0.2) : Color.primary.opacity(h.v ? 0.2 : 0.12))
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(help)
    .onHover { h.v = $0 }
  }
}

/// `--plain` draws every pane and button without the system glass. Glass does not draw off screen, so
/// pictures of the window taken without a screen use this.
let plainMode = CommandLine.arguments.contains("--plain")

extension View {
  /// The system's Liquid Glass on a button: it bends the light behind it, lights up under the pointer and
  /// answers to a press. Labels stay white. A tint colors the glass itself, with a wash of the same color
  /// over it, because tinted glass alone goes grey whenever the window is not the one in front, and this
  /// window rarely is. Older systems get a plain fill.
  @ViewBuilder func glass<S: Shape>(_ shape: S, tint: Color? = nil, plain: Color, on: Bool = true) -> some View {
    if on { modifier(GlassButton(shape: shape, tint: tint, plain: plain)) } else { self }
  }
}

private struct GlassButton<S: Shape>: ViewModifier {
  let shape: S
  let tint: Color?
  let plain: Color
  @StateObject private var h = Box(false)
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var still

  func body(content: Content) -> some View {
    let lit = h.v && enabled
    surface(content)
      // Under the pointer the glass catches more light: a soft sheen from the top and a bright rim.
      .overlay {
        shape.fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
          .overlay(shape.stroke(LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
          .opacity(lit ? 1 : 0)
          .allowsHitTesting(false)
      }
      .scaleEffect(lit && !still ? 1.045 : 1)
      .animation(.spring(response: 0.28, dampingFraction: 0.68), value: lit)
      .onHover { h.v = $0 }
  }

  @ViewBuilder private func surface(_ content: Content) -> some View {
    if plainMode {
      content.background(shape.fill((tint ?? Color.white).opacity(tint == nil ? 0.12 : 0.62))).overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 1))
    } else if #available(macOS 26.0, *) {
      content.background(shape.fill((tint ?? .clear).opacity(0.5)))
        .glassEffect(tint.map { SwiftUI.Glass.regular.tint($0.opacity(0.5)).interactive() } ?? SwiftUI.Glass.regular.interactive(), in: shape)
    } else {
      content.background(shape.fill(plain))
    }
  }
}

/// How big the main window draws everything: text, buttons, gaps. Command-plus and Command-minus change it,
/// and so does Settings. Every size in the window's views goes through `z`.
@MainActor
enum Zoom {
  nonisolated static let steps: [CGFloat] = [0.8, 0.9, 1, 1.1, 1.2, 1.35, 1.5]
  nonisolated(unsafe) private(set) static var s: CGFloat = {
    // `--zoom <factor>` draws the window at that size, for pictures taken without a screen.
    let args = CommandLine.arguments
    let v = args.firstIndex(of: "--zoom").flatMap { args.count > $0 + 1 ? Double(args[$0 + 1]) : nil } ?? UserDefaults.standard.double(forKey: "zoom")
    return v > 0 ? min(max(v, steps.first!), steps.last!) : 1
  }()
  static var percent: Int { Int((s * 100).rounded()) }
  static var canGrow: Bool { s < steps.last! - 0.001 }
  static var canShrink: Bool { s > steps.first! + 0.001 }

  static func set(_ v: CGFloat) {
    let v = min(max(v, steps.first!), steps.last!)
    guard abs(v - s) > 0.001 else { return }
    s = v
    UserDefaults.standard.set(Double(v), forKey: "zoom")
    NotificationCenter.default.post(name: .zoomChanged, object: nil)
  }
  static func grow() { set(steps.first { $0 > s + 0.001 } ?? s) }
  static func shrink() { set(steps.last { $0 < s - 0.001 } ?? s) }
  static func reset() { set(1) }
}

extension Notification.Name { static let zoomChanged = Notification.Name("perch.zoomChanged") }

/// A size in the main window at the chosen zoom.
func z(_ v: CGFloat) -> CGFloat { v * Zoom.s }

/// Empty title bar space that drags the window, the way a real title bar does. A double-click does what
/// System Settings says a double-click on a title bar does.
struct WindowDragArea: NSViewRepresentable {
  final class DragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with e: NSEvent) {
      guard let w = window else { return }
      if e.clickCount == 2 {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": w.performMiniaturize(nil)
        case "None": break
        default: w.performZoom(nil)
        }
      } else {
        w.performDrag(with: e)
      }
    }
  }
  func makeNSView(context: Context) -> DragView { DragView() }
  func updateNSView(_ v: DragView, context: Context) {}
}

extension View {
  /// A still pane of Liquid Glass under a group of rows. It does not answer to the pointer: only buttons do.
  /// With a tint the whole pane takes a quiet wash of that color.
  @ViewBuilder func plate<S: Shape>(_ shape: S, tint given: Color? = nil) -> some View {
    // A pane with no color of its own takes graphite, so every pane in the window is the same kind of glass.
    let tint: Color? = given ?? Palette.colors[Palette.graphite].color
    let wash = shape.fill(LinearGradient(colors: [(tint ?? .clear).opacity(0.06), (tint ?? .clear).opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing))
    if plainMode {
      self.background(wash).background(shape.fill(Color.white.opacity(0.07))).overlay(shape.stroke(Color.white.opacity(0.09), lineWidth: 1))
    } else if #available(macOS 26.0, *) {
      // The glass is drawn by an empty shape behind the content, not around it. Glass around the content had
      // SwiftUI lay out everything inside the pane again on every scroll step, to know where the glass is.
      self.background(wash).background { shape.fill(.clear).glassEffect(tint.map { SwiftUI.Glass.regular.tint($0.opacity(0.09)) } ?? SwiftUI.Glass.regular, in: shape) }
    } else {
      self.background(wash).background(shape.fill(Color.primary.opacity(0.05)))
    }
  }
}

/// The window's glass. Follows the window, so it costs nothing while the app is not in front.
struct WindowGlass: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let v = NSVisualEffectView()
    if plainMode { v.wantsLayer = true; v.layer?.backgroundColor = NSColor(white: 0.155, alpha: 1).cgColor; v.state = .inactive; v.material = .windowBackground }
    v.material = .underWindowBackground; v.blendingMode = .behindWindow
    // Always the same look: switching to the app must not repaint the whole window in another material.
    v.state = .active
    return v
  }
  func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// One card: a rounded box that holds a group of rows.
struct Card<Content: View>: View {
  var tint: Color? = nil
  @ViewBuilder var content: Content
  var body: some View {
    VStack(spacing: z(0)) { content }
      .padding(z(4))
      .plate(RoundedRectangle(cornerRadius: z(16), style: .continuous), tint: tint)
  }
}

/// A window whose own frame is clear, for content that draws its own rounded shape. Esc closes it.
final class RoundPanel: NSWindow {
  override func cancelOperation(_ sender: Any?) { close() }
}
