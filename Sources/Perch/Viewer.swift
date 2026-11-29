// Pictures and films, bigger. Pointing at a pull request's picture shows it larger beside the window, at once.
// A click opens it in a window of its own, of a middle size: zoom, move around, step through the others.
import AppKit
import AVKit
import SwiftUI

final class ViewerModel: ObservableObject {
  @Published var urls: [String] = []
  @Published var index = 0 { didSet { scale = 1; offset = .zero; held = .zero; stop() } }
  @Published var scale: CGFloat = 1
  @Published var offset: CGSize = .zero
  var held: CGSize = .zero  // where the picture rested before the drag in hand
  /// The small copy the list already holds. It stands in for the first moment, so the window never opens empty.
  var preview: (url: String, image: NSImage)?
  private var players: [String: AVPlayer] = [:]

  func step(_ by: Int) { if urls.count > 1 { index = (index + by + urls.count) % urls.count } }
  func zoom(_ factor: CGFloat) {
    scale = min(8, max(1, scale * factor))
    if scale == 1 { offset = .zero; held = .zero }
  }
  /// The player for a film, made once and started.
  func player(_ url: String, file: URL) -> AVPlayer {
    if let p = players[url] { return p }
    let p = AVPlayer(url: file)
    players[url] = p
    p.play()
    return p
  }
  func toggle() { for p in players.values { if p.rate == 0 { p.play() } else { p.pause() } } }
  func stop() { for p in players.values { p.pause() }; players = [:] }
}

/// The bigger copy that shows while the pointer is on a small picture. One panel, made once and reused, with
/// no fade: it is there on the same frame the pointer arrives.
@MainActor
enum Peek {
  private static var panel: NSPanel?
  private static var view: NSImageView?

  static func show(_ image: NSImage, beside window: NSWindow?) {
    if panel == nil {
      let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
      p.level = .floating; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
      p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
      let v = NSImageView()
      v.imageScaling = .scaleProportionallyUpOrDown
      v.wantsLayer = true
      v.layer?.cornerRadius = 12; v.layer?.cornerCurve = .continuous; v.layer?.masksToBounds = true
      v.layer?.borderWidth = 1; v.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
      v.layer?.backgroundColor = NSColor(white: 0.1, alpha: 1).cgColor
      p.contentView = v
      panel = p; view = v
    }
    guard let panel, let view, let window, let screen = window.screen ?? NSScreen.main else { return }
    let px = image.representations.first.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
    guard px.width > 0, px.height > 0 else { return }
    let v = screen.visibleFrame
    let k = min(600 / px.width, 440 / px.height, (v.height - 24) / px.height)
    let size = CGSize(width: (px.width * k).rounded(), height: (px.height * k).rounded())
    // Beside the window, on the side with room, level with the pointer.
    let left = window.frame.minX - size.width - 10
    let x = left >= v.minX + 6 ? left : min(window.frame.maxX + 10, v.maxX - size.width - 6)
    let y = min(max(NSEvent.mouseLocation.y - size.height / 2, v.minY + 6), v.maxY - size.height - 6)
    view.image = image
    panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    panel.orderFrontRegardless()
  }

  static func hide() { panel?.orderOut(nil) }
}

@MainActor
enum PhotoViewer {
  static let model = ViewerModel()
  private(set) static var window: NSWindow?
  private static var monitor: Any?
  private static var closing: Any?

  /// Opens the viewer on one picture or film of a set. The window is made once and kept, so the next open is instant.
  /// `test` shows it without taking the keys, for a picture of it.
  static func show(_ urls: [String], at index: Int = 0, preview: NSImage? = nil, test: Bool = false) {
    guard !urls.isEmpty else { return }
    Peek.hide()
    model.stop()
    let i = min(max(index, 0), urls.count - 1)
    model.preview = preview.map { (urls[i], $0) }
    model.urls = urls
    model.index = i
    for u in urls { Pictures.shared.want(u) }
    if window == nil {
      let screen = (NSApp.delegate as? AppDelegate)?.window.screen ?? NSScreen.main ?? NSScreen.screens[0]
      let v = screen.visibleFrame
      let size = NSSize(width: min(940, v.width * 0.62), height: min(660, v.height * 0.7))
      let w = NSWindow(contentRect: NSRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2, width: size.width, height: size.height),
                       styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
      w.title = "Pictures"
      w.titleVisibility = .hidden
      w.titlebarAppearsTransparent = true
      w.isReleasedWhenClosed = false
      w.backgroundColor = NSColor(white: 0.11, alpha: 1)
      w.appearance = NSAppearance(named: .darkAqua)
      w.minSize = NSSize(width: 420, height: 320)
      w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
      w.contentView = NSHostingView(rootView: ViewerView(model: model))
      if !test { w.setFrameAutosaveName("Viewer") }
      window = w
      closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
        Task { @MainActor in model.stop() }
      }
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .magnify]) { e in
        guard let w = window, e.window === w else { return e }
        switch e.type {
        case .magnify: model.zoom(1 + e.magnification)
        case .scrollWheel:
          // Two fingers move a zoomed picture. A mouse wheel, or Command with two fingers, zooms.
          if e.hasPreciseScrollingDeltas, !e.modifierFlags.contains(.command) {
            if model.scale > 1 { model.offset.width += e.scrollingDeltaX; model.offset.height += e.scrollingDeltaY; model.held = model.offset }
          } else { model.zoom(1 + e.scrollingDeltaY * 0.02) }
        default:
          switch e.keyCode {
          case 53: close()
          case 123: model.step(-1)
          case 124: model.step(1)
          case 49: model.toggle()
          case 24, 69: model.zoom(1.4)
          case 27, 78: model.zoom(1 / 1.4)
          case 29, 82: model.zoom(0)
          default: return e
          }
        }
        return nil
      }
    }
    if test { window?.ignoresMouseEvents = true; window?.orderFrontRegardless() }
    else { NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil) }
  }

  static func close() {
    model.stop()
    window?.orderOut(nil)
  }
}

