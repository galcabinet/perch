// The first minute with the app: what the three dots mean, then GitHub, the repository, and the extras.
// When it ends, everything works, with no trip to Settings.
import AppKit
import SwiftUI

@MainActor
final class Onboard: ObservableObject {
  @Published var step = 0
  @Published var hasCLI = Tools.has(Config.gh)
  @Published var login = ""          // the GitHub name, once signed in
  @Published var code = ""           // the one-time code while signing in
  @Published var installFailed = false
  @Published var busy = ""           // what is going on right now, in words
  @Published var repos: [(name: String, open: Int)] = []
  @Published var repo = Settings.repo
  @Published var reviewer = Settings.reviewer
  @Published var projects = Projects.load()
  @Published var channel = UserDefaults.standard.string(forKey: "slackChannel") ?? ""
  @Published var assistant = Assistant.current
  @Published var atLogin = true
  private var watching = false
  private var proc: Process?
  let still: Bool  // true for a picture of a step: nothing moves, nothing sounds

  init(step: Int = 0, still: Bool = false) { self.step = step; self.still = still }

  static let titles = ["Welcome", "Connect GitHub", "Pick your repository", "Pick your AI", "Make it yours", "You're all set"]
  var canGoOn: Bool { step == 1 ? !login.isEmpty : (step == 2 ? repo.split(separator: "/").count == 2 : true) }

  func sound(_ name: String, _ volume: Float = 0.5) {
    guard !still, let s = NSSound(named: name)?.copy() as? NSSound else { return }
    s.volume = volume
    s.play()
  }

  /// Looks for the GitHub CLI and who is signed in, again and again until someone is.
  func watch() {
    guard !watching else { return }
    watching = true
    Task {
      while login.isEmpty {
        await check()
        if !login.isEmpty { break }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
      }
      watching = false
      sound("Glass", 0.4)
      loadRepos()
    }
  }

  func check() async {
    Config.gh = Tools.find("gh")
    hasCLI = Tools.has(Config.gh)
    guard hasCLI else { return }
    let r = await run(Config.gh, ["api", "user", "-q", ".login"], timeout: 15)
    let name = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
    if r.ok, !name.isEmpty, !name.contains(" ") { login = name; code = ""; busy = "" }
  }

  /// Gets the GitHub CLI straight from GitHub's own releases and keeps it in Perch's folder.
  /// Nothing else has to be on the Mac: no Homebrew, no installer, no password.
  func install() {
    busy = "Getting the GitHub tool"
    Task {
      let ok = await Self.fetchCLI()
      busy = ""
      if !ok { installFailed = true }
      await check()
    }
  }

