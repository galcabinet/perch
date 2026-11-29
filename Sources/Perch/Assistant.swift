// The AI that reads reviews and names things. Perch does not talk to a model itself: it runs the command
// line tool of the subscription the user already has. Three are known, and the user picks one.
// Each runs on its maker's small, fast model, because the questions are short.
import AppKit
import SwiftUI

enum Assistant: String, CaseIterable, Identifiable {
  case claude, codex, gemini
  var id: String { rawValue }

  var name: String { ["Claude Code", "Codex", "Gemini"][index] }
  var maker: String { ["Anthropic", "OpenAI", "Google"][index] }
  /// The model Perch asks for, as people know it.
  var model: String { ["Claude Haiku", "GPT-6 Luna", "Gemini 3.8 Flash"][index] }
  /// The same model as the tool wants it written.
  var modelId: String { ["haiku", "gpt-6-luna", "gemini-3.8-flash-low"][index] }
  var tool: String { ["claude", "codex", "agy"][index] }
  var link: String { ["https://claude.com/claude-code", "https://developers.openai.com/codex/cli", "https://antigravity.google"][index] }
  private var index: Int { Self.allCases.firstIndex(of: self)! }

  var path: String { Tools.find(tool) }
  var installed: Bool { Tools.has(path) }

  /// The one in use: the user's choice when it is on this Mac, else the first one that is. Nil with none.
  static var current: Assistant? {
    if let c = UserDefaults.standard.string(forKey: "assistant").flatMap(Assistant.init), c.installed { return c }
    return allCases.first(where: \.installed)
  }
  static func choose(_ a: Assistant?) { UserDefaults.standard.set(a?.rawValue, forKey: "assistant") }

  /// Asks one short question and returns the answer's JSON object. Each tool is run with as little around the
  /// question as it allows: no tools, no saved session. A tool that does not know the model, because the
  /// account lacks it or the tool is older, is asked again on its own default.
  func ask(_ instructions: String, _ data: String, timeout: TimeInterval = 90) async -> [String: Any]? {
    // The menu bar dots show that the AI is at work, for as long as it is.
    await MainActor.run { Thinking.begin(self) }
    defer { Task { @MainActor in Thinking.end() } }
    var text = ""
    switch self {
    case .claude:
      let lean = ["-p", "--model", modelId, "--effort", "low", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                  "--disable-slash-commands", "--no-session-persistence", "--system-prompt", instructions]
      var c = await run(path, lean, stdin: data, timeout: timeout)
      if !c.ok { c = await run(path, ["-p", "--model", modelId], stdin: instructions + "\n\n" + data, timeout: timeout) }
      guard c.ok else { return nil }
      text = c.out
    case .codex:
      // The last message goes to a file: what Codex prints is its own log.
      let out = FileManager.default.temporaryDirectory.appendingPathComponent("perch-codex-\(UUID().uuidString).txt")
      defer { try? FileManager.default.removeItem(at: out) }
      let base = ["exec", "--skip-git-repo-check", "--ephemeral", "-s", "read-only", "--color", "never", "-o", out.path]
      let prompt = instructions + "\n\n" + data
      var c = await run(path, base + ["-m", modelId, "-c", "model_reasoning_effort=\"low\"", "-"], stdin: prompt, timeout: timeout)
      if !c.ok { c = await run(path, base + ["-"], stdin: prompt, timeout: timeout) }
      guard c.ok else { return nil }
      text = (try? String(contentsOf: out, encoding: .utf8)) ?? ""
    case .gemini:
      let prompt = instructions + "\n\n" + data
      let base = ["--output-format", "text", "--print-timeout", "\(Int(timeout) - 5)s"]
      var c = await run(path, ["--model", modelId] + base + ["-p", prompt], timeout: timeout)
      if !c.ok { c = await run(path, base + ["-p", prompt], timeout: timeout) }
      guard c.ok else { return nil }
      text = c.out
    }
    guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
    return try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any]
  }
}

/// Picks the AI: one row each, with the model it will use. One that is not on this Mac offers where to get it.
struct AssistantPicker: View {
  @Binding var choice: Assistant?
  var compact = false

  var body: some View {
    VStack(spacing: compact ? 4 : 8) {
      ForEach(Assistant.allCases) { a in
        let on = choice == a
        HStack(spacing: 10) {
          Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 15))
            .foregroundStyle(on ? Status.approved.color : Color.secondary.opacity(a.installed ? 1 : 0.4))
          VStack(alignment: .leading, spacing: 1) {
            Text(a.name).font(.system(size: 13, weight: on ? .semibold : .medium))
            Text(a.installed ? "Model: \(a.model)" : "Not on this Mac").font(.system(size: 11.5)).foregroundStyle(.secondary)
          }
          Spacer(minLength: 4)
          if !a.installed {
            Button("Get it") { openLink(a.link) }.buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color.accentColor)
          } else {
            Text(a.maker).font(.system(size: 11)).foregroundStyle(.tertiary)
          }
        }
        .padding(.vertical, compact ? 2 : 0)
        .contentShape(Rectangle())
        .onTapGesture { if a.installed { choice = a } }
        .opacity(a.installed ? 1 : 0.7)
      }
    }
  }
}
