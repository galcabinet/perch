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
  let cfg = NSWorkspace.OpenConfiguration()
  cfg.activates = true
  NSWorkspace.shared.open(url, configuration: cfg)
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
        .font(.system(size: 10.5, weight: .bold))
        .foregroundStyle(Color.white)
        .frame(width: 24, height: 24)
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
  /// The system's Liquid Glass on a button: it bends the light behind it and answers to a press.
  /// Labels stay white. A tint colors the glass itself, with a wash of the same color over it, because
  /// tinted glass alone goes grey whenever the window is not the one in front, and this window rarely is.
  /// Older systems get a plain fill.
  @ViewBuilder func glass<S: Shape>(_ shape: S, tint: Color? = nil, plain: Color, on: Bool = true) -> some View {
    if !on {
      self
    } else if plainMode {
      self.background(shape.fill((tint ?? Color.white).opacity(tint == nil ? 0.12 : 0.62))).overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 1))
    } else if #available(macOS 26.0, *) {
      self.background(shape.fill((tint ?? .clear).opacity(0.5)))
        .glassEffect(tint.map { SwiftUI.Glass.regular.tint($0.opacity(0.5)).interactive() } ?? SwiftUI.Glass.regular.interactive(), in: shape)
    } else {
      self.background(shape.fill(plain))
    }
  }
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
      self.background(wash).glassEffect(tint.map { SwiftUI.Glass.regular.tint($0.opacity(0.09)) } ?? SwiftUI.Glass.regular, in: shape)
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
    VStack(spacing: 0) { content }
      .padding(4)
      .plate(RoundedRectangle(cornerRadius: 16, style: .continuous), tint: tint)
  }
}
