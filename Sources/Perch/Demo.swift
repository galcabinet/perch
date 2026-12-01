// `--demo` fills the window with made-up work, for pictures and for trying the app with nothing connected.
import AppKit
import SwiftUI

let demo = CommandLine.arguments.contains("--demo")

extension PRStore {
  func loadDemo() {
    let now = Date()
    func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
    func rounds(_ list: [(Double, Status)]) -> [Round] {
      list.enumerated().map { i, r in Round(at: ago(r.0), key: "r\(i)", status: r.1, note: "") }
    }
    var list: [PR] = []
    let blurbs = [412: "Keeps the editor usable with no connection", 413: "Stores changes locally until the network returns", 398: "Lets people sign in without a password",
                  430: "Adds a print-ready export for sharing boards", 442: "Stores changes locally until the network returns", 431: "Stops the empty state from crashing on launch"]
    func add(_ id: Int, _ title: String, _ status: Status, note: String = "", group: Int, kind: GroupKind, name: String,
             order: Int = 0, of count: Int = 0, stack: Int? = nil, rounds r: [(Double, Status)] = [],
             pending: Double? = nil, sent: Double? = nil, clash: Bool = false, picture: Int? = nil) {
      var p = PR(id: id, title: title, url: "https://github.com/acme/atlas/pull/\(id)", head: "b\(id)", base: clash || status == .approved ? "main" : "b\(id - 1)",
                 updatedAt: "", headOid: "", reviewDecision: "", failedChecks: "", isDraft: false, status: status, note: note)
      p.repo = "acme/atlas"; p.short = blurbs[id] ?? ""; p.group = group; p.kind = kind; p.groupName = name; p.order = order; p.stackNumber = stack
      p.hasParent = kind == .stack && order > 1; p.hasChild = kind == .stack && order < count
      p.rounds = rounds(r); p.pendingSince = pending.map(ago); p.sentAt = sent.map(ago)
      if clash { p.conflicting = true; p.conflictFiles = ["CHANGELOG.md"] }
      if status == .approved, kind == .stack, order > 1 { p.base = "b\(id - 1)" }
      list.append(p)
      if let picture { thumbs[id] = Self.demoPicture(picture) }
    }
    // `--story` puts one pull request first: built by one agent, sent back twice by another, and now waiting for a person.
    if CommandLine.arguments.contains("--story") {
      add(442, "Queue edits while offline", .waiting, note: "A human's yes", group: 9, kind: .other, name: "On their own",
          rounds: [(39.0 / 60, .blocked), (29.0 / 60, .blocked), (0.4 / 60, .waiting)])
    }
    add(412, "Offline mode for the editor", .approved, group: 1, kind: .stack, name: "Offline sync", order: 1, of: 4, stack: 410, rounds: [(26, .blocked), (5, .approved)], picture: 0)
    add(413, "Queue edits while offline", .approved, group: 1, kind: .stack, name: "Offline sync", order: 2, of: 4, stack: 410, rounds: [(25, .blocked), (20, .waiting), (4, .approved)], picture: 1)
    add(414, "Merge edits when back online", .waiting, note: "Reviewer signs off on the size", group: 1, kind: .stack, name: "Offline sync", order: 3, of: 4, stack: 410, rounds: [(22, .blocked), (3, .waiting)], picture: 2)
    add(415, "Show sync state in the toolbar", .blocked, note: "Add a test for the retry path", group: 1, kind: .stack, name: "Offline sync", order: 4, of: 4, stack: 410, rounds: [(2, .blocked)], picture: 3)
    add(398, "Passkeys on sign in", .approved, group: 2, kind: .stack, name: "Passkeys", order: 1, of: 2, stack: 397, rounds: [(49, .blocked), (30, .blocked), (8, .approved)])
    add(399, "Recover an account with a passkey", .unreviewed, group: 2, kind: .stack, name: "Passkeys", order: 2, of: 2, stack: 397, rounds: [(28, .blocked)], pending: 1.2)
    add(421, "Search remembers recent queries", .unreviewed, group: 3, kind: .group, name: "Faster search", rounds: [(9, .blocked)], pending: 3, sent: 0.4)
    add(423, "Search results load as you type", .blocked, note: "Debounce the request, keep the old results", group: 3, kind: .group, name: "Faster search", rounds: [(6, .blocked)])
    add(430, "Export a board to PDF", .approved, group: 4, kind: .other, name: "On their own", rounds: [(30, .blocked), (7, .approved)], clash: true, picture: 4)
    add(427, "Dark theme for the settings page", .waiting, note: "Design gives the final yes", group: 4, kind: .other, name: "On their own", rounds: [(12, .waiting)], clash: true)
    add(431, "Fix a crash when the list is empty", .unreviewed, group: 4, kind: .other, name: "On their own", pending: 0.6)
    // Two more repositories, so the sections and the chips have something to show. `--one` leaves them out.
    if Repos.many {
      func more(_ repo: String, _ n: Int, _ title: String, _ line: String, _ status: Status, group: Int, kind: GroupKind, name: String, order: Int = 0, of count: Int = 0,
                stack: Int? = nil, rounds r: [(Double, Status)] = [], pending: Double? = nil, sent: Double? = nil) {
        var p = PR(id: Repos.id(repo, n), title: title, url: "https://github.com/\(repo)/pull/\(n)", head: "b\(n)", base: kind == .stack && order > 1 ? "b\(n - 1)" : "main",
                   updatedAt: "", headOid: "", reviewDecision: "", failedChecks: "", isDraft: false, status: status, note: "")
        p.repo = repo; p.short = line; p.group = group; p.kind = kind; p.groupName = name; p.order = order; p.stackNumber = stack
        p.hasParent = kind == .stack && order > 1; p.hasChild = kind == .stack && order < count
        p.rounds = rounds(r); p.pendingSince = pending.map(ago); p.sentAt = sent.map(ago)
        list.append(p)
      }
      more("acme/atlas-api", 88, "Rate limit the public API", "Caps each key at sixty calls a minute", .approved, group: 5, kind: .stack, name: "Rate limits", order: 1, of: 2, stack: 87, rounds: [(20, .blocked), (3, .approved)])
      more("acme/atlas-api", 89, "Show the limit in the response headers", "Tells clients how many calls are left", .approved, group: 5, kind: .stack, name: "Rate limits", order: 2, of: 2, stack: 87, rounds: [(2, .approved)])
      more("acme/atlas-api", 91, "Faster cold start", "Loads the config once at boot", .waiting, group: 6, kind: .other, name: "On their own", rounds: [(6, .waiting)])
      more("acme/site", 31, "New pricing page", "Adds the team plan and a yearly switch", .unreviewed, group: 7, kind: .other, name: "On their own", pending: 5, sent: 4)
      more("acme/site", 30, "Fix the footer links on phones", "Stops the links from wrapping", .waiting, group: 7, kind: .other, name: "On their own", rounds: [(26, .waiting)])
    }
    colorGroups(&list)
    prs = list
    let offline = Chat(id: "c1", title: "Offline sync for the editor", updated: now.addingTimeInterval(-600), working: true, archived: false)
    for id in 412...415 { chats[id] = [offline] }
    chats[398] = [Chat(id: "c2", title: "Passkeys on sign in", updated: now.addingTimeInterval(-9000), working: false, archived: false)]
    chats[423] = [Chat(id: "c3", title: "Search as you type", updated: now.addingTimeInterval(-3000), working: false, archived: false),
                  Chat(id: "c4", title: "Fix the search debounce", updated: now.addingTimeInterval(-20000), working: false, archived: false)]
    updated = now
    error = nil
    loadDemoAsks()
  }

