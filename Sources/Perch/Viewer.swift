// Pictures, big. A click on a pull request's picture fills the screen with it: zoom, move, and step through
// the other pictures of the same pull request.
import AppKit
import AVKit
import SwiftUI

final class ViewerModel: ObservableObject {
  @Published var urls: [String] = []
  @Published var index = 0 { didSet { scale = 1; offset = .zero; held = .zero; stop() } }
  @Published var scale: CGFloat = 1
  @Published var offset: CGSize = .zero
  var held: CGSize = .zero  // where the picture rested before the drag in hand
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

private final class ViewerWindow: NSWindow {
  override var canBecomeKey: Bool { true }
}

@MainActor
enum PhotoViewer {
  static let model = ViewerModel()
  private(set) static var window: NSWindow?
  private static var monitor: Any?

  /// `test` draws it in a small window that takes no keys, for a picture of it without getting in the way.
  static func show(_ urls: [String], at index: Int = 0, test: Bool = false) {
    guard !urls.isEmpty else { return }
    close()
    model.urls = urls
    model.index = min(max(index, 0), urls.count - 1)
    let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main ?? NSScreen.screens[0]
    let w = ViewerWindow(contentRect: test ? NSRect(x: screen.frame.minX + 20, y: screen.frame.minY + 60, width: 1100, height: 720) : screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
    w.level = .modalPanel; w.isReleasedWhenClosed = false
    w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    w.contentView = NSHostingView(rootView: ViewerView(model: model))
    w.alphaValue = 0
    if test { w.level = .normal; w.ignoresMouseEvents = true; w.orderFrontRegardless() } else { w.makeKeyAndOrderFront(nil) }
    NSAnimationContext.runAnimationGroup { $0.duration = 0.12; w.animator().alphaValue = 1 }
    window = w
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .magnify]) { e in
      guard e.window === window else { return e }
      switch e.type {
      case .magnify: model.zoom(1 + e.magnification)
      case .scrollWheel:
        // Two fingers move a zoomed picture. A mouse wheel, or Command with it, zooms.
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

  static func close() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    model.stop()
    monitor = nil
    window?.orderOut(nil)
    window = nil
  }
}

struct ViewerView: View {
  @ObservedObject var model: ViewerModel
  @ObservedObject private var pictures = Pictures.shared

  var body: some View {
    let url = model.urls.isEmpty ? "" : model.urls[model.index]
    GeometryReader { g in
      ZStack {
        Color.black.opacity(0.86).onTapGesture { PhotoViewer.close() }
        if let img = pictures.images[url] {
          // At its own size when that fits, and never more than most of the screen. Zoom goes on from there.
          let rep = img.representations.first
          let natural = CGSize(width: CGFloat(rep?.pixelsWide ?? Int(img.size.width)) / 2, height: CGFloat(rep?.pixelsHigh ?? Int(img.size.height)) / 2)
          let fit = min(1, (g.size.width - 220) / max(natural.width, 1), (g.size.height - 200) / max(natural.height, 1))
          let size = CGSize(width: natural.width * fit, height: natural.height * fit)
          if let file = pictures.videos[url] {
            VideoPlayer(player: model.player(url, file: file))
              .frame(width: size.width, height: size.height)
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
              .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
              .id(url)
          } else {
            Image(nsImage: img).resizable().interpolation(.high)
              .frame(width: size.width, height: size.height)
              .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
              .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
              .scaleEffect(model.scale).offset(model.offset)
              .gesture(DragGesture().onChanged { d in
                guard model.scale > 1 else { return }
                model.offset = CGSize(width: model.held.width + d.translation.width, height: model.held.height + d.translation.height)
              }.onEnded { _ in model.held = model.offset })
              .onTapGesture(count: 2) { model.zoom(model.scale > 1 ? 0 : 2.5) }
              .animation(.easeOut(duration: 0.14), value: model.scale)
              .id(url)
              .transition(.opacity)
          }
        } else if pictures.failed.contains(url) {
          Text("This could not be read").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
        } else {
          ProgressView().controlSize(.large).onAppear { pictures.want(url) }.id(url)
        }
        if model.urls.count > 1 {
          HStack {
            side("chevron.left", "Previous (left arrow)") { model.step(-1) }
            Spacer()
            side("chevron.right", "Next (right arrow)") { model.step(1) }
          }
          .padding(.horizontal, 28)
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
              Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 18).padding(.horizontal, 2)
            }
            tool("xmark", "Close (Esc)") { PhotoViewer.close() }
          }
          .padding(6)
          .plate(Capsule())
          .padding(.bottom, 26)
        }
      }
      .frame(width: g.size.width, height: g.size.height)
    }
    .ignoresSafeArea()
    .environment(\.colorScheme, .dark)
    .animation(.easeOut(duration: 0.15), value: model.index)
  }

  private func tool(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
        .frame(width: 32, height: 32).contentShape(Circle())
    }
    .buttonStyle(.plain).help(help)
  }

  private func side(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
        .frame(width: 52, height: 52).glass(Circle(), plain: Color.white.opacity(0.14)).contentShape(Circle())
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
