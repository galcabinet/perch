import AppKit

// `--scan` prints what listens from each saved project, and how long the read took.
if CommandLine.arguments.contains("--scan") {
  let t = Date()
  let found = RunStore.find(Projects.load())
  for p in Projects.load() {
    for s in found.mine[p.id] ?? [] { print("\(p.name)|\(s.root)|\(s.branch)|\(s.ports.map(String.init).joined(separator: ","))|windows \(s.windows.count)") }
  }
  for s in found.others { print("(no project)|\(s.root)|\(s.branch)|\(s.ports.map(String.init).joined(separator: ","))") }
  FileHandle.standardError.write("\(Int(Date().timeIntervalSince(t) * 1000)) ms\n".data(using: .utf8)!)
  exit(0)
}

// `--mdtest <saved page> <author>` prints how that author's first comment is cut into blocks.
if let i = CommandLine.arguments.firstIndex(of: "--mdtest"), CommandLine.arguments.count > i + 2,
   let d = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[i + 1])), let page = try? JSONDecoder().decode(PRDetail.self, from: d),
   let e = page.events.first(where: { $0.author.contains(CommandLine.arguments[i + 2]) }) {
  for b in Markdown.parse(e.body) {
    let q = b.quoted ? "> " : ""
    switch b.kind {
    case .heading(let n, let t): print("\(q)H\(n): \(String(t.characters))")
    case .para(let t): print("\(q)P: \(String(t.characters).prefix(110))")
    case .item(_, let m, _, let t): print("\(q)\(m) \(String(t.characters).prefix(100))")
    case .code(let c): print("\(q)CODE \(c.count) chars")
    case .image(let u): print("\(q)IMAGE \(u.prefix(70))")
    case .rule: print("\(q)RULE")
    case .table(let h, let r): print("\(q)TABLE \(h.count)x\(r.count)")
    }
  }
  exit(0)
}

// `--chats <owner/name> <number:branch>...` prints the T3 Code chats found for those pull requests.
if let i = CommandLine.arguments.firstIndex(of: "--chats"), CommandLine.arguments.count > i + 1 {
  var heads: [Int: String] = [:]
  for a in CommandLine.arguments.dropFirst(i + 2) { let p = a.split(separator: ":", maxSplits: 1); if p.count == 2, let n = Int(p[0]) { heads[n] = String(p[1]) } }
  let t = Date()
  let found = T3.chats(repo: CommandLine.arguments[i + 1], heads: heads)
  for n in heads.keys.sorted() { print("#\(n): " + (found[n] ?? []).map { "\($0.title)\($0.working ? " [working]" : "")" }.joined(separator: " | ")) }
  print("T3 Code installed: \(T3.installed), read in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
  exit(0)
}

MainActor.assumeIsolated {
  // One copy only, however it was started. A second start just shows the first one's window.
  let me = NSRunningApplication.current
  let testing = CommandLine.arguments.count > 1
  if !testing, let id = me.bundleIdentifier,
     let twin = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != me.processIdentifier }) {
    twin.activate()
    exit(0)
  }
  let app = NSApplication.shared
  let delegate = AppDelegate()
  app.delegate = delegate
  // No Dock icon: Perch is opened from its dots in the menu bar. Checks run from the command line keep a normal app.
  app.setActivationPolicy(testing ? .regular : .accessory)
  app.run()
}
