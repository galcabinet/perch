import AppKit
import SwiftUI

/// A row draws again only when what it shows has changed. It does not watch the store: the list hands it
/// its own few values, so news about one pull request does not make the other rows work.
struct PRRow: View, Equatable {
  let pr: PR
  let first: Bool
  let last: Bool
  let thumb: NSImage?
  let merging: String?
  let sent: Bool
  let fresh: Bool
  let chats: [Chat]
  let minute: Int  // changes once a minute, so "5m ago" stays true
  let store: PRStore

  static func == (a: PRRow, b: PRRow) -> Bool {
    a.pr == b.pr && a.first == b.first && a.last == b.last && a.thumb === b.thumb && a.merging == b.merging
      && a.sent == b.sent && a.fresh == b.fresh && a.chats == b.chats && a.minute == b.minute
  }
  @StateObject private var hoverBox = Box(false)
  private var hover: Bool { hoverBox.v }
  private var needsSend: Bool { pr.pendingSince != nil && pr.sentAt == nil }

  /// One quiet line under the title: what is going on, in words.
  private var line: String {
    if let step = merging { return step }
    var parts: [String] = []
    if let sent = pr.sentAt { parts.append("Sent \(agoWords(sent)), waiting for review") }
    else if let since = pr.pendingSince { parts.append(pr.rounds.isEmpty ? "Updated \(agoWords(since)), no review yet" : "Updated \(agoWords(since)), needs a new review") }
    else if pr.status == .waiting || pr.status == .blocked { parts.append(pr.note.isEmpty ? pr.status.label : pr.note) }
    if pr.ciFailed { parts.append("Checks failed") }
    if pr.conflicting, !pr.canMerge { parts.append(pr.onlyChangelogClash ? "Clashes in \(Settings.changelog)" : "Clashes with \(pr.base)") }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    HStack(spacing: 12) {
      ZStack {
        // The line that ties a stack together.
        VStack(spacing: 0) {
          Rectangle().fill(pr.hasParent && !first ? pr.tint.opacity(0.45) : .clear).frame(width: 2)
          Rectangle().fill(pr.hasChild && !last ? pr.tint.opacity(0.45) : .clear).frame(width: 2)
        }
        if pr.kind == .stack {
          // The number is the PR's place in the stack: 1 lands first.
          Circle().fill(pr.status.color).frame(width: 17, height: 17)
            .overlay(Text("\(pr.order)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(.white))
            .opacity(pr.status == .checking ? 0.45 : 1)
        } else {
          Circle().fill(pr.status.color).frame(width: 10, height: 10)
            .opacity(pr.status == .checking ? 0.45 : 1)
        }
      }
      .frame(width: 18)
      .padding(.leading, CGFloat(pr.indent) * 16)

      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text("#\(String(pr.id))").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
          Text(pr.short.isEmpty ? pr.title : pr.short).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).truncationMode(.tail)
        }
        if !line.isEmpty { Text(line).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
      }
      Spacer(minLength: 6)

      if !chats.isEmpty { ChatButton(chats: chats) }
      // The reviews are the story of the pull request, so they are the biggest thing on the row.
      RoundsStrip(pr: pr, store: store)

      if let img = thumb {
        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
          .frame(width: 66, height: 42, alignment: .top).clipped()
          .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
          .overlay(alignment: .bottomTrailing) {
            // A film or more than one picture in this pull request.
            if pr.media.count > 1 || !pr.videos.isEmpty {
              HStack(spacing: 2) {
                Image(systemName: pr.videos.isEmpty ? "square.on.square" : "play.fill").font(.system(size: 7, weight: .bold))
                if pr.media.count > 1 { Text("\(pr.media.count)").font(.system(size: 8.5, weight: .bold, design: .rounded).monospacedDigit()) }
              }
              .foregroundStyle(.white).padding(.horizontal, 4).frame(height: 13)
              .background(Capsule().fill(Color.black.opacity(0.62))).padding(3)
            }
          }
          .contentShape(Rectangle())
          .onTapGesture { PhotoViewer.show(pr.media, at: pr.videos.isEmpty ? (pr.media.firstIndex(of: pr.imageURL ?? "") ?? 0) : 0) }
          .help(pr.videos.isEmpty ? "Click to see it big" : "Click to play the film")
      }

      // One button at most: the next thing this pull request needs from you. The rest is in the right-click menu.
      if pr.canMerge {
        pill(merging != nil ? nil : "arrow.triangle.merge", "Merge", Status.approved.color,
             help: pr.conflicting ? "Bring main in, keep both sides of \(Settings.changelog), then squash and merge" : "Squash and merge into main") { store.merge(pr) }
      } else if needsSend {
        pill(sent ? "checkmark" : "paperplane.fill", "Send", nil, help: "Send the link to Slack for review") { store.sendToSlack(pr) }
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 54)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hover ? 0.07 : 0)))
    .background { if fresh { FreshGlow(color: pr.status.color) } }
    .contentShape(Rectangle())
    .help(pr.title)
    // Pointing at a row with news is looking at it.
    .onHover { hoverBox.v = $0; if $0 { store.seen(pr.id) } }
    .onTapGesture {
      // The pull request opens here, in the window. With Command held it opens on GitHub.
      if NSEvent.modifierFlags.contains(.command) { openLink(pr.url) } else { store.open(pr.id) }
    }
    .contextMenu {
      Button("Open") { store.open(pr.id) }
      Button("Open on GitHub") { openLink(pr.url) }
      ForEach(chats.prefix(4)) { c in Button("Open the chat: \(c.title)") { T3.open(c) } }
      Button("Copy link") {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(pr.url, forType: .string)
      }
      Divider()
      Button("Send to Slack") { store.sendToSlack(pr) }
      if pr.ciFailed { Button("See the failed checks") { store.open(pr.id, tab: .checks) } }
      if pr.canMerge { Button("Squash and merge") { store.merge(pr) } }
    }
  }

  private func pill(_ icon: String?, _ title: String, _ color: Color?, help: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) } else { ProgressView().controlSize(.mini) }
        Text(title).font(.system(size: 11.5, weight: .semibold))
      }
      .padding(.horizontal, 12).frame(height: 28).foregroundStyle(.white)
      .glass(Capsule(), tint: color, plain: (color ?? Color.primary).opacity(0.2))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain).disabled(merging != nil).help(help)
  }
}