  /// A small made-up app screen, so demo rows have a picture like real ones do.
  static func demoPicture(_ n: Int) -> NSImage {
    let size = NSSize(width: 450, height: 281)
    let accents: [NSColor] = [.systemTeal, .systemIndigo, .systemOrange, .systemPink, .systemGreen]
    return NSImage(size: size, flipped: true) { r in
      NSColor(calibratedWhite: 0.96, alpha: 1).setFill(); r.fill()
      NSColor(calibratedWhite: 0.90, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 96, height: r.height).fill()
      NSColor(calibratedWhite: 0.80, alpha: 1).setFill()
      for i in 0..<6 { NSBezierPath(roundedRect: NSRect(x: 14, y: 26 + CGFloat(i) * 24, width: CGFloat(44 + (i * 17 + n * 11) % 30), height: 8), xRadius: 4, yRadius: 4).fill() }
      accents[n % accents.count].withAlphaComponent(0.9).setFill()
      NSBezierPath(roundedRect: NSRect(x: 118, y: 26, width: 150 + CGFloat(n * 14), height: 16), xRadius: 6, yRadius: 6).fill()
      NSColor.white.setFill()
      for i in 0..<3 {
        let card = NSRect(x: 118 + CGFloat(i) * 106, y: 64, width: 96, height: CGFloat(86 + ((i + n) % 3) * 34))
        NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10).fill()
      }
      NSColor(calibratedWhite: 0.84, alpha: 1).setFill()
      for i in 0..<3 { for j in 0..<3 {
        NSBezierPath(roundedRect: NSRect(x: 128 + CGFloat(i) * 106, y: 78 + CGFloat(j) * 20, width: CGFloat(48 + (i * 13 + j * 9 + n * 5) % 28), height: 7), xRadius: 3.5, yRadius: 3.5).fill()
      } }
      return true
    }
  }
}

