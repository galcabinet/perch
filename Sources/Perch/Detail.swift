// One pull request, inside the window: what GitHub's page shows, in the app's own glass and colors.
import AppKit
import SwiftUI

struct DiffLine: Identifiable {
  let id: Int
  let kind: UInt8  // 0 unchanged, 1 added, 2 removed, 3 the "@@" line
  let old: Int
  let new: Int
  let text: String
}

struct DiffFile: Identifiable {
  let id: Int
  var path: String
  var adds = 0
  var dels = 0
  var note = ""
  var lines: [DiffLine] = []
  /// Long or machine-written files start folded, so the page opens on what a person wrote.
  var folded: Bool {
    lines.count > 400 || path.hasSuffix(".lock") || path.hasSuffix("lock.yaml") || path.hasSuffix("lock.json") || path.hasSuffix(".snap") || path.hasSuffix(".svg") || path.hasSuffix(".min.js")
  }

  static func parse(_ diff: String) -> [DiffFile] {
    var files: [DiffFile] = []
    var n = 0, old = 0, new = 0
    var inHunk = false
    diff.enumerateLines { line, _ in
      if line.hasPrefix("diff --git ") {
        let path = line.range(of: " b/", options: .backwards).map { String(line[$0.upperBound...]) } ?? line
        files.append(DiffFile(id: files.count, path: path))
        inHunk = false
        return
      }
      guard !files.isEmpty else { return }
      let i = files.count - 1
      if line.hasPrefix("@@") {
        inHunk = true
        let parts = line.split(separator: " ")
        if parts.count > 2 {
          old = Int(parts[1].dropFirst().split(separator: ",")[0]) ?? 0
          new = Int(parts[2].dropFirst().split(separator: ",")[0]) ?? 0
        }
        n += 1
        files[i].lines.append(DiffLine(id: n, kind: 3, old: 0, new: 0, text: line))
      } else if !inHunk {
        if line.hasPrefix("Binary files") { files[i].note = "Binary file" }
        else if line.hasPrefix("rename from ") { files[i].note = "Renamed from " + line.dropFirst(12) }
        else if line.hasPrefix("deleted file") { files[i].note = "Deleted" }
        else if line.hasPrefix("new file") { files[i].note = "New file" }
      } else if !line.hasPrefix("\\") {
        n += 1
        // A line no person reads to the end: keep the page light.
        let text = line.count > 600 ? String(line.dropFirst().prefix(600)) + " …" : String(line.dropFirst())
        if line.hasPrefix("+") { files[i].adds += 1; files[i].lines.append(DiffLine(id: n, kind: 1, old: 0, new: new, text: text)); new += 1 }
        else if line.hasPrefix("-") { files[i].dels += 1; files[i].lines.append(DiffLine(id: n, kind: 2, old: old, new: 0, text: text)); old += 1 }
        else { files[i].lines.append(DiffLine(id: n, kind: 0, old: old, new: new, text: text)); old += 1; new += 1 }
      }
    }
    return files
  }
}

private let merged = Color(red: 0.72, green: 0.48, blue: 0.98)

/// The title bar while a pull request is open: back on the left, what you can do with it on the right.
struct DetailBar: View {
  @ObservedObject var store: PRStore
  @ObservedObject var pages: Pages
  let opened: Opened
  /// On the full screen desk the list is still there, so this closes the pull request with a cross, not a way back.
  var desk = false

  var body: some View {
    let pr = store.find(opened.id)
    let url = store.details[opened.id]?.url ?? pr?.url ?? store.closed.first { $0.id == opened.id }?.url ?? ""
    HStack(spacing: z(8)) {
      Button { store.opened = nil } label: {
        HStack(spacing: z(4)) {
          Image(systemName: desk ? "xmark" : "chevron.left").font(.system(size: Zoom.s * 11, weight: .bold))
          if !desk { Text("PRs").font(.system(size: Zoom.s * 12, weight: .semibold)) }
        }
        .padding(.horizontal, desk ? z(8) : z(10)).frame(height: z(26))
        .glass(Capsule(), plain: Color.primary.opacity(0.1)).contentShape(Capsule())
      }
      .buttonStyle(.plain).help(desk ? "Close (Esc)" : "Back to the list (Esc)")
      Text((Repos.many ? Repos.short(Repos.repo(of: opened.id)) + " " : "") + "#\(String(Repos.number(of: opened.id)))").font(.system(size: Zoom.s * 13, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(.secondary).allowsHitTesting(false)
      if store.detailBusy.contains(opened.id) { ProgressView().controlSize(.small).scaleEffect(0.7) }
      Spacer()
      if let chats = store.chats[opened.id], !chats.isEmpty { ChatButton(chats: chats, size: 26, glass: true) }
      if let pr {
        bar("paperplane.fill", "Send the link to Slack") { store.sendToSlack(pr) }
      }
      bar("link", "Copy the link") {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url, forType: .string)
        Feel.play(.copied)
        store.flash("Link copied")
      }
      bar("safari", "Open on GitHub") { openLink(url) }
    }
  }

  private func bar(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: Zoom.s * 11, weight: .semibold))
        .frame(width: z(26), height: z(26)).glass(Circle(), plain: Color.primary.opacity(0.08)).contentShape(Circle())
    }
    .buttonStyle(.plain).foregroundStyle(.secondary).help(help)
  }
}