  nonisolated static func fetchCLI() async -> Bool {
    let fm = FileManager.default
    var head = URLRequest(url: URL(string: "https://github.com/cli/cli/releases/latest")!)
    head.httpMethod = "HEAD"
    guard let (_, resp) = try? await URLSession.shared.data(for: head), let tag = resp.url?.lastPathComponent, tag.hasPrefix("v") else { return false }
    var machine = utsname(); uname(&machine)
    let arm = withUnsafeBytes(of: &machine.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }.hasPrefix("arm")
    let name = "gh_\(tag.dropFirst())_macOS_\(arm ? "arm64" : "amd64")"
    guard let from = URL(string: "https://github.com/cli/cli/releases/download/\(tag)/\(name).zip"),
          let (tmp, got) = try? await URLSession.shared.download(from: from), (got as? HTTPURLResponse)?.statusCode == 200 else { return false }
    let work = fm.temporaryDirectory.appendingPathComponent("perch-gh-\(UUID().uuidString)")
    try? fm.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    let zip = work.appendingPathComponent("gh.zip")
    guard (try? fm.moveItem(at: tmp, to: zip)) != nil, await run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]).ok else { return false }
    let bin = work.appendingPathComponent(name + "/bin/gh"), to = Tools.own.appendingPathComponent("gh")
    try? fm.createDirectory(at: Tools.own, withIntermediateDirectories: true)
    try? fm.removeItem(at: to)
    guard (try? fm.copyItem(at: bin, to: to)) != nil else { return false }
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: to.path)
    return await run(to.path, ["--version"], timeout: 15).ok
  }

  /// Signs in through the browser. GitHub shows a page that asks for a short code; the code is copied for the user.
  func signIn() {
    guard proc == nil else { return }
    busy = "Asking GitHub for a code"
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: Config.gh)
    p.arguments = ["auth", "login", "--web", "-h", "github.com", "-p", "https"]
    p.standardOutput = pipe; p.standardError = pipe
    p.standardInput = FileHandle.nullDevice
    pipe.fileHandleForReading.readabilityHandler = { h in
      let text = String(decoding: h.availableData, as: UTF8.self)
      guard let r = text.range(of: #"[A-Z0-9]{4}-[A-Z0-9]{4}"#, options: .regularExpression) else { return }
      let found = String(text[r])
      Task { @MainActor [weak self] in
        guard let self, self.code.isEmpty else { return }
        self.code = found
        self.busy = "Waiting for you in the browser"
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(found, forType: .string)
        openLink("https://github.com/login/device")
      }
    }
    p.terminationHandler = { _ in
      Task { @MainActor [weak self] in
        pipe.fileHandleForReading.readabilityHandler = nil
        self?.proc = nil
        if self?.login.isEmpty == true { self?.busy = "" }
        _ = await run(Config.gh, ["auth", "setup-git"], timeout: 15)
        await self?.check()
      }
    }
    do { try p.run(); proc = p } catch { busy = "" }
  }

  /// The repositories where this person has open pull requests, most first, then the ones they pushed to last.
  func loadRepos() {
    guard repos.isEmpty, !login.isEmpty else { return }
    Task {
      async let mine = run(Config.gh, ["search", "prs", "--author", "@me", "--state", "open", "--limit", "100", "--json", "repository"], timeout: 30)
      async let recent = run(Config.gh, ["api", "user/repos?sort=pushed&per_page=12", "-q", ".[].full_name"], timeout: 30)
      var count: [String: Int] = [:]
      if let arr = try? JSONSerialization.jsonObject(with: Data((await mine).out.utf8)) as? [[String: Any]] {
        for o in arr { if let n = (o["repository"] as? [String: Any])?["nameWithOwner"] as? String { count[n, default: 0] += 1 } }
      }
      var list = count.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { (name: $0.key, open: $0.value) }
      for n in (await recent).out.split(separator: "\n").map(String.init) where !list.contains(where: { $0.name == n }) { list.append((n, 0)) }
      repos = Array(list.prefix(7))
      if repo.isEmpty, let first = repos.first { repo = first.name }
    }
  }

  /// The button at the bottom right: on to the next step, or save and start.
  func next(done: () -> Void) {
    guard canGoOn else { return }
    if step == Onboard.titles.count - 1 {
      save()
      sound("Hero", 0.5)
      done()
      return
    }
    sound("Pop", 0.3)
    withAnimation(.easeOut(duration: 0.28)) { step += 1 }
    if step == 1 { watch() }
    if step == 2 { loadRepos() }
  }

  func addFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
    guard panel.runModal() == .OK else { return }
    for url in panel.urls where !projects.contains(where: { $0.folder == url.path }) {
      let guess = Projects.guessCommand(url.path)
      var runs = [RunOption(name: "Run", command: guess)]
      if !guess.isEmpty, FileManager.default.fileExists(atPath: url.path + "/.git") {
        runs.append(RunOption(name: "Latest", command: "git pull --ff-only origin {branch} && " + guess))
      }
      projects.append(Project(name: url.lastPathComponent, folder: url.path, runs: runs))
    }
  }

  func save() {
    let d = UserDefaults.standard
    func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    var r = clean(repo).replacingOccurrences(of: "https://github.com/", with: "")
    r = r.split(separator: "/").prefix(2).joined(separator: "/")
    d.set(r, forKey: "repo")
    d.set(login, forKey: "author")
    d.set(clean(reviewer), forKey: "reviewer")
    Projects.save(projects.map { p in var p = p; p.runs = p.runs.filter { !clean($0.command).isEmpty }; return p })
    d.set(clean(channel), forKey: "slackChannel")
    Assistant.choose(assistant)
    LoginItem.set(atLogin)
  }
}

/// The three dots of the icon. They are the whole idea of the app, so they open it.
struct LogoDots: View {
  let shown: Int  // how many have arrived
  var size: CGFloat = 46
  var wave = false
  @StateObject private var up = Box(false)