extension PRStore {
  /// A made-up page for a demo pull request, so the page can be tried and pictured with nothing connected.
  func loadDemoDetail(_ id: Int) {
    let pr = find(id)
    let title = pr?.title ?? closed.first { $0.id == id }?.title ?? "A pull request"
    let now = Date()
    let body = """
    ## Problem
    People lose their edits when the train goes into a tunnel. The editor showed an error and dropped the change.

    ## Change
    - Edits are kept in a local queue while the connection is down
    - The queue is sent in order when the connection is back
    - [x] Tests for the retry path
    - [ ] A note in the changelog

    | Case | Before | After |
    | --- | --- | --- |
    | Offline edit | Lost | Kept |
    | Reconnect | Reload | Sends by itself |

    ```swift
    queue.append(edit)
    if online { await flush() }
    ```
    """
    let review = "The retry path has no test. Add one that drops the connection **between** two edits.\n\nThe rest reads well."
    let diff = """
    diff --git a/Sources/Sync/Queue.swift b/Sources/Sync/Queue.swift
    index 1a2b3c4..5d6e7f8 100644
    --- a/Sources/Sync/Queue.swift
    +++ b/Sources/Sync/Queue.swift
    @@ -12,9 +12,14 @@ final class EditQueue {
       private var pending: [Edit] = []
     
       func add(_ edit: Edit) {
    -    send(edit)
    +    pending.append(edit)
    +    if online { Task { await flush() } }
       }
     
    +  func flush() async {
    +    while let next = pending.first { try? await send(next); pending.removeFirst() }
    +  }
    +
       private func send(_ edit: Edit) async throws {
    diff --git a/Tests/SyncTests/QueueTests.swift b/Tests/SyncTests/QueueTests.swift
    new file mode 100644
    --- /dev/null
    +++ b/Tests/SyncTests/QueueTests.swift
    @@ -0,0 +1,6 @@
    +import XCTest
    +
    +final class QueueTests: XCTestCase {
    +  func testKeepsEditsWhileOffline() async { }
    +}
    +
    """.replacingOccurrences(of: "\n    ", with: "\n")
    let rounds = pr?.rounds ?? []
    if id == 442 {
      func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
      let said = ["Not approved. Three blockers: `flush` can run twice, the retry has no test, and the changelog overclaims.",
                  "Still not approved. One blocker left: the new test never drops the connection.",
                  "The last blocker is fixed. This one needs **a human's yes**."]
      var ev: [PRDetail.Event] = rounds.enumerated().map { i, r in
        .init(id: "e\(i)", review: true, author: "review-agent", state: i == 2 ? "COMMENTED" : "CHANGES_REQUESTED", body: said[i], at: r.at, key: r.key, threads: [])
      }
      ev.append(.init(id: "f1", review: false, author: "build-agent", state: "COMMENTED", body: "Fixed all three. Pushed.", at: ago(36), key: "f1", threads: []))
      ev.append(.init(id: "f2", review: false, author: "build-agent", state: "COMMENTED", body: "Fixed. Pushed.", at: ago(6), key: "f2", threads: []))
      ev.sort { $0.at < $1.at }
      let d = PRDetail(number: id, nodeId: "", title: title, url: "https://github.com/acme/atlas/pull/442", state: "OPEN", isDraft: false,
                       body: "Keeps edits in a local queue while offline.", author: "build-agent",
                       createdAt: ago(59), stamp: "", additions: 762, deletions: 571, changedFiles: 24, head: "offline-queue", base: "main",
                       commitCount: 3, commits: [
                        .init(id: "a1b2c3d4e5", message: "Keep edits in a queue while offline", author: "build-agent", at: ago(59), state: "SUCCESS"),
                        .init(id: "b2c3d4e5f6", message: "Guard flush, test the retry, narrow the changelog", author: "build-agent", at: ago(36), state: "SUCCESS"),
                        .init(id: "c3d4e5f6a7", message: "Drop the connection between two edits in the test", author: "build-agent", at: ago(6), state: "SUCCESS")],
                       checks: [.init(id: "0", name: "unit tests", state: "SUCCESS", url: "", seconds: 94), .init(id: "1", name: "build", state: "SUCCESS", url: "", seconds: 212)],
                       events: ev, diff: diff, diffNote: nil, fetched: now)
      parsed[id] = Parsed.make(d)
      details[id] = d
      return
    }
    var events: [PRDetail.Event] = rounds.enumerated().map { i, r in
      .init(id: "e\(i)", review: true, author: "sam", state: r.status == .approved ? "APPROVED" : "CHANGES_REQUESTED",
            body: r.status == .approved ? "Looks good now. Thank you for the test." : review, at: r.at, key: r.key,
            threads: i == 0 ? [.init(id: "t\(i)", path: "Sources/Sync/Queue.swift", line: 15, resolved: r.status == .approved, outdated: false,
                                    hunk: "@@ -12,9 +12,14 @@\n   func add(_ edit: Edit) {\n-    send(edit)\n+    pending.append(edit)",
                                    notes: [.init(id: "n\(i)", author: "sam", body: "What happens when `flush` is already running?", at: r.at)])] : [])
    }
    events.append(.init(id: "c1", review: false, author: "you", state: "COMMENTED", body: "Added the test and a guard for a second `flush`.", at: now.addingTimeInterval(-3000), key: "c1", threads: []))
    events.sort { $0.at < $1.at }
    let d = PRDetail(number: id, nodeId: "", title: title, url: "https://github.com/acme/atlas/pull/\(id)",
                     state: closed.first { $0.id == id }.map { $0.merged ? "MERGED" : "CLOSED" } ?? "OPEN", isDraft: false, body: body, author: "you",
                     createdAt: now.addingTimeInterval(-90000), stamp: "", additions: 13, deletions: 1, changedFiles: 2, head: "offline-sync", base: "main",
                     commitCount: 3, commits: [
                      .init(id: "a1b2c3d4e5", message: "Keep edits in a queue while offline", author: "you", at: now.addingTimeInterval(-90000), state: "SUCCESS"),
                      .init(id: "b2c3d4e5f6", message: "Send the queue in order", author: "you", at: now.addingTimeInterval(-40000), state: "SUCCESS"),
                      .init(id: "c3d4e5f6a7", message: "Test the retry path", author: "you", at: now.addingTimeInterval(-3000), state: pr?.status == .blocked ? "FAILURE" : "SUCCESS")],
                     checks: [
                      .init(id: "0", name: "unit tests", state: pr?.status == .blocked ? "FAILURE" : "SUCCESS", url: "", seconds: 94),
                      .init(id: "1", name: "build", state: "SUCCESS", url: "", seconds: 212),
                      .init(id: "2", name: "lint", state: "SUCCESS", url: "", seconds: 31),
                      .init(id: "3", name: "preview deploy", state: "SKIPPED", url: "", seconds: nil)],
                     events: events, diff: diff, diffNote: nil, fetched: now)
    parsed[id] = Parsed.make(d)
    details[id] = d
  }
}