struct DetailView: View {
  @ObservedObject var store: PRStore
  @ObservedObject var pages: Pages
  let opened: Opened
  @StateObject private var tab: Box<DetailTab>
  @StateObject private var flipped = Box(Set<Int>())  // files folded or unfolded by hand
  @StateObject private var lit = Box<String?>(nil)
  @StateObject private var checkout = Box<(root: String, exact: Bool)?>(nil)  // this repository on this Mac
  @StateObject private var built = Box(0)  // how many comments and reviews are built so far
  @StateObject private var whole = Box(false)  // false for the first frame: only the top of a long description is drawn

  init(store: PRStore, opened: Opened) {
    self.store = store
    self.pages = store.pages
    self.opened = opened
    _tab = StateObject(wrappedValue: Box(opened.tab))
  }

  private var pr: PR? { store.find(opened.id) }
  private var tint: Color { pr?.tint ?? Palette.colors[Palette.graphite].color }

  var body: some View {
    let d = store.details[opened.id]
    let p = store.parsed[opened.id]
    ScrollViewReader { proxy in
      ScrollView(showsIndicators: true) {
        // Only the diff, thousands of lines of the same height, is built as it scrolls into view. The rest is built
        // whole: its blocks of text differ in height, and a lazy stack that guesses their heights scrolls past the end
        // into empty space when the guesses come out too big.
        Group {
          if tab.v == .files, d != nil {
            LazyVStack(alignment: .leading, spacing: z(8)) { page(d, p) }
          } else {
            VStack(alignment: .leading, spacing: z(8)) { page(d, p) }
          }
        }
        .padding(.horizontal, z(10)).padding(.bottom, z(10))
        .background(QuietScroller())
      }
      .environment(\.pictureSet, p.map { p in
        var blocks: [MDBlock] = p.body
        for e in d?.events ?? [] { blocks += p.events[e.id] ?? [] }
        var all: [String] = []
        for b in blocks { if case .image(let u) = b.kind { all.append(u) } }
        let films = Set(self.pr?.videos ?? [])
        return all.filter(films.contains) + all.filter { !films.contains($0) }
      } ?? [])
      // A link to another pull request of this repository opens here, not in the browser.
      .environment(\.openURL, OpenURLAction { url in store.follow(url); return .handled })
      // A page read after it opened, or read again with new comments: build what is not there yet.
      .onChange(of: pages.details[opened.id]?.fetched) { buildRest() }
      .onAppear {
        // Where this pull request's code is on this Mac: a worktree on its branch if there is one, else the main folder.
        let head = pages.details[opened.id]?.head ?? pr?.head ?? ""
        let repo = Repos.repo(of: opened.id)
        Task.detached(priority: .utility) {
          let main = await Config.localRepo(repo)
          guard !main.isEmpty else { return }
          let on = ([main] + Scan.worktrees(of: main)).first { Scan.branch(of: $0) == head }
          await MainActor.run { checkout.v = (on ?? main, on != nil) }
        }
        // The first frame shows what fits on screen. The rest of a long description follows right after.
        DispatchQueue.main.async { whole.v = true }
        buildRest()
        guard let key = opened.focus else { return }
        lit.v = key
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { proxy.scrollTo(key, anchor: .top) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { lit.v = nil }
      }
    }
  }

  /// Adds the remaining comments and reviews, three per frame, until all are there. A review to land on is built at once.
  private func buildRest() {
    guard let d = pages.details[opened.id] else { return }
    if let key = opened.focus, let i = d.events.firstIndex(where: { $0.key == key }) { built.v = max(built.v, i + 1) }
    func more() {
      guard built.v < d.events.count else { return }
      DispatchQueue.main.async { built.v = min(d.events.count, built.v + 3); more() }
    }
    more()
  }

  @ViewBuilder private func page(_ d: PRDetail?, _ p: Parsed?) -> some View {
    DetailHead(store: store, id: opened.id, pr: pr, d: d, tint: tint)
    if let d, let p {
      tabs(d)
      switch tab.v {
      case .talk: talk(d, p)
      case .commits: commits(d)
      case .checks: checks(d)
      case .files: files(d, p)
      }
    } else {
      Text("Reading the pull request").font(.system(size: Zoom.s * 12)).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity).padding(.vertical, z(40))
    }
  }