/// The PR's reviews as dots, oldest on the left, each with how long ago it was. The last one is the verdict
/// that counts, so it is the biggest. A ring is a change nobody has reviewed yet. A click opens that review.
struct RoundsStrip: View {
  let pr: PR
  let store: PRStore
  var all = false  // the page of the pull request shows every review, and bigger

  var body: some View {
    let shown = all ? pr.rounds.suffix(16) : pr.rounds.suffix(pr.pendingSince == nil ? 4 : 3)
    let k: CGFloat = all ? 1.35 : 1
    HStack(alignment: .center, spacing: all ? 8 : 4) {
      if pr.rounds.count > shown.count {
        Text("+\(pr.rounds.count - shown.count)").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
          .padding(.trailing, 2)
      }
      ForEach(Array(shown.enumerated()), id: \.element.key) { i, r in
        let last = pr.pendingSince == nil && i == shown.count - 1
        RoundDot(time: r.at, big: last, scale: k, help: "Review \(pr.rounds.count - shown.count + i + 1), \(agoWords(r.at)): \(r.note.isEmpty ? r.status.label : r.note). Click to read it") {
          store.open(pr.id, focus: r.key)
        } mark: {
          Circle().fill(r.status.color).frame(width: (last ? 19 : (all ? 16 : 13)) * k, height: (last ? 19 : (all ? 16 : 13)) * k)
            .overlay { if last || all { Image(systemName: r.status.icon).font(.system(size: (last ? 9 : 7.5) * k, weight: .heavy)).foregroundStyle(r.status == .waiting ? Color.black.opacity(0.75) : .white) } }
            .opacity(last ? 1 : 0.8)
        }
      }
      if let since = pr.pendingSince {
        RoundDot(time: pr.sentAt ?? since, big: true, scale: k, help: pr.sentAt != nil ? "Sent, waiting for review" : "Updated, not reviewed yet") {
          store.open(pr.id)
        } mark: {
          if pr.sentAt != nil {
            Image(systemName: "clock.fill").font(.system(size: 18 * k)).foregroundStyle(.secondary)
          } else {
            Circle().strokeBorder(Color.secondary, lineWidth: 2).frame(width: 19 * k, height: 19 * k)
          }
        }
      }
    }
  }
}

