import AppKit
import SwiftUI

struct Dot: View {
  let color: Color
  var body: some View { Circle().fill(color).frame(width: 8, height: 8).frame(width: 12) }
}

let rowHeight: CGFloat = 32

/// Something that runs: where from, on which port, with a window or not. Click to open it, x to stop it.
struct ServerRow: View {
  @ObservedObject var store: RunStore
  let project: Project?
  let server: Server
  @StateObject private var h = Box(false)

  var body: some View {
    let stopping = store.stopping.contains(server.root)
    let own = server.root == project?.folder
    HStack(spacing: 7) {
      HStack(spacing: 7) {
        Dot(color: stopping ? Color.secondary.opacity(0.45) : Status.approved.color)
        Text(own ? (server.branch.isEmpty ? "No branch" : server.branch) : server.folder)
          .font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
        if !own, !server.branch.isEmpty {
          Text(server.branch).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        if !server.windows.isEmpty {
          Image(systemName: "macwindow").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).help("Its desktop window is open")
        }
        Spacer(minLength: 4)
        if let port = server.port {
          Text(":\(String(port))").font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
        }
      }
      .contentShape(Rectangle())
      .onTapGesture { store.open(server) }
      .help("\(server.root)\nClick to open in the browser")
      IconButton(icon: "xmark", help: "Stop") { store.stop(server, of: project) }
    }
    .padding(.leading, 6).padding(.trailing, 4)
    .frame(height: rowHeight)
    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(h.v ? 0.07 : 0)))
    .opacity(stopping ? 0.45 : 1)
    .onHover { h.v = $0 }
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
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Text(job.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
          Text(job.stage.isEmpty ? "Starting" : job.stage).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
          Spacer(minLength: 4)
          Text("\(Int(elapsed) / 60):\(String(format: "%02d", Int(elapsed) % 60))").font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(.secondary)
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
        .frame(height: 5)
      }
    }
    .padding(.leading, 8).padding(.trailing, 4).padding(.top, 2).padding(.bottom, 8)
  }
}

/// The button that starts a project. One way to run it and no branch to pick: a click starts it.
/// Otherwise the click shows the ways, and the branch to use.
struct RunButton: View {
  @ObservedObject var store: RunStore
  let project: Project
  @StateObject private var open = Box(false)

  var body: some View {
    let simple = project.runs.count == 1 && !project.runs[0].asksBranch
    Button {
      if simple { store.run(project) } else { store.loadBranches(project); open.v.toggle() }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "play.fill").font(.system(size: 8.5, weight: .bold))
        Text("Run").font(.system(size: 11, weight: .semibold))
        if !simple { Image(systemName: "chevron.down").font(.system(size: 7, weight: .heavy)).opacity(0.7) }
      }
      .padding(.horizontal, 10).frame(height: 24).foregroundStyle(.white)
      .glass(Capsule(), tint: .accentColor, plain: Color.accentColor.opacity(0.4)).contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(store.jobs[project.id] != nil)
    .opacity(store.jobs[project.id] != nil ? 0.4 : 1)
    .help(simple ? "Run: \(project.command)" : "Choose how to run it")
    .popover(isPresented: $open.v, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 4) {
        if project.runs.contains(where: \.asksBranch) {
          HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Text("Branch").font(.system(size: 12, weight: .medium))
            Picker("", selection: Binding(get: { store.branch(of: project) }, set: { store.setBranch($0, of: project) })) {
              ForEach(store.branches[project.id] ?? [store.branch(of: project)], id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().frame(maxWidth: 220)
          }
          .padding(.horizontal, 8).padding(.bottom, 4)
          Divider().padding(.bottom, 2)
        }
        ForEach(project.runs) { o in
          TapRow(action: { open.v = false; store.run(project, o) }) {
            Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.accentColor).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
              Text(o.name).font(.system(size: 13, weight: .semibold))
              Text(o.command.replacingOccurrences(of: "{branch}", with: store.branch(of: project)))
                .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
          }
          .frame(height: 40)
        }
      }
      .padding(8).frame(minWidth: 300)
    }
  }
}

/// The projects, two to a row, and under them whatever else serves from a folder of the user's.
struct RunPanel: View {
  @ObservedObject var store: RunStore

  var body: some View {
    if !store.projects.isEmpty || !store.others.isEmpty {
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .top), GridItem(.flexible(), spacing: 8, alignment: .top)], spacing: 8) {
        ForEach(store.projects) { p in
          Card {
            HStack(spacing: 6) {
              Text(p.name).font(.system(size: 12.5, weight: .bold, design: .rounded)).lineLimit(1)
              Spacer(minLength: 4)
              if !p.runs.isEmpty { RunButton(store: store, project: p) }
            }
            .padding(.leading, 8).padding(.trailing, 4).frame(height: 32)
            ForEach(store.servers[p.id] ?? []) { ServerRow(store: store, project: p, server: $0) }
            if let job = store.jobs[p.id] { JobRow(store: store, project: p, job: job) }
            else if store.failed.contains(p.id) {
              Button { store.openLog(p) } label: {
                Label("It did not start. Open the log", systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5, weight: .medium))
                  .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: rowHeight).contentShape(Rectangle())
              }
              .buttonStyle(.plain).foregroundStyle(.secondary)
            } else if (store.servers[p.id] ?? []).isEmpty {
              Text("Not running").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: rowHeight)
            }
          }
        }
        if !store.others.isEmpty {
          Card {
            Text("Other servers").font(.system(size: 12.5, weight: .bold, design: .rounded))
              .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 8).frame(height: 32)
              .help("Dev servers running on this Mac from folders that are in no project here")
            ForEach(store.others) { ServerRow(store: store, project: nil, server: $0) }
          }
        }
      }
      .padding(.horizontal, 10).padding(.bottom, 8)
    }
  }
}