extension RunStore {
  func loadDemo() {
    let web = Project(id: "web", name: "atlas-web", folder: "/demo/atlas-web", runs: [RunOption(name: "Web", command: "pnpm dev"), RunOption(name: "Latest, web", command: "git pull --ff-only origin {branch} && pnpm dev")])
    let api = Project(id: "api", name: "atlas-api", folder: "/demo/atlas-api", command: "cargo run")
    projects = [web, api]
    servers = [
      "web": [Server(root: web.folder, branch: "main", ports: [3000], pids: []),
              Server(root: "/demo/wt-1", branch: "offline-sync", ports: [3010], pids: []),
              Server(root: "/demo/wt-2", branch: "passkeys", ports: [3020], pids: [])],
      "api": [],
    ]
    jobs = ["api": Job(option: "demo", name: "Latest, web", since: Date().addingTimeInterval(-14), stage: "Installing packages", expect: 30, before: [])]
    others = [Server(root: "/demo/notes-app", branch: "main", ports: [5173], pids: [])]
    // `--many` fills it the way a busy day does: a dozen worktrees serving at once, and more projects.
    if CommandLine.arguments.contains("--many") {
      let names = ["offline-sync", "passkeys", "billing-portal-redesign", "fix/login-loop", "search-v2", "perf/list-virtualize", "onboarding-copy", "dark-mode", "team-invites", "export-csv", "webhooks", "audit-log"]
      servers["web"] = [Server(root: web.folder, branch: "main", ports: [3000], pids: [])] + names.enumerated().map { Server(root: "/demo/wt-\($0.offset)", branch: $0.element, ports: [3010 + $0.offset * 10], pids: []) }
      let more = ["atlas-docs", "atlas-mobile", "atlas-admin"].map { Project(id: $0, name: $0, folder: "/demo/" + $0, command: "pnpm dev") }
      projects += more
      servers["atlas-docs"] = [Server(root: "/demo/atlas-docs", branch: "main", ports: [4000], pids: [])]
      servers["atlas-admin"] = (0..<4).map { Server(root: "/demo/admin-\($0)", branch: ["main", "roles", "sso", "usage-page"][$0], ports: [4100 + $0], pids: []) }
      others += (0..<5).map { Server(root: "/demo/side-\($0)", branch: "main", ports: [5200 + $0], pids: []) }
    }
  }
}