/// One review dot with its age under it. It grows a little under the pointer, so it reads as something to click.
struct RoundDot<Mark: View>: View {
  let time: Date
  let big: Bool
  var scale: CGFloat = 1
  let help: String
  let action: () -> Void
  @ViewBuilder var mark: Mark
  @StateObject private var h = Box(false)

  var body: some View {
    VStack(spacing: 3) {
      mark.frame(width: 20 * scale, height: 20 * scale).scaleEffect(h.v ? 1.22 : 1)
      Text(ago(time)).font(.system(size: 9.5 * min(scale, 1.2), weight: big ? .bold : .medium, design: .rounded).monospacedDigit())
        .foregroundStyle(big ? Color.primary.opacity(0.85) : Color.secondary)
    }
    .frame(width: 28 * scale, height: 40 * scale)
    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(h.v ? 0.1 : 0)))
    .contentShape(Rectangle())
    .onHover { h.v = $0 }
    .onTapGesture(perform: action)
    .animation(.easeOut(duration: 0.12), value: h.v)
    .help(help)
  }
}

/// How the open pull requests stand, in words, in the middle of the title bar.
struct StatusPills: View {
  @ObservedObject var store: PRStore

  var body: some View {
    HStack(spacing: 6) {
      ForEach([(Status.approved, "Approved"), (.waiting, "Need the yes"), (.blocked, "Not ready"), (.unreviewed, "No review")], id: \.1) { s, label in
        let n = store.prs.filter { $0.status == s }.count
        if n > 0 {
          HStack(spacing: 5) {
            Image(systemName: s.icon).font(.system(size: 8, weight: .heavy)).foregroundStyle(s.color)
            Text("\(n)").font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
          }
          .padding(.horizontal, 9).frame(height: 22)
          .background(Capsule().fill(s.color.opacity(0.18)))
          .help(s.label)
        }
      }
    }
    .fixedSize()
  }
}

/// A few grey shapes where the list will be, for the very first start, before anything was ever read.
struct Skeleton: View {
  @StateObject private var on = Box(false)

  var body: some View {
    VStack(spacing: 8) {
      ForEach(0..<3, id: \.self) { i in
        Card {
          VStack(alignment: .leading, spacing: 14) {
            bar(150, 16)
            ForEach(0..<(3 - i), id: \.self) { j in
              HStack(spacing: 10) { Circle().fill(Color.primary.opacity(0.1)).frame(width: 12, height: 12); bar(CGFloat(300 - j * 50), 11); Spacer() }
            }
          }
          .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .opacity(on.v ? 0.55 : 1)
    .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: on.v)
    .onAppear { on.v = true }
  }
  private func bar(_ w: CGFloat, _ h: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: h / 2).fill(Color.primary.opacity(0.1)).frame(width: w, height: h)
  }
}

/// Refresh and settings. They sit at the right of the window's title bar.
struct PRHeader: View {
  @ObservedObject var store: PRStore

  func count(_ s: Status) -> Int { store.prs.filter { $0.status == s }.count }

  var body: some View {
    HStack(spacing: 8) {
      Button { Task { await store.refresh() } } label: {
        Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
          .rotationEffect(.degrees(store.loading ? 360 : 0))
          .animation(store.loading ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: store.loading)
          .frame(width: 26, height: 26).glass(Circle(), plain: Color.primary.opacity(0.08)).contentShape(Circle())
      }
      .buttonStyle(.plain).foregroundStyle(.secondary).help("Refresh")
      Button { NotificationCenter.default.post(name: .openSettings, object: nil) } label: {
        Image(systemName: "gearshape.fill").font(.system(size: 11)).frame(width: 26, height: 26).glass(Circle(), plain: Color.primary.opacity(0.08)).contentShape(Circle())
      }
      .buttonStyle(.plain).foregroundStyle(.secondary).help("Settings")
    }
  }
}

/// Every open pull request, in cards: stacks first, then groups, then the ones on their own.
struct PRList: View {
  @ObservedObject var store: PRStore

  var groups: [[PR]] {
    var out: [[PR]] = []
    for p in store.prs {
      if let l = out.last, l[0].group == p.group { out[out.count - 1].append(p) } else { out.append([p]) }
    }
    return out
  }