  // MARK: Tabs

  private func tabs(_ d: PRDetail) -> some View {
    let failed = d.checks.filter { $0.rank == 0 }.count
    return HStack(spacing: z(6)) {
      ForEach(DetailTab.allCases, id: \.self) { t in
        let count = t == .talk ? d.events.count : (t == .commits ? d.commitCount : (t == .checks ? d.checks.count : d.changedFiles))
        Button { tab.v = t } label: {
          HStack(spacing: z(5)) {
            Text(t.rawValue).font(.system(size: Zoom.s * 12, weight: .semibold))
            if count > 0 { Text("\(count)").font(.system(size: Zoom.s * 11, weight: .medium).monospacedDigit()).opacity(0.6) }
            if t == .checks, failed > 0 { Circle().fill(Status.blocked.color).frame(width: z(6), height: z(6)) }
          }
          .padding(.horizontal, z(12)).frame(height: z(28))
          .foregroundStyle(tab.v == t ? Color.primary : Color.secondary)
          .background(Capsule().fill(tab.v == t ? tint.opacity(0.32) : Color.clear))
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
      }
      Spacer(minLength: z(0))
    }
    .padding(z(4))
    .plate(Capsule())
  }

  // MARK: Conversation

  @ViewBuilder private func talk(_ d: PRDetail, _ p: Parsed) -> some View {
    Card {
      VStack(alignment: .leading, spacing: z(10)) {
        Byline(author: d.author, words: "opened this " + agoWords(d.createdAt))
        if p.body.isEmpty { Text("No description").font(.system(size: Zoom.s * 13)).foregroundStyle(.secondary) } else { MarkdownView(blocks: whole.v ? p.body : Array(p.body.prefix(6))) }
      }
      .padding(z(12))
    }
    // The first cards come with the first frame, the rest a few at a time on the frames after, so the page opens
    // at once and is still built whole: no guessed heights, no empty space at the end.
    ForEach(d.events.prefix(built.v)) { e in
      EventCard(event: e, round: pr?.rounds.first { $0.key == e.key }, parsed: p, lit: lit.v == e.key).id(e.key)
    }
    if built.v >= d.events.count, d.state == "OPEN" { CommentBox(store: store, id: opened.id, review: d.author.lowercased() != store.viewer.lowercased()) }
  }

  // MARK: Commits

  @ViewBuilder private func commits(_ d: PRDetail) -> some View {
    Card {
      ForEach(d.commits.reversed()) { c in
        TapRow(action: { openLink(d.url + "/commits/" + c.id) }) {
          Circle().fill(c.state == "SUCCESS" ? Status.approved.color : (c.state == "FAILURE" || c.state == "ERROR" ? Status.blocked.color : Color.secondary.opacity(0.5)))
            .frame(width: z(7), height: z(7)).frame(width: z(18))
          Text(String(c.id.prefix(7))).font(.system(size: Zoom.s * 11, design: .monospaced)).foregroundStyle(.secondary)
          Text(c.message).font(.system(size: Zoom.s * 13, weight: .medium)).lineLimit(1)
          Spacer(minLength: z(8))
          Text(c.author + ", " + agoWords(c.at)).font(.system(size: Zoom.s * 11)).foregroundStyle(.secondary).fixedSize()
        }
      }
      if d.commitCount > d.commits.count {
        Text("The newest \(d.commits.count) of \(d.commitCount)").font(.system(size: Zoom.s * 11)).foregroundStyle(.secondary).padding(.vertical, z(8))
      }
    }
  }

  // MARK: Checks

  @ViewBuilder private func checks(_ d: PRDetail) -> some View {
    if d.checks.isEmpty {
      Card { Text("No checks ran on the newest commit").font(.system(size: Zoom.s * 12)).foregroundStyle(.secondary).padding(.vertical, z(14)) }
    } else {
      Card {
        ForEach(d.checks) { c in
          TapRow(action: { if !c.url.isEmpty { openLink(c.url) } }) {
            Image(systemName: ["xmark.circle.fill", "clock.fill", "checkmark.circle.fill", "minus.circle"][c.rank])
              .font(.system(size: Zoom.s * 12)).frame(width: z(18))
              .foregroundStyle([Status.blocked.color, Status.waiting.color, Status.approved.color, Color.secondary][c.rank])
            Text(c.name).font(.system(size: Zoom.s * 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: z(8))
            Text(["Failed", "Running", "Passed", "Skipped"][c.rank] + (c.seconds.map { $0 >= 60 ? " in \($0 / 60)m \($0 % 60)s" : " in \($0)s" } ?? ""))
              .font(.system(size: Zoom.s * 11).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
          }
        }
      }
    }
  }

  // MARK: Files

  @ViewBuilder private func files(_ d: PRDetail, _ p: Parsed) -> some View {
    HStack(spacing: z(8)) {
      Text("\(d.changedFiles) files").font(.system(size: Zoom.s * 12, weight: .semibold))
      Text("+\(d.additions)").font(.system(size: Zoom.s * 12, weight: .semibold).monospacedDigit()).foregroundStyle(Status.approved.color)
      Text("−\(d.deletions)").font(.system(size: Zoom.s * 12, weight: .semibold).monospacedDigit()).foregroundStyle(Status.blocked.color)
      Spacer()
      if let home = checkout.v, let ed = Editors.current {
        Button { Editors.open(home.root, in: ed) } label: {
          Label("Open in \(ed.name)", systemImage: "chevron.left.forwardslash.chevron.right").font(.system(size: Zoom.s * 11, weight: .semibold))
            .padding(.horizontal, z(10)).frame(height: z(24)).foregroundStyle(.white)
            .glass(Capsule(), plain: Color.primary.opacity(0.13)).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(home.exact ? "Open \(home.root)" : "Opens \(home.root). It is on another branch than this pull request.")
        .contextMenu { ForEach(Editors.installed, id: \.id) { e in Button(e.name) { Editors.choose(e); Editors.open(home.root, in: e) } } }
      }
      if !p.files.isEmpty {
        let allShut = p.files.allSatisfy { !isOpen($0) }
        Button(allShut ? "Unfold all" : "Fold all") {
          flipped.v = Set(p.files.filter { $0.folded == allShut }.map(\.id))
        }
        .buttonStyle(.plain).font(.system(size: Zoom.s * 11, weight: .medium)).foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, z(8)).padding(.top, z(2))
    if let note = d.diffNote {
      Card { Text(note).font(.system(size: Zoom.s * 12)).foregroundStyle(.secondary).padding(.vertical, z(14)) }
    }
    ForEach(p.files) { f in
      FileHead(file: f, open: isOpen(f), edit: checkout.v.flatMap { home in
        guard let ed = Editors.current, f.note != "Deleted" else { return nil }
        return { Editors.open(home.root + "/" + f.path, line: f.lines.first { $0.kind == 1 }?.new ?? f.lines.first { $0.new > 0 }?.new, in: ed) }
      }) { flipped.v.formSymmetricDifference([f.id]) }
      if isOpen(f) { ForEach(f.lines) { DiffRow(line: $0) } }
    }
  }

  private func isOpen(_ f: DiffFile) -> Bool { f.folded == flipped.v.contains(f.id) }
}

/// A row in a card that does something when clicked.
struct TapRow<Content: View>: View {
  let action: () -> Void
  @ViewBuilder var content: Content
  @StateObject private var h = Box(false)

  var body: some View {
    HStack(spacing: z(8)) { content }
      .padding(.horizontal, z(8)).frame(height: z(30))
      .background(RoundedRectangle(cornerRadius: z(8)).fill(Color.primary.opacity(h.v ? 0.07 : 0)))
      .contentShape(Rectangle())
      .onHover { h.v = $0 }
      .onTapGesture(perform: action)
  }
}

struct Byline: View {
  let author: String
  let words: String

  var body: some View {
    HStack(spacing: z(7)) {
      Text(String(author.prefix(1)).uppercased()).font(.system(size: Zoom.s * 10, weight: .bold, design: .rounded)).foregroundStyle(.white)
        .frame(width: z(20), height: z(20))
        .background(Circle().fill(Palette.colors[abs(author.hashValue) % Palette.graphite].color.gradient))
      Text(author).font(.system(size: Zoom.s * 12.5, weight: .semibold))
      Text(words).font(.system(size: Zoom.s * 12)).foregroundStyle(.secondary)
    }
  }
}

/// The top of the page: state, title, where it sits in its stack, and what can be done now.
struct DetailHead: View {
  @ObservedObject var store: PRStore
  let id: Int
  let pr: PR?
  let d: PRDetail?
  let tint: Color

  private var state: (label: String, color: Color, icon: String) {
    if d?.state == "MERGED" { return ("Merged", merged, "arrow.triangle.merge") }
    if d?.state == "CLOSED" { return ("Closed", .gray, "xmark") }
    guard let pr else { return ("Open", .gray, "circle") }
    if pr.isDraft { return ("Draft", .gray, "pencil") }
    if let a = pr.ask { return (a.label, a.color, a.icon) }
    let label = [Status.approved: "Approved", .waiting: "Needs only the yes", .blocked: "Not ready", .unreviewed: "No review yet", .checking: "Checking"][pr.status] ?? ""
    return (label, pr.status.color, pr.status.icon)
  }

  var body: some View {
    let title = pr?.title ?? d.map { store.clean($0.title) } ?? store.closed.first { $0.id == id }?.title ?? ""
    Card(tint: tint) {
      VStack(alignment: .leading, spacing: z(10)) {
        HStack(spacing: z(8)) {
          HStack(spacing: z(5)) {
            Image(systemName: state.icon).font(.system(size: Zoom.s * 9, weight: .heavy))
            Text(state.label).font(.system(size: Zoom.s * 11.5, weight: .bold, design: .rounded))
          }
          .foregroundStyle(pr?.status == .waiting && d?.state == "OPEN" ? Color.black.opacity(0.8) : .white)
          .padding(.horizontal, z(9)).frame(height: z(22))
          .background(Capsule().fill(state.color))
          if let d {
            Text(d.head).font(.system(size: Zoom.s * 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            Image(systemName: "arrow.right").font(.system(size: Zoom.s * 8, weight: .bold))
            Text(d.base).font(.system(size: Zoom.s * 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
          }
          Spacer(minLength: z(4))
          if let d {
            Text("+\(d.additions)").foregroundStyle(Status.approved.color)
            Text("−\(d.deletions)").foregroundStyle(Status.blocked.color)
          }
        }
        .font(.system(size: Zoom.s * 11.5, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)

        Text(title).font(.system(size: Zoom.s * 21, weight: .bold, design: .rounded)).lineSpacing(1)
          .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        if let line = pr?.short, !line.isEmpty {
          Text(line).font(.system(size: Zoom.s * 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }

        if let pr, d?.state != "MERGED", d?.state != "CLOSED" {
          if !pr.note.isEmpty, pr.status == .waiting || pr.status == .blocked {
            HStack(spacing: z(6)) {
              Circle().fill(pr.status.color).frame(width: z(7), height: z(7))
              Text(pr.note).font(.system(size: Zoom.s * 12.5, weight: .medium))
            }
          }
          if pr.kind == .stack { StackStrip(store: store, pr: pr) }
          if !pr.rounds.isEmpty || pr.pendingSince != nil {
            // Every review, in order. This is the story of the pull request, so it gets the room.
            VStack(alignment: .leading, spacing: z(4)) {
              Text(pr.ask != nil ? "Your reviews" : (pr.rounds.count == 1 ? "1 review" : "\(pr.rounds.count) reviews")).font(.system(size: Zoom.s * 11.5, weight: .semibold)).foregroundStyle(.secondary)
              RoundsStrip(pr: pr, store: store, all: true)
            }
            .padding(.horizontal, z(10)).padding(.vertical, z(8)).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: z(12), style: .continuous).fill(Color.black.opacity(0.16)))
          }
          HStack(spacing: z(8)) {
            Spacer()
            if pr.ciFailed {
              Button { store.open(pr.id, tab: .checks) } label: {
                Label("Checks failed", systemImage: "xmark.octagon.fill").font(.system(size: Zoom.s * 11, weight: .semibold))
                  .padding(.horizontal, z(10)).frame(height: z(26)).foregroundStyle(.white)
                  .glass(Capsule(), tint: Status.blocked.color, plain: Status.blocked.color.opacity(0.3)).contentShape(Capsule())
              }
              .buttonStyle(.plain).help(pr.failedChecks)
            }
            if store.merged.contains(pr.id) {
              MergedPill()
            } else if pr.canMerge || (store.merging[pr.id] != nil && !pr.inStack) {
              action(store.merging[pr.id] ?? "Merge", "arrow.triangle.merge", Status.approved.color) { store.merge(pr) }
            } else if pr.conflicting, pr.ask == nil {
              action("Resolve conflicts", "arrow.triangle.merge", Status.blocked.color) { store.openClash(pr) }
            }
            if pr.ask == nil, pr.status == .blocked, !(store.chats[pr.id] ?? []).isEmpty {
              let tag = "\(pr.id)|\(pr.rounds.last?.key ?? "")"
              if let at = store.relayed[tag] {
                HStack(spacing: z(4)) {
                  Image(systemName: "checkmark.bubble.fill").font(.system(size: Zoom.s * 10, weight: .bold))
                  Text("Sent to the chat \(agoWords(at))").font(.system(size: Zoom.s * 11, weight: .semibold))
                }
                .padding(.horizontal, z(11)).frame(height: z(26)).foregroundStyle(.secondary)
                .glass(Capsule(), plain: Color.primary.opacity(0.08)).contentShape(Capsule())
                .help("Perch handed this review to the chat that opened the pull request. The agent takes it from there.")
              } else {
                action(store.relaying.contains(pr.id) ? "Sending" : "Send to the chat", "bubble.left.and.text.bubble.right.fill", Color.accentColor) { store.relay(pr) }
              }
            }
            if pr.ask == nil, pr.pendingSince != nil && pr.sentAt == nil {
              action("Send for review", "paperplane.fill", nil) { store.sendToSlack(pr) }
            }
          }
        }
      }
      .padding(z(12))
    }
  }

  private func action(_ title: String, _ icon: String, _ color: Color?, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      HStack(spacing: z(4)) {
        Image(systemName: icon).font(.system(size: Zoom.s * 10, weight: .bold))
        Text(title).font(.system(size: Zoom.s * 11, weight: .semibold))
      }
      .padding(.horizontal, z(11)).frame(height: z(26)).foregroundStyle(.white)
      .glass(Capsule(), tint: color, plain: (color ?? Color.primary).opacity(0.2)).contentShape(Capsule())
    }
    .buttonStyle(.plain).disabled(store.merging[pr?.id ?? 0] != nil)
  }
}

/// The other pull requests of the same stack, as the numbered dots from the list. A click moves to that one.
struct StackStrip: View {
  @ObservedObject var store: PRStore
  let pr: PR

  var body: some View {
    let mates = (pr.ask != nil ? store.asks : store.prs).filter { $0.group == pr.group }
    HStack(spacing: z(6)) {
      Text(pr.groupName).font(.system(size: Zoom.s * 11.5, weight: .semibold)).foregroundStyle(.secondary)
      ForEach(mates) { m in
        Button { if m.id != pr.id { store.open(m.id) } } label: {
          Circle().fill(m.dot).frame(width: z(19), height: z(19))
            .overlay(Text("\(m.order)").font(.system(size: Zoom.s * 10, weight: .bold).monospacedDigit()).foregroundStyle(.white))
            .opacity(m.id == pr.id ? 1 : 0.55)
            .padding(z(2.5))
            .overlay(Circle().strokeBorder(Color.primary.opacity(m.id == pr.id ? 0.85 : 0), lineWidth: 1.5))
        }
        .buttonStyle(.plain).help("#\(String(m.number)) \(m.title)")
      }
      Text("\(pr.order) of \(mates.count)").font(.system(size: Zoom.s * 11).monospacedDigit()).foregroundStyle(.secondary)
    }
  }
}

/// One comment or review. A review carries the color the list gave it, and the app's short verdict.
struct EventCard: View {
  let event: PRDetail.Event
  let round: Round?
  let parsed: Parsed
  let lit: Bool

  private var color: Color? {
    if let round { return round.status.color }
    guard event.review else { return nil }
    return event.state == "APPROVED" ? Status.approved.color : (event.state == "CHANGES_REQUESTED" ? Status.blocked.color : nil)
  }
  private var verdict: String {
    if let round { return round.note.isEmpty ? round.status.label : round.note }
    return ["APPROVED": "Approved", "CHANGES_REQUESTED": "Asked for changes", "DISMISSED": "Dismissed"][event.state] ?? ""
  }

  var body: some View {
    Card(tint: color) {
      VStack(alignment: .leading, spacing: z(10)) {
        HStack(spacing: z(8)) {
          Byline(author: event.author, words: (event.review ? "reviewed " : "commented ") + agoWords(event.at))
          Spacer(minLength: z(4))
          if let color, !verdict.isEmpty {
            HStack(spacing: z(5)) {
              Circle().fill(color).frame(width: z(7), height: z(7))
              Text(verdict).font(.system(size: Zoom.s * 11.5, weight: .semibold)).lineLimit(1)
            }
          }
        }
        if let blocks = parsed.events[event.id], !blocks.isEmpty { MarkdownView(blocks: blocks) }
        ForEach(event.threads) { ThreadView(thread: $0, parsed: parsed) }
      }
      .padding(z(12))
    }
    .overlay(RoundedRectangle(cornerRadius: z(16), style: .continuous).strokeBorder(Color.primary.opacity(lit ? 0.7 : 0), lineWidth: 1.5).allowsHitTesting(false))
    .animation(.easeOut(duration: 0.5), value: lit)
  }
}

/// Comments on one place in the code, under the lines they are about.
struct ThreadView: View {
  let thread: PRDetail.Thread
  let parsed: Parsed

  var body: some View {
    VStack(alignment: .leading, spacing: z(0)) {
      HStack(spacing: z(6)) {
        Image(systemName: "doc.text").font(.system(size: Zoom.s * 10))
        Text(thread.path + (thread.line.map { ":\($0)" } ?? "")).font(.system(size: Zoom.s * 11, design: .monospaced)).lineLimit(1).truncationMode(.head)
        Spacer(minLength: z(4))
        if thread.resolved { Label("Resolved", systemImage: "checkmark").font(.system(size: Zoom.s * 10.5, weight: .semibold)).foregroundStyle(Status.approved.color) }
        else if thread.outdated { Text("Outdated").font(.system(size: Zoom.s * 10.5, weight: .semibold)) }
      }
      .foregroundStyle(.secondary).padding(.horizontal, z(10)).frame(height: z(28))
      let lines = thread.hunk.split(separator: "\n", omittingEmptySubsequences: false).suffix(5)
      ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
        Text(String(l)).font(.system(size: Zoom.s * 11, design: .monospaced)).lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, z(10)).frame(height: z(17))
          .background(l.hasPrefix("+") ? Status.approved.color.opacity(0.16) : (l.hasPrefix("-") ? Status.blocked.color.opacity(0.16) : Color.clear))
      }
      VStack(alignment: .leading, spacing: z(10)) {
        ForEach(thread.notes) { n in
          VStack(alignment: .leading, spacing: z(5)) {
            Byline(author: n.author, words: agoWords(n.at))
            if let b = parsed.notes[n.id] { MarkdownView(blocks: b) }
          }
        }
      }
      .padding(z(10))
    }
    .background(RoundedRectangle(cornerRadius: z(10), style: .continuous).fill(Color.black.opacity(0.2)))
    .clipShape(RoundedRectangle(cornerRadius: z(10), style: .continuous))
    .opacity(thread.resolved ? 0.6 : 1)
  }
}

struct CommentBox: View {
  @ObservedObject var store: PRStore
  let id: Int
  var review = false  // somebody else's pull request: it can also be approved or sent back
  @StateObject private var text = Box("")
  @StateObject private var sending = Box(false)

  var body: some View {
    Card {
      VStack(alignment: .trailing, spacing: z(8)) {
        TextEditor(text: $text.v).font(.system(size: Zoom.s * 13)).scrollContentBackground(.hidden)
          .frame(minHeight: z(54), maxHeight: z(160)).padding(z(6))
          .background(RoundedRectangle(cornerRadius: z(9), style: .continuous).fill(Color.black.opacity(0.2)))
          .overlay(alignment: .topLeading) {
            if text.v.isEmpty { Text("Write a comment").font(.system(size: Zoom.s * 13)).foregroundStyle(.tertiary).padding(.horizontal, z(11)).padding(.vertical, z(6)).allowsHitTesting(false) }
          }
        HStack(spacing: z(8)) {
          Spacer()
          if review {
            // The whole review from here: a plain comment, back to the author, or the yes.
            send("Request changes", "arrow.uturn.backward", Status.blocked.color, needsWords: true) { await store.review(id, "REQUEST_CHANGES", $0) }
            send("Approve", "checkmark", Status.approved.color, needsWords: false) { await store.review(id, "APPROVE", $0) }
          }
          send(sending.v ? "Posting" : "Comment", nil, .accentColor, needsWords: true) { await store.comment(id, $0) }
        }
      }
      .padding(z(8))
    }
  }

  private func send(_ title: String, _ icon: String?, _ color: Color, needsWords: Bool, _ run: @escaping (String) async -> Bool) -> some View {
    let words = text.v.trimmingCharacters(in: .whitespacesAndNewlines)
    let off = sending.v || (needsWords && words.isEmpty)
    return Button {
      sending.v = true
      Task { if await run(words) { text.v = "" }; sending.v = false }
    } label: {
      HStack(spacing: z(4)) {
        if let icon { Image(systemName: icon).font(.system(size: Zoom.s * 9.5, weight: .bold)) }
        Text(title).font(.system(size: Zoom.s * 11, weight: .semibold))
      }
      .padding(.horizontal, z(12)).frame(height: z(26)).foregroundStyle(.white)
      .glass(Capsule(), tint: color, plain: color.opacity(0.4)).contentShape(Capsule())
    }
    .buttonStyle(.plain).disabled(off).opacity(off ? 0.5 : 1)
  }
}

/// The code editors Perch knows how to open a file in, at a line when the editor can do that.
enum Editors {
  struct Editor { let name: String; let id: String; let scheme: String? }
  static let known = [
    Editor(name: "Cursor", id: "com.todesktop.230313mzl4w4u92", scheme: "cursor"),
    Editor(name: "VS Code", id: "com.microsoft.VSCode", scheme: "vscode"),
    Editor(name: "Windsurf", id: "com.exafunction.windsurf", scheme: "windsurf"),
    Editor(name: "Zed", id: "dev.zed.Zed", scheme: "zed"),
    Editor(name: "Sublime Text", id: "com.sublimetext.4", scheme: nil),
    Editor(name: "Xcode", id: "com.apple.dt.Xcode", scheme: nil),
  ]
  static let installed = known.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil }
  /// The one picked last, or the first one found.
  static var current: Editor? { installed.first { $0.id == UserDefaults.standard.string(forKey: "editor") } ?? installed.first }
  static func choose(_ e: Editor) { UserDefaults.standard.set(e.id, forKey: "editor") }

  static func open(_ path: String, line: Int? = nil, in e: Editor) {
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return }
    if let scheme = e.scheme, !isDir.boolValue, let p = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
       let url = URL(string: "\(scheme)://file\(p)" + (line.map { ":\($0)" } ?? "")) {
      NSWorkspace.shared.open(url)
    } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: e.id) {
      NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
  }
}

struct FileHead: View {
  let file: DiffFile
  let open: Bool
  var edit: (() -> Void)? = nil
  let toggle: () -> Void

  var body: some View {
    HStack(spacing: z(8)) {
      Image(systemName: "chevron.right").font(.system(size: Zoom.s * 9, weight: .bold)).foregroundStyle(.secondary)
        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: z(14))
      Text(file.path).font(.system(size: Zoom.s * 12, weight: .semibold, design: .monospaced)).lineLimit(1).truncationMode(.head)
      if !file.note.isEmpty { Text(file.note).font(.system(size: Zoom.s * 11)).foregroundStyle(.secondary).lineLimit(1) }
      Spacer(minLength: z(6))
      Text("+\(file.adds)").foregroundStyle(Status.approved.color)
      Text("−\(file.dels)").foregroundStyle(Status.blocked.color)
      if let edit {
        Button(action: edit) {
          Image(systemName: "arrow.up.forward.square").font(.system(size: Zoom.s * 12, weight: .semibold)).foregroundStyle(.secondary)
            .frame(width: z(24), height: z(24)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Open this file in your editor, at the first changed line")
      }
    }
    .font(.system(size: Zoom.s * 11, weight: .semibold).monospacedDigit())
    .padding(.horizontal, z(10)).frame(height: z(34))
    .plate(RoundedRectangle(cornerRadius: z(11), style: .continuous))
    .contentShape(Rectangle())
    .onTapGesture(perform: toggle)
    .padding(.top, z(4))
  }
}

struct DiffRow: View {
  let line: DiffLine

  var body: some View {
    if line.kind == 3 {
      Text(line.text).font(.system(size: Zoom.s * 10.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, z(10)).frame(height: z(22))
        .background(Color.primary.opacity(0.05))
        .padding(.top, z(-8))
    } else {
      HStack(alignment: .firstTextBaseline, spacing: z(0)) {
        Text(line.old > 0 ? String(line.old) : "").frame(width: z(36), alignment: .trailing)
        Text(line.new > 0 ? String(line.new) : "").frame(width: z(36), alignment: .trailing)
        Text(line.kind == 1 ? "+" : (line.kind == 2 ? "−" : " ")).frame(width: z(18))
          .foregroundStyle(line.kind == 1 ? Status.approved.color : Status.blocked.color)
        Text(line.text).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .font(.system(size: Zoom.s * 11.5, design: .monospaced)).foregroundStyle(.tertiary)
      .padding(.vertical, z(1.5)).padding(.trailing, z(8))
      .background(line.kind == 1 ? Status.approved.color.opacity(0.15) : (line.kind == 2 ? Status.blocked.color.opacity(0.15) : Color.black.opacity(0.12)))
      .padding(.top, z(-8))
    }
  }
}