  var body: some View {
    HStack(spacing: size * 0.36) {
      ForEach(Array([Status.approved, .waiting, .blocked].enumerated()), id: \.offset) { i, s in
        Circle().fill(s.color.gradient)
          .frame(width: size, height: size)
          .shadow(color: s.color.opacity(0.55), radius: size * 0.3, y: size * 0.08)
          .scaleEffect(shown > i ? 1 : 0.01).opacity(shown > i ? 1 : 0)
          .offset(y: wave && up.v ? -size * 0.22 : 0)
          .animation(.spring(response: 0.42, dampingFraction: 0.52), value: shown)
          .animation(wave ? .easeInOut(duration: 0.55).repeatForever(autoreverses: true).delay(Double(i) * 0.14) : .default, value: up.v)
      }
    }
    .onAppear { if wave { up.v = true } }
  }
}

struct OnboardView: View {
  @ObservedObject var m: Onboard
  var done: () -> Void
  @StateObject private var phase: Box<Int>

  init(m: Onboard, done: @escaping () -> Void) {
    self.m = m; self.done = done
    _phase = StateObject(wrappedValue: Box(m.still ? 9 : 0))
  }

  var body: some View {
    VStack(spacing: 0) {
      Group {
        switch m.step {
        case 0: welcome
        case 1: github
        case 2: repository
        case 3: ai
        case 4: extras
        default: ready
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
      .id(m.step)
      bar
    }
    .padding(.top, 30)
    .frame(width: 580, height: 680)
    .background(WindowGlass())
    .ignoresSafeArea()
    .environment(\.colorScheme, .dark)
    .onAppear(perform: start)
  }

  // MARK: The steps

  private var welcome: some View {
    VStack(spacing: 0) {
      Spacer(minLength: 10)
      LogoDots(shown: phase.v)
      VStack(spacing: 6) {
        Text("Welcome to Perch").font(.system(size: 32, weight: .bold, design: .rounded))
        Text("Work smart. Stay efficient.").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
      }
      .padding(.top, 28).opacity(phase.v >= 4 ? 1 : 0).offset(y: phase.v >= 4 ? 0 : 10)
      VStack(alignment: .leading, spacing: 4) {
        meaning(.approved, "Approved", "Reviewed and ready. One click merges it.", at: 5)
        meaning(.waiting, "Needs only the yes", "The work is done. The reviewer just has to say so.", at: 6)
        meaning(.blocked, "Not ready", "The reviewer asked for something. Perch tells you what.", at: 7)
      }
      .padding(8).plate(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .padding(.horizontal, 44).padding(.top, 30)
      .opacity(phase.v >= 5 ? 1 : 0)
      Text("Every pull request is one dot. One look tells you where you stand.")
        .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 18)
        .opacity(phase.v >= 8 ? 1 : 0)
      Spacer(minLength: 10)
    }
    .animation(.easeOut(duration: 0.45), value: phase.v)
  }

  private func meaning(_ s: Status, _ title: String, _ words: String, at: Int) -> some View {
    HStack(spacing: 12) {
      Circle().fill(s.color.gradient).frame(width: 26, height: 26)
        .overlay(Image(systemName: s.icon).font(.system(size: 11, weight: .heavy)).foregroundStyle(s == .waiting ? Color.black.opacity(0.75) : .white))
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
        Text(words).font(.system(size: 12.5)).foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 10).frame(height: 52)
    .opacity(phase.v >= at ? 1 : 0).offset(x: phase.v >= at ? 0 : -14)
  }

  private var github: some View {
    page("Connect GitHub", "Perch reads your pull requests with your own GitHub sign-in. Nothing leaves this Mac.") {
      check(m.hasCLI, "The GitHub tool", m.hasCLI ? "Installed" : (m.installFailed ? "The download did not work. Check the connection and try again" : "A small free tool from GitHub that Perch reads through"))
      if !m.hasCLI {
        HStack(spacing: 8) {
          big("Install it for me", "arrow.down.circle.fill") { m.install() }.disabled(!m.busy.isEmpty)
          if m.installFailed { big("Get it from GitHub", "arrow.up.right") { openLink("https://cli.github.com") } }
          if !m.busy.isEmpty { ProgressView().controlSize(.small); Text(m.busy).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .padding(.leading, 46)
      }
      check(!m.login.isEmpty, "Your account", m.login.isEmpty ? "Sign in once, in the browser" : "Signed in as \(m.login)")
      if m.hasCLI, m.login.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          if m.code.isEmpty {
            HStack(spacing: 8) {
              big("Sign in to GitHub", "person.crop.circle.fill") { m.signIn() }.disabled(!m.busy.isEmpty)
              if !m.busy.isEmpty { ProgressView().controlSize(.small) }
            }
          } else {
            Text(m.code).font(.system(size: 30, weight: .bold, design: .monospaced)).tracking(3).textSelection(.enabled)
            Text("This code is copied. Paste it on the GitHub page that just opened.").font(.system(size: 12.5)).foregroundStyle(.secondary)
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(m.busy).font(.system(size: 12)).foregroundStyle(.secondary) }
          }
        }
        .padding(.leading, 46)
      }
    }
  }

  private var repository: some View {
    page("Pick your repository", "Perch shows the pull requests you opened in one repository. You can change it any time.") {
      if m.repos.isEmpty {
        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking at your repositories").font(.system(size: 12.5)).foregroundStyle(.secondary) }
          .padding(.vertical, 8)
      }
      ForEach(m.repos, id: \.name) { r in
        let on = m.repo == r.name
        TapRow(action: { m.repo = r.name; m.sound("Pop", 0.3) }) {
          Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 15)).foregroundStyle(on ? Status.approved.color : Color.secondary)
          Text(r.name).font(.system(size: 13.5, weight: on ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 6)
          if r.open > 0 { Text("\(r.open) open").font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(.secondary) }
        }
        .frame(height: 34)
      }
      field("Another one", "owner/name", $m.repo)
      field("Whose approval counts", "a name, or empty for anyone", $m.reviewer)
    }
  }

