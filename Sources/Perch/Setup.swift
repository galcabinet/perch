// The one screen that asks what the app cannot guess. It is the welcome on the first start
// and Settings after that.
import AppKit
import SwiftUI

/// Starts the app at login and brings it back if it crashes, with a launch agent the app writes itself.
enum LoginItem {
  static let label = "dev.perch.Perch"
  static var file: URL {
    URL(fileURLWithPath: NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist")
  }
  static var isOn: Bool { FileManager.default.fileExists(atPath: file.path) }

  static func set(_ on: Bool) {
    guard on else { try? FileManager.default.removeItem(at: file); return }
    guard let exe = Bundle.main.executablePath, Bundle.main.bundlePath.hasSuffix(".app") else { return }
    let plist: [String: Any] = [
      "Label": label,
      "ProgramArguments": [exe],
      "RunAtLoad": true,
      "KeepAlive": ["SuccessfulExit": false],
      // Dev servers the app starts must outlive it.
      "AbandonProcessGroup": true,
      "ProcessType": "Interactive",
    ]
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    (plist as NSDictionary).write(to: file, atomically: true)
  }

  /// The app may have been moved since the agent was written. Point the agent at where it is now.
  static func refresh() {
    guard isOn, let exe = Bundle.main.executablePath,
          let now = NSDictionary(contentsOf: file)?["ProgramArguments"] as? [String], now.first != exe else { return }
    set(true)
  }
}

struct SetupView: View {
  let first: Bool
  var done: () -> Void
  @StateObject private var repos = Box(Repos.all)
  @StateObject private var found = Box<[(name: String, open: Int)]>([])
  @StateObject private var author = Box(Settings.author)
  @StateObject private var reviewer = Box(Settings.reviewer)
  @StateObject private var projects = Box(Projects.load())
  @StateObject private var channel = Box(UserDefaults.standard.string(forKey: "slackChannel") ?? "")
  @StateObject private var token = Box(Secret.get("slack-token") ?? "")
  @StateObject private var oldToken = Box(Secret.hasOld("slack-token"))  // one left in the keychain by an earlier version
  @StateObject private var login = Box(LoginItem.isOn || !Settings.isSetUp)
  @StateObject private var relay = Box(Settings.relayReviews)
  @StateObject private var sounds = Box(Feel.sounds)
  @StateObject private var taps = Box(Feel.taps)
  @StateObject private var touring = Box("")  // the sound playing now, while Settings plays them all
  @StateObject private var newest = Box<String?>(nil)  // the latest released version, once asked
  @StateObject private var updating = Box("")
  @StateObject private var assistant = Box(Assistant.current)
  @StateObject private var links = Box(Links.wanted && Links.active)
  @StateObject private var gh = Box("")  // what the GitHub CLI said: a login, or why not

  private var ready: Bool { !repos.v.isEmpty && !author.v.trimmingCharacters(in: .whitespaces).isEmpty }

