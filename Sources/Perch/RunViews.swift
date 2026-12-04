import AppKit
import SwiftUI

struct Dot: View {
  let color: Color
  var body: some View { Circle().fill(color).frame(width: z(8), height: z(8)).frame(width: z(12)) }
}

var rowHeight: CGFloat { z(32) }

/// Something that runs: where from, on which port, with a window or not. Click to open it, x to stop it.
struct ServerRow: View {
  @ObservedObject var store: RunStore
  let project: Project?
  let server: Server
  @StateObject private var h = Box(false)

  var body: some View {
    let stopping = store.stopping.contains(server.root)
    let own = server.root == project?.folder
    HStack(spacing: z(7)) {
      HStack(spacing: z(7)) {
        Dot(color: stopping ? Color.secondary.opacity(0.45) : Status.approved.color)
        Text(own ? (server.branch.isEmpty ? "No branch" : server.branch) : server.folder)
          .font(.system(size: Zoom.s * 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
        if !own, !server.branch.isEmpty {
          Text(server.branch).font(.system(size: Zoom.s * 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        if !server.windows.isEmpty {
          Image(systemName: "macwindow").font(.system(size: Zoom.s * 10, weight: .semibold)).foregroundStyle(.secondary).help("Its desktop window is open")
        }
        Spacer(minLength: z(4))
        if let port = server.port {
          Text(":\(String(port))").font(.system(size: Zoom.s * 11, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
        }
      }
      .contentShape(Rectangle())
      .onTapGesture { store.open(server) }
      .help("\(server.root)\nClick to open in the browser")
      IconButton(icon: "xmark", help: "Stop") { store.stop(server, of: project) }
    }
    .padding(.leading, z(6)).padding(.trailing, z(4))
    .frame(height: rowHeight)
    .background(RoundedRectangle(cornerRadius: z(9), style: .continuous).fill(Color.primary.opacity(h.v ? 0.07 : 0)))
    .opacity(stopping ? 0.45 : 1)
    .onHover { Hover.set(h, $0) }
    .disabled(stopping)
  }
}

/// A run that is coming up: its name, the step it is on, how long it has taken, and a bar.
/// The bar fills by how long the same run took last time. The first time, it only moves.
struct JobRow: View {
  @ObservedObject var store: RunStore
  let project: Project
  let job: Job

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30)) { time in
      let elapsed = time.date.timeIntervalSince(job.since)
      VStack(alignment: .leading, spacing: z(6)) {
        HStack(spacing: z(6)) {
          Text(job.name).font(.system(size: Zoom.s * 12.5, weight: .semibold)).lineLimit(1)
          Text(job.stage.isEmpty ? "Starting" : job.stage).font(.system(size: Zoom.s * 11.5)).foregroundStyle(.secondary).lineLimit(1)
          Spacer(minLength: z(4))
          Text("\(Int(elapsed) / 60):\(String(format: "%02d", Int(elapsed) % 60))").font(.system(size: Zoom.s * 11, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(.secondary)
          IconButton(icon: "xmark", help: "Give up on this run") { store.cancel(project) }
        }
        GeometryReader { g in
          ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.1))
            if let expect = job.expect, expect > 1 {
              // Eases toward the end and never quite gets there until the server answers.
              let f = 1 - exp(-2.2 * elapsed / expect)
              Capsule().fill(Color.accentColor.gradient).frame(width: max(6, g.size.width * min(0.97, f)))
            } else {
              let w = g.size.width * 0.3
              let x = (elapsed.truncatingRemainder(dividingBy: 1.4) / 1.4) * (g.size.width + w) - w
              Capsule().fill(Color.accentColor.gradient).frame(width: w).offset(x: x)
            }
          }
          .clipShape(Capsule())
        }
        .frame(height: z(5))
      }
    }
    .padding(.leading, z(8)).padding(.trailing, z(4)).padding(.top, z(2)).padding(.bottom, z(8))
  }
}

/// The button that starts a project. One way to run it and no branch to pick: a click starts it.
/// Otherwise the click shows the ways, and the branch to use.
struct RunButton: View {
  @ObservedObject var store: RunStore
  let project: Project
  var side = false  // in the sidebar: a small quiet play mark, not a blue button
  @StateObject private var open = Box(false)

  var body: some View {
    let simple = project.runs.count == 1 && !project.runs[0].asksBranch
    Button {
      if simple { store.run(project) } else { store.loadBranches(project); open.v.toggle() }
    } label: {
      if side {
        Image(systemName: "play.fill").font(.system(size: Zoom.s * 9, weight: .bold)).foregroundStyle(.secondary)
          .frame(width: z(22), height: z(22)).glass(Circle(), plain: Color.primary.opacity(0.08)).contentShape(Circle())
      } else {
      HStack(spacing: z(4)) {
        Image(systemName: "play.fill").font(.system(size: Zoom.s * 8.5, weight: .bold))
        Text("Run").font(.system(size: Zoom.s * 11, weight: .semibold))
        if !simple { Image(systemName: "chevron.down").font(.system(size: Zoom.s * 7, weight: .heavy)).opacity(0.7) }
      }
      .padding(.horizontal, z(10)).frame(height: z(24)).foregroundStyle(.white)
      .glass(Capsule(), tint: .accentColor, plain: Color.accentColor.opacity(0.4)).contentShape(Capsule())
      }
    }
    .buttonStyle(.plain)
    .disabled(store.jobs[project.id] != nil)
    .opacity(store.jobs[project.id] != nil ? 0.4 : 1)
    .help(simple ? "Run: \(project.command)" : "Choose how to run it")
    .popover(isPresented: $open.v, arrowEdge: side ? .trailing : .bottom) {
      VStack(alignment: .leading, spacing: z(4)) {
        if project.runs.contains(where: \.asksBranch) {
          HStack(spacing: z(8)) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: Zoom.s * 11, weight: .semibold)).foregroundStyle(.secondary)
            Text("Branch").font(.system(size: Zoom.s * 12, weight: .medium))
            Picker("", selection: Binding(get: { store.branch(of: project) }, set: { store.setBranch($0, of: project) })) {
              ForEach(store.branches[project.id] ?? [store.branch(of: project)], id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().frame(maxWidth: z(220))
          }
          .padding(.horizontal, z(8)).padding(.bottom, z(4))
          Divider().padding(.bottom, z(2))
        }
        ForEach(project.runs) { o in
          TapRow(action: { open.v = false; store.run(project, o) }) {
            Image(systemName: "play.fill").font(.system(size: Zoom.s * 9, weight: .bold)).foregroundStyle(Color.accentColor).frame(width: z(16))
            VStack(alignment: .leading, spacing: z(1)) {
              Text(o.name).font(.system(size: Zoom.s * 13, weight: .semibold))
              Text(o.command.replacingOccurrences(of: "{branch}", with: store.branch(of: project)))
                .font(.system(size: Zoom.s * 10.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: z(12))
          }
          .frame(height: z(40))
        }
      }
      .padding(z(8)).frame(minWidth: z(300))
    }
  }
}

/// Which long lists of servers the user opened. Kept apart from the store, so opening one redraws only the panel.
final class RunFold: ObservableObject {
  static let shared = RunFold()
  @Published var open: Set<String> = []
  /// A list this long or shorter shows whole. A longer one shows `keep` rows and a row that opens the rest.
  static let whole = 5, keep = 4
}

/// The row under a folded list: how many more there are. A click shows them, a second click folds them again.
struct MoreRow: View {
  let hidden: Int
  let open: Bool
  let action: () -> Void
  @StateObject private var h = Box(false)

  var body: some View {
    Button(action: action) {
      HStack(spacing: z(7)) {
        Image(systemName: "chevron.down").font(.system(size: Zoom.s * 8, weight: .bold)).rotationEffect(.degrees(open ? 180 : 0)).frame(width: z(12))
        Text(open ? "Show fewer" : "\(hidden) more running").font(.system(size: Zoom.s * 11.5, weight: .medium))
        Spacer(minLength: 0)
      }
      .foregroundStyle(.secondary)
      .padding(.leading, z(6)).padding(.trailing, z(4)).frame(height: z(28))
      .background(RoundedRectangle(cornerRadius: z(9), style: .continuous).fill(Color.primary.opacity(h.v ? 0.07 : 0)))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { Hover.set(h, $0) }
  }
}

/// The projects in columns, each card as tall as what runs in it, and whatever else serves from a folder of the user's.
/// `columns` is how many fit side by side: two in the window, one when the panel stands at the side of a wide window.
struct RunPanel: View {
  @ObservedObject var store: RunStore
  var columns = 2
  @ObservedObject private var fold = RunFold.shared

  private enum Item: Identifiable {
    case project(Project), others
    var id: String { if case .project(let p) = self { return p.id } else { return "\u{1}others" } }
  }

  private func all(_ item: Item) -> [Server] {
    if case .project(let p) = item { return store.servers[p.id] ?? [] } else { return store.others }
  }
  private func shown(_ item: Item) -> [Server] {
    let a = all(item)
    return a.count <= RunFold.whole || fold.open.contains(item.id) ? a : Array(a.prefix(RunFold.keep))
  }
  /// How tall a card is, in rows. Close enough to deal the cards so the columns end near each other.
  private func rows(_ item: Item) -> Int {
    let a = all(item)
    return 1 + max(1, shown(item).count) + (a.count > RunFold.whole ? 1 : 0)
  }
  /// The cards dealt into columns: each one goes to the column that is shortest so far, so no card
  /// leaves a hole beside a tall neighbour.
  private var dealt: [[Item]] {
    let items = store.projects.map(Item.project) + (store.others.isEmpty ? [] : [.others])
    let n = max(1, min(columns, items.count))
    var cols = Array(repeating: [Item](), count: n), tall = Array(repeating: 0, count: n)
    for it in items {
      let c = tall.indices.min { tall[$0] < tall[$1] } ?? 0
      cols[c].append(it); tall[c] += rows(it)
    }
    return cols
  }

  var body: some View {
    if !store.projects.isEmpty || !store.others.isEmpty {
      HStack(alignment: .top, spacing: z(8)) {
        ForEach(Array(dealt.enumerated()), id: \.offset) { _, col in
          VStack(spacing: z(8)) { ForEach(col) { card($0) } }.frame(maxWidth: .infinity)
        }
      }
      .padding(.horizontal, z(10)).padding(.bottom, z(8))
    }
  }

  @ViewBuilder private func card(_ item: Item) -> some View {
    let every = all(item), list = shown(item), isOpen = fold.open.contains(item.id)
    Card {
      switch item {
      case .project(let p):
        HStack(spacing: z(6)) {
          Text(p.name).font(.system(size: Zoom.s * 12.5, weight: .bold, design: .rounded)).lineLimit(1)
          if every.count > 1 { count(every.count) }
          Spacer(minLength: z(4))
          if !p.runs.isEmpty { RunButton(store: store, project: p) }
        }
        .padding(.leading, z(8)).padding(.trailing, z(4)).frame(height: z(32))
        ForEach(list) { ServerRow(store: store, project: p, server: $0) }
        more(item, every.count - list.count, isOpen)
        if let job = store.jobs[p.id] { JobRow(store: store, project: p, job: job) }
        else if store.failed.contains(p.id) {
          Button { store.openLog(p) } label: {
            Label("It did not start. Open the log", systemImage: "exclamationmark.triangle.fill").font(.system(size: Zoom.s * 11.5, weight: .medium))
              .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, z(8)).frame(height: rowHeight).contentShape(Rectangle())
          }
          .buttonStyle(.plain).foregroundStyle(.secondary)
        } else if every.isEmpty {
          Text("Not running").font(.system(size: Zoom.s * 11.5)).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, z(8)).frame(height: rowHeight)
        }
      case .others:
        HStack(spacing: z(6)) {
          Text("Other servers").font(.system(size: Zoom.s * 12.5, weight: .bold, design: .rounded)).lineLimit(1)
          if every.count > 1 { count(every.count) }
          Spacer(minLength: 0)
        }
        .padding(.leading, z(8)).frame(height: z(32))
        .help("Dev servers running on this Mac from folders that are in no project here")
        ForEach(list) { ServerRow(store: store, project: nil, server: $0) }
        more(item, every.count - list.count, isOpen)
      }
    }
  }

  /// How many run, next to the name: with a folded list it is the only place that says so.
  private func count(_ n: Int) -> some View {
    Text("\(n)").font(.system(size: Zoom.s * 11, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
      .help("\(n) running")
  }

  @ViewBuilder private func more(_ item: Item, _ hidden: Int, _ isOpen: Bool) -> some View {
    if hidden > 0 || (isOpen && all(item).count > RunFold.whole) {
      MoreRow(hidden: hidden, open: isOpen) {
        withAnimation(.snappy(duration: 0.2)) { if isOpen { fold.open.remove(item.id) } else { fold.open.insert(item.id) } }
      }
    }
  }
}