  var body: some View {
    ScrollView(showsIndicators: true) {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(groups, id: \.[0].id) { g in
          let shared = store.sharedChats(g)
          Card(tint: g[0].tint) {
            HStack(spacing: 8) {
              ColorTile(pr: g[0], store: store)
              Text(g[0].groupName).font(.system(size: 16, weight: .bold, design: .rounded))
              if g[0].kind == .stack, let num = g[0].stackNumber {
                Button { openLink("https://github.com/\(Config.repo)/stack/\(num)") } label: {
                  Text("#\(String(num))").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).help("Open the stack on GitHub")
              }
              Spacer()
              // The chat that made the whole stack or group. It shows here once, not again on every row.
              if !shared.isEmpty { ChatButton(chats: shared) }
              HStack(spacing: 4) {
                Image(systemName: g[0].kind == .stack ? "arrow.down" : (g[0].kind == .group ? "circle.grid.2x2.fill" : "circle.dotted"))
                  .font(.system(size: 9, weight: .bold))
                Text(g[0].kind == .stack ? "Stack of \(g.count), in order" : (g[0].kind == .group ? "Group of \(g.count), no order" : "\(g.count) not linked"))
                  .font(.system(size: 11, weight: .medium))
              }
              .foregroundStyle(Color.primary.opacity(0.8))
              .padding(.horizontal, 8).padding(.vertical, 3)
              .background(Capsule().fill(g[0].tint.opacity(0.22)))
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
            ForEach(Array(g.enumerated()), id: \.element.id) { i, p in
              PRRow(pr: p, first: i == 0, last: i == g.count - 1, thumb: store.thumbs[p.id], merging: store.merging[p.id],
                    sent: store.sent.contains(p.id), fresh: store.fresh.contains(p.id), chats: (store.chats[p.id] ?? []).filter { c in !shared.contains { $0.id == c.id } },
                    minute: Int(Date().timeIntervalSince1970 / 60), store: store).equatable()
            }
          }
        }
        if store.prs.isEmpty {
          if store.error == nil, store.updated == nil, Settings.isSetUp { Skeleton() } else {
            Text(store.error ?? "No open PRs")
              .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 40)
          }
        }
        // Not before the list was read once: a lone "Closed" card on an empty window says nothing.
        if store.updated != nil || !store.prs.isEmpty { ClosedCard(store: store) }
      }
      .padding(.horizontal, 10).padding(.bottom, 4)
      .background(QuietScroller())
    }
  }
}

/// The group's icon. A click opens the colors: one of eight, or let the app choose.
struct ColorTile: View {
  let pr: PR
  @ObservedObject var store: PRStore
  @StateObject private var open = Box(false)
  @StateObject private var h = Box(false)

  var body: some View {
    Button { open.v.toggle() } label: {
      Image(systemName: pr.groupIcon).font(.system(size: 11, weight: .bold)).foregroundStyle(Color.primary.opacity(0.9))
        .frame(width: 24, height: 24)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(pr.tint.opacity(h.v ? 0.5 : 0.35)))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain).help("Change the color").onHover { h.v = $0 }
    .popover(isPresented: $open.v, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          ForEach(Array(Palette.colors.enumerated()), id: \.offset) { i, c in
            Button { store.setColor(pr.groupKey, i); open.v = false } label: {
              Circle().fill(c.color.gradient).frame(width: 22, height: 22)
                .overlay(Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white).opacity(pr.hue == i ? 1 : 0))
                .padding(3)
                .overlay(Circle().strokeBorder(c.color.opacity(pr.hue == i ? 0.9 : 0), lineWidth: 1.5))
            }
            .buttonStyle(.plain).help(c.name)
          }
        }
        if store.chose(pr.groupKey) {
          Button { store.setColor(pr.groupKey, nil); open.v = false } label: {
            Label("Let Perch choose", systemImage: "wand.and.stars").font(.system(size: 12, weight: .medium))
          }
          .buttonStyle(.plain).foregroundStyle(.secondary)
        }
      }
      .padding(14)
    }
  }
}

/// One quiet line under the list: the last message, or when the list was last read.
struct PRFooter: View {
  @ObservedObject var store: PRStore
  var body: some View {
    HStack {
      Text(store.toast ?? store.error ?? (store.updated.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? ""))
        .lineLimit(1)
      Spacer()
      Text("\(store.prs.count) open")
    }
    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
    .padding(.horizontal, 16).padding(.vertical, 7)
  }
}