  var body: some View {
    VStack(spacing: 0) {
      Form {
        if first {
          Section {
            HStack(spacing: 14) {
              Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
              VStack(alignment: .leading, spacing: 3) {
                Text("Welcome to Perch").font(.system(size: 22, weight: .bold, design: .rounded))
                Text("Your pull requests and local runs, in one quiet window.").foregroundStyle(.secondary)
              }
            }
            .padding(.vertical, 6)
          }
        }
        if !first {
          Section {
            HStack(spacing: 10) {
              VStack(alignment: .leading, spacing: 2) {
                Text("Perch \(Updater.current)").font(.system(size: 13, weight: .semibold))
                Text(updateWords).font(.system(size: 11.5)).foregroundStyle(.secondary)
              }
              Spacer()
              if !updating.v.isEmpty { ProgressView().controlSize(.small) }
              Button(hasUpdate ? "Update now" : "Check now", action: checkUpdate).disabled(!updating.v.isEmpty)
            }
          } header: {
            head("Updates", "arrow.down.circle.fill", Color(red: 0.37, green: 0.75, blue: 0.47))
          } footer: {
            note("Perch updates itself. It looks for a new version every few hours and installs it while its window is out of sight.")
          }
        }
        Section {
          RepoPicker(picked: $repos.v, found: found.v) {}
        } header: {
          head("Repositories", "shippingbox.fill", Color(red: 0.48, green: 0.52, blue: 0.98))
        } footer: {
          note("Tick every repository you work in. Each one gets its own part of the list.")
        }
        Section {
          field("Your GitHub name", "login", $author.v)
          field("Reviewer", "optional", $reviewer.v)
        } header: {
          head("Pull requests", "arrow.triangle.pull", Color(red: 0.30, green: 0.60, blue: 1.00))
        } footer: {
          note(gh.v.isEmpty ? "The reviewer is whose approval counts." : gh.v)
        }
        Section {
          ForEach($projects.v) { $p in
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 10) {
                Image(systemName: "folder.fill").foregroundStyle(.secondary)
                TextField("", text: $p.name, prompt: Text("name")).labelsHidden().textFieldStyle(.plain)
                  .font(.system(size: 13, weight: .semibold))
                Button { projects.v.removeAll { $0.id == p.id } } label: { Image(systemName: "minus.circle.fill") }
                  .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove \(p.folder)")
              }
              .help(p.folder)
              ForEach($p.runs) { $o in
                HStack(spacing: 8) {
                  Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(.tertiary).frame(width: 16)
                  TextField("", text: $o.name, prompt: Text("name")).labelsHidden().textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium)).frame(width: 116)
                  TextField("", text: $o.command, prompt: Text("command that starts it")).labelsHidden().textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
                  Button { p.runs.removeAll { $0.id == o.id } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove this way to run")
                }
              }
              Button { p.runs.append(RunOption(name: "", command: "")) } label: { Label("Add a way to run", systemImage: "plus").font(.system(size: 11.5)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).padding(.leading, 24)
            }
            .padding(.vertical, 2)
          }
          Button(action: addFolder) { Label("Add a folder", systemImage: "plus") }
            .buttonStyle(.plain).foregroundStyle(Color.accentColor)
        } header: {
          head("Local runs", "play.fill", Color(red: 0.22, green: 0.76, blue: 0.82))
        } footer: {
          note("Write {branch} in a command to pick a branch when you run it. A command can name its steps by printing lines that start with STAGE.")
        }
        Section {
          HStack {
            SecureField("User token", text: $token.v, prompt: Text(oldToken.v ? "Saved. Paste a new one to replace it" : "xoxp-"))
            Button("Get a token") { openLink(Slack.tokenPage) }
          }
          field("Channel link", "right-click a channel, Copy link", $channel.v)
        } header: {
          head("Slack", "paperplane.fill", Color(red: 0.98, green: 0.47, blue: 0.68))
        } footer: {
          note("Perch posts a pull request to your review channel as you: right-click it and choose Send to Slack.\n" + Slack.steps + "\nThe token can only send messages as you. It stays on this Mac, in a file only you can read.")
        }
        Section {
          AssistantPicker(choice: $assistant.v)
        } header: {
          head("AI", "sparkle", Color(red: 0.85, green: 0.47, blue: 0.34))
        } footer: {
          note("Perch runs the tool of the subscription you already have, signed in as you. It reads each review to tell amber from red, and gives stacks and pull requests short names. It asks only when something changes and keeps the answers. With none, Perch uses GitHub's own review state.")
        }
        Section {
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              Text(T3.installed ? "Connected" : "Not on this Mac").font(.system(size: 13, weight: .semibold))
              Text(T3.installed ? "Pull requests show a button that opens their chat" : "Write pull requests with agents, then open their chat from Perch")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            if T3.installed { Image(systemName: "checkmark.circle.fill").foregroundStyle(Status.approved.color) }
            else { Button("Get T3 Code") { openLink("https://t3.codes") } }
          }
          if T3.installed {
            Toggle("Send a review back to the chat that opened the pull request", isOn: $relay.v)
          }
        } header: {
          head("T3 Code", "bubble.left.fill", Color(red: 0.48, green: 0.52, blue: 0.98))
        } footer: {
          note(T3.installed
            ? "Perch finds T3 Code by itself and reads which chat made which pull request. With the switch on, a review that still needs a change goes straight to that chat as its next turn, so the agent fixes it or says why it should stay, with no copy and paste. You can also send any review by hand from the pull request. Off, Perch only shows the chat button."
            : "Nothing to set up. Perch finds T3 Code by itself, reads which chat made which pull request, and changes nothing there.")
        }
        if !first {
          Section {
            ZoomRow()
          } header: {
            head("Window", "macwindow", Color(red: 0.55, green: 0.55, blue: 0.62))
          } footer: {
            note("Command-plus and Command-minus change it from the window too. Command-zero goes back to 100%.")
          }
        }
        Section {
          Toggle("Sounds", isOn: Binding(get: { sounds.v }, set: { sounds.v = $0; Feel.sounds = $0; if $0 { Feel.play(.approved) } }))
          Toggle("Trackpad taps", isOn: Binding(get: { taps.v }, set: { taps.v = $0; Feel.taps = $0; if $0 { Feel.play(.tap) } }))
          if sounds.v {
            HStack {
              Text(touring.v.isEmpty ? "Hear what each moment sounds like" : touring.v).foregroundStyle(touring.v.isEmpty ? Color.primary : Color.accentColor)
              Spacer()
              Button("Play them") { tour() }.disabled(!touring.v.isEmpty)
            }
          }
        } header: {
          head("Sounds and taps", "speaker.wave.2.fill", Color(red: 0.95, green: 0.45, blue: 0.62))
        } footer: {
          note("A merge, an approval, a review that asks for changes, a server that comes up, a link you copy: each has its own small sound. Taps are felt on a trackpad that can give them.")
        }
        Section {
          HStack {
            Text("Open Perch from any app")
            Spacer()
            KeyCaps(keys: ["⌥", "Space"])
          }
          Toggle("Open GitHub links in Perch", isOn: $links.v)
        } footer: {
          note(Links.active || !links.v
               ? "Links to pull requests of \(Repos.all.count == 1 ? Repos.all[0] : "your repositories"), from Slack or anywhere on this Mac, open here. Every other link opens in \(Links.browser.map { $0.deletingPathExtension().lastPathComponent } ?? "your browser") as before."
               : "macOS asks you once to let Perch receive links. It passes every link that is not a pull request on to your browser.")
        }
        Section {
          Toggle("Open at login", isOn: $login.v)
        } footer: {
          note("Everything stays on this Mac. Settings: the app's preferences. Review notes, pictures and run logs: ~/Library/Application Support/Perch.")
        }
      }
      .formStyle(.grouped)
      .scrollContentBackground(.hidden)
      .controlSize(.small)
      .scrollIndicators(.automatic)
      .background(QuietScroller())
      .environment(\.defaultMinListRowHeight, 30)
      HStack {
        Spacer()
        saveButton
      }
      .padding(.horizontal, 18).padding(.bottom, 14).padding(.top, 4)
    }
    .padding(.top, 34)
    .overlay(alignment: .top) {
      // A small handle-like title, centered, in place of a title bar.
      Text(first ? "Perch" : "Settings").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
        .frame(height: 34)
    }
    // A compact panel: the form scrolls inside it instead of the window growing to the height of the screen.
    .frame(width: Self.size.width, height: Self.size.height)
    .background(WindowGlass())
    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    .ignoresSafeArea()
    .onAppear(perform: detect)
    .task { found.v = await Repos.suggest() }
    .task { if !first { newest.v = await Updater.latestVersion() ?? "" } }
  }

  /// A compact panel: the form scrolls inside it instead of the window growing to the height of the screen.
  static var size: NSSize { NSSize(width: 440, height: min((NSScreen.main?.visibleFrame.height ?? 800) - 80, 600)) }

  @ViewBuilder private var saveButton: some View {
    let button = Button(action: save) {
      Text(first ? "Start" : "Save").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(height: 22)
    }
    .keyboardShortcut(.defaultAction).disabled(!ready).controlSize(.large)
    if #available(macOS 26.0, *) { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.borderedProminent) }
  }

  private var hasUpdate: Bool { newest.v.map { Updater.newer($0, than: Updater.current) } ?? false }
  private var updateWords: String {
    if !updating.v.isEmpty { return updating.v }
    guard let n = newest.v else { return "Looking for the latest version" }
    if n.isEmpty { return "Could not reach the download page" }
    return hasUpdate ? "Version \(n) is ready to install" : "You have the latest version"
  }
  /// Asks which version is the latest. With a newer one out, the same button installs it and starts Perch again.
  private func checkUpdate() {
    let install = hasUpdate
    updating.v = install ? "Downloading version \(newest.v ?? "")" : "Looking for the latest version"
    Task { @MainActor in
      if install {
        if case .failed(let why) = await Updater.check(now: true) { updating.v = why; try? await Task.sleep(nanoseconds: 3_000_000_000) }
      } else {
        newest.v = await Updater.latestVersion() ?? ""
      }
      updating.v = ""
    }
  }

  /// A section's name with a small colored tile, the way System Settings does it.
  private func head(_ title: String, _ icon: String, _ tint: Color) -> some View {
    HStack(spacing: 8) {
      Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
        .frame(width: 22, height: 22)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tint.gradient))
      Text(title).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.primary)
    }
    .padding(.bottom, 2)
  }

  private func field(_ label: String, _ hint: String, _ text: Binding<String>) -> some View {
    TextField(label, text: text, prompt: Text(hint))
  }

  private func addFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
    guard panel.runModal() == .OK else { return }
    for url in panel.urls where !projects.v.contains(where: { $0.folder == url.path }) {
      let guess = Projects.guessCommand(url.path)
      var runs = guess.isEmpty ? [RunOption(name: "Run", command: "")] : [RunOption(name: "Run", command: guess)]
      // In a git checkout: a second way that first takes the newest commits of a branch.
      if !guess.isEmpty, FileManager.default.fileExists(atPath: url.path + "/.git") {
        runs.append(RunOption(name: "Latest", command: "git pull --ff-only origin {branch} && " + guess))
      }
      projects.v.append(Project(name: url.lastPathComponent, folder: url.path, runs: runs))
    }
  }

  private func note(_ text: String) -> some View {
    Text(text).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
  }

  /// Fills in the GitHub name from the GitHub CLI, or says what is missing.
  private func detect() {
    guard Tools.has(Config.gh) else {
      gh.v = "The GitHub CLI is not installed. Install it (brew install gh), then run: gh auth login"
      return
    }
    guard author.v.isEmpty else { return }
    Task { @MainActor in
      let r = await run(Config.gh, ["api", "user", "-q", ".login"], timeout: 20)
      let name = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
      if r.ok, !name.isEmpty { if author.v.isEmpty { author.v = name } }
      else { gh.v = "The GitHub CLI is not signed in. In Terminal, run: gh auth login" }
    }
  }

  private func tour() {
    Task {
      for m in Feel.tour {
        touring.v = m.name
        Feel.play(m)
        try? await Task.sleep(nanoseconds: m == .merged ? 1_600_000_000 : 900_000_000)
      }
      touring.v = ""
    }
  }

  private func save() {
    let d = UserDefaults.standard
    func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    Repos.save(repos.v)
    d.set(clean(author.v), forKey: "author")
    d.set(clean(reviewer.v), forKey: "reviewer")
    Projects.save(projects.v.filter { !clean($0.name).isEmpty }.map { p in
      var p = p
      p.runs = p.runs.filter { !clean($0.command).isEmpty }.map { RunOption(id: $0.id, name: clean($0.name).isEmpty ? "Run" : clean($0.name), command: clean($0.command)) }
      return p
    })
    d.set(clean(channel.v), forKey: "slackChannel")
    Secret.save("slack-token", clean(token.v))
    Assistant.choose(assistant.v)
    if links.v != (Links.wanted && Links.active) {
      Links.wanted = links.v
      if links.v { Links.take() } else { Links.giveBack() }
    }
    LoginItem.set(login.v)
    d.set(relay.v, forKey: "relayReviews")
    done()
  }
}

