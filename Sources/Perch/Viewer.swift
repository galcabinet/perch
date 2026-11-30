// Pictures and films, bigger. A click opens one in a window of its own, of a middle size: zoom, move around,
// step through the others. The window, the picture and the film player are all got ready before the click,
// so the click itself only shows what is already there.
import AppKit
import AVFoundation
import SwiftUI

final class ViewerModel: ObservableObject {
  @Published var urls: [String] = []
  @Published var index = 0 { didSet { scale = 1; offset = .zero; held = .zero; for p in players.values { p.pause() } } }
  @Published var scale: CGFloat = 1
  @Published var offset: CGSize = .zero
  var held: CGSize = .zero  // where the picture rested before the drag in hand
  /// The small copy the list already holds. It stands in for the first moment, so the window never opens empty.
  var preview: (url: String, image: NSImage)?
  private var players: [String: AVPlayer] = [:]

  /// The picture's size at 100% and the room it has, as last drawn. Zoom and drag keep the picture inside with these.
  var fitted: CGSize = .zero
  var room: CGSize = .zero

  func step(_ by: Int) { if urls.count > 1 { index = (index + by + urls.count) % urls.count } }

  /// Zooms by a factor, keeping the spot under `point` where it is. `point` counts from the middle of the picture's
  /// place, to the right and down. Nil zooms on the middle. A factor of 0 goes back to 100%.
  func zoom(_ factor: CGFloat, at point: CGPoint? = nil) {
    let to = factor == 0 ? 1 : min(8, max(1, scale * factor))
    guard to != scale else { return }
    let p = point ?? .zero, k = to / scale
    offset = CGSize(width: p.x - (p.x - offset.width) * k, height: p.y - (p.y - offset.height) * k)
    scale = to
    settle()
  }
  func move(by d: CGSize) {
    guard scale > 1 else { return }
    offset = CGSize(width: offset.width + d.width, height: offset.height + d.height)
    settle()
  }
  /// Keeps an edge of the picture from coming further in than the edge of its room.
  func settle() {
    let mx = max(0, (fitted.width * scale - room.width) / 2), my = max(0, (fitted.height * scale - room.height) / 2)
    offset = scale <= 1 ? .zero : CGSize(width: min(max(offset.width, -mx), mx), height: min(max(offset.height, -my), my))
    held = offset
  }

  /// Gets a film ready to play: its player made and the file opened, waiting. Done when the pointer is on its picture.
  func prepare(_ url: String, file: URL) {
    guard players[url] == nil else { return }
    let p = AVPlayer(url: file)
    p.automaticallyWaitsToMinimizeStalling = false  // the file is on this Mac: nothing to wait for
    players[url] = p
  }
  /// The player for a film, started.
  func player(_ url: String, file: URL) -> AVPlayer {
    prepare(url, file: file)
    let p = players[url]!
    if p.rate == 0, !paused { p.play() }
    return p
  }
  private var paused = false
  func toggle() {
    guard urls.indices.contains(index), let p = players[urls[index]] else { return }
    paused.toggle()
    if paused { p.pause() } else { p.play() }
  }
  /// Stops everything. Players are kept only for the set on screen.
  func stop() { for p in players.values { p.pause() }; players = [:]; paused = false }
}

@MainActor
enum PhotoViewer {
  static let model = ViewerModel()
  private(set) static var window: NSWindow?
  private static var monitor: Any?
  private static var closing: Any?

