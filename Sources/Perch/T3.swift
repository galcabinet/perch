// T3 Code: the chats where agents wrote the pull requests. T3 Code keeps, on this Mac, which chat made which
// pull request. Perch reads that, never writes it, and opens a chat with T3 Code's own link.
// It is all optional: with no T3 Code on the Mac, or a version whose records look different, nothing shows.
import AppKit
import SQLite3
import SwiftUI

struct Chat: Identifiable, Equatable {
  let id: String
  let title: String
  let updated: Date
  let working: Bool   // an agent is running in it right now
  let archived: Bool
}

enum T3 {
  /// Where T3 Code keeps its records. T3CODE_HOME moves it, the way it does for T3 Code itself.
  static var dir: URL {
    let home = ProcessInfo.processInfo.environment["T3CODE_HOME"].map { URL(fileURLWithPath: $0) }
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".t3")
    return home.appendingPathComponent("userdata")
  }
  /// True when some app on this Mac opens T3 Code's links.
  static let installed = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "t3code://threads")!) != nil

  static func open(_ chat: Chat) {
    guard let env = try? String(contentsOf: dir.appendingPathComponent("environment-id"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
          !env.isEmpty, let url = URL(string: "t3code://threads/\(env)/\(chat.id)") else { return }
    if selfTestLog != nil { selfTestLog!.append(url.absoluteString); return }
    NSWorkspace.shared.open(url)
  }

  /// The chats behind each pull request of one repository. A chat belongs to a pull request it is linked to,
  /// or whose branch it works on. Chats that are only helpers of another chat are left out.
  static func chats(repo: String, heads: [Int: String]) -> [Int: [Chat]] {
    let file = dir.appendingPathComponent("statev2.sqlite").path
    guard installed, FileManager.default.fileExists(atPath: file) else { return [:] }
    var db: OpaquePointer?
    guard sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { return [:] }
    defer { sqlite3_close(db) }
    sqlite3_busy_timeout(db, 300)
    let sql = """
    select t.thread_id, t.title, t.updated_at, t.archived_at is not null,
      json_extract(t.payload_json,'$.pullRequests'), json_extract(t.payload_json,'$.branch'),
      exists(select 1 from orchestration_v2_projection_runs r where r.thread_id = t.thread_id and r.status in ('running','starting','queued','preparing','waiting'))
    from orchestration_v2_projection_threads t
    where t.deleted_at is null and json_extract(t.payload_json,'$.lineage.parentThreadId') is null
      and (json_type(t.payload_json,'$.pullRequests[0]') is not null or json_extract(t.payload_json,'$.branch') is not null)
    """
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { return [:] }
    defer { sqlite3_finalize(st) }
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    func text(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
    let want = repo.lowercased()
    let byHead = Dictionary(heads.filter { !["main", "master", "develop"].contains($0.value) }.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
    var out: [Int: [Chat]] = [:]
    while sqlite3_step(st) == SQLITE_ROW {
      let chat = Chat(id: text(0), title: text(1), updated: iso.date(from: text(2)) ?? .distantPast,
                      working: sqlite3_column_int(st, 6) != 0, archived: sqlite3_column_int(st, 3) != 0)
      var numbers: Set<Int> = []
      if let list = try? JSONSerialization.jsonObject(with: Data(text(4).utf8)) as? [[String: Any]] {
        for p in list where (p["repository"] as? String)?.lowercased() == want { if let n = p["number"] as? Int, heads[n] != nil { numbers.insert(n) } }
      }
      if let n = byHead[text(5)] { numbers.insert(n) }
      for n in numbers { out[n, default: []].append(chat) }
    }
    // The one that is working first, then the one touched last. Put-away chats go to the end.
    return out.mapValues { $0.sorted { ($0.working ? 0 : 1, $0.archived ? 1 : 0, $1.updated) < ($1.working ? 0 : 1, $1.archived ? 1 : 0, $0.updated) } }
  }
}

extension PRStore {
  /// Reads the chats again, off the main thread. Cheap: one local read.
  func loadChats() {
    guard T3.installed, !demo else { return }
    // Each repository on its own: T3 Code records a pull request by its repository and number.
    let lists = Repos.all.map { repo in (repo, Dictionary(lastList.filter { $0.repo == repo }.map { ($0.number, $0.head) }, uniquingKeysWith: { a, _ in a })) }
    Task.detached(priority: .utility) {
      var found: [Int: [Chat]] = [:]
      for (repo, heads) in lists where !heads.isEmpty {
        for (n, chats) in T3.chats(repo: repo, heads: heads) { found[Repos.id(repo, n)] = chats }
      }
      let all = found
      await MainActor.run { if self.chats != all { self.chats = all } }
    }
  }

  /// The chats that every pull request of a group shares: for a stack, the chat that made it.
  func sharedChats(_ group: [PR]) -> [Chat] {
    guard group.count > 1, let first = group.first else { return [] }
    return (chats[first.id] ?? []).filter { c in group.allSatisfy { (chats[$0.id] ?? []).contains { $0.id == c.id } } }
  }
}

/// Opens the chat behind a pull request. One chat: a click opens it. Several: a click lists them.
/// It turns blue and breathes while an agent is working in one of them.
struct ChatButton: View {
  let chats: [Chat]
  var size: CGFloat = 24
  var glass = false
  @StateObject private var open = Box(false)
  @StateObject private var h = Box(false)

  var body: some View {
    let working = chats.contains(where: \.working)
    Button { if chats.count == 1 { T3.open(chats[0]) } else { open.v.toggle() } } label: {
      Image(systemName: working ? "bubble.left.and.text.bubble.right.fill" : "bubble.left.fill")
        .font(.system(size: Zoom.s * size * 0.42, weight: .semibold))
        .foregroundStyle(working ? Color.accentColor : Color.secondary)
        .frame(width: z(size), height: z(size))
        // While an agent works there, a soft blue light breathes behind the icon.
        .background { if working { Breath(color: .controlAccentColor, radius: z(size) / 2, low: 0.15).padding(z(1)) } }
        .background(Circle().fill(Color.primary.opacity(glass ? 0 : (h.v ? 0.14 : 0))))
        .glass(Circle(), plain: Color.primary.opacity(0.08), on: glass)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .onHover { h.v = $0 }
    .help(chats.count == 1 ? "Open the chat in T3 Code: \(chats[0].title)" + (working ? " (working now)" : "") : "\(chats.count) chats in T3 Code")
    .popover(isPresented: $open.v, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: z(2)) {
        ForEach(chats.prefix(8)) { c in
          TapRow(action: { open.v = false; T3.open(c) }) {
            Circle().fill(c.working ? Color.accentColor : Color.secondary.opacity(0.4)).frame(width: z(7), height: z(7)).frame(width: z(14))
            Text(c.title).font(.system(size: Zoom.s * 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: z(16))
            Text(c.working ? "Working" : (c.archived ? "Put away" : agoWords(c.updated))).font(.system(size: Zoom.s * 11)).foregroundStyle(.secondary).fixedSize()
          }
        }
      }
      .padding(z(8)).frame(minWidth: z(320))
    }
  }
}