  private var ai: some View {
    page("Pick your AI", "Perch reads each review to tell amber from red, and gives your stacks short names. It runs the tool of a subscription you already have, on its small fast model.") {
      AssistantPicker(choice: $m.assistant).padding(.horizontal, 8).padding(.vertical, 6)
      if Assistant.allCases.allSatisfy({ !$0.installed }) {
        Text("None of these is on this Mac. That is fine: Perch then uses GitHub's own review state. You can add one later.")
          .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8)
      }
    }
  }

  private var extras: some View {
    page("Make it yours", "All three are optional. Skip them and add them later in Settings.") {
      extra("play.fill", "Local projects", "Start your dev servers from Perch and see every one that runs.") {
        ForEach(m.projects) { p in
          HStack(spacing: 8) {
            Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(.secondary)
            Text(p.name).font(.system(size: 12.5, weight: .semibold))
            Text(p.command).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
          }
        }
        big("Add a project folder", "plus") { m.addFolder() }
      }
      extra("paperplane.fill", "Slack", "Send a pull request for review in one click. Paste the channel's link.") {
        TextField("", text: $m.channel, prompt: Text("Right-click a channel, Copy link")).textFieldStyle(.plain).font(.system(size: 12.5))
          .padding(.horizontal, 10).frame(height: 30)
          .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.22)))
      }
      extra("power", "Open at login", "Perch waits quietly in the menu bar and tells you when a review comes in.") {
        Toggle("", isOn: $m.atLogin).labelsHidden().toggleStyle(.switch)
      }
    }
  }

  private var ready: some View {
    VStack(spacing: 0) {
      Spacer(minLength: 10)
      LogoDots(shown: 3, wave: !m.still)
      Text("You're all set").font(.system(size: 32, weight: .bold, design: .rounded)).padding(.top, 34)
      Text("Work smart. Stay efficient.").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary).padding(.top, 6)
      VStack(alignment: .leading, spacing: 2) {
        check(true, "GitHub", "Signed in as \(m.login)")
        check(true, "Repository", m.repo)
        check(!m.projects.isEmpty, "Local projects", m.projects.isEmpty ? "None yet" : m.projects.map(\.name).joined(separator: ", "))
        check(m.assistant != nil, "AI", m.assistant.map { "\($0.name), on \($0.model)" } ?? "None on this Mac")
        check(!m.channel.isEmpty, "Slack", m.channel.isEmpty ? "Not connected" : "Connected")
      }
      .padding(8).plate(RoundedRectangle(cornerRadius: 18, style: .continuous))
      .padding(.horizontal, 60).padding(.top, 28)
      Text("Perch lives in your menu bar, at the three dots. Press Control-Option-P to open it from any app.")
        .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 18)
      Spacer(minLength: 10)
    }
  }

  // MARK: Pieces

  private func page<V: View>(_ title: String, _ words: String, @ViewBuilder _ content: () -> V) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      LogoDots(shown: 3, size: 13).padding(.bottom, 16)
      Text(title).font(.system(size: 28, weight: .bold, design: .rounded))
      Text(words).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
      VStack(alignment: .leading, spacing: 8) { content() }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .plate(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.top, 22)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 44).padding(.top, 24)
  }

  private func check(_ ok: Bool, _ title: String, _ words: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").font(.system(size: 22))
        .foregroundStyle(ok ? Status.approved.color : Color.secondary).frame(width: 26)
        .animation(.spring(response: 0.35, dampingFraction: 0.55), value: ok)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
        Text(words).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 8).frame(height: 46)
  }

  private func extra<V: View>(_ icon: String, _ title: String, _ words: String, @ViewBuilder _ content: () -> V) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
        .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.14)))
      VStack(alignment: .leading, spacing: 7) {
        Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
        Text(words).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        content()
      }
      Spacer(minLength: 0)
    }
    .padding(8)
  }

  private func field(_ label: String, _ hint: String, _ text: Binding<String>) -> some View {
    HStack(spacing: 10) {
      Text(label).font(.system(size: 12.5, weight: .medium)).frame(width: 150, alignment: .leading)
      TextField("", text: text, prompt: Text(hint)).textFieldStyle(.plain).font(.system(size: 12.5))
        .padding(.horizontal, 10).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.22)))
    }
    .padding(.horizontal, 8).padding(.top, 4)
  }

  private func big(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: icon).font(.system(size: 11, weight: .bold))
        Text(title).font(.system(size: 12.5, weight: .semibold))
      }
      .padding(.horizontal, 14).frame(height: 32).foregroundStyle(.white)
      .glass(Capsule(), plain: Color.primary.opacity(0.16)).contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }

  /// Back, where you are, and the way on.
  private var bar: some View {
    HStack {
      Button { withAnimation(.easeOut(duration: 0.25)) { m.step -= 1 } } label: {
        Text("Back").font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).frame(height: 34).contentShape(Rectangle())
      }
      .buttonStyle(.plain).foregroundStyle(.secondary).opacity(m.step > 0 ? 1 : 0).disabled(m.step == 0)
      Spacer()
      HStack(spacing: 7) {
        ForEach(0..<Onboard.titles.count, id: \.self) { i in
          Capsule().fill(Color.primary.opacity(i == m.step ? 0.9 : 0.22)).frame(width: i == m.step ? 18 : 6, height: 6)
        }
      }
      .animation(.spring(response: 0.3, dampingFraction: 0.7), value: m.step)
      Spacer()
      Button(action: next) {
        Text(m.step == 0 ? "Get started" : (m.step == Onboard.titles.count - 1 ? "Start using Perch" : "Continue"))
          .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 18).frame(height: 34).foregroundStyle(.white)
          .glass(Capsule(), tint: .accentColor, plain: Color.accentColor.opacity(0.6)).contentShape(Capsule())
      }
      .buttonStyle(.plain).keyboardShortcut(.defaultAction)
      .disabled(!m.canGoOn).opacity(m.canGoOn ? 1 : 0.4)
    }
    .padding(.horizontal, 24).padding(.bottom, 20).padding(.top, 8)
  }

  private func next() { m.next(done: done) }

  /// The opening: the three dots arrive one after the other, each with a small sound, then the words.
  private func start() {
    if m.step >= 1 { m.watch() }
    guard !m.still, m.step == 0 else { return }
    for i in 1...3 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 + Double(i) * 0.22) { phase.v = i; m.sound("Pop", 0.45) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.45) { phase.v = 4; m.sound("Glass", 0.35) }
    for i in 5...8 { DispatchQueue.main.asyncAfter(deadline: .now() + 1.55 + Double(i - 4) * 0.28) { phase.v = i } }
  }
}