  /// Builds the window and draws it once, off screen, so the first click finds it made. Called soon after start.
  static func warm(test: Bool = false) {
    guard window == nil else { return }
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
    w.animationBehavior = .none  // no grow-in: it is simply there
    w.contentView = NSHostingView(rootView: ViewerView(model: model))
    if !test { w.setFrameAutosaveName("Viewer") }
    w.contentView?.layoutSubtreeIfNeeded()
    w.displayIfNeeded()
    window = w
    closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
      Task { @MainActor in model.stop() }
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .magnify]) { e in
      guard let w = window, e.window === w, let view = w.contentView else { return e }
      // Where the pointer is, from the middle of the picture's place, to the right and down.
      let at = CGPoint(x: e.locationInWindow.x - view.bounds.width / 2, y: (view.bounds.height - e.locationInWindow.y) - (view.bounds.height / 2 - 12))
      switch e.type {
      case .magnify:
        model.zoom(1 + e.magnification, at: at)
      case .scrollWheel:
        if e.modifierFlags.contains(.command) || !e.hasPreciseScrollingDeltas {
          // A mouse wheel, or Command with two fingers on a trackpad: zoom on the pointer.
          let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.012 : max(-6, min(6, e.scrollingDeltaY)) * 0.11
          if d != 0 { model.zoom(exp(d), at: at) }
        } else if model.scale > 1 {
          // Two fingers on a trackpad move a zoomed picture.
          model.move(by: CGSize(width: e.scrollingDeltaX, height: e.scrollingDeltaY))
        } else { return e }
      default:
        switch e.keyCode {
        case 53: close()
        case 123: model.step(-1)
        case 124: model.step(1)
        case 49: model.toggle()
        case 24, 69: withAnimation(.easeOut(duration: 0.12)) { model.zoom(1.5) }
        case 27, 78: withAnimation(.easeOut(duration: 0.12)) { model.zoom(1 / 1.5) }
        case 29, 82: withAnimation(.easeOut(duration: 0.12)) { model.zoom(0) }
        default: return e
        }
      }
      return nil
    }
  }

  /// The pointer is on a picture: bring the sharp copy into memory, and get a film ready, before the click.
  static func ready(_ urls: [String], first: Int) {
    guard !urls.isEmpty else { return }
    let u = urls[min(max(first, 0), urls.count - 1)]
    Pictures.shared.want(u)
    // A film is known as one a moment after it is read from disk. Get its player ready as soon as it is.
    Task { @MainActor in
      for _ in 0..<30 {
        if let file = Pictures.shared.videos[u] { model.prepare(u, file: file); return }
        if Pictures.shared.images[u] != nil || Pictures.shared.failed.contains(u) { return }
        try? await Task.sleep(nanoseconds: 40_000_000)
      }
    }
  }

  /// Opens the viewer on one picture or film of a set. `test` shows it without taking the keys, for a picture of it.
  static func show(_ urls: [String], at index: Int = 0, preview: NSImage? = nil, test: Bool = false) {
    guard !urls.isEmpty else { return }
    warm(test: test)
    let i = min(max(index, 0), urls.count - 1)
    if model.urls != urls { model.stop() }
    model.preview = preview.map { (urls[i], $0) }
    model.urls = urls
    model.index = i
    if test { window?.ignoresMouseEvents = true; window?.orderFrontRegardless() }
    else { window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    // The rest of the set comes in after the window is up.
    DispatchQueue.main.async { for u in urls { Pictures.shared.want(u) } }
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
          let _ = { model.fitted = size; model.room = CGSize(width: g.size.width, height: g.size.height - 24) }()
          if let file = pictures.videos[url] {
            Film(player: model.player(url, file: file), toggle: { model.toggle() })
              .frame(width: size.width, height: size.height)
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
              .offset(y: -12)
              .id(url)
          } else {
            Image(nsImage: img).resizable().interpolation(.high)
              .frame(width: size.width, height: size.height)
              .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
              .scaleEffect(model.scale).offset(model.offset).offset(y: -12)
              .gesture(DragGesture(minimumDistance: 1).onChanged { d in
                guard model.scale > 1 else { return }
                let from = model.held
                model.offset = CGSize(width: from.width + d.translation.width, height: from.height + d.translation.height)
              }.onEnded { _ in model.settle() })
              .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.14)) { model.zoom(model.scale > 1 ? 0 : 2.5) } }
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
              tool("minus", "Zoom out") { withAnimation(.easeOut(duration: 0.12)) { model.zoom(1 / 1.5) } }
              Text("\(Int(model.scale * 100))%").font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white).frame(width: 46)
              tool("plus", "Zoom in") { withAnimation(.easeOut(duration: 0.12)) { model.zoom(1.5) } }
            } else {
              Text("Click or Space to play and pause").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 10)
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

/// A film, drawn straight by the system's video layer: no player chrome to build, so it is on screen at once.
/// A click plays and pauses. The line under it shows how far it is, and a drag on it moves through the film.
struct Film: View {
  let player: AVPlayer
  let toggle: () -> Void

  var body: some View {
    FilmLayer(player: player)
      .contentShape(Rectangle())
      .onTapGesture(perform: toggle)
      .overlay(alignment: .bottom) {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
          let total = player.currentItem?.duration.seconds ?? 0
          let at = total.isFinite && total > 0 ? min(1, max(0, player.currentTime().seconds / total)) : 0
          GeometryReader { g in
            ZStack(alignment: .leading) {
              Color.white.opacity(0.22)
              Color.white.frame(width: g.size.width * at)
            }
            .contentShape(Rectangle().inset(by: -8))
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
              guard total.isFinite, total > 0 else { return }
              let to = min(1, max(0, d.location.x / max(g.size.width, 1))) * total
              player.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            })
          }
          .frame(height: 4)
        }
      }
  }
}

struct FilmLayer: NSViewRepresentable {
  let player: AVPlayer
  final class Host: NSView {
    let film = AVPlayerLayer()
    override init(frame: NSRect) {
      super.init(frame: frame)
      wantsLayer = true
      film.videoGravity = .resizeAspect
      film.backgroundColor = NSColor.black.cgColor
      layer?.addSublayer(film)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
      super.layout()
      CATransaction.begin(); CATransaction.setDisableActions(true)
      film.frame = bounds
      CATransaction.commit()
    }
  }
  func makeNSView(context: Context) -> Host { let v = Host(); v.film.player = player; return v }
  func updateNSView(_ v: Host, context: Context) { if v.film.player !== player { v.film.player = player } }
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
    static func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
    func apply() {
      for delay in [0.0, 0.2] {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
          guard let self else { return }
          // Inside a scroll view, that one. Behind one (a Form), the scroll views next to it.
          let found = self.enclosingScrollView.map { [$0] } ?? self.superview?.superview.map(Self.scrolls) ?? []
          for s in found {
            s.scrollerStyle = .overlay
            s.autohidesScrollers = true
            s.verticalScroller?.controlSize = .mini
          }
        }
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