struct ViewerView: View {
  @ObservedObject var model: ViewerModel
  @ObservedObject private var pictures = Pictures.shared

  var body: some View {
    let url = model.urls.isEmpty ? "" : model.urls[model.index]
    let standIn = model.preview?.url == url ? model.preview?.image : nil
    GeometryReader { g in
      ZStack {
        Color(white: 0.11)
        if let img = pictures.images[url] ?? standIn {
          // Fitted into the window, and never drawn larger than it really is. Zoom goes on from there.
          let rep = img.representations.first
          let natural = CGSize(width: CGFloat(rep?.pixelsWide ?? Int(img.size.width)) / 2, height: CGFloat(rep?.pixelsHigh ?? Int(img.size.height)) / 2)
          let sharp = pictures.images[url] != nil
          let fit = min(sharp ? 1 : 10, (g.size.width - 40) / max(natural.width, 1), (g.size.height - 116) / max(natural.height, 1))
          let size = CGSize(width: natural.width * fit, height: natural.height * fit)
          if let file = pictures.videos[url] {
            VideoPlayer(player: model.player(url, file: file))
              .frame(width: size.width, height: size.height)
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
              .offset(y: -12)
              .id(url)
          } else {
            Image(nsImage: img).resizable().interpolation(.high)
              .frame(width: size.width, height: size.height)
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
              .scaleEffect(model.scale).offset(model.offset).offset(y: -12)
              .gesture(DragGesture().onChanged { d in
                guard model.scale > 1 else { return }
                model.offset = CGSize(width: model.held.width + d.translation.width, height: model.held.height + d.translation.height)
              }.onEnded { _ in model.held = model.offset })
              .onTapGesture(count: 2) { model.zoom(model.scale > 1 ? 0 : 2.5) }
              .animation(.easeOut(duration: 0.14), value: model.scale)
              .id(url)
          }
        } else if pictures.failed.contains(url) {
          Text("This could not be read").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
        } else {
          ProgressView().controlSize(.regular).onAppear { pictures.want(url) }.id(url)
        }
        if model.urls.count > 1 {
          HStack {
            side("chevron.left", "Previous (left arrow)") { model.step(-1) }
            Spacer()
            side("chevron.right", "Next (right arrow)") { model.step(1) }
          }
          .padding(.horizontal, 12)
        }
        VStack {
          Spacer()
          HStack(spacing: 4) {
            if model.urls.count > 1 {
              Text("\(model.index + 1) of \(model.urls.count)").font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white).padding(.horizontal, 10)
              Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 18).padding(.horizontal, 2)
            }
            if pictures.videos[url] == nil {
              tool("minus", "Zoom out") { model.zoom(1 / 1.4) }
              Text("\(Int(model.scale * 100))%").font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white).frame(width: 46)
              tool("plus", "Zoom in") { model.zoom(1.4) }
            } else {
              Text("Space plays and pauses").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 10)
            }
          }
          .padding(5)
          .plate(Capsule())
          .padding(.bottom, 14)
        }
      }
      .frame(width: g.size.width, height: g.size.height)
      .clipped()
    }
    .ignoresSafeArea()
    .environment(\.colorScheme, .dark)
  }

  private func tool(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
        .frame(width: 30, height: 30).contentShape(Circle())
    }
    .buttonStyle(.plain).help(help)
  }

  private func side(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
        .frame(width: 40, height: 40).glass(Circle(), plain: Color.white.opacity(0.14)).contentShape(Circle())
    }
    .buttonStyle(.plain).help(help)
  }
}

/// The pictures of the page a picture belongs to, so the viewer can step through them.
private struct PictureSetKey: EnvironmentKey { static let defaultValue: [String] = [] }
extension EnvironmentValues {
  var pictureSet: [String] {
    get { self[PictureSetKey.self] }
    set { self[PictureSetKey.self] = newValue }
  }
}

/// Makes the scroll bar of the list it sits in thin, over the content, and gone when nothing scrolls,
/// whatever the Mac's own setting says.
struct QuietScroller: NSViewRepresentable {
  final class Probe: NSView {
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
    func apply() {
      DispatchQueue.main.async { [weak self] in
        guard let s = self?.enclosingScrollView else { return }
        s.scrollerStyle = .overlay
        s.autohidesScrollers = true
        s.verticalScroller?.controlSize = .mini
      }
    }
  }
  func makeNSView(context: Context) -> Probe {
    let v = Probe()
    NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { [weak v] _ in v?.apply() }
    return v
  }
  func updateNSView(_ v: Probe, context: Context) { v.apply() }
}