/// How big the main window draws everything. It changes the window as you click, with no Save needed.
private struct ZoomRow: View {
  @StateObject private var v = Box(Zoom.s)

  var body: some View {
    HStack(spacing: 10) {
      Text("Size")
      Spacer()
      if abs(v.v - 1) > 0.001 {
        Button("Reset") { Zoom.reset() }.buttonStyle(.link).font(.system(size: 12))
      }
      HStack(spacing: 0) {
        step("textformat.size.smaller", "Smaller (Command-minus)", enabled: Zoom.canShrink) { Zoom.shrink() }
        Text("\(Int((v.v * 100).rounded()))%")
          .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
          .frame(width: 48)
          .contentTransition(.numericText())
        step("textformat.size.larger", "Bigger (Command-plus)", enabled: Zoom.canGrow) { Zoom.grow() }
      }
      .padding(2)
      .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
    .onReceive(NotificationCenter.default.publisher(for: .zoomChanged)) { _ in withAnimation(.snappy) { v.v = Zoom.s } }
  }

  private func step(_ icon: String, _ help: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 11, weight: .semibold))
        .frame(width: 28, height: 22).contentShape(Rectangle())
    }
    .buttonStyle(.plain).foregroundStyle(enabled ? .primary : .tertiary).disabled(!enabled).help(help)
  }
}

/// A shortcut drawn as keys, one cap per key, all the same height and type size.
struct KeyCaps: View {
  let keys: [String]
  var body: some View {
    HStack(spacing: 4) {
      ForEach(keys, id: \.self) { key in
        Text(key).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
          .padding(.horizontal, 7).frame(minWidth: 24, minHeight: 22)
          .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
      }
    }
  }
}
